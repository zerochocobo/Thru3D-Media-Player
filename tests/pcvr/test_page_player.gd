extends SceneTree
## A real page through "Play in player": the bundled extractor, native playback, seek and back to
## the paused page. "--address" opens it from the Video URL row instead, without the browser.
## Needs the network, so the suite never runs it. Arguments: address [--address] [--cancel].
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var app: Node
var report := {}

func _initialize() -> void: run.call_deferred()

func wait(ready: Callable,seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if ready.call(): return true
		await process_frame
	return false

func done(stage: String) -> void:
	report.stage = stage
	print("PCVR_PAGE ",JSON.stringify(report))
	app.recent_menu.web_browser.close()
	app.queue_free()
	await create_timer(0.3).timeout
	quit(0 if stage=="done" else 1)

func times(web: Object) -> Array:
	return web.data.get("videos",[]).map(func(v): return [v.get("playing"),snappedf(float(v.get("time",0)),0.1),v.get("width"),v.get("height")])

func run() -> void:
	var args := OS.get_cmdline_user_args()
	app = Harness.new()
	app.settings_path = "user://pcvr-page.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	var library: Node = app.recent_menu
	var web: Object = library.web_browser
	var address := ""
	library._activate(library.NAV_BASE+library.Section.WEB)
	library.web_video.address = args[0]
	var began := Time.get_ticks_msec()
	if "--address" in args:
		library.web_video.resolve()
		if not await wait(func(): return library.web_video.pending==0,95.0) or library.web_video.result.get("state")!="ready":
			report.error = library.web_video.result.get("error_code","timeout")
			await done("resolve")
			return
		library.web_video.choose({"web_video":"play"})
	else:
		library.web_video.home.action(library.web_video.home.BASE+1)
		if not await wait(func(): return web.data.get("native_supported",false),45.0):
			report.url = web.data.get("url")
			await done("page")
			return
		await wait(func(): return web.data.get("videos",[]).any(func(v): return v.get("playing",false)),15.0)
		report.page_ms = Time.get_ticks_msec()-began
		report.before = times(web)
		report.buttons = web.play_buttons(web.windows[1],web.data)
		address = str(web.data.url)
		began = Time.get_ticks_msec()
		web.windows[1]._activate(web.BASE+6)
		if "--cancel" in args:
			await create_timer(6.0).timeout
			web.windows[1]._activate(web.BASE+6)
			await create_timer(3.0).timeout
			report.cancelled = [web.handoff,times(web),library.platform.pc_web.sites.resolved]
			await done("done")
			return
	var trail := []
	var watch := func():
		var pc: Object = library.platform.pc_web
		var now := [str(pc.sites.resolved.get("state","")),not pc.sites._held.is_empty(),pc.sites._wanted,pc.sites._opening,library.web_video.pending,web.data.get("pause_token",0),web.data.get("pause_confirmed",false)]
		if trail.is_empty() or trail[-1][1]!=now: trail.append([Time.get_ticks_msec()-began,now])
		return app.video._frame_ready or not web.handoff_error.is_empty()
	report.trail = trail
	if not await wait(watch,100.0) or not app.video._frame_ready:
		report.failure = web.handoff_error.get("message","")
		report.error = app.video.picker_error
		await done("open")
		return
	report.open_ms = Time.get_ticks_msec()-began
	var video: Node = app.video
	await create_timer(3.0).timeout
	var first: float = video._drawn_pts
	report.first_ms = int(first)
	await create_timer(4.0).timeout
	report.played_ms = int(video._drawn_pts-first)
	report.size = str(video._desktop_player.get_video_texture().get_size())
	report.duration_ms = video.control.duration_ms
	report.audio = video._desktop_player.get_video_texture().get_meta("pcvr_audio",0)
	for key in ["projection","stereo","geometry","stereo_mode"]:
		if key in video: report[key] = str(video.get(key))
	report.projected = JSON.parse_string(library.platform.web_video_projection(video.local_uri)).keys()
	if video.control.duration_ms>40000:
		var goal: int = video.control.duration_ms/2
		var from := Time.get_ticks_msec()
		var reads := []
		video.seek_absolute(goal,"exact")
		await wait(func():
			var texture: Texture2D = video._desktop_texture
			var now := [int(texture.get_meta("pcvr_ahead_ms",0)),int(texture.get_meta("pcvr_received",0))/1000,texture.get_meta("pcvr_read_error",0)]
			if reads.is_empty() or reads[-1].slice(1)!=now: reads.append([Time.get_ticks_msec()-from]+now)
			return absf(video._drawn_pts-goal)<4000 or not video.media.error.is_empty(),35.0)
		report.seek_ms = Time.get_ticks_msec()-from
		if "--reads" in args: report.reads = reads
		report.error = video.media.error
		await create_timer(2.0).timeout
		report.after_seek = int(video._drawn_pts-goal)
	report.history = not app.video.recent_files.lookup(video.local_uri).is_empty()
	if not address.is_empty(): report.page_while_playing = times(web)
	app._close_current_media()
	if not address.is_empty():
		await wait(func(): return web.active() and web.data.get("url")==address and not bool(web.data.get("loading",true)),10.0)
		await create_timer(3.0).timeout
		report.returned = {"active":web.active(),"same":web.data.get("url")==address,"videos":times(web)}
	await done("done")

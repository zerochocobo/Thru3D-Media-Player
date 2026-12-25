extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var failed := false
var checks := 0
func _initialize() -> void:
	run.call_deferred()
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func run() -> void:
	var path := OS.get_cmdline_user_args()[0].replace("\\","/")
	var app := Harness.new()
	app.settings_path = "user://pcvr-dvd-tests.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	video.audio_muted = true
	var uri: String = app.recent_menu.platform.video_uri(path)
	check(video.open_local(uri,"DVD"),"DVD accepted")
	var deadline := Time.get_ticks_msec()+27000
	while Time.get_ticks_msec()<deadline and not video._has_desktop_video():
		if video._next_dvd==null and not video._candidate and not video._opening: break
		await process_frame
	check(video._has_desktop_video() and video.local_uri==uri,"DVD actually opened")
	if not failed:
		var chosen := {}
		var longest := 0
		for row: Dictionary in video.disc.titles:
			longest = maxi(longest,int(row.duration_ms))
			if int(row.playlist)==video.disc.playing: chosen = row
		check(not chosen.is_empty() and video.control.duration_ms==longest and video.disc.uri==uri,"Longest title selected")
		check(video._dvd.received>0 and int(chosen.get("chapters",0))>0,"VOB sectors read")
		check(not video.pc_exports.original_capture_supported() and not video.pip_available(),"No raw disc export")
		check(preload("res://pcvr/rooms.gd").local_movie(app,null)[1].is_empty(),"No raw disc sharing")
		var target: int = mini(16200000,longest/2)
		print("PCVR_DVD titles=",video.disc.titles.size()," chapters=",chosen.chapters,
			" size=",video._dvd.report.size," duration=",video.control.duration_ms," expected=",chosen.duration_ms," pts=",video._drawn_pts)
		check(not video.select_disc_title(9999),"Invalid title refused")
		check(video.control.duration_ms>0 and video.seek_absolute(target,"exact"),"Disc duration enables seeking")
		deadline = Time.get_ticks_msec()+10000
		while Time.get_ticks_msec()<deadline and (video.control.in_flight!=0 or video._drawn_pts<maxi(0,target-1000)): await process_frame
		print("PCVR_DVD target=",target," pts=",video._drawn_pts)
		check(video.control.in_flight==0 and video._drawn_pts>=maxi(0,target-1000) and video._drawn_pts<target+10000,"Decoded after seeking")
	video.close_video()
	check(not video._dvd and not video._next_dvd and video.disc.titles.is_empty(),"Release reader and reset selection")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

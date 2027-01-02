extends SceneTree
## A film of this PC finds its comments through the danmaku service: matched while it plays, not asked for when a
## comment file lies beside the film, and set up in Settings. The service is a small one of this test's own.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Service := preload("res://tests/test_danmaku_api.gd").Service
const PORT := 18941
var checks := 0
var failures := 0
var service := Service.new()

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_DANMAKU "+label)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end:
		service.serve()
		await process_frame
	return rule.call()

func rest(seconds: float) -> void:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	await until(func(): return Time.get_ticks_msec()>=end,int(seconds*1000)+500)

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	check(service.start(PORT),"The service listens")
	service.matched = {"success":true,"isMatched":true,"matches":[{"episodeId":10002,"animeTitle":"Long Way(2024)【电视剧】from tencent","episodeTitle":"【qq】 第2集"}]}
	service.animes = [{"animeTitle":"Long Way(2024)【电视剧】from tencent","titles":range(1,5).map(func(i): return "【qq】 第%d集"%i)}]
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var folder := ProjectSettings.globalize_path("user://danmaku-films")
	DirAccess.make_dir_recursive_absolute(folder)
	for name in ["Long Way S01E02.mp4","Long Way S01E03.mp4"]: DirAccess.copy_absolute(samples.path_join("pcvr-speech.mp4"),folder.path_join(name))
	FileAccess.open(folder.path_join("Long Way S01E03.danmaku.xml"),FileAccess.WRITE).store_string('<?xml version="1.0"?><i><d p="1.0,1,25,16777215,0,0,0,0">beside</d></i>')
	var app := Harness.new()
	app.settings_path = "user://danmaku-%d.cfg"%Time.get_ticks_usec()
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	video.audio_muted = true
	video.loop_enabled = true
	var host: Node = video.danmaku
	var api: Node = host.api
	api._preferences.clear()
	check(await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000),"Starts")

	# Settings, before any film: the address, loading by itself, the page.
	var menu: Node = app.recent_menu
	check(menu.danmaku_form.player==host and app.player_menu.danmaku_panel.player==host,"Both menus know it")
	menu.settings_provider.call()
	menu._activate(menu.NAV_BASE+menu.Section.SETTINGS)
	menu.open_settings_page("danmaku")
	check(menu.settings_page=="danmaku" and menu.rows.size()>=8,"Settings > Video > Danmaku")
	menu.setting_changed.emit("danmaku_api",{"url":"http://127.0.0.1:%d/key"%PORT,"on":true})
	check(api.automatic and host.enabled and app._library_settings().danmaku_api_host=="127.0.0.1:%d"%PORT,"The address is kept and comments are on")
	check(not "key" in str(app._library_settings().danmaku_api_host),"Its private part stays out of the menu")
	menu._leave_settings_page()

	# No film asks before it plays, then it matches by itself and shows them.
	check(video.open_library(video.sources.video_uri(folder.path_join("Long Way S01E02.mp4")),"Long Way S01E02.mp4",{},true),"Opens")
	check(await until(func(): return video._has_desktop_video() and video.media.frame_counter>0),"Plays")
	check(host.eligible and host.snapshot().api and host.snapshot().available,"A film of this PC can be looked up")
	check(service.asked.is_empty(),"The file beside it is looked for first")
	check(await until(func(): return not api.source.is_empty()),"Matched by itself: "+str(service.asked)+" "+api.status)
	check(service.asked.size()==2 and service.asked[0][0]=="match" and "Long Way S01E02" in service.asked[0][2] and int(api.source.get("episode",0))==2,"The right episode "+str(api.source))
	check(await until(func(): return host._space.has_visible_comment(),12000),"Shown on the picture")
	check(app._menu_state().danmaku.api and app._menu_state().danmaku.phase==api.phase(),"The player's menu has the row")

	# Another film, with a comment file beside it.
	service.asked.clear()
	check(video.open_library(video.sources.video_uri(folder.path_join("Long Way S01E03.mp4")),"Long Way S01E03.mp4",{},true),"Opens the next")
	check(await until(func(): return host._sidecar),"Its own file is found")
	await rest(3.0)
	check(service.asked.is_empty() and api.source.is_empty() and host.snapshot().local,"The service is left alone: "+str(service.asked))

	# Switched off, nothing is asked. A film that is closed is forgotten.
	menu.setting_changed.emit("danmaku_api_auto",false)
	check(video.open_library(video.sources.video_uri(folder.path_join("Long Way S01E02.mp4")),"Long Way S01E02.mp4",{},true),"Opens again")
	check(await until(func(): return host.eligible and video.media.frame_counter>0),"Plays again")
	await rest(3.0)
	check(service.asked.is_empty(),"Off stays off: "+str(service.asked))
	# A film a page of the browser handed over can be looked up as well.
	check(video.open_local("file://"+folder.path_join("Long Way S01E02.mp4").uri_encode().replace("%2F","/").replace("%3A",":"),"Long Way S01E02",0,false,false,"",{"web_handoff":true,"external_temporary":true}),"Opens from a page")
	check(await until(func(): return video._web_handoff and video.media.frame_counter>0),"Plays from a page")
	check(host.eligible and app._menu_state().danmaku.available,"Its comments can be searched for")
	video.close_video()
	check(not host.eligible,"Closed")
	api.configure("",false)
	app.queue_free()
	for i in 5: await process_frame
	print("PCVR_DANMAKU checks=",checks," failures=",failures)
	quit(1 if failures else 0)

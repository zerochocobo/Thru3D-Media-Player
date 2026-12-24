extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Match := preload("res://scripts/video_layout_match.gd")
const ModeFixture := preload("res://tests/test_file_mode_memory.gd")

class Platform extends Fixture.Platform:
	var commands: Array = []
	var acknowledge_capture := true
	var direct_requests: Array = []
	func web_video_open_captured(url: String, selection: String) -> int:
		direct_requests.append([url, selection]); web_id += 1; return web_id
	func web_browser_command(value: String) -> void:
		var command: Dictionary = JSON.parse_string(value); commands.append(command)
		if command.action == "pause_tab": browser.pause_token = command.pause_token
		if command.action == "capture_video" and acknowledge_capture: browser.captured_fullscreen_request = command.request
		if command.action == "restore_video":
			browser.active = true; browser.playing = bool(command.play)
			if command.get("exit_fullscreen", false): browser.fullscreen_video = false

class ProbeMain extends Main:
	var restored := 0
	func _show_full_library() -> void:
		restored += 1; recent_menu.visible = true

class ReturnVideo extends Video:
	var closed := 0
	func pause_playback() -> void: requested_play = false
	func close_video() -> void: closed += 1; media.close(); control.close()

class ProjectionHost extends ModeFixture.Host:
	var projection := {}
	var lower_available := false
	func web_video_fallback(_uri: String) -> bool:
		if not lower_available: return false
		lower_available = false
		return true
	func web_video_projection(_uri: String) -> String: return JSON.stringify(projection)

var checks := 0
var failures: Array[String] = []
var platform: Platform
var menu: Node3D
var selected: Array = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func poll() -> void:
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
func fullscreen(request: int) -> void:
	platform.browser.merge({"tab_id": 1, "navigation": 5, "focused_window": 1,
		"fullscreen_video": true, "fullscreen_request": request, "active": true, "playing": true,
		"videos": [{"id": "1", "fullscreen": true, "width": 1920, "height": 1080, "playing": true, "time": 43.25},
			{"id": "2", "width": 7680, "height": 4320, "playing": true, "time": 1.0}]}, true)
	poll()
func resolve_ready() -> void:
	platform.web_state = {"id": menu.web_video.pending, "state": "ready", "uri": platform.browser.url,
		"title": "Video", "height": 2160, "geometry": 1, "stereo_mode": 2}
	menu.web_video.next_poll = 0; menu.web_video.tick(); poll(); poll()
func acknowledge_pause() -> void:
	# A browser engine may exit DOM fullscreen when its session becomes inactive.
	platform.browser.active = false; platform.browser.playing = false; platform.browser.fullscreen_video = false; poll()

func _initialize() -> void: call_deferred("run")
func run() -> void:
	platform = Platform.new(); menu = Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	menu.web_browser.open(platform.browser.url); poll()
	menu.chosen.connect(func(uri, title): selected.append([uri, title]))
	platform.browser.fullscreen = true; poll()
	check(menu.web_video.pending == 0, "Page fullscreen stays in the browser")
	var origins := ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://www.bilibili.com/video/BV1xx411c7mD/",
		"https://weibo.com/123456/POST1", "https://v.qq.com/x/page/q326831cny0.html",
		"https://www.mgtv.com/b/822501/24773688.html", "https://v.youku.com/v_show/id_XOTUxMzg4NDMy.html"]
	for index in origins.size():
		platform.browser.url = origins[index]
		fullscreen(index + 1); poll()
		check(not menu.web_browser.handoff and menu.web_video.pending == 0 and selected.is_empty(),
			"Video fullscreen never starts native resolution: " + str(index))
		check(menu.web_browser.active() and platform.browser.playing and not platform.commands.any(func(command): return command.action in ["pause_tab", "capture_video", "retain_page"]),
			"Fullscreen keeps web audio, document and UI active: " + str(index))
	platform.browser.fullscreen_video = false; poll()
	await create_timer(3.1).timeout; poll()
	check(platform.web_id == 0 and menu.web_video.result.is_empty(), "Ordinary playback no longer runs background extraction")
	fullscreen(20)
	var host: Node3D = menu.web_browser.windows[1]
	host.depth.config_path = "user://web_fullscreen_depth_%d.cfg" % OS.get_process_id()
	host.depth.enabled = false; host._activate(menu.web_browser.BASE + 16); poll()
	check(host.depth.enabled and menu.web_browser.active() and not menu.web_browser.handoff and platform.browser.fullscreen_video,
		"Fullscreen webpage conversion stays in the same browser window")
	host.depth.enabled = false
	DirAccess.remove_absolute(ProjectSettings.globalize_path(host.depth.config_path))
	platform.browser.url = "https://www.bilibili.com/video/BV1xx411c7mD/"
	platform.browser.bilibili_beta_available = true; platform.browser.videos[0].bilibili_ready = true
	platform.browser.videos[0].selection = "bili:fullscreen-current"; poll()
	menu.web_browser.action(menu.web_browser.BASE + 18)
	check(menu.web_browser.handoff and menu.web_browser.handoff_waiting_pause and menu.web_video.pending == 0,
		"Explicit Beta still pauses before resolving while the website is fullscreen")
	platform.browser.playing = false; platform.browser.videos[0].playing = false; poll()
	check(platform.beta_requests == 1 and menu.web_video.pending > 0, "Only the clicked Beta starts its native resolver")
	check_transfer_failure("beta")
	platform.browser.bilibili_beta_available = false
	var main := ProbeMain.new(); var video := ReturnVideo.new()
	main.recent_menu = menu; main.video = video
	await manual_return_checks(main, video)
	await server_play_checks()
	await direct_file_checks()
	spatial_play_checks()
	spatial_cover_checks()
	hongguo_web_only_checks()
	sports_toolbar_checks()
	video.free(); main.free(); menu.free(); platform.free(); await process_frame
	await format_checks()
	print("Web fullscreen remains in browser: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func spatial_cover_checks() -> void:
	var url := "https://astalavr.com/videos/demo/cover"
	platform.browser.merge({"url": url, "tab_id": 1, "navigation": 62, "focused_window": 1, "active": true,
		"playing": false, "native_supported": true, "pause_confirmed": false, "spatial_cover": true, "direct_selection": "", "videos": []}, true)
	menu.visible = true; menu.section = Menu.Section.WEB
	menu.web_browser.open(url); poll()
	menu.web_browser.action(menu.web_browser.BASE + 6); poll()
	check(menu.web_browser.handoff and menu.web_video.pending == 0, "A toolbar press before the cover loads waits for its player")
	platform.browser.videos = [{"id": "spatial-3"}]; poll()
	check(platform.commands.back().action == "prepare_spatial" and platform.commands.back().origin == url,
		"The pending toolbar press asks only its original page to initialize")
	var file := {"id": "1", "selection": "doc:cover", "direct_ready": true, "spatial_file": false, "playing": false}
	platform.browser.direct_selection = file.selection; platform.browser.videos = [file]; poll()
	check(not menu.web_browser.handoff_waiting_pause, "An unrelated captured file cannot complete a cover handoff")
	file.spatial_file = true; poll()
	check(menu.web_browser.handoff_waiting_pause, "The site's selected spatial file can remain paused")
	platform.browser.pause_confirmed = true; poll()
	check(platform.direct_requests.back() == [url, file.selection], "One cover press opens the observed file without a second click")
	menu.web_browser._user_cancel_handoff()

func spatial_play_checks() -> void:
	var url := "https://astalavr.com/videos/demo/example"
	var selected_file := {"id": "1", "selection": "doc:spatial", "direct_ready": true, "time": 6.25}
	platform.browser.merge({"url": url, "tab_id": 1, "navigation": 61, "focused_window": 1, "active": true,
		"playing": false, "pause_confirmed": false, "direct_selection": selected_file.selection, "videos": [selected_file]}, true)
	menu.web_browser.open(url); poll()
	check(not menu.web_browser.handoff, "A spatial preload keeps the browser open")
	selected_file.merge({"playing": true, "spatial_playing": true}, true)
	platform.browser.playing = true; poll()
	check(menu.web_browser.handoff_waiting_pause, "A decoded spatial file starts the existing direct handoff")
	selected_file.playing = false; selected_file.spatial_playing = false
	platform.browser.playing = false; platform.browser.pause_confirmed = true; poll()
	check(platform.direct_requests.back() == [url, selected_file.selection], "Automatic playback opens the exact spatial file after pause")
	resolve_ready()
	check(menu.collections.selected_entry.get("start_ms") == 6250, "Spatial playback starts at the page position")
	menu.web_browser.restore_playback(false, 9000)
	selected_file.playing = true; selected_file.spatial_playing = true
	platform.browser.active = true; platform.browser.playing = true; poll()
	check(not menu.web_browser.handoff, "Resuming the retained webpage does not take it over again")

func direct_file_checks() -> void:
	platform.browser.merge({"url": "https://generic.test/watch", "tab_id": 1, "navigation": 50,
		"active": true, "playing": true, "native_supported": true, "focused_window": 1,
		"pause_confirmed": false, "direct_selection": "doc:video:1",
		"videos": [{"id": "1", "selection": "doc:video:1", "direct_ready": true, "playing": true, "time": 12.5}]}, true)
	menu.web_browser.open(platform.browser.url); poll()
	var before_beta: int = platform.beta_requests
	menu.web_browser.action(menu.web_browser.BASE + 6)
	check(menu.web_browser.handoff_waiting_pause and platform.direct_requests.is_empty(), "Captured file waits for webpage pause before opening")
	platform.browser.playing = false; platform.browser.videos[0].playing = false; platform.browser.pause_confirmed = true; poll()
	check(platform.direct_requests == [["https://generic.test/watch", "doc:video:1"]], "Old button opens the exact captured selection")
	check(platform.beta_requests == before_beta, "Generic file does not call Beta parsing")
	resolve_ready()
	check(menu.collections.selected_entry.get("start_ms") == 12500, "Direct file preserves selected video position")
	menu.web_browser.restore_playback(false, 30000)
	check(platform.commands.any(func(c): return c.action == "restore_direct" and c.selection == "doc:video:1" and c.position_ms == 30000), "Direct return addresses the same original video")
	platform.browser.active = true; poll()
	menu.web_browser.action(menu.web_browser.BASE + 6)
	platform.browser.videos[0].selection = "doc:video:2"; poll()
	check(not menu.web_browser.handoff, "Changed source cancels the pending direct open")
	platform.browser.erase("direct_selection")
	for direct in [true, false]:
		menu.visible = true; menu.section = Menu.Section.WEB
		platform.browser.merge({"url": "https://115vod.com/", "active": true, "playing": false, "pause_confirmed": true,
			"direct_selection": "fixture" if direct else "", "videos": [{"id": "1", "selection": "fixture" if direct else "",
			"network_media": true, "direct_ready": direct}]}, true)
		menu.web_browser.open(platform.browser.url); poll()
		menu.web_browser.action(menu.web_browser.BASE + 6); poll()
		if direct: check_transfer_failure("captured_file", {"step": "file_descriptor", "source_kind": "http", "file": 1})
		else: check_transfer_failure("legacy", {"step": "network_capture", "source_kind": "blob", "hls": 1})

func hongguo_web_only_checks() -> void:
	var url := "https://hongguoduanju.com/player/7716027118269778969"
	# A stale message from the former 360p overlay must not pause a new episode.
	var before := platform.direct_requests.size()
	var episode := {"id": "2", "selection": "episode", "direct_ready": true, "hongguo_ready": true, "time": 8.0}
	platform.browser.merge({"url": url, "active": true, "pause_confirmed": false, "direct_selection": "",
		"videos": [episode, {"id": "3", "selection": "next", "direct_ready": true}],
		"beta_request": 200, "beta_selection": "next"}, true)
	menu.web_browser.open(url); poll()
	check(not menu.web_browser.beta_available(platform.browser) and not menu.web_browser.handoff, "Hongguo has no toolbar Beta or preload handoff")
	platform.browser.beta_request = 201; platform.browser.beta_selection = "episode"; poll()
	check(not menu.web_browser.handoff and not menu.web_browser.handoff_waiting_pause, "Stale Hongguo Beta click keeps playback in the page")
	platform.browser.pause_confirmed = true; poll()
	check(platform.direct_requests.size() == before, "A retired Hongguo Beta click never opens the old direct file")
	platform.browser.erase("beta_request"); platform.browser.erase("beta_selection")

func sports_toolbar_checks() -> void:
	var url := "https://sports.qq.com/kbsweb/game.htm?mid=17459:4673294"
	menu.visible = true; menu.section = Menu.Section.WEB
	var video := {"id":"1", "selection":"match-live", "sports_kind":"hls", "time":8.0}
	platform.browser.merge({"url":url, "tab_id":1, "focused_window":1, "active":true, "pause_confirmed":false,
		"videos":[video], "direct_selection":""}, true)
	menu.web_browser.open(url); poll()
	check(menu.web_browser.beta_available(platform.browser), "A bound match offers the toolbar action")
	menu.web_browser.action(menu.web_browser.BASE + 18)
	check(menu.web_browser.handoff_waiting_pause, "Tencent Sports pauses the page before starting")
	platform.browser.pause_confirmed = true; poll()
	check(platform.selected_requests.back() == [url, video.selection], "The toolbar passes the exact sports selection")
	check(menu.web_browser.handoff_start_ms == 0, "Start at the current live broadcast")
	resolve_ready(); platform.commands.clear(); menu.web_browser.restore_playback(false, 17000)
	check(not platform.commands.any(func(c): return c.action == "restore_direct"), "Returning to live skips the stale playhead")

	menu.visible = true; menu.section = Menu.Section.WEB
	video = {"id":"2", "selection":"match-replay", "sports_kind":"vod", "time":8.0}
	platform.browser.merge({"url":url, "tab_id":1, "focused_window":1, "active":true, "pause_confirmed":false,
		"videos":[video], "direct_selection":""}, true)
	menu.web_browser.open(url); poll(); menu.web_browser.action(menu.web_browser.BASE + 18)
	platform.browser.pause_confirmed = true; poll()
	check(platform.selected_requests.back() == [url, video.selection], "The toolbar passes the selected sports replay")
	check(menu.web_browser.handoff_start_ms == 8000, "A replay starts at the webpage playhead")
	resolve_ready(); platform.commands.clear(); menu.web_browser.restore_playback(false, 17000)
	check(platform.commands.any(func(c): return c.action == "restore_tencent"), "Returning to a replay restores its playhead")

func check_transfer_failure(entry: String, capture: Dictionary = {}) -> void:
	check(menu.web_video.pending > 0, "A resolver request is pending for " + entry)
	platform.web_state = {"id": menu.web_video.pending, "state": "error", "error_code": "browser_playback_required"}
	if not capture.is_empty(): platform.web_state.capture = capture
	menu.web_video.next_poll = 0; menu.web_video.tick(); poll()
	var report: Dictionary = menu.web_browser.handoff_error.get("report", {})
	var expected: Dictionary = JSON.parse_string(JSON.stringify(capture))
	check(report.get("entry") == entry and report.get("capture", {}) == expected and not report.get("waiting_pause", true),
		"The failure report keeps the resolver entry and request summary for %s: %s" % [entry, report])

func server_play_checks() -> void:
	var origins := ["http://192.168.1.20:8096/web/index.html#!/videoosd", "http://192.168.1.20:8096/jellyfin/web/#/video",
		"http://192.168.1.20:32400/web/index.html#!/server/local/details?key=%2Flibrary%2Fmetadata%2F4"]
	menu.visible = true; menu.section = Menu.Section.WEB
	for index in origins.size():
		platform.browser.merge({"url": origins[index], "tab_id": 1, "navigation": 50 + index, "focused_window": 1,
			"fullscreen_video": true, "fullscreen_request": 90 + index, "active": true, "playing": true,
			"videos": [{"id": str(index + 1), "server_media": true, "server_play": true, "fullscreen": true,
				"playing": true, "time": 31.0, "width": 8192, "height": 4096}]}, true)
		menu.web_browser.open(); poll(); poll()
		check(not menu.web_browser.handoff and menu.web_video.pending == 0 and menu.web_browser.active() and platform.browser.playing,
			"Media-server play/fullscreen stays with its webpage: " + str(index))

func manual_return_checks(main: ProbeMain, video: ReturnVideo) -> void:
	var restores := main.restored
	var origin := "https://www.youtube.com/watch?v=jNQXAC9IVRw"
	for exit_mode in ["close", "failure", "completed"]:
		menu.visible = true; menu.section = Menu.Section.WEB
		platform.browser.merge({"url": origin, "tab_id": 3, "navigation": 40, "focused_window": 2,
			"fullscreen_video": false, "active": true, "playing": true,
			"videos": [{"id": "1", "width": 1920, "height": 1080, "playing": true, "time": 12.0}]}, true)
		menu.web_browser.open(); poll()
		var captures := platform.commands.filter(func(command): return command.action == "capture_video").size()
		menu.web_browser.action(menu.web_browser.BASE + 6); resolve_ready(); acknowledge_pause()
		check(not menu.visible and menu.web_browser.has_playback_return(origin), "Button handoff retains a return target: " + exit_mode)
		check(menu.collections.selected_entry.get("web_handoff", false) and not menu.collections.selected_entry.get("web_fullscreen", false),
			"Manual handoff retains its own projection behavior")
		check(platform.commands.filter(func(command): return command.action == "capture_video").size() == captures,
			"Manual handoff does not require a fullscreen capture")
		menu.web_browser.playback_selected(origin, menu.collections.selected_entry.get("web_handoff", false))
		check(menu.web_browser.has_playback_return(origin), "Selecting the handoff preserves its return context")
		video.local_uri = origin; video.media.begin(10 + restores); video.media.frame_counter = 1; video.control.observe(67000, 120000)
		match exit_mode:
			"close": main._close_current_media()
			"failure": main._on_video_playback_failed(); await process_frame
			"completed": main._on_video_completed(); await process_frame
		restores += 1
		check(main.restored == restores and menu.web_browser.active(), "Manual playback returns to the browser: " + exit_mode)
		var returned: Dictionary = platform.commands.back()
		check(platform.commands[-2].action == "resume_retained_page" and returned.action == "resume_tab" and returned.tab == 3 and returned.window == 2,
			"Manual return rebinds the retained tab and releases its pause without reloading")
		check(returned.restore_paused == (exit_mode == "failure") and not returned.was_playing,
			"Manual return restores the original playing state only after native failure")
		check(menu.web_browser.playback_return.is_empty(), "Manual return is consumed exactly once")
		main._return_to_web_video(false, origin)
		check(main.restored == restores, "A late completion cannot reopen the returned browser")
	menu.web_browser.playback_return = {"native_uri": origin}
	menu.web_browser.playback_selected(origin)
	check(menu.web_browser.playback_return.is_empty(), "Opening the same URL outside the browser drops the old return context")

func format_checks() -> void:
	var host := ProjectionHost.new(); var player := Video.new(); root.add_child(player); player.set_process(false)
	player.platform = host; player.history_enabled = false
	var directory := ProjectSettings.globalize_path("res://../../build/output/web-fullscreen-20261028/modes")
	player.mode_memory = Video.ModeMemory.new(directory.path_join(str(Time.get_ticks_usec())))
	var uri := "https://www.youtube.com/watch?v=jNQXAC9IVRw"
	player.mode_lock = {"geometry": 3, "layout": 1, "fisheye_fov": 180}
	check(player.open_library(uri, "Misleading VR180 SBS title", {"web_handoff": true, "web_fullscreen": true, "start_ms": 43250}), "Fullscreen dispatch uses the normal native open")
	check(player.geometry == 0 and not player.stereo_sbs and not player.depth_requested and player._layout_pending is Dictionary,
		"An unmarked fullscreen stream waits for the decoder and ignores the lock and page title")
	check(host.calls.back()[1] == 43250, "Format selection preserves the requested browser progress")
	player.media.format = {"width": 3840, "height": 3840}
	player._complete_layout()
	check(player._layout_match != null and player._layout_match.shape == Match.Shape.SQUARE, "A transferred square video needs picture detection")
	player._finish_layout_match(player._layout_match, Match.Result.VR180_MONO)
	check(player.geometry == 1 and not player.stereo_sbs and player.mode_memory.lookup(uri).has("auto_match"), "Square handoff can be mono VR180")
	player.mode_lock = {}
	player.open_library(uri, "Video", {"web_handoff": true, "start_ms": 8500})
	player.media.format = {"width": 3840, "height": 1920}
	player._complete_layout()
	check(player._layout_match != null and player._layout_match.shape == Match.Shape.TWO and host.calls.back()[1] == 8500,
		"Play Beta re-evaluates a different stream on the same page at the browser position")
	player._finish_layout_match(player._layout_match, Match.Result.FLAT)
	check(player.geometry == 0 and not player.stereo_sbs, "A regular 2:1 web stream stays flat")
	player.set_projection(2)
	player.open_library(uri, "Video", {"web_handoff": true})
	player.media.format = {"width": 3840, "height": 1920}
	player._complete_layout()
	check(player.geometry == 2 and player._layout_match == null, "A manual choice on a stable page still wins")
	for captured_uri in ["webvideo://capture/opaque-fixture", "http://server.test:8096/web#thru3d-video=21"]:
		check(player.open_library(captured_uri, "Captured video", {"web_handoff": true, "start_ms": 27000}), "Captured identities use the existing native open")
		check(host.calls.back()[1] == 27000, "HTTP server and opaque capture identities preserve webpage progress")
		player.media.format = {"width": 3840, "height": 1920}
		player._complete_layout()
		check(player._layout_match != null, "Play Beta probes both opaque capture and server sources")
		player._finish_layout_match(player._layout_match, Match.Result.VR180_SBS)
		check(player.geometry == 1 and player.stereo_sbs and not player.top_bottom, "A captured SBS pair can select VR180")
	player.match_frames = false
	player.match_ratio = false
	player.open_library("webvideo://capture/disabled", "Video", {"web_handoff": true})
	player.media.format = {"width": 3840, "height": 3840}
	player._complete_layout()
	check(player.geometry == 0 and not player.stereo_sbs and player._layout_match == null, "Play Beta respects the picture detection switch")
	player.match_frames = true
	player.match_ratio = true
	for format in [[1, 2, false], [3, 1, true], [3, 0, false]]:
		host.projection = {"version": 1, "kind": "equirectangular", "geometry": format[0], "stereo_mode": format[1],
			"bounds": [0, 0, 0, 0], "pose": [0, 0, 0]}
		player.open_library(uri, "Video", {"web_handoff": true, "web_fullscreen": true})
		player.media.format = {"width": 3840, "height": 3840}
		player._complete_layout()
		check(player._layout_match == null and player._match_excluded, "An authored web projection prevents picture guesses")
		check(player.geometry == format[0] and player.stereo_sbs == (format[1] != 0) and player.top_bottom == format[2],
			"Source metadata selects VR180/360 and mono/LR/TB correctly: " + str(format))
	player.close_video()
	var sample := "https://www.youtube.com/watch?v=2gO7I5bSrhw"
	host.projection = {"version": 1, "source": "selected_stream_container", "kind": "mesh",
		"geometry": 1, "stereo_mode": 2, "meshes": [{"indices": [0, 1, 2],
		"vertices": [-1, 0, -1, 0, 0, 1, 0, -1, 1, 0, 0, 1, -1, 0.5, 1]}]}
	var old := {"geometry": 1, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false,
		"profile": "512x288", "view_zoom": 0.1}
	check(player.mode_memory.remember(sample, old), "A mono layout from the previous stream was stored")
	player.open_library(sample, "Video", {"web_handoff": true})
	check(player.geometry == 1 and player.stereo_sbs and not player.top_bottom and host.calls.back()[2]
		and is_equal_approx(player.view_zoom, 0.1), "A binocular stream replaces legacy mono without losing placement")
	player.stereo_sbs = false
	player._remember_mode()
	check(player.mode_memory.lookup(sample).get("web_mesh_stereo") == true, "Source eyes are stored independently of the chosen mode")
	player.open_library(sample, "Video", {"web_handoff": true})
	check(not player.stereo_sbs, "A manual mono choice on a binocular stream survives replay")
	player.stereo_sbs = true
	player._remember_mode()
	host.projection.stereo_mode = 0
	player.open_library(sample, "Video", {"web_handoff": true})
	check(not player.stereo_sbs, "A subsequent single-eye fallback is never split into two halves")
	host.lower_available = true
	host.projection.stereo_mode = 2
	player.open_library(sample, "Video", {"web_handoff": true, "start_ms": 24000})
	var session: int = player.media.session_id
	var failure := JSON.stringify({"code": "MPV_OPEN_FAILED", "stage": "opening"})
	player._on_error(session - 1, failure)
	check(host.lower_available, "A late failure cannot consume the next stream's fallback")
	player._on_error(session, failure)
	check(player._recover and not host.lower_available, "A failed high-quality open requests a single lower track")
	host.next_id += 1
	player._on_released(session, "{}")
	await process_frame
	await process_frame
	check(player.media.session_id != session, "Lower-quality playback reopens after release")
	check(player.stereo_sbs and player.geometry == 1, "Lower-quality playback preserves both eyes")
	check(host.calls.back()[1] == 24000, "Lower-quality playback preserves the timestamp, got %s" % host.calls.back()[1])
	player._on_error(player.media.session_id, failure)
	check(not player._recover, "Failure of the lower stream does not loop")
	player.close_video(); player.free(); await process_frame

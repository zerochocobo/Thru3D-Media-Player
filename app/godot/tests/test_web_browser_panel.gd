extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_video_panel.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
class Platform extends Fixture.Platform:
	var browser := {"url": "https://www.youtube.com/watch?v=jNQXAC9IVRw", "title": "Video", "progress": 100, "back": true, "videos": [{"width": 1920, "height": 1080, "time": 42.5, "playing": true}], "active": true, "playing": true, "native_supported": true}
	var actions: Array = []
	var pointers: Array = []
	var inputs: Array = []
	var library := {"bookmarks": [], "history": []}
	var library_commands: Array = []
	var browser_commands: Array = []
	var beta_requests := 0
	var selected_requests: Array = []
	func web_video_resolve_selected(url: String, selection: String) -> int:
		beta_requests += 1; selected_requests.append([url, selection]); return web_video_resolve(url)
	func web_video_resolve_beta(url: String) -> int:
		beta_requests += 1
		return web_video_resolve(url)
	func web_browser_command(value: String) -> void:
		var command: Dictionary = JSON.parse_string(value); browser_commands.append(command)
		if command.action == "network_capture": browser.network_capture_enabled = bool(command.enabled)
		if command.action == "pause_tab": browser.pause_token = command.pause_token
	func web_browser_library_edit(request: String) -> int:
		library_commands.append(JSON.parse_string(request)); return library_commands.size()
	func web_browser_input(action: String, text: String) -> void: inputs.append([action, text])
	func web_browser_status() -> String: return JSON.stringify(browser)
	func web_browser_navigate(url: String) -> void: browser.url = url
	func web_browser_action(action: String) -> void: actions.append(action)
	func web_browser_pointer(action: String, x: float, y: float, scroll: float) -> void: pointers.append([action, x, y, scroll])
	func web_browser_library() -> String: return JSON.stringify(library)
var checks := 0
class PlaybackTrail extends RefCounted:
	var events: Array = []
	func crash_trail(stage: String, detail: String) -> void: events.append([stage, detail])
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var trail := PlaybackTrail.new()
	var previous_sink: Object = DiagnosticLog.trail_sink
	DiagnosticLog.trail_sink = trail
	var diagnostics_owner := Node.new()
	var diagnostics := Browser.new(diagnostics_owner)
	diagnostics.data = {"douyin_beta_available": true, "url": "PRIVATE_URL", "videos": [{"playing": true,
		"width": 1920, "height": 1080, "time": 12, "douyin_ready": false, "selection": "PRIVATE_SELECTION",
		"playback": {"ready_state": 4, "total_frames": 0, "dropped_frames": 0, "error_code": 0}}]}
	diagnostics._record_webpage_playback(); diagnostics._record_webpage_playback()
	check(trail.events.size() == 1, "Gray Beta webpage diagnostics are throttled without needing a handoff")
	check(trail.events[0][0] == "web_beta.webpage" and not str(trail.events).contains("PRIVATE"), "Webpage diagnostics omit addresses and selection tokens")
	diagnostics._next_media_diagnostic = 0
	diagnostics.data.videos[0].playback.total_frames = 60
	diagnostics._record_webpage_playback()
	var later: Variant = JSON.parse_string(str(trail.events[1][1]).trim_prefix("site=douyin ")) if trail.events.size() == 2 else null
	check(later is Dictionary and int(later.get("total_frames", -1)) == 60, "Later frame counters expose webpage decode progress")
	DiagnosticLog.trail_sink = previous_sink
	diagnostics_owner.free()
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	check(menu.rows.any(func(row): return row.get("web_browser") == "open"), "Browser appears when platform supports it")
	menu.web_browser.open("https://www.youtube.com/watch?v=jNQXAC9IVRw")
	menu.web_browser.tick()
	check(menu.web_browser.active(), "Browser is active inside web section")
	check(not menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 18), "Beta is hidden on unadapted sites")
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6 and button.enabled), "Foreign sites retain the original manual player action")
	platform.browser.url = "https://www.bilibili.com/video/BV1xx411c7mD"
	platform.browser.bilibili_beta_available = true
	platform.browser.videos[0].bilibili_ready = true
	platform.browser.videos[0].selection = "bili:toolbar"
	menu.web_browser.next_poll = 0; menu.web_browser.tick(); menu.refresh()
	var beta_buttons: Array = menu.web_browser.input_host()._buttons.filter(func(button): return button.target in [Browser.BASE + 6, Browser.BASE + 18])
	check(beta_buttons.size() == 1 and beta_buttons[0].target == Browser.BASE + 18, "Adapted Chinese sites show Beta without the legacy target")
	menu.web_video.result = {"state": "ready", "uri": "stale-legacy-result"}
	menu.web_browser.action(Browser.BASE + 18)
	check(platform.beta_requests == 0 and menu.web_browser.handoff_waiting_pause and menu.web_video.pending == 0,
		"Beta pauses the webpage before starting resolution")
	platform.browser.playing = false; platform.browser.videos[0].playing = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(platform.beta_requests == 1 and menu.web_browser.handoff_beta and menu.web_video.pending > 0, "Beta starts its own resolver instead of reusing a stale legacy result")
	var beta_pending := menu.web_video.pending
	menu.web_browser.action(Browser.BASE + 6)
	check(menu.web_video.pending == beta_pending, "Disabled legacy target cannot cancel Beta")
	menu.web_browser.action(Browser.BASE + 18)
	check(not menu.web_browser.handoff and menu.web_video.pending == 0, "Beta button cancels its own pending request")
	menu.web_browser.action(Browser.BASE + 6)
	check(platform.beta_requests == 1 and not menu.web_browser.handoff_beta and menu.web_video.pending > 0, "Legacy button still starts only its original resolver")
	menu.web_browser.action(Browser.BASE + 6)
	platform.browser.bilibili_beta_available = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick(); menu.refresh()
	menu.web_browser.action(Browser.BASE + 18)
	check(platform.beta_requests == 1, "A stale Beta target cannot resolve an unavailable site")
	# Foreign adapter reports must not restore a withdrawn external Beta action.
	platform.browser.url = "https://www.nicovideo.jp/watch/sm9"
	platform.browser.bilibili_beta_available = true
	menu.web_browser.next_poll = 0; menu.web_browser.tick(); menu.refresh()
	beta_buttons = menu.web_browser.input_host()._buttons.filter(func(button): return button.target in [Browser.BASE + 6, Browser.BASE + 18])
	check(beta_buttons.size() == 1 and beta_buttons[0].target == Browser.BASE + 6 and beta_buttons[0].enabled, "Foreign sites keep their original manual action without an external Beta promotion")
	menu.web_browser.action(Browser.BASE + 18)
	check(platform.beta_requests == 1 and not menu.web_browser.handoff, "A stale foreign toolbar target cannot start a Beta experiment")
	platform.browser.videos[0].bilibili_ready = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick(); menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6 and button.enabled)
		and not menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 18),
		"An unready foreign adapter neither promotes Beta nor disables legacy playback")
	menu.web_browser.action(Browser.BASE + 6)
	check(platform.beta_requests == 1 and not menu.web_browser.handoff_beta and menu.web_video.pending > 0, "The visible foreign legacy action still uses its original resolver")
	menu.web_browser.action(Browser.BASE + 6)
	platform.browser.bilibili_beta_available = false
	platform.browser.douyin_beta_available = true
	platform.browser.videos[0].bilibili_ready = false
	platform.browser.videos[0].douyin_ready = true
	platform.browser.videos[0].selection = "douyin:main:current"
	platform.browser.url = "https://www.douyin.com/video/6961737553342991651"
	platform.browser.native_supported = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick(); menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 18 and button.enabled), "Douyin exposes the same ready Beta action while legacy playback stays disabled")
	check(menu.web_browser.beta_media_ready(platform.browser), "Douyin readiness selects the bound main video")
	platform.browser.douyin_beta_available = false
	platform.browser.videos[0].douyin_ready = false
	platform.selected_requests.clear()
	var previous := platform.browser.duplicate(true)
	platform.browser = {"url": "https://weibo.com/newlogin", "tab_id": 9, "navigation": 1, "focused_window": 1,
		"active": true, "native_supported": false, "weibo_beta_available": true,
		"pause_confirmed": true,
		"videos": [{"weibo_ready": true, "selection": "first", "time": 2.0, "width": 3840, "height": 2160, "playing": true},
			{"weibo_ready": true, "weibo_selected": true, "selection": "second", "time": 37.0, "width": 1280, "height": 720, "playing": false}]}
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(menu.web_browser.weibo_target(platform.browser).selection == "second", "Weibo toolbar follows the selected card over a larger playing neighbour")
	platform.browser.weibo_request = 1; platform.browser.weibo_selection = "second"
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause and platform.selected_requests.is_empty(), "A DOM card click starts the existing pause handshake")
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(platform.selected_requests == [[platform.browser.url, "second"]], "The exact selection reaches the resolver after pause")
	check(menu.web_browser.handoff_start_ms == 37000, "Weibo starts from the clicked card's playhead")
	platform.browser.videos.pop_back()
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.handoff and menu.web_video.pending == 0, "A removed selected video cancels without selecting its neighbour")
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(platform.selected_requests.size() == 1, "Repeated status of an old click cannot reopen playback")
	platform.browser.videos.append({"weibo_ready": true, "selection": "third", "time": 8.0})
	check(menu.web_browser.weibo_target(platform.browser).is_empty(), "Several unselected Weibo videos disable the ambiguous toolbar action")
	menu.web_browser.playback_return = {"tab": 9, "window": 1, "navigation": 1, "origin": platform.browser.url, "selection": "second"}
	menu.web_browser.restore_playback(false, 42000)
	check(platform.browser_commands.back().action == "restore_weibo" and platform.browser_commands.back().selection == "second" and platform.browser_commands.back().position_ms == 42000,
		"Returning addresses only the original inline selection without reloading the timeline")
	platform.browser = previous
	previous = platform.browser.duplicate(true)
	platform.browser = {"url":"https://www.bilibili.com/video/BV1234567890/", "tab_id":10,"navigation":1,"focused_window":1,
		"active":true,"bilibili_beta_available":true,"pause_confirmed":true,"beta_request":2,"beta_selection":"bili:cid123",
		"videos":[{"bilibili_ready":true,"selection":"bili:cid123","time":19.0}]}
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause,"Bilibili webpage button uses the same pause handshake")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"bili:cid123"] and menu.web_browser.handoff_start_ms==19000,
		"Bilibili DOM selection reaches the selected resolver with the current video's playhead")
	check(menu.web_browser.handoff_context.bilibili, "Bilibili return is explicitly routed instead of falling through to Weibo")
	var bili_context: Dictionary = menu.web_browser.handoff_context.duplicate(true)
	menu.web_browser.playback_return = bili_context
	menu.web_browser.restore_playback(false, 57000)
	check(platform.browser_commands.back().action == "restore_bilibili" and platform.browser_commands.back().selection == "bili:cid123" and platform.browser_commands.back().position_ms == 57000,
		"Bilibili returns its exact selected part at the native playhead")
	check(menu.web_browser.bilibili_target({"videos":[{"bilibili_ready":true,"selection":"one"},{"bilibili_ready":true,"selection":"two"}]}).is_empty(), "Ambiguous Bilibili toolbar media cannot be guessed")
	platform.browser.videos[0].selection="bili:cid456"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Replacing the Bilibili part rejects the old DOM click")
	platform.browser=previous
	previous=platform.browser.duplicate(true)
	platform.browser={"url":"https://v.qq.com/x/page/q326831cny0.html","tab_id":11,"navigation":1,"focused_window":1,"active":true,
		"tencent_beta_available":true,"pause_confirmed":true,"beta_request":3,"beta_selection":"tencent:main:manifest1",
		"videos":[{"tencent_ready":true,"selection":"tencent:main:manifest1","time":43.0},
			{"tencent_ready":true,"selection":"tencent:preload","time":0.0,"playing":true}]}
	check(not menu.web_browser.beta_media_ready(platform.browser) and menu.web_browser.beta_media_ready(platform.browser,"tencent:main:manifest1"),
		"An explicit Tencent DOM choice remains ready when an unrelated frame is also ready")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause,"Tencent DOM action waits for the shared pause acknowledgement")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"tencent:main:manifest1"] and menu.web_browser.handoff_start_ms==43000,
		"Tencent uses the exact selected main-player timeline")
	check(menu.web_browser.handoff_context.get("tencent", false), "Tencent keeps its own return route")
	menu.web_browser.playback_return={"tab":11,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"tencent:main:manifest1","tencent":true}
	menu.web_browser.restore_playback(false, 87000)
	check(platform.browser_commands.back().action=="restore_tencent" and platform.browser_commands.back().position_ms==87000,
		"Tencent dispatches the native progress back to its bound original player")
	platform.browser.videos[0].selection="tencent:main:manifest2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"A changed Tencent playlist cancels the old click")
	platform.browser.videos.append({"tencent_ready":true,"selection":"tencent:other"})
	check(menu.web_browser.tencent_target(platform.browser).is_empty(),"Ambiguous Tencent players cannot choose a toolbar target")
	platform.browser=previous
	previous=platform.browser.duplicate(true)
	platform.browser={"url":"https://tv.cctv.com/2026/11/24/VIDEPxX4pqvUa6rTpxl7yoQ8261124.shtml","tab_id":55,"navigation":1,"focused_window":1,"active":true,
		"native_supported":true,"cctv_beta_available":true,"pause_confirmed":true,
		"videos":[{"width":1920,"height":1080,"network_media":true,"time":5.0,"playing":true}]}
	menu.web_browser.next_poll=0; menu.web_browser.tick(); menu.refresh()
	beta_buttons=menu.web_browser.input_host()._buttons.filter(func(button): return button.target in [Browser.BASE + 6, Browser.BASE + 18])
	check(beta_buttons.size()==1 and beta_buttons[0].target==Browser.BASE+18 and not beta_buttons[0].enabled,
		"An unbound CCTV network request leaves the toolbar Beta disabled")
	menu.web_browser.action(Browser.BASE+6)
	check(not menu.web_browser.handoff,"A stale CCTV legacy click cannot take over an unbound request")
	platform.browser.direct_selection="file:visible"
	check(menu.web_browser.play_buttons(menu.web_browser.input_host(),platform.browser)==[false,true],
		"A verified current file retains its own action while no CCTV programme is bound")
	platform.browser.erase("direct_selection")
	platform.browser.videos.append({"cctv_ready":true,"selection":"cctv:main:revision1","time":37.0})
	menu.web_browser.next_poll=0; menu.web_browser.tick(); menu.refresh()
	beta_buttons=menu.web_browser.input_host()._buttons.filter(func(button): return button.target in [Browser.BASE + 6, Browser.BASE + 18])
	check(beta_buttons.size()==1 and beta_buttons[0].target==Browser.BASE+18 and beta_buttons[0].enabled,
		"A bound CCTV programme enables the toolbar Beta")
	menu.web_browser.action(Browser.BASE+18)
	check(menu.web_browser.handoff_waiting_pause and menu.web_browser.handoff_context.selection=="cctv:main:revision1",
		"The CCTV toolbar pauses the bound programme before resolving")
	var cctv_requests := platform.selected_requests.size()
	platform.browser.videos[1].playback={"seeking":true}
	check(not menu.web_browser.beta_media_ready(platform.browser), "The CCTV action waits for an ongoing seek")
	menu.web_browser.next_poll=0; menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause and platform.selected_requests.size()==cctv_requests,
		"A pause acknowledgement while the CCTV programme is seeking must not launch playback")
	platform.browser.videos[1].playback.seeking=false
	platform.browser.videos[1].time=39.0
	menu.web_browser.next_poll=0; menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"cctv:main:revision1"] and menu.web_browser.handoff_start_ms==39000,
		"The CCTV toolbar uses the settled programme position instead of the earlier position or network-only preview")
	menu.web_browser.action(Browser.BASE+18)
	platform.browser.videos.append({"cctv_ready":true,"selection":"cctv:other"})
	check(not menu.web_browser.beta_media_ready(platform.browser) and menu.web_browser.beta_media_ready(platform.browser,"cctv:main:revision1"),
		"Ambiguous CCTV candidates require an explicit webpage choice")
	platform.browser.videos.back().protected=true
	check(menu.web_browser.beta_media_ready(platform.browser),"A protected CCTV candidate cannot displace the verified programme")
	platform.browser=previous
	previous=platform.browser.duplicate(true)
	platform.browser={"url":"https://www.mgtv.com/s/15588271.html","tab_id":12,"navigation":1,"focused_window":1,"active":true,
		"mango_beta_available":true,"pause_confirmed":true,"beta_request":4,"beta_selection":"mango:main:revision1",
		"videos":[{"mango_ready":true,"selection":"mango:main:revision1","time":27.0},
			{"width":3840,"height":2160,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Mango exposes the bound main while a larger unrelated preview is playing")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause,"Mango waits for the shared pause acknowledgement")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"mango:main:revision1"] and menu.web_browser.handoff_start_ms==27000,
		"Mango starts from the selected programme timeline")
	platform.browser.videos[0].selection="mango:main:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Replacing Mango metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":12,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"mango:main:revision1","mango":true}
	menu.web_browser.restore_playback(false,47000)
	check(platform.browser_commands.back().action=="restore_mango" and platform.browser_commands.back().position_ms==47000,
		"Returning Mango restores its selected timeline through the matching adapter")
	platform.browser=previous
	previous=platform.browser.duplicate(true)
	platform.browser={"url":"https://v.youku.com/v_show/id_XOTUxMzg4NDMy.html","tab_id":13,"navigation":1,"focused_window":1,"active":true,
		"youku_beta_available":true,"pause_confirmed":true,"beta_request":4,"beta_selection":"youku:main:revision1",
		"videos":[{"youku_ready":true,"selection":"youku:main:revision1","time":27.0},
			{"width":3840,"height":2160,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Youku exposes the bound main while a larger unrelated preview is playing")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause,"Youku waits for the shared pause acknowledgement")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"youku:main:revision1"] and menu.web_browser.handoff_start_ms==27000,
		"Youku starts from the selected programme timeline")
	platform.browser.videos[0].selection="youku:main:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Replacing Youku metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":13,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"youku:main:revision1","youku":true}
	menu.web_browser.restore_playback(false,47000)
	check(platform.browser_commands.back().action=="restore_youku" and platform.browser_commands.back().position_ms==47000,
		"Returning Youku restores its selected timeline through the matching adapter")
	platform.browser=previous
	previous=platform.browser.duplicate(true)
	platform.browser={"url":"https://www.iqiyi.com/v_current.html","tab_id":14,"navigation":1,"focused_window":1,"active":true,
		"iqiyi_beta_available":true,"pause_confirmed":true,"beta_request":5,"beta_selection":"iqiyi:main:revision1",
		"videos":[{"iqiyi_ready":true,"selection":"iqiyi:main:revision1","time":27.0},
			{"width":3840,"height":2160,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"iQIYI exposes the bound main while a larger unrelated preview is playing")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff_waiting_pause,"iQIYI waits for the shared pause acknowledgement")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"iqiyi:main:revision1"] and menu.web_browser.handoff_start_ms==27000,
		"iQIYI starts from the selected programme timeline")
	platform.browser.videos[0].selection="iqiyi:main:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Replacing iQIYI metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":14,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"iqiyi:main:revision1","iqiyi":true}
	menu.web_browser.restore_playback(false,47000)
	check(platform.browser_commands.back().action=="restore_iqiyi" and platform.browser_commands.back().position_ms==47000,
		"Returning iQIYI restores its selected timeline through the matching adapter")
	platform.browser={"url":"https://www.douyin.com/","tab_id":15,"navigation":1,"focused_window":1,"active":true,
		"douyin_beta_available":true,"pause_confirmed":true,"beta_request":6,"beta_selection":"douyin:chosen:revision1",
		"videos":[{"douyin_ready":true,"selection":"douyin:preload:revision1","width":3840,"height":2160,"playing":true,"time":2.0},
			{"douyin_ready":true,"selection":"douyin:chosen:revision1","time":31.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser, "douyin:chosen:revision1"),
		"Static-address Douyin can expose its explicitly selected card without a URL video ID")
	check(not menu.web_browser.beta_media_ready(platform.browser),"Multiple decoded Douyin cards require an explicit selection")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"douyin:chosen:revision1"] and menu.web_browser.handoff_start_ms==31000,
		"Douyin uses the clicked card instead of a larger decoded preload")
	platform.browser.videos[1].selection="douyin:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Switching a static-address Douyin card cancels the old selection")
	menu.web_browser.playback_return={"tab":15,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"douyin:chosen:revision1","douyin":true}
	menu.web_browser.restore_playback(false,73000)
	check(platform.browser_commands.back().action=="restore_douyin" and platform.browser_commands.back().position_ms==73000,
		"Douyin returns through its original selected card adapter without navigating")
	platform.browser={"url":"https://www.nicovideo.jp/watch/sm9","tab_id":16,"navigation":1,"focused_window":1,"active":true,
		"niconico_beta_available":true,"pause_confirmed":true,"beta_request":7,"beta_selection":"niconico:main:revision1",
		"videos":[{"niconico_ready":true,"selection":"niconico:main:revision1","time":35.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Niconico exposes only the declared main and does not select an unrelated advert")
	check(not menu.web_browser.beta_available(platform.browser), "Ready Niconico webpage experiments do not restore an external toolbar Beta")
	var closed_niconico: Dictionary=platform.browser.duplicate(true);closed_niconico.niconico_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_niconico),"Unqualified Niconico source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"niconico:main:revision1"] and menu.web_browser.handoff_start_ms==35000,
		"Niconico hands off only its explicit current selection and playhead")
	menu.web_browser.action(Browser.BASE + 18)
	check(not menu.web_browser.handoff and menu.web_video.pending == 0, "The ongoing webpage experiment still exposes a working Cancel")
	platform.browser.beta_request = 8
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(menu.web_browser.handoff and menu.web_browser.handoff_beta, "A fresh webpage Beta click still works after cancelling the previous experiment")
	platform.browser.videos[0].selection="niconico:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed Niconico metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":16,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"niconico:main:revision1","niconico":true}
	menu.web_browser.restore_playback(false,109000)
	check(platform.browser_commands.back().action=="restore_niconico" and platform.browser_commands.back().position_ms==109000,
		"Niconico restores its original document through the bound adapter")
	var twitch_page := "https://www.twitch.tv/creator/clip/PublicClip"
	platform.browser={"url":twitch_page,"handoff_url":twitch_page,"tab_id":17,"navigation":1,"focused_window":1,"active":true,
		"twitch_beta_available":true,"pause_confirmed":true,"beta_request":8,"beta_selection":"twitch:main:revision1",
		"videos":[{"twitch_ready":true,"selection":"twitch:main:revision1","time":5.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Twitch exposes only the declared main and does not select an unrelated advert")
	var closed_twitch: Dictionary=platform.browser.duplicate(true);closed_twitch.twitch_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_twitch),"Unqualified Twitch source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	platform.browser.url=twitch_page+"?range=7d"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[twitch_page,"twitch:main:revision1"] and menu.web_browser.handoff_start_ms==5000,
		"Twitch keeps the current selection and playhead across a list range change")
	platform.browser.videos[0].selection="twitch:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed Twitch metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":17,"window":1,"navigation":1,"origin":twitch_page,"selection":"twitch:main:revision1","twitch":true}
	menu.web_browser.restore_playback(false,19000)
	check(platform.browser_commands.back().action=="restore_twitch" and platform.browser_commands.back().origin==twitch_page and platform.browser_commands.back().position_ms==19000,
		"Twitch restores its original document through the bound adapter")
	menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6), "Twitch keeps its original manual player action alongside Beta")
	platform.browser={"url":"https://www.tiktok.com/@test/video/6742501081818877190","tab_id":18,"navigation":1,"focused_window":1,"active":true,
		"tiktok_beta_available":true,"pause_confirmed":true,"beta_request":9,"beta_selection":"tiktok:main:revision1",
		"videos":[{"tiktok_ready":true,"selection":"tiktok:main:revision1","time":5.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"TikTok exposes only the declared main and does not select an unrelated advert")
	var closed_tiktok: Dictionary=platform.browser.duplicate(true);closed_tiktok.tiktok_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_tiktok),"Unqualified TikTok source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"tiktok:main:revision1"] and menu.web_browser.handoff_start_ms==5000,
		"TikTok hands off only its explicit current selection and playhead")
	platform.browser.videos[0].selection="tiktok:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed TikTok metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":18,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"tiktok:main:revision1","tiktok":true}
	menu.web_browser.restore_playback(false,19000)
	check(platform.browser_commands.back().action=="restore_tiktok" and platform.browser_commands.back().position_ms==19000,
		"TikTok restores its original document through the bound adapter")
	menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6), "TikTok keeps its original manual player action alongside Beta")
	platform.browser={"url":"https://www.ted.com/talks/current_talk","tab_id":19,"navigation":1,"focused_window":1,"active":true,
		"ted_beta_available":true,"pause_confirmed":true,"beta_request":10,"beta_selection":"ted:main:revision1",
		"videos":[{"ted_ready":true,"selection":"ted:main:revision1","time":5.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"TED exposes only the declared main and does not select an unrelated advert")
	var closed_ted: Dictionary=platform.browser.duplicate(true);closed_ted.ted_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_ted),"Unqualified TED source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"ted:main:revision1"] and menu.web_browser.handoff_start_ms==5000,
		"TED hands off only its explicit current selection and playhead")
	platform.browser.videos[0].selection="ted:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed TED metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":19,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"ted:main:revision1","ted":true}
	menu.web_browser.restore_playback(false,19000)
	check(platform.browser_commands.back().action=="restore_ted" and platform.browser_commands.back().position_ms==19000,
		"TED restores its original document through the bound adapter")
	menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6), "TED keeps its original manual player action alongside Beta")
	platform.browser={"url":"https://www.dailymotion.com/video/x5kesuj","tab_id":21,"navigation":1,"focused_window":1,"active":true,
		"dailymotion_beta_available":true,"pause_confirmed":true,"beta_request":12,"beta_selection":"dailymotion:main:revision1",
		"videos":[{"dailymotion_ready":true,"selection":"dailymotion:main:revision1","time":5.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Dailymotion exposes only the declared main and does not select an unrelated advert")
	var closed_dailymotion: Dictionary=platform.browser.duplicate(true);closed_dailymotion.dailymotion_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_dailymotion),"Unqualified Dailymotion source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"dailymotion:main:revision1"] and menu.web_browser.handoff_start_ms==5000,
		"Dailymotion hands off only its explicit current selection and playhead")
	platform.browser.videos[0].selection="dailymotion:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed Dailymotion metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":21,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"dailymotion:main:revision1","dailymotion":true}
	menu.web_browser.restore_playback(false,19000)
	check(platform.browser_commands.back().action=="restore_dailymotion" and platform.browser_commands.back().position_ms==19000,
		"Dailymotion restores its original document through the bound adapter")
	menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6), "Dailymotion keeps its original manual player action alongside Beta")
	for hosted in [{"adapter":"streamable","url":"https://streamable.com/abc123"},{"adapter":"archive","url":"https://archive.org/details/PublicFilm"},{"adapter":"odysee","url":"https://odysee.com/@Public:1/PublicClip:1"},{"adapter":"reddit","url":"https://www.reddit.com/r/aww/comments/1u8wxnn/title/"},{"adapter":"naver","url":"https://m.naver.com/shorts/?serviceType=NTV&seedMediaId=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}]:
		var adapter: String=hosted.adapter
		var selected: String=adapter+":main:revision1"
		var main := {"selection":selected,"time":5.0};main[adapter+"_ready"]=true
		platform.browser={"url":hosted.url,"tab_id":22,"navigation":1,"focused_window":1,"active":true,
			"pause_confirmed":true,"beta_request":15 if adapter=="streamable" else 16 if adapter=="archive" else 17 if adapter=="odysee" else 18 if adapter=="reddit" else 19,"beta_selection":selected,"videos":[main,{"width":640,"height":360,"playing":true,"time":3.0}]}
		platform.browser[adapter+"_beta_available"]=true
		check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),adapter+" exposes the explicit current player")
		var closed: Dictionary=platform.browser.duplicate(true);closed[adapter+"_beta_available"]=false
		check(not menu.web_browser.beta_site_available(closed),adapter+" requires the native site gate")
		menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
		check(platform.selected_requests.back()==[hosted.url,selected] and menu.web_browser.handoff_start_ms==5000,adapter+" preserves the selected player and playhead")
		platform.browser.videos[0].selection=adapter+":next:revision2"
		menu.web_browser.next_poll=0;menu.web_browser.tick()
		check(not menu.web_browser.handoff,adapter+" cancels a stale selection")
		menu.web_browser.playback_return={"tab":22,"window":1,"navigation":1,"origin":hosted.url,"selection":selected}
		menu.web_browser.playback_return[adapter]=true
		menu.web_browser.restore_playback(false,8000)
		check(platform.browser_commands.back().action=="restore_"+adapter and platform.browser_commands.back().position_ms==8000,adapter+" returns through its original bound document")
		menu.refresh()
		check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE+6),adapter+" keeps its original manual action")
	platform.browser={"url":"https://www.instagram.com/reel/Chunk8-jurw/","tab_id":20,"navigation":1,"focused_window":1,"active":true,
		"instagram_beta_available":true,"pause_confirmed":true,"beta_request":11,"beta_selection":"instagram:main:revision1",
		"videos":[{"instagram_ready":true,"selection":"instagram:main:revision1","time":5.0,"beta_time":0.0},
			{"width":640,"height":360,"playing":true,"time":3.0}]}
	check(menu.web_browser.beta_site_available(platform.browser) and menu.web_browser.beta_media_ready(platform.browser),
		"Instagram exposes only the declared main and does not select an unrelated advert")
	var closed_instagram: Dictionary=platform.browser.duplicate(true);closed_instagram.instagram_beta_available=false
	check(not menu.web_browser.beta_site_available(closed_instagram),"Unqualified Instagram source cannot expose the action")
	menu.web_browser.next_poll=0;menu.web_browser.tick();menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(platform.selected_requests.back()==[platform.browser.url,"instagram:main:revision1"] and menu.web_browser.handoff_start_ms==0 and menu.web_browser.handoff_context.position_ms==5000,
		"Instagram replays natively from zero while preserving the original browser playhead")
	platform.browser.videos[0].selection="instagram:next:revision2"
	menu.web_browser.next_poll=0;menu.web_browser.tick()
	check(not menu.web_browser.handoff,"Changed Instagram metadata cancels the stale selection")
	menu.web_browser.playback_return={"tab":20,"window":1,"navigation":1,"origin":platform.browser.url,"selection":"instagram:main:revision1","instagram":true}
	menu.web_browser.restore_playback(false,19000)
	check(platform.browser_commands.back().action=="restore_instagram" and platform.browser_commands.back().position_ms==19000,
		"Instagram restores its original document through the bound adapter")
	menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 6), "Instagram keeps its original manual player action alongside Beta")
	platform.browser=previous
	platform.browser.native_supported = true
	platform.browser.url = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
	platform.browser.playing = true; platform.browser.videos[0].playing = true
	platform.browser.network_capture_available = false; platform.browser.network_capture_enabled = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 15), "Marked native sites hide the toolbar detection entry")
	menu.web_browser.tabs_open = true; menu.refresh()
	check(not menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 15), "Marked native sites also hide the tab-menu detection entry")
	var commands_before := platform.browser_commands.size()
	menu.web_browser.action(Browser.BASE + 15)
	check(platform.browser_commands.size() == commands_before, "A stale hidden detection target cannot change the site preference")
	menu.web_browser.tabs_open = false; menu.refresh()
	platform.browser.network_capture_available = true; platform.browser.network_capture_enabled = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 15 and button.enabled), "This site's media detection has a ray-selectable toggle")
	menu.web_browser.tabs_open = true; menu.refresh()
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.BASE + 15), "Unmarked sites show the tab-menu detection entry even when manually off")
	menu.web_browser.tabs_open = false; menu.refresh()
	menu.web_browser.action(Browser.BASE + 15); menu.web_browser.next_poll = 0; menu.web_browser.tick()
	var capture_command: Dictionary = platform.browser_commands.back()
	check(capture_command.action == "network_capture" and int(capture_command.window) == 1 and capture_command.enabled == true, "The toggle enables only the current window's site")
	check(menu.web_browser.data.network_capture_enabled, "The UI reflects the confirmed native preference")
	menu.web_browser.action(Browser.BASE + 15); menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.data.network_capture_enabled, "A second press switches detection off")
	platform.browser.editing = true; menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.KEY), "System input does not draw a second ray keyboard")
	check(not menu.web_browser.action(Browser.KEY), "Old ray keys cannot commit into a system editor")
	menu._activate(Browser.KEY_CONTROL + 7)
	check(platform.inputs.back() == ["close", ""], "Keyboard close does not mirror web field content")
	platform.browser.editing = false; menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.action(Browser.KEY), "Unfocused page cannot receive stale ray key input")
	check(menu.web_browser.input_host()._buttons.any(func(button): return button.target == Browser.WEB), "Browser body participates in ray hit testing")
	check(menu.web_browser.uv(Vector3(Browser.RECT.position.x, Browser.RECT.end.y, 0)).is_equal_approx(Vector2.ZERO), "Top-left ray maps to top-left pixels")
	check(menu.web_browser.uv(Vector3(Browser.RECT.end.x, Browser.RECT.position.y, 0)).is_equal_approx(Vector2.ONE), "Bottom-right ray maps to bottom-right pixels")
	var center := Browser.RECT.get_center()
	var host: Node3D = menu.web_browser.input_host()
	var ray := host.to_global(Vector3(center.x, center.y, 1))
	var direction := -host.global_basis.z
	check(menu.press_pointer("left", ray, direction, true), "Trigger captures web page")
	check(menu.has_pointer_capture() and platform.pointers.back()[0] == "down", "Native receives pointer down")
	menu.stick_scroll(1, 0.1)
	check(platform.pointers.back()[0] == "down", "Stick cannot scroll during pointer capture")
	menu.release_pointer("left", ray, direction, true)
	check(not menu.has_pointer_capture() and platform.pointers.back()[0] == "up", "Pointer release reaches native")
	menu.stick_scroll(1, 0.1)
	check(platform.pointers.back()[0] == "scroll", "Stick scrolls the page after release")
	var page_host: Node3D = menu.web_browser.windows[menu.web_browser.focused_window]
	var css: Vector2 = page_host.page_css_scale()
	var hover_direction := direction
	var hover_ray := func(dx_m: float) -> Vector3: return host.to_global(Vector3(center.x + dx_m, center.y, 1))
	# Metres of host space per CSS pixel along x, measured through the real projection.
	var probe_uv: Variant = page_host.page_point(hover_ray.call(0.1), direction)
	var base_uv: Variant = page_host.page_point(hover_ray.call(0.0), direction)
	check(probe_uv != null and base_uv != null, "Hover test rays land on the page")
	var metre_per_css: float = 0.1 / absf((probe_uv.x - base_uv.x) * css.x)
	var sent := platform.pointers.size()
	menu.web_browser.move("right", hover_ray.call(0.0), hover_direction, true)
	check(platform.pointers.size() == sent, "Hover waits while the stick is scrolling")
	menu.web_browser._scroll_hover_until = 0; menu.web_browser._hover_sent_ms = -1000
	menu.web_browser.move("right", hover_ray.call(10 * metre_per_css), hover_direction, true)
	check(platform.pointers.size() == sent + 1 and platform.pointers.back()[0] == "move", "Hover resumes after scrolling")
	menu.web_browser._hover_sent_ms = -1000
	menu.web_browser.move("right", hover_ray.call(11 * metre_per_css), hover_direction, true)
	check(platform.pointers.size() == sent + 1, "Sub-2-CSS-pixel ray jitter does not reach the page")
	menu.web_browser.move("right", hover_ray.call(30 * metre_per_css), hover_direction, true)
	check(platform.pointers.size() == sent + 2, "Real hover movement reaches the page")
	menu.web_browser.move("right", hover_ray.call(50 * metre_per_css), hover_direction, true)
	check(platform.pointers.size() == sent + 2, "Hover is limited to about 30 updates per second")
	menu.web_browser._hover_sent_ms = -1000
	menu.web_browser.move("right", hover_ray.call(50 * metre_per_css), hover_direction, true)
	check(platform.pointers.size() == sent + 3 and is_equal_approx(platform.pointers.back()[1], page_host.source_point(page_host.page_point(hover_ray.call(50 * metre_per_css), direction)).x), "The latest hover position is delivered once the interval passes")
	menu.web_browser.action(Browser.BASE + 6)
	check(menu.web_browser.handoff and menu.web_video.pending > 0, "Play in player resolves asynchronously")
	platform.browser.url = "https://www.youtube.com/"
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(not menu.web_browser.handoff and menu.web_video.pending == 0, "Navigation cancels a pending handoff")
	menu.web_browser.data.url = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
	platform.browser.url = menu.web_browser.data.url
	menu.web_browser.action(Browser.BASE + 6)
	var chosen: Array = []
	menu.chosen.connect(func(uri, title):
		chosen.append([uri, title])
		# Mirror main's native-open close and completion of the opening guard.
		menu.web_browser.close(true)
		menu.web_browser.playback_return.opening = false)
	platform.web_state = {"id": menu.web_video.pending, "state": "ready", "uri": platform.browser.url, "title": "Video", "height": 1080}
	menu.web_video.next_poll = 0; menu.web_video.tick()
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(chosen.is_empty() and platform.browser_commands.back().action == "pause_tab", "Resolved video waits for its source tab to pause")
	platform.browser.active = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(chosen.is_empty(), "Inactive browser alone is not proof that audio stopped")
	platform.browser.playing = false
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(chosen.size() == 1 and not menu.visible, "Native handoff follows the web pause acknowledgement")
	check(menu.collections.selected_entry.get("start_ms") == 42500, "Native handoff retains the browser video position")
	menu.toggle(); menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	menu.web_browser.open(platform.browser.url); menu.web_browser.next_poll = 0; menu.web_browser.tick()
	platform.browser.windows = [{"id": 1, "tab_id": 1, "url": platform.browser.url, "title": "Video", "progress": 100,
		"videos": [{"id": "1", "playing": true, "time": 10.0}]}]
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	var drawn: String = menu.web_browser._signature
	platform.browser.windows[0].videos[0].time = 10.25
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(menu.web_browser._signature == drawn, "Advancing web playback time does not redraw the browser chrome")
	platform.browser.windows[0].title = "Next"
	menu.web_browser.next_poll = 0; menu.web_browser.tick()
	check(menu.web_browser._signature != drawn, "A visible title change still redraws the chrome")
	var bookmark_host: Node = menu.web_browser.windows[menu.web_browser.focused_window]
	menu.web_browser.focus_regions[bookmark_host.focus_tab()] = Rect2(0.1, 0.2, 0.5, 0.4)
	var bookmark_crop: Rect2 = bookmark_host.focus_crop()
	menu.web_browser.action(Browser.BASE + 4)
	var bookmark_command: Dictionary = platform.browser_commands.filter(func(c): return c.action == "bookmark").back()
	check(bookmark_command.action == "bookmark" and bookmark_command.window == menu.web_browser.focused_window,
		"Bookmark captures the selected browser window")
	var received_crop := Rect2(float(bookmark_command.crop[0]), float(bookmark_command.crop[1]), float(bookmark_command.crop[2]), float(bookmark_command.crop[3]))
	check(received_crop.is_equal_approx(bookmark_crop),
		"Bookmark passes the actually visible focus crop to native capture")
	menu.web_browser.focus_regions.erase(bookmark_host.focus_tab())
	menu.web_browser.action(Browser.BASE + 6)
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	check(not menu.web_browser.opened and menu.web_video.pending == 0, "Leaving browser cancels extraction and hides browser")
	check(platform.actions.back() == "hibernate", "Leaving browser unloads page sessions")
	menu.free(); platform.free()
	var I18n := preload("res://scripts/i18n.gd")
	I18n.use("en")
	check(Browser.load_status({"error": "page_load_failed", "error_reason": "dns"}) == "Server not found", "A failed load names its reason")
	check(Browser.load_status({"error": "page_load_failed", "error_reason": "unknown"}) == "Unable to load page", "An unknown reason keeps the general text")
	check(Browser.load_status({"error": "browser_crashed"}) == "Page stopped", "A stopped page process is named")
	check(Browser.load_status({"http_status": 404}) == "Page not found · HTTP 404", "A missing page shows its HTTP code")
	check(Browser.load_status({"http_status": 503}) == "Server error · HTTP 503", "Server errors show their HTTP code")
	check(Browser.load_status({"http_status": 418}) == "Request error · HTTP 418", "Other client errors show their HTTP code")
	check(Browser.load_status({"http_status": 200}).is_empty() and Browser.load_status({"http_status": 302}).is_empty(), "Successful loads add no status")
	I18n.use("zh")
	check(Browser.load_status({"error": "page_load_failed", "error_reason": "timeout"}) == "连接超时", "Reasons are translated")
	check(Browser.load_status({"http_status": 404}) == "网页不存在 · HTTP 404", "HTTP classes are translated")
	I18n.use("auto")
	print("Web browser panel: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

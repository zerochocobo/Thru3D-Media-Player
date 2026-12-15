extends SceneTree
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const SearchView := Menu.SubtitleSearchPanel
const Main := preload("res://scripts/main.gd")
const Sources := preload("res://scripts/subtitle_sources.gd")
const I18n := preload("res://scripts/i18n.gd")
const Memory := preload("res://scripts/file_track_memory.gd")
const Timing := preload("res://scripts/file_subtitle_timing.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const URI := "smb://account/movies/三体.S00E02.mkv"
var checks := 0
var failures: Array[String] = []
var file := {"uri": "substore://local/" + "f".repeat(64) + ".srt", "language": "zh", "format": "srt", "release": "WEB", "work": "tv/1/0/2", "ref": "ref", "local": false, "machine": false, "hi": false}

class Host extends RefCounted:
	var serial := 20
	var asks := []
	var loads := []
	var tracks := []
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri, _start, _stereo, _profile, _alpha, _vulkan, _depth = false, _top = false, _exact = false) -> int:
		serial += 1
		return serial
	func close_mpv_video(_id): pass
	func set_mpv_playing(_id, _playing): pass
	func set_mpv_subtitle(_id, track): tracks.append(track); return true
	func set_mpv_subtitle_delay(_id, _seconds): return true
	func mpv_subtitle_search(id, seq, payload):
		asks.append([id, seq, JSON.parse_string(payload) if payload else {}])
		return true
	func load_mpv_subtitle_uri(id, seq, uri): loads.append([id, seq, uri]); return true

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: failures.append(what)

func _initialize() -> void: run.call_deferred()

func reply(video: Node, data: Dictionary) -> void:
	var ask: Array = video.platform.asks.back()
	video._on_subtitle_files(ask[0], JSON.stringify(data.merged({"request": ask[1], "operation": "search"})))

func tap(menu: Node, target: int) -> void:
	for button in menu._buttons:
		if button.target != target: continue
		var origin: Vector3 = button.node.to_global(Vector3(0,0,0.35))
		var direction: Vector3 = -button.node.global_basis.z
		check(button.enabled and menu.ray_hit(origin, direction).get("target") == target, "unreachable " + str(target))
		menu.press_pointer("right_hand", origin, direction, true)
		menu.release_pointer("right_hand", origin, direction, true)
		return
	check(false, "missing " + str(target))

func run() -> void:
	Privacy.configure(Privacy.ALL)
	var directory := "user://search-test-%d" % Time.get_ticks_usec()
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video.track_memory = Memory.new(directory)
	video.subtitle_timing = Timing.new(directory)
	var host := Host.new(); video.platform = host
	var main := Main.new(); main.video = video
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false); main.player_menu = menu
	menu.state_provider = main._menu_state
	menu.subtitle_search_requested.connect(video.subtitle_search.request)
	menu.subtitle_requested.connect(video.set_subtitle_track)
	video.subtitle_auto_load = false
	check(Sources.playable(file.uri) and not Sources.valid_uri(file.uri) and not Sources.stored(file.uri + "?foo"), "private only")
	check(video.open_local(URI, "三体", 0, true, false, "三体.S00E02.mkv"), "open")
	video.media.playback = {"details": {"subtitle_tracks": []}}
	video._restore_tracks()
	check(host.asks.size() == 1 and host.asks.back()[2].action == "list", "only local index")
	reply(video, {"hint":{"query":"三体","season":0,"episode":2}, "files":[]})
	menu.toggle(); tap(menu, 110)
	check(menu._subtitle_groups()[-2].group == "search", "slot")
	if menu._subtitle_detail != "search": tap(menu, SearchView.ENTRY)
	check(host.asks.size() == 1, "opening tools stays offline")
	tap(menu, SearchView.LANG)
	check(menu.search_panel.rows.size() > 10 and host.asks.size() == 1, "language picker is local")
	for locale in ["zh", "zh_Hant", "en", "ja"]:
		I18n.use(locale)
		menu.refresh()
		for target in [SearchView.PREVIOUS, SearchView.NEXT]:
			var button: Dictionary = menu._buttons.filter(func(b): return b.target == target).front()
			var tip := I18n.t("Next page" if target == SearchView.NEXT else "Previous page")
			check(button.node.get_child(0).text == tip and button.node.get_child_count() >= 2, "visible page label and icon " + locale)
			check(menu._subtitle_panel_bounds.grow(0.002).encloses(button.rect), "pager inside panel " + locale)
			check(button.enabled == (target == SearchView.NEXT), "first language page " + locale)
	var pages := ceili(float(menu.search_panel.rows.size()) / SearchView.PAGE)
	for index in range(1, pages):
		tap(menu, SearchView.NEXT)
		check(menu.search_panel.offset == index * SearchView.PAGE, "next language page")
	for index in range(pages - 2, 0, -1):
		tap(menu, SearchView.PREVIOUS)
		check(menu.search_panel.offset == index * SearchView.PAGE, "previous language page")
	var selected: String = menu.search_panel.rows[SearchView.PAGE + 1].value
	tap(menu, SearchView.ROW + 1)
	check(menu.search_panel.language == selected and host.asks.size() == 1, "pick later language before searching")
	tap(menu, SearchView.FIND)
	check(host.asks.back()[2].action == "titles", "lookup")
	reply(video, {"titles":[{"type":"tv", "id":"204541", "title":"三体","year":2023}]})
	menu.refresh()
	tap(menu, SearchView.ROW)
	check(host.asks.size() == 2, "episode confirmation")
	tap(menu, SearchView.CONFIRM)
	check(host.asks.back()[2].action == "search" and host.asks.back()[2].season == 0, "search special")
	check(host.asks.back()[2].language == selected, "search uses selected language")
	for reason in ["network_hour", "service_day"]:
		reply(video, {"error":reason, "retry_at":"08:00"})
		for locale in ["zh", "zh_Hant", "en", "ja"]:
			I18n.use(locale)
			menu.refresh()
			var message: String = menu.search_panel.error_text()
			check(message.contains("08:00") and not message.contains("%s"), "local reset " + locale)
			check(menu.search_panel.error == SearchView.ERRORS[reason], "correct quota " + reason)
		tap(menu, SearchView.BACK)
		tap(menu, SearchView.CONFIRM)
	var items := []
	for i in 6:
		var row := file.duplicate()
		row.erase("uri")
		row.ref = "ref" if i == 0 else str(i)
		items.append(row)
	reply(video, {"items":items})
	for locale in ["zh", "zh_Hant", "en", "ja"]:
		I18n.use(locale)
		menu.refresh()
		tap(menu, SearchView.NEXT); tap(menu, SearchView.PREVIOUS)
		for button in menu._buttons:
			if button.target < SearchView.EDIT or button.target > SearchView.ROW + 4: continue
			check(menu._subtitle_panel_bounds.grow(0.002).encloses(button.rect), "panel bounds " + locale)
			for other in menu._buttons:
				if other.target == button.target: continue
				check(not button.rect.grow(-0.002).intersects(other.rect), "overlap %s %s" % [button.target, other.target])
	tap(menu, SearchView.ROW)
	check(host.asks.back()[2].action == "download", "download choice")
	video.media.playback.details.subtitle_tracks = []
	for i in 8: video.media.playback.details.subtitle_tracks.append({"id":i+1,"title":"test.srt","codec":"subrip","external":true})
	reply(video, {"files":[file],"saved":file.uri,"ref":"ref"})
	menu.refresh()
	check(host.loads.is_empty() and host.tracks.is_empty() and menu._subtitle_list().size() == 9, "no selection or replacement on download")
	var count := host.asks.size()
	tap(menu, SearchView.ROW)
	check(host.asks.size() == count, "already downloaded result does not redeem a second ticket")
	tap(menu, SearchView.LIBRARY); tap(menu, SearchView.ROW)
	check(menu.search_panel.confirm == file.uri and host.asks.size() == count, "deletion needs confirmation")
	tap(menu, SearchView.BACK)
	tap(menu, Menu.SUBTITLE_ROW + 9)
	check(host.loads.size() == 1 and host.loads.back()[2] == file.uri, "lazy load")
	if not host.loads.is_empty():
		var result := {"operation":"load","request":host.loads.back()[1],"state":"ready","track_id":9}
		video._on_subtitle_files(host.serial, JSON.stringify(result))
		check(host.tracks.is_empty(), "wait for actual track")
		var track := {"id":9, "codec":"subrip","title":"zh WEB.srt","external":true,"source_uri":file.uri}
		video.media.playback.details.subtitle_tracks.append(track)
		video._restore_tracks(); menu.refresh()
		check(host.tracks.has(9) and menu._subtitle_list().size() == 9, "replace pending row once")
		check(video.track_memory.lookup(URI).get("subtitle", {}).get("uri") == file.uri, "saved URI")
		check(Timing.track_key(track) == ("source:" + file.uri).sha256_text(), "stable timing")
		var old: int = host.serial
		video.open_local(URI, "三体", 0, true, false, "三体.S00E02.mkv")
		video.media.playback = {"details":{"subtitle_tracks":[]}}
		video._restore_tracks()
		video._on_subtitle_files(old, JSON.stringify({"operation":"search","request":host.asks.back()[1],"files":[file]}))
		check(video.subtitle_search.state.files.is_empty(), "late completion ignored")
		reply(video, {"files":[file]})
		video._restore_tracks()
		check(host.loads.size() == 2 and host.asks.back()[2].action == "list", "offline restore")
	menu.free(); main.free(); video.free()
	for failure in failures: printerr(failure)
	print("Subtitle search: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)

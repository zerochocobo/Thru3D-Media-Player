extends SceneTree
## Which films can be searched for, and what the search is filled in with.
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const SearchView := Menu.SubtitleSearchPanel
const Main := preload("res://scripts/main.gd")
const Search := preload("res://scripts/subtitle_search.gd")
const Memory := preload("res://scripts/file_track_memory.gd")
const Timing := preload("res://scripts/file_subtitle_timing.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Episodes := preload("res://scripts/media_server_episodes.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var serial := 20
	var asks := []
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri, _start, _stereo, _profile, _alpha, _vulkan, _depth = false, _top = false, _exact = false) -> int:
		serial += 1
		return serial
	func close_mpv_video(_id): pass
	func set_mpv_playing(_id, _playing): pass
	func set_mpv_subtitle(_id, _track): return true
	func set_mpv_subtitle_delay(_id, _seconds): return true
	func mpv_subtitle_search(id, seq, payload):
		asks.append([id, seq, JSON.parse_string(payload) if payload else {}])
		return true

class Browser extends RefCounted:
	var server := {"provider": "emby", "id": "server"}
	var detail := {}
	var selection := {}
	func _init(item: Dictionary) -> void: selection = item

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
		var origin: Vector3 = button.node.to_global(Vector3(0, 0, 0.35))
		var direction: Vector3 = -button.node.global_basis.z
		menu.press_pointer("right_hand", origin, direction, true)
		menu.release_pointer("right_hand", origin, direction, true)
		return
	check(false, "missing " + str(target))

## Opens a film as its list does and returns what the search was asked to fill in, or {} without a search.
func opened(video: Node, uri: String, title: String, metadata := {}) -> Dictionary:
	video.platform.asks.clear()
	check(video.open_local(uri, title, 0, true, false, str(metadata.get("basename", "")), metadata), "open " + uri)
	video.media.playback = {"details": {"subtitle_tracks": []}}
	video._restore_tracks()
	return video.platform.asks.back()[2] if not video.platform.asks.is_empty() else {}

func run() -> void:
	Privacy.configure(Privacy.ALL)
	preload("res://scripts/i18n.gd").use("en")
	for row in [
		["file:///storage/emulated/0/Movies/%E4%B8%89%E4%BD%93/Season%201/02.mkv", ["Season 1", "三体", "Movies", "0"]],
		["smb://account/share/100% Wolf/film.mkv", ["100% Wolf", "share"]],
		["cloud://private-account/shows/%E4%B8%89%E4%BD%93/02.mkv", ["三体", "shows"]],
		["usb://token/partition/Films/a.mkv", ["Films", "partition"]],
		["content://com.android.externalstorage.documents/tree/1A2B-3C4D%3A/document/1A2B-3C4D%3AFilms%2FHeat%2Fa.mkv", ["Heat", "Films"]],
		["content://media/external/video/media/42", []], ["externalvideo://one/video", []], ["medialib://server/scene/42", []]]:
		check(Search.folders(row[0]) == row[1], "Folders of %s: %s" % [row[0], Search.folders(row[0])])

	var directory := "user://search-names-%d" % Time.get_ticks_usec()
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video.track_memory = Memory.new(directory)
	video.subtitle_timing = Timing.new(directory)
	video.platform = Host.new()
	video.subtitle_auto_load = false
	var main := Main.new(); main.video = video
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false); main.player_menu = menu
	menu.state_provider = main._menu_state
	menu.subtitle_search_requested.connect(video.subtitle_search.request)

	var asked := opened(video, "externalvideo://one/video", "Avatar.2009.mkv", {"external_temporary": true, "external_scheme": "content"})
	check(asked.get("name") == "Avatar.2009.mkv" and asked.folders.is_empty(), "A film another app opened can be searched for")
	menu.toggle(); tap(menu, 110)
	check(menu._subtitle_groups().any(func(entry): return entry.group == "search"), "and has the search tab")
	tap(menu, Menu.SUBTITLE_CLOSE); menu.dismiss()
	check(opened(video, "https://example.com/video.mp4", "Page").is_empty(), "A web address still has no search")
	asked = opened(video, "smb://account/films/Avatar (2009)/BDMV", "Avatar (2009)")
	check(asked.name == "BDMV" and asked.folders[0] == "Avatar (2009)", "A disc folder goes with the film folder's name")
	asked = opened(video, "dlna://server/item42", "02", {"location": {"type": "dlna", "server_id": "server", "item_id": "item42",
		"stack": [{"id": "1", "title": "Videos"}, {"id": "2", "title": "三体"}]}})
	check(asked.name == "02" and asked.folders == ["三体", "Videos"], "A server without paths gives the lists walked through")

	var episode := {"id": "42", "uri": "medialib://server/scene/42", "title": "第2集", "type": "Episode", "series_title": "三体", "season_number": 1,
		"episode_number": 2, "year": 2023, "basename": "02.mkv"}
	asked = opened(video, episode.uri, episode.title, episode)
	check([asked.get("series"), asked.get("season"), asked.get("episode"), asked.get("year")] == ["三体", 1.0, 2.0, 2023.0], "The server's names go along")
	check(video.shown_title() == "三体 S01E02 第2集" and video.display_name == "第2集", "The player shows the show and the number, the stored title stays")
	check(video.open_local(episode.uri, episode.title, 0, false), "An internal reopen passes nothing of the film")
	check(video.shown_title() == "三体 S01E02 第2集", "and still shows them")
	video.media.playback = {"details": {"subtitle_tracks": []}}
	video._restore_tracks()
	check(video.platform.asks.back()[2].get("series") == "三体", "The names survive it")
	asked = opened(video, "medialib://server/scene/43", "Other", {"basename": "Other.mkv"})
	check(not asked.has("series"), "but never reach another film")
	check(video.shown_title() == "Other", "nor its title")
	video._on_episode_identified("medialib://server/scene/43", episode.merged({"id": "43", "title": "Renamed", "episode_number": 7}, true))
	check(video.shown_title() == "三体 S01E07 Other", "The server's later answer adds the number")
	video._on_episode_identified("medialib://server/scene/99", episode)
	check(video.shown_title() == "三体 S01E07 Other", "An answer about another film changes nothing")
	asked = opened(video, "medialib://server/scene/44", "三体 · 第3集", {"type": "episode", "series_title": "三体", "search_season": 1, "search_episode": 3})
	check([asked.get("season"), asked.get("episode")] == [1.0, 3.0], "Numbers from servers other than Emby")
	asked = opened(video, "medialib://server/scene/45", "Mission: Impossible", {"type": "Movie", "title": "Mission: Impossible", "year": 1996, "basename": "mi1.mkv"})
	check(asked.get("title") == "Mission: Impossible" and asked.year == 1996, "A server's film title")
	asked = opened(video, "file:///storage/emulated/0/Movies/A.Complete.Unknown.2024.mkv", "A", {"type": "Movie", "title": "A"})
	check(not asked.has("title"), "The local library's titles come from the same file names")
	var browser := Browser.new(episode.merged({"series_id": "7", "season_id": "8"}))
	var kept := Episodes.new(browser)
	var next: Dictionary = kept.playback_episode()
	check(next.get("series_title") == "三体" and next.get("season_number") == 1, "The playing list keeps the show's name")

	# A film found by its name: its year goes along until another title is typed.
	opened(video, "smb://account/films/Avatar.2009.mkv", "Avatar.2009.mkv")
	reply(video, {"files": [], "hint": {"query": "Avatar", "year": 2009, "season": -1, "episode": -1}})
	menu.toggle(); tap(menu, 110)
	if menu._subtitle_detail != "search": tap(menu, SearchView.ENTRY)
	tap(menu, SearchView.FIND)
	check(video.platform.asks.back()[2].get("year") == 2009, "The file's year orders the titles")
	reply(video, {"titles": [{"type": "tv", "id": "1", "title": "Avatar", "year": 2005}]})
	menu.refresh(); tap(menu, SearchView.ROW)
	check(menu.search_panel.page == "episode" and menu.search_panel.episode == 0 and menu.search_panel.episode_text() == "—", "An unknown episode is not taken for the first")
	var count: int = video.platform.asks.size()
	tap(menu, SearchView.CONFIRM)
	check(video.platform.asks.size() == count and menu.search_panel.editing == SearchView.EPISODE and menu.search_panel.draft.is_empty(), "Searching asks for it")
	menu.search_panel._finish("7"); menu.search_panel.editor.cancel(); menu.refresh()
	tap(menu, SearchView.CONFIRM)
	check(video.platform.asks.back()[2].get("episode") == 7 and video.platform.asks.back()[2].get("season") == 1, "and then searches")
	reply(video, {"items": []})
	menu.search_panel.editing = SearchView.EDIT
	menu.search_panel._finish("Another film"); menu.refresh()
	tap(menu, SearchView.FIND)
	check(video.platform.asks.back()[2].query == "Another film" and not video.platform.asks.back()[2].has("year"), "A title typed instead has no such year")

	menu.free(); main.free(); video.free()
	for failure in failures: printerr(failure)
	print("Subtitle search names: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)

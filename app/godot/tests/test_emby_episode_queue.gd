extends "res://tests/test_emby_episode_picker.gd"
## Use real home, detail, queue capture and navigation. Stop at the decoder boundary.
const Modes := preload("res://tests/test_video_playback_modes.gd")
const Collections := preload("res://tests/test_collection_interactions.gd")
const History := preload("res://tests/test_emby_home_history.gd")
const Library := preload("res://scripts/modern_ui/library.gd")

class MainProbe extends Modes.ProbeMain:
	func _show_player_menu() -> void: pass

class VideoProbe extends Modes.Video:
	var start := -1
	func open_library(uri: String, _title: String, metadata: Dictionary = {}, _from_start: bool = false) -> bool:
		local_uri = uri; start = int(metadata.get("start_ms", -1))
		media.begin(media.session_id + 1); requested_play = true
		return true

var main := MainProbe.new()
var other := episode(6).merged({"series_id":"other", "id":"other6", "uri":"medialib://profile/scene/other6"}, true)
var foreign := episode(7).merged({"season_id":"s2"}, true)

func ids() -> Array:
	return main.video_queue.map(func(row): return row.uri.get_file())

func open_home_episode(latest := false, local := false) -> void:
	menu.visible = true
	var history := [episode(5), episode(4), episode(3), other, episode(9)]
	menu.catalog.records = history if local else []
	b.open_home()
	var library := {"id":"lib","title":"TV","has_cover":false,"collection_type":"tvshows"}
	answer("home", {"capabilities":Caps.merged({"home_latest":true}),"libraries":[library],
		"recent_opened":[] if local else history.slice(1) if latest else history})
	answer("home_latest", {"latest":[{"library":library,"items":[episode(5)]}]})
	check(b.gallery.action(Home.LATEST if latest else Gallery.RECENT), "Open home card")
	answer("detail", {"detail":episode(5)})
	if b.server.provider == "emby": answer("episode_group", {}) # The picker is Emby's alone.
	var previous: Array = b.entries.duplicate(true)
	press(Browser.ACTION + 30)
	check(main.video.local_uri == episode(5).uri and main.video.start == 800000, "Resume E05 at the selected position before the season loads")
	check(b.entries == previous and ids() == ["ep3","ep4","ep5"], "History stays intact, only consecutively numbered neighbours are immediately usable")
	check(main.video_directory != null and main.video_directory.loading, "Independent season lookup")
	check(not main.video_queue_pages.has_more(), "No library page may extend the season")

func reply(items: Array, next := -1) -> void:
	var id: int = main.video_directory._request
	var req: Dictionary = platform.requests[id]
	check(req.action == "browse" and req.mode == "episode_queue" and req.series_id == "series" and req.season_id == "s1" and not req.has("q"), "Only this series and season")
	platform.answer(id, {"page":req.page, "entries":items, "next_offset":next})

func navigation() -> void:
	open_home_episode()
	main._navigate_video(1)
	check(main.opened.is_empty() and not main._video_queue_wait.is_empty(), "An early Next waits instead of opening E04")
	reply([episode(8), other, foreign, episode(5)], 4)
	check(main.opened.is_empty() and platform.requests[main.video_directory._request].start_index == 4, "Read past filtered rows before committing the queue")
	reply([episode(6), episode(4), episode(6)])
	check(ids() == ["ep4","ep5","ep6","ep8"] and main.opened == [[episode(6).uri,false]], "Next opens E06 after sorting and excluding other shows, seasons and duplicates")
	check(main.video_queue[2].metadata.location.item_id == "ep6", "Next episode has its own media location")
	main._navigate_video(-1)
	check(main.opened.back() == [episode(5).uri,false], "Previous returns to E05")
	main.playback_mode = "sequence"
	main._advance_video_queue(true)
	check(main.opened.back() == [episode(6).uri,true], "Auto-advance goes to E06 from the start")
	main._advance_video_queue(true)
	check(main.opened.back() == [episode(8).uri,true], "A missing episode is skipped only after the complete season is known")
	var count := main.opened.size()
	main._advance_video_queue(true)
	check(main.opened.size() == count, "End of season does not continue into history")
	main.opened.clear()
	open_home_episode(true)
	main._advance_video_queue(true)
	reply([episode(6), episode(5)])
	check(main.opened == [[episode(6).uri,true]], "Latest E05 outside history can auto-advance while loading")
	main.opened.clear()
	open_home_episode(false, true)
	main._advance_video_queue(true)
	main.video.requested_play = false
	reply([episode(5),episode(6)])
	check(main.opened.is_empty() and main._video_queue_wait.is_empty(), "Pause cancels deferred auto-advance")
	open_home_episode()
	var stale: int = main.video_directory._request
	main._navigate_video(1)
	open_home_episode()
	platform.answer(stale, {"page":1,"entries":[episode(5),episode(10)]})
	check(stale in platform.cancelled and main.video_directory.loading and main.opened.is_empty(), "Late results cannot replace another session")
	main._navigate_video(1)
	platform.answer(main.video_directory._request, {"state":"error"})
	check(main.opened.is_empty() and main._video_queue_wait.is_empty() and main._adjacent_video(1).is_empty(), "Failure never falls back to history")

func season_selection() -> void:
	menu.visible = true
	open_detail(5, 12)
	b.entries = [episode(6),episode(5),episode(4)]
	press(Browser.ACTION + 30)
	check(ids() == ["ep4","ep5","ep6"] and b.entries[0].id == "ep6", "A descending library still plays in episode order")
	reply([episode(4),episode(5),episode(6)])
	var selected := episode(5).merged({"uri":episode(5).uri + "?source=hd", "source_id":"hd"}, true)
	b._play(selected, 123000)
	reply([episode(6), episode(5), episode(4)])
	check(main.video.start == 123000 and ids() == ["ep4","ep5?source=hd","ep6"], "Keep the selected version and opening position")
	var unknown := episode(5)
	unknown.erase("season_id")
	b._play(unknown, 0)
	check(ids() == ["ep5"] and not main.video_directory.loading and not main.video_queue_pages.has_more(), "Unknown season cannot leak into another queue")
	b.server.provider = "fnos"
	b._play(episode(5), 0)
	check(ids() == ["ep6","ep5","ep4"] and not main.video_queue_pages.context.has("episode"), "Other providers keep their original order")
	# Jellyfin plays a season by number as Emby does. What it has no number or season for still plays through the list.
	b.server.provider = "jellyfin"
	b._play(episode(5), 0)
	check(ids() == ["ep4","ep5","ep6"] and main.video_directory.loading, "Jellyfin plays a descending library in episode order")
	reply([episode(7),episode(5),episode(6),episode(4)])
	check(ids() == ["ep4","ep5","ep6","ep7"], "Jellyfin's season reaches past the page being browsed")
	for missing in ["episode_number", "season_id", "series_id"]:
		var loose := episode(5)
		loose.erase(missing)
		b._play(loose, 0)
		check(ids() == ["ep6","ep5","ep4"] and not main.video_queue_pages.context.has("episode"), "Jellyfin without %s keeps the list's order" % missing)
	b.server.provider = "emby"
	main.video_directory.cancel()

func compact_history() -> void:
	menu.visible = true
	menu.catalog.records = [{"uri":episode(5).uri, "title":"Local record", "position_ms":42000}]
	b.open_home()
	answer("home", {"capabilities":Caps, "libraries":[], "recent_opened":[episode(4),other]})
	menu.set_compact(true)
	var recent: Dictionary = b.home_recent_entries()[0]
	menu._choose({"scene":recent})
	answer("detail", {"detail":episode(5)})
	check(main.video.start == 42000 and main.video_directory.loading, "Local-only compact row recovers the season but keeps local progress")
	main._navigate_video(1)
	reply([episode(6),episode(5),episode(4)])
	check(main.video.local_uri == episode(6).uri, "Compact playback uses the season")
	main.opened.clear()
	menu._choose({"scene":recent})
	answer("detail", {"state":"error"})
	check(ids() == ["ep5"] and main.video.start == 42000, "An unidentified local entry plays alone if detail failed")
	menu.set_compact(false)

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	menu.free(); menu = Library.new()
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.section = Menu.Section.MEDIA_SERVER; menu.catalog = History.Catalog.new()
	b = menu.server_browser
	main.recent_menu = menu; main.video = VideoProbe.new(); main.video.platform = platform
	main.video.history_enabled = false; main.photo = Collections.Viewer.new(); main.video_menu = Collections.Viewer.new()
	main.cast_session.bind(main,null)
	menu.chosen.connect(main._on_library_chosen)
	for layout in ["classic","modern"]:
		menu.ui_prefs.layout = layout
		for provider in ["emby","jellyfin"]:
			b.server = {"id":"profile","name":"NAS","provider":provider}
			navigation()
			compact_history()
		b.server = {"id":"profile","name":"NAS","provider":"emby"}
		season_selection()
	b.cancel(); main.video_queue_pages.dispose()
	main.video.free(); main.photo.free(); main.video_menu.free(); main.free(); menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("Emby episode queue checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

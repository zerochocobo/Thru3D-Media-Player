extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Gallery := preload("res://scripts/media_server_gallery.gd")
var checks := 0
var failures: Array[String] = []

class Catalog extends RefCounted:
	var records: Array = []
	func list_recent() -> Array: return records.duplicate(true)

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
## A ray straight at card [target]'s centre, shifted [dx] metres sideways.
func card_ray(menu: Node3D, target: int, dx: float = 0.0) -> Array:
	var button: Dictionary = menu._buttons.filter(func(item): return item.target == target)[0]
	var point: Vector3 = menu.to_local(button.node.global_position)
	var origin := menu.to_global(Vector3(point.x + dx, point.y, 1))
	return [origin, (menu.to_global(Vector3(point.x + dx, point.y, 0)) - origin).normalized()]
## Every caption on the home page, headings included.
func home_text(b: RefCounted) -> String:
	var found := PackedStringArray()
	var stack: Array = [b.gallery.home_page.column]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label3D: found.append(node.text)
		stack.append_array(node.get_children())
	return "\n".join(found)
func _initialize() -> void: call_deferred("_run")
func request_id(b: RefCounted, action: String) -> int:
	for id in b.pending:
		if b.pending[id].action == action: return id
	return -1
func ray(menu: Node3D, x: float) -> Array:
	var origin := menu.to_global(Vector3(x, -0.355, 1))
	return [origin, (menu.to_global(Vector3(x, -0.355, 0)) - origin).normalized()]

func movie(id: String, pos: int, stamp: int = 0) -> Dictionary:
	var row := {"id":id, "uri":"medialib://profile/scene/" + id, "title":id, "kind":"video",
		"type":"Movie", "position_ms":pos, "duration_ms":1000000, "has_cover":false}
	if stamp > 0: row.server_played_ms = stamp
	return row

func sync_checks(layout: String, provider := "emby") -> void:
	var platform := Fixture.Platform.new()
	var catalog := Catalog.new()
	var menu := preload("res://scripts/modern_ui/library.gd").new()
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.ui_prefs.layout = layout; menu.section = Menu.Section.MEDIA_SERVER; menu.catalog = catalog
	var b: RefCounted = menu.server_browser
	b.server = {"id":"profile","name":"NAS","provider":provider}
	b.display_preferences.clear()
	var caps := {"home_layout":"libraries","artwork":true,"navigation":[],"home_resume":true,"sorts":["created_at","title"]}
	var first := movie("shared", 90000).merged({"opened_at":100.0, "progress_at":150.0})
	catalog.records = [first, movie("done", 0).merged({"opened_at":10.0, "progress_at":140.0})]
	for i in 30: catalog.records.append(movie("local%d" % i, 20000).merged({"opened_at":100.0-i}))
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities":caps, "libraries":[], "recent_opened":[
		movie("shared", 80000, 110000).merged({"basename":"keep.mp4"}), movie("watched", 0, 170000).merged({"watched":true})]})
	check(not b.busy and request_id(b, "home_resume") > 0, layout + " resume lookup does not block the library")
	platform.answer(request_id(b, "home_resume"), {"resume":[movie("new", 420000, 180000), movie("shared", 34000, 200000),
		movie("done", 20000, 142000), movie("watched", 81000, 120000)]})
	var rows: Array = b.home_recent_entries()
	check(rows.size() == 32 and rows[0].id == "shared" and rows[1].id == "new", layout + " merge by time before truncating")
	check(rows[0].position_ms == 34000 and rows[0].get("basename") == "keep.mp4", layout + " later rewind wins without dropping metadata")
	check(rows[2].id == "watched" and rows[2].position_ms == 0 and rows[3].id == "done" and rows[3].position_ms == 0, layout + " protect completions on both sides")
	check(is_equal_approx(menu.Presentation.info({"scene":rows[0]}, catalog).ratio, 0.034), layout + " card uses the winning time")
	b.choose({"scene":rows[0],"recent_opened":true})
	platform.answer(request_id(b, "detail"), {"detail":movie("shared", 51000, 160000)})
	check(b.gallery.playback_node().position_ms == 34000, layout + " older detail cannot undo the remote rewind")
	b.gallery.action(Browser.ACTION + 30)
	check(b.selection.start_ms == 34000, layout + " Play keeps the displayed resume point")
	menu.visible = true
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities":caps,"libraries":[], "recent_opened":[]})
	platform.answer(request_id(b, "home_resume"), {"resume":[movie("shared", 75000), movie("sparse", 0).merged({"position_unknown":true})]})
	rows = b.home_recent_entries()
	check(rows[0].position_ms == 90000 and rows.back().id == "sparse", layout + " undated remote does not displace local progress or vanish")
	b.choose({"scene":rows.back(),"recent_opened":true})
	check(not platform.requests[request_id(b, "detail")].has("recent_position_ms"), layout + " missing ticks are not an explicit zero")
	platform.answer(request_id(b, "detail"), {"detail":movie("sparse", 420000)})
	check(b.gallery.playback_node().position_ms == 420000, layout + " recover sparse resume progress on demand")
	b.back()
	b.choose({"scene":rows[0],"recent_opened":true})
	platform.answer(request_id(b, "detail"), {"detail":movie("shared", 0, 300000).merged({"watched":true})})
	check(b.gallery.playback_node().position_ms == 0, layout + " newly completed detail wins over the clicked card")
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities":caps,"libraries":[], "recent_opened":[movie("shared", 450000, 250000)]})
	platform.answer(request_id(b, "home_resume"), {"state":"error","http_status":404})
	check(not b.busy and b.home_recent_entries()[0].position_ms == 450000 and menu.status == "", layout + " unsupported Resume leaves DatePlayed available")
	if provider != "emby": # The rest is about how an Emby series and its seasons are listed.
		b.cancel(); menu.free(); platform.free()
		return
	b.choose({"container_node":{"id":"show","type":"Series","title":"Series","container":true}})
	check(platform.requests[request_id(b, "browse")].get("parent_type") == "Series", layout + " known series requests seasons")
	var season := {"id":"s1","type":"Season","title":"Season","container":true,"season_number":1,"child_count":108}
	platform.answer(request_id(b, "browse"), {"entries":[season],"total":1})
	b.choose({"container_node":season})
	var req: Dictionary = platform.requests[request_id(b, "browse")]
	check(req.get("parent_type") == "Season" and req.get("series_id") == "show" and req.get("parent_count") == 108, layout + " season uses known parent and episode count")
	var episode := movie("ep2", 80000, 330000).merged({"type":"Episode","episode_number":2,"season_number":1,"series_id":"show","season_id":"s1"}, true)
	platform.answer(request_id(b, "browse"), {"entries":[episode],"total":1})
	check(menu.rows[0].title.begins_with("S01E02") and b.sort_caption() == "Default", layout + " visible episode number and default sort")
	b.choose({"scene":episode})
	platform.answer(request_id(b, "detail"), {"detail":movie("ep2", 0).merged({"type":"Episode","position_unknown":true}, true)})
	check(b.detail.get("season_id") == "s1" and b.detail.get("episode_number") == 2 and b.gallery.playback_node().position_ms == 80000, layout + " sparse detail keeps identity and progress")
	b.back()
	b.display_preferences.profile = {"sort":"created_at","direction":"DESC"}
	b.browse()
	req = platform.requests[request_id(b, "browse")]
	check(req.get("manual_sort", false) and req.get("parent_type") == "Season" and req.get("series_id") == "show", layout + " explicit creation order remains available")
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities":caps,"libraries":[], "recent_opened":[]})
	var late := request_id(b, "home_resume")
	menu.set_compact(true)
	menu._choose({"scene":movie("sparse",0).merged({"position_unknown":true})})
	platform.answer(late, {"resume":[movie("late", 90000, 920000)]})
	check(b.busy and not b.home_recent_entries().any(func(row): return row.id == "late"), layout + " late Resume cannot replace active detail")
	var part := movie("sparse", 420000, 200000)
	platform.answer(request_id(b, "detail"), {"detail":part.merged({"parts":[part,movie("part2",0)]})})
	check(b.selection.start_ms == 420000 and request_id(b,"detail") < 0, layout + " compact part resolves once, keeping detail progress")
	b.cancel(); menu.free(); platform.free()

## fnOS sends no dates: nothing extra is asked for, and the headset's own place stays.
func headset_only(provider: String) -> void:
	var platform := Fixture.Platform.new(); var catalog := Catalog.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.section = Menu.Section.MEDIA_SERVER; menu.catalog = catalog
	var b: RefCounted = menu.server_browser
	b.server = {"id":"profile","name":"NAS","provider":provider}
	catalog.records = [movie("shared", 90000).merged({"opened_at":100.0, "progress_at":150.0})]
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities":{"home_layout":"libraries","artwork":true,"navigation":[],"home_resume":false},
		"libraries":[], "recent_opened":[movie("shared", 34000)]})
	check(request_id(b, "home_resume") < 0 and b.home_recent_entries()[0].position_ms == 90000, provider + " keeps to the headset's progress")
	b.cancel(); menu.free(); platform.free()

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Fixture.Platform.new(); var catalog := Catalog.new()
	catalog.records.append({"uri": "medialib://profile/scene/cd2", "title": "Completed cd2", "position_ms": 0, "duration_ms": 60000, "has_cover": false})
	for i in 6: catalog.records.append({"uri": "medialib://profile/scene/m%d" % i, "title": "Local %d" % i, "position_ms": 0 if i == 0 else 5000, "duration_ms": 60000, "has_cover": false})
	catalog.records.append({"uri": "medialib://other/scene/foreign", "title": "Other account", "position_ms": 5000})
	catalog.records.append({"uri": "file:///local.mp4", "title": "Other source", "position_ms": 5000})
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER; menu.catalog = catalog
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "NAS", "provider": "emby"}; b.open_home()
	var libraries: Array = []
	for i in 9: libraries.append({"id": "lib%d" % i, "title": "Library %d" % i, "has_cover": false})
	platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": []}, "libraries": libraries, "recent_opened": [
		{"id": "cd2", "uri": "medialib://profile/scene/cd2", "title": "Server title", "position_ms": 12000, "basename": "film_180-cd2.mp4", "video_3d_format": "FullSideBySide", "has_cover": false},
		{"id": "remote", "uri": "medialib://profile/scene/remote", "title": "Server history", "position_ms": 8000, "has_cover": false}]})
	var history: Array = b.home_recent_entries()
	check(history.size() == 8 and history[0].id == "cd2" and history[0].position_ms == 0, "completed local entries stay visible and override stale server progress")
	check(history[1].id == "m0" and history[1].position_ms == 0, "recently opened entries do not require a positive playback position")
	check(history[0].basename == "film_180-cd2.mp4" and history[0].video_3d_format == "FullSideBySide", "local history keeps matching server metadata")
	check(history.back().id == "remote" and not history.any(func(item): return item.get("title", "").begins_with("Other")), "server history merges without duplicate IDs or other accounts/sources")
	check(menu.rows.size() == 17 and b.entries.size() == 8, "homepage exposes library and recent rows and keeps a recent playback queue")
	check(menu._buttons.filter(func(button): return button.target >= Gallery.RECENT and button.target < Gallery.RECENT + 8 and button.node.visible).size() == 4, "second row shows four recent cards together")
	check(home_text(b).contains("Recently opened") and menu._max_scroll() == 0, "recent row heading is visible without moving the menu's own list")
	b.gallery.action(Browser.ACTION + 37); b.gallery.action(Browser.ACTION + 44)
	check(b.gallery.library_start == 1 and b.gallery.recent_start == 1, "rows have independent arrow positions")
	b.gallery.settle()
	var start := card_ray(menu, Gallery.RECENT + 1); var moved := card_ray(menu, Gallery.RECENT + 1, -0.31)
	check(menu.press_pointer("left_hand", start[0], start[1], true), "recent row ray press captures")
	menu.update_pointer("left_hand", moved[0], moved[1], true)
	# This checks a one-card drag. Hold still past the 80 ms fling window
	# before release, regardless of how long rendering the drag took.
	b.gallery.home_page.capture.at = Time.get_ticks_msec() - 100
	menu.release_pointer("left_hand", moved[0], moved[1], true)
	check(b.view == "home" and b.gallery.recent_start == 2 and b.gallery.library_start == 1 and b.pending.is_empty(), "recent horizontal drag scrolls without selecting or moving libraries")
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(1, 0.1)
	check(b.gallery.recent_start == 3 and b.gallery.library_start == 1 and b.pending.is_empty(), "horizontal stick scrolls the recent row after pointing there")
	b.gallery.recent_start = 0; menu.refresh(); b.gallery.action(Gallery.RECENT)
	var detail_id := request_id(b, "detail")
	check(platform.requests[detail_id].scene_id == "cd2" and platform.requests[detail_id].recent_position_ms == 0, "recent card opens the correct item's detail with its local progress")
	platform.answer(detail_id, {"detail": {"id": "cd2", "uri": "medialib://profile/scene/cd2", "title": "Film", "position_ms": 12000, "has_cover": false, "parts": [
		{"id": "cd1", "uri": "medialib://profile/scene/cd1", "part_label": "cd1", "position_ms": 10000, "has_cover": false},
		{"id": "cd2", "uri": "medialib://profile/scene/cd2", "part_label": "cd2", "position_ms": 12000, "has_cover": false}]}})
	check(b.gallery.selected_part == 1 and b.gallery.playback_node().position_ms == 0, "completed recent cd2 selects that part and starts at zero instead of stale server progress")
	b.back(); check(b.view == "home" and b.gallery.library_start == 1 and b.gallery.recent_start == 0, "detail back restores both row positions")
	catalog.records.push_front({"uri": "medialib://profile/scene/new", "title": "Just opened", "position_ms": 0, "has_cover": false}); menu.refresh()
	check(b.home_recent_entries()[0].id == "new", "returning homepage sees new local openings without another server query")
	b.gallery.action(Gallery.RECENT)
	check(b.entries[0].id == "new", "opening a refreshed recent card also refreshes the playback queue")
	b.back()
	catalog.records.clear(); b.home_data.recent_opened = []; b.home_data.libraries = [libraries[0]]; menu.refresh()
	check(not menu._buttons.any(func(button): return button.target >= Gallery.RECENT) and not home_text(b).contains("Recently opened"), "empty history does not fabricate recent videos")
	menu.free(); platform.free()
	for layout in ["classic","modern"]:
		sync_checks(layout)
		sync_checks(layout, "jellyfin")
	headset_only("fnos")
	for failure in failures: push_error(failure)
	print("Emby home history checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

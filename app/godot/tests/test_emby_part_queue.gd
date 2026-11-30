extends SceneTree
## A multi-part film started without its detail page (compact grid, resume row)
## must queue its own parts, so previous/next switch parts, not library films.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")
func request_id(b: RefCounted, action: String) -> int:
	for id in b.pending:
		if b.pending[id].action == action: return id
	return -1
func uris(queue: Array) -> Array: return queue.map(func(item): return str(item.uri))

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "NAS", "provider": "emby"}
	var chosen: Array = []
	menu.chosen.connect(func(uri, _title): chosen.append(uri))
	var film := {"id": "cd1", "uri": "medialib://profile/scene/cd1", "title": "Film", "part_count": 2, "basename": "film-cd1.mp4", "position_ms": 3000}
	var other := {"id": "next", "uri": "medialib://profile/scene/next", "title": "Next film", "basename": "next.mp4"}
	var single := {"id": "solo", "uri": "medialib://profile/scene/solo", "title": "Solo", "basename": "solo.mp4"}
	b.view = "scenes"; b.entries = [film, other, single]
	b._play(film, 3000)
	var detail_id := request_id(b, "detail")
	check(chosen.is_empty() and detail_id > 0 and platform.requests[detail_id].scene_id == "cd1", "multi-part film loads its parts before playing")
	platform.answer(detail_id, {"detail": {"id": "cd1", "uri": "medialib://profile/scene/cd1", "title": "Film", "part_count": 2, "has_cover": false, "parts": [
		{"id": "cd1", "uri": "medialib://profile/scene/cd1", "title": "Film · cd1", "part_label": "cd1", "has_cover": false},
		{"id": "cd2", "uri": "medialib://profile/scene/cd2", "title": "Film · cd2", "part_label": "cd2", "has_cover": false}]}})
	check(chosen == ["medialib://profile/scene/cd1"] and b.selection.start_ms == 3000, "the chosen part plays from its saved position")
	check(uris(menu.video_queue()) == ["medialib://profile/scene/cd1", "medialib://profile/scene/cd2"], "the queue holds only the film's parts")
	check(b.view == "scenes" and b.entries.size() == 3, "the browsed list stays as it was")
	b.selection = {}
	# A resume row may name a later part only by its file marker.
	chosen.clear(); b.detail = {}
	b._play({"id": "cd2", "uri": "medialib://profile/scene/cd2", "title": "Film · cd2", "position_ms": 9000}, 9000)
	detail_id = request_id(b, "detail")
	platform.answer(detail_id, {"detail": {"id": "cd2", "uri": "medialib://profile/scene/cd2", "title": "Film", "has_cover": false, "parts": [
		{"id": "cd1", "uri": "medialib://profile/scene/cd1", "part_label": "cd1", "has_cover": false},
		{"id": "cd2", "uri": "medialib://profile/scene/cd2", "part_label": "cd2", "has_cover": false}]}})
	check(chosen == ["medialib://profile/scene/cd2"] and uris(menu.video_queue()).size() == 2, "a resumed later part also queues its siblings")
	b.selection = {}
	# Failed detail requests still play the item instead of retrying forever.
	chosen.clear(); b.detail = {}
	b._play(film, -1); detail_id = request_id(b, "detail")
	var req: Dictionary = platform.requests[detail_id]
	platform.media_list.emit(detail_id, JSON.stringify({"generation": req.generation, "server_id": req.server_id, "source": "medialib", "state": "error", "error": "Server unavailable"}))
	check(chosen == ["medialib://profile/scene/cd1"] and request_id(b, "detail") < 0, "detail failure falls back to direct playback once")
	b.selection = {}
	# Ordinary films still play at once.
	chosen.clear(); b._play(single, -1)
	check(chosen == ["medialib://profile/scene/solo"] and request_id(b, "detail") < 0, "single-file films play without an extra request")
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("Emby part queue checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

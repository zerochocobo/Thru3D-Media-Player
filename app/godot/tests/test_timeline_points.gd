extends SceneTree
const Store := preload("res://scripts/bookmark_store.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Bookmarks := preload("res://scripts/bookmark_menu.gd")
const Points := preload("res://scripts/timeline_points.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Pictures := preload("res://scripts/timeline_point_pictures.gd")
const Source := preload("res://scripts/timeline_point_source.gd")
var failures: Array[String] = []
var checks := 0

class Host extends RefCounted:
	signal media_list(id: int, payload: String)
	var targets: Array = []
	var requests: Array = []
	var cancelled: Array = []
	func media_server_request(body: String) -> int:
		requests.append(JSON.parse_string(body)); return 40 + requests.size()
	func media_server_cancel(id: int) -> void: cancelled.append(id)
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, time: int, _depth: bool, _top_bottom: bool, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		targets.append([id, time]); return 0

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text)

func tap(menu: Node3D, target: int) -> void:
	for button in menu._buttons:
		if button.target != target: continue
		var start: Vector3 = menu.to_global(Vector3(button.rect.get_center().x, button.rect.get_center().y, 1))
		menu.press_pointer("left_hand", start, -menu.global_basis.z, true)
		menu.release_pointer("left_hand", start, -menu.global_basis.z, true)
		return
	failures.append("missing target %d" % target)

func point_at(menu: Node3D, position_ms: int, tracked := true) -> void:
	var start: Vector3 = menu.to_global(Vector3(-menu.BAR_SEEK / 2 + menu.BAR_SEEK * position_ms / 300000.0, -0.08, 1))
	menu.update_pointer("left_hand", start if tracked else start + Vector3(0, 0.6, 0), -menu.global_basis.z, true)

## Stills are decoded on a worker thread and handed back on a later frame.
func settle(loader: RefCounted) -> void:
	for i in 600:
		if not loader._decoding: return
		await process_frame

func has(menu: Node3D, target: int) -> bool:
	return menu._buttons.any(func(button): return button.target == target)

func ticks(menu: Node3D) -> Array:
	return menu._decorations.filter(func(node): return node is MeshInstance3D and node.mesh.size.is_equal_approx(Vector2(0.003, 0.017)))

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var markers := [{"title": "Main", "position_ms": 60000, "image": {"id": "film", "image_type": "Chapter", "image_index": 1, "image_tag": "c1"}},
		{"title": "Intro", "position_ms": 0}, {"title": "", "position_ms": 120000}, {"title": "Past the end", "position_ms": 900000}, "junk", {"title": "No time"}]
	var points := Points.from_metadata({"markers": markers})
	check(points.map(func(point): return point.position_ms) == [0, 60000, 120000, 900000], "points are validated and ordered by time")
	check(points.all(func(point): return Points.owns(point.id) and point.origin == "chapter") and points[1].has("image"), "points carry an origin, an id of their own and the source still")
	check(Points.from_metadata({"markers": [markers[0]]}).is_empty() and Points.from_metadata({}).is_empty(), "one chapter or none marks nothing")
	check(Points.at(points, 59999).title == "Intro" and Points.at(points, 60000).title == "Main" and Points.at([], 5).is_empty(), "a position resolves to the chapter containing it")

	var path := "user://timeline-points-test"
	if DirAccess.dir_exists_absolute(path):
		for file in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(file))
	var video := Video.new(); video.bookmark_store = Store.new(path)
	root.add_child(video); video.set_process(false)
	var host := Host.new()
	video.platform = host; video.local_uri = "medialib://profile/scene/film"
	video.media.begin(7); video.media.generation = 3; video.media.state = "paused"
	video.media.playback = {"details": {"seekable": "yes"}}; video.control.observe(0, 300000)
	video._bookmark_metadata = {"basename": "film.mp4", "markers": markers}; video._bookmark_resolve()
	var menu := Menu.new()
	menu.state_provider = func(): return video.bookmarks_snapshot().merged({"has_video": true, "source_uri": video.local_uri, "duration_ms": video.control.duration_ms, "position_ms": video.control.display_position_ms()})
	menu.bookmark_requested.connect(func(operation, id, scope): video.bookmark_action(operation, id, scope))
	root.add_child(menu); menu.toggle(); menu.set_process(false)

	check(video.bookmark_store.records.is_empty(), "chapters are never written to the bookmark store")
	check(ticks(menu).size() == 2, "the bar marks each chapter inside the video except the start")
	check(not menu._buttons.any(func(button): return button.target >= Bookmarks.GROUP and button.target < Bookmarks.GROUP + 100), "ticks are not pointer targets")
	check(has(menu, Bookmarks.LIST), "chapters alone open the list entry")
	tap(menu, Bookmarks.LIST)
	check(menu.bookmarks.opened and menu.bookmarks._listing_points(), "with no bookmarks the list starts on chapters")
	check(menu._tips.get(Bookmarks.ROW + 1) == "01:00  Main" and menu._tips.get(Bookmarks.ROW + 2) == "02:00" and not has(menu, Bookmarks.ROW + 3), "rows show time and name; chapters past the end are left out")
	check(not has(menu, Bookmarks.DELETE_ROW), "chapters cannot be deleted")
	tap(menu, Bookmarks.ROW + 1)
	check(host.targets.size() == 1 and host.targets[0][1] == 60000, "a chapter row seeks to its start")
	check(video.bookmark_action("seek", Points.PREFIX + "3", video.bookmark_scope()) == "" and host.targets.size() == 1, "a chapter past the end cannot be reached")
	check(video.bookmark_action("seek", Points.PREFIX + "1", "stale") == "" and host.targets.size() == 1, "a stale scope is ignored")

	video.bookmark_store.add(video.local_uri, "film.mp4", -1, 30000); video.bookmark_store.add(video.local_uri, "film.mp4", -1, 90000); menu.refresh()
	tap(menu, Bookmarks.TAB_BOOKMARKS)
	check(not menu.bookmarks._listing_points() and has(menu, Bookmarks.DELETE_ROW) and menu._tips.get(Bookmarks.ROW) == null, "the bookmark tab keeps its own rows and delete")
	tap(menu, Bookmarks.NEW_LOOP)
	check(not has(menu, Bookmarks.TAB_POINTS) and not menu.bookmarks._listing_points(), "choosing loop endpoints stays on bookmarks")
	tap(menu, Bookmarks.CANCEL_EDIT); tap(menu, Bookmarks.TAB_POINTS)
	check(menu.bookmarks._listing_points(), "the chapter tab returns after editing")
	tap(menu, Bookmarks.CLOSE)

	# The status line rests on the current chapter and yields to transient content.
	menu._state = menu.state_provider.call().merged({"position_ms": 61000})
	menu._refresh_status()
	check(menu._status.visible and menu._status.text == "Main" and menu._status.modulate.is_equal_approx(menu.UiTheme.color("label")), "the status line rests on the chapter being played")
	menu._seek_preview = 1000; menu._refresh_status()
	check(menu._status.text == "Intro", "dragging the bar names the chapter under the pointer")
	menu._seek_preview = -1
	menu._state.loading_caption = "Preparing"; menu._refresh_status()
	check(menu._status.text == "Preparing" and menu._status.modulate.is_equal_approx(menu.ACCENT), "a loading caption takes the line over")
	menu._state.erase("loading_caption")
	menu.show_favorite_feedback("Favorited")
	check(menu._status.text != "Main" and not menu._status.text.is_empty(), "a notice takes the line over")
	menu._favorite_notice = ""; menu._refresh_status()
	check(menu._status.text == "Main" and menu._status.modulate.a == 1.0, "the chapter returns when the transient content ends")
	menu._state.seek_feedback = {"origin_ms": 0, "target_ms": 125000, "delta_ms": 125000, "phase": "preview", "alpha": 0.5}
	check(not menu._seek_status().ends_with("   "), "an unnamed chapter adds nothing to the seek feedback")
	menu._state.seek_feedback.target_ms = 70000; menu._refresh_status()
	check(menu._status.text.ends_with("   Main") and is_equal_approx(menu._status.modulate.a, 0.5), "seek feedback names the target chapter and keeps its fade")
	menu._state.erase("seek_feedback"); menu._state.position_ms = 125000; menu._refresh_status()
	check(not menu._status.visible, "an unnamed chapter leaves the line empty")

	var film := "medialib://profile/scene/film"
	# A ray resting on the bar shows the server's still for the chapter under it.
	var still := Image.create_empty(320, 160, false, Image.FORMAT_RGB8); still.fill(Color.BLUE); still.fill_rect(Rect2i(0, 0, 160, 160), Color.RED)
	var still_path := ProjectSettings.globalize_path(path.path_join("still.png")); still.save_png(still_path)
	check(Pictures.eye({"stereo": false}).is_empty() and Pictures.crop(still, Pictures.eye({"stereo": true})).get_size() == Vector2i(160, 160)
		and Pictures.crop(still, Pictures.eye({"stereo": true, "swap_eyes": true})).get_pixel(80, 80).is_equal_approx(Color.BLUE)
		and Pictures.crop(still, Pictures.eye({"stereo": true, "stereo_half": true})).get_size() == Vector2i(320, 160), "a stereo still is cut down to the eye being watched")
	menu.point_pictures.platform = host; menu.refresh()
	var asked := host.requests.size()
	point_at(menu, 61500)
	check(menu._seek_hover.get("left_hand") == 61000 and menu._status.text == "Main", "a resting ray names the chapter under it")
	check(host.requests.size() == asked + 1 and host.requests.back().action == "preview" and host.requests.back().scene_id == "film" and int(host.requests.back().position_ms) == 61000 and not menu._seek_card.shown(), "the server is first asked for a still of that second")
	host.media_list.emit(40 + host.requests.size(), JSON.stringify({"state": "ready", "generation": int(host.requests.back().generation), "available": false})); await settle(menu.point_pictures)
	check(host.requests.size() == asked + 2 and host.requests.back().action == "cover" and host.requests.back().image_type == "Chapter" and int(host.requests.back().image_index) == 1 and not menu._seek_card.shown(), "a server without them is asked for the chapter's still instead, and nothing shows until it arrives")
	point_at(menu, 62500)
	check(host.requests.size() == asked + 2, "moving within the chapter asks nothing more")
	host.media_list.emit(40 + host.requests.size(), JSON.stringify({"state": "ready", "generation": int(host.requests.back().generation), "path": still_path})); await settle(menu.point_pictures)
	check(menu._seek_card.shown() and menu._seek_card.time.text == "01:02" and menu._seek_card.image.material_override.albedo_texture.get_size() == Vector2(320, 160), "the card appears with the still and the pointed time")
	for mirror: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE, Vector2i.ZERO]:
		menu._state.mirror_axes = mirror
		menu._refresh_seek_card()
		var uv_offset := Vector3(mirror.x, mirror.y, 0)
		check(menu._seek_card.image.material_override.uv1_offset == uv_offset and menu._seek_card.image.material_override.uv1_scale == Vector3.ONE - 2.0 * uv_offset and menu._seek_card.time.text == "01:02", "Mirror only the chapter image on the card")
	check(not menu._buttons.any(func(button): return button.node == menu._seek_card.back), "the card is not a pointer target")
	menu.refresh()
	check(menu._seek_card.shown(), "the card survives a redraw of the bar")
	point_at(menu, 5000)
	check(not menu._seek_card.shown() and menu._status.text == "Intro", "a chapter without a still shows no card")
	point_at(menu, 61500)
	check(menu._seek_card.shown() and host.requests.size() == asked + 2, "a still already loaded is not asked for again, nor is a server without per-second stills")
	point_at(menu, 5000); point_at(menu, 5000, false)
	check(menu._seek_hover.is_empty() and not menu._seek_card.shown() and menu._status.text == "Main", "leaving the bar removes the card and returns to the chapter being played")
	# Where the server prepared stills along the video, the card follows the pointed second.
	var frame := func(colour: Color, start: int, end: int) -> String:
		var picture := Image.create_empty(320, 180, false, Image.FORMAT_RGB8); picture.fill(colour)
		return JSON.stringify({"state": "ready", "generation": int(host.requests.back().generation), "available": true, "index": start / 10000, "count": 30,
			"start_ms": start, "end_ms": end, "image": Marshalls.raw_to_base64(picture.save_jpg_to_buffer())})
	var shown := func() -> Color: return menu._seek_card.image.material_override.albedo_texture.get_image().get_pixel(10, 10)
	menu.point_pictures = Pictures.new(); menu.point_pictures.platform = host
	asked = host.requests.size()
	point_at(menu, 61500)
	host.media_list.emit(40 + host.requests.size(), frame.call(Color.GREEN, 60000, 70000)); await settle(menu.point_pictures)
	check(host.requests.size() == asked + 1 and menu._seek_card.shown() and shown.call().g > 0.9 and shown.call().r < 0.1, "a prepared still replaces the chapter's and the chapter still is never fetched")
	point_at(menu, 68000)
	check(host.requests.size() == asked + 1, "moving within the span of a still asks nothing")
	point_at(menu, 5000)
	check(host.requests.size() == asked + 2 and int(host.requests.back().position_ms) == 5000 and menu._seek_card.shown() and shown.call().g > 0.9, "the next still is asked for while the last one stays up; chapters without their own still show one too")
	point_at(menu, 9000); point_at(menu, 200000)
	check(host.requests.size() == asked + 2, "only one still is on its way at a time")
	host.media_list.emit(40 + host.requests.size(), frame.call(Color.BLUE, 0, 10000)); await settle(menu.point_pictures)
	check(host.requests.size() == asked + 3 and int(host.requests.back().position_ms) == 200000, "its arrival asks for the one now pointed at")
	host.media_list.emit(40 + host.requests.size(), frame.call(Color.RED, 200000, 210000)); await settle(menu.point_pictures)
	check(shown.call().r > 0.9 and menu._seek_card.time.text == "03:20", "and the card ends on the pointed second")
	point_at(menu, 5000)
	check(shown.call().b > 0.9 and host.requests.size() == asked + 3, "stills already fetched come back without asking")
	point_at(menu, 5000, false)
	var loader := Pictures.new(); loader.platform = host; asked = host.requests.size()
	check(loader.preview("medialib://profile/photo/1", 0) == null and host.requests.size() == asked, "only videos are asked about")
	check(loader.preview("file:///a.mp4", 0) == null and host.requests.size() == asked + 1 and host.requests.back().server_id == "local" and host.requests.back().uri == "file:///a.mp4", "a local file asks the local library for stills saved beside it")
	host.media_list.emit(40 + host.requests.size(), JSON.stringify({"state": "ready", "available": false, "generation": int(host.requests.back().generation)})); await settle(loader)
	asked = host.requests.size()
	loader.preview(film + "?source=media%20source_7", 1000)
	check(host.requests.back().source_id == "media source_7", "a version is named to the server")
	host.media_list.emit(40 + host.requests.size(), JSON.stringify({"state": "error"})); await settle(loader); loader.preview(film + "?source=media%20source_7", 1000)
	host.media_list.emit(40 + host.requests.size(), JSON.stringify({"state": "error"})); await settle(loader); loader.preview(film + "?source=media%20source_7", 1000)
	check(host.requests.size() == asked + 2, "after two failures the video is left alone")
	DirAccess.remove_absolute(still_path); host.requests.clear()

	video._bookmark_metadata = {"basename": "film.mp4"}; video._bookmark_resolve(); menu.refresh()
	check(ticks(menu).is_empty() and video.bookmarks_snapshot().timeline_points.is_empty(), "a video without chapters draws no ticks")
	video.cast_token = 1; video._bookmark_metadata = {"markers": markers}; video._bookmark_resolve()
	check(video.bookmarks_snapshot().timeline_points.is_empty(), "casts carry no chapters")

	# A server video opened away from its detail page asks for its chapters.
	check(Source.target(film + "?source=v2") == {"server_id": "profile", "scene_id": "film"} and Source.target("medialib://profile/photo/1").is_empty() and Source.target("file:///a.mp4").is_empty(), "only server videos name an item to ask about")
	var detail := {"id": "film", "uri": film, "markers": markers, "versions": [{"uri": film + "?source=v2", "markers": [markers[1], markers[2]]}], "parts": [{"uri": "medialib://profile/scene/part2", "markers": []}]}
	check(Source.pick(detail, film).size() == markers.size() and Source.pick(detail, film + "?source=v2").size() == 2 and Source.pick(detail, film + "?source=v9").is_empty() and Source.pick(detail, "medialib://profile/scene/part2").is_empty(), "the answer is read for the version being played")
	video.cast_token = 0; video._bookmark_metadata = {"basename": "film.mp4", "markers": []}; video._request_timeline_points(film)
	check(host.requests.is_empty(), "a video opened from its detail page asks nothing")
	video._bookmark_metadata = {"basename": "film.mp4"}; video._bookmark_resolve(); video._request_timeline_points(film)
	check(host.requests.size() == 1 and host.requests[0].action == "detail" and host.requests[0].scene_id == "film" and host.requests[0].server_id == "profile", "a video opened without its detail asks the server once")
	host.media_list.emit(99, JSON.stringify({"state": "ready", "generation": int(host.requests[0].generation), "detail": detail}))
	check(video.bookmarks_snapshot().timeline_points.is_empty(), "another request's answer is ignored")
	host.media_list.emit(41, JSON.stringify({"state": "ready", "generation": int(host.requests[0].generation), "detail": detail}))
	check(video.bookmarks_snapshot().timeline_points.size() == 4 and video.bookmark_store.records.size() == 1, "the answer fills in the chapters and leaves bookmarks alone")
	menu.refresh()
	check(ticks(menu).size() == 2, "the bar marks them once they arrive")
	video._bookmark_metadata = {"basename": "other.mp4"}; video._bookmark_resolve(); video._request_timeline_points(film)
	video.local_uri = "medialib://profile/scene/other"
	host.media_list.emit(42, JSON.stringify({"state": "ready", "generation": int(host.requests[1].generation), "detail": detail}))
	check(video.bookmarks_snapshot().timeline_points.is_empty(), "a late answer for the previous video is dropped")
	video._request_timeline_points(film); video._request_timeline_points(film)
	check(host.cancelled == [43], "a newer request cancels the one before")
	host.media_list.emit(44, JSON.stringify({"state": "error", "generation": int(host.requests[3].generation)}))
	check(video.bookmarks_snapshot().timeline_points.is_empty(), "a failed answer leaves the video without chapters")
	video._point_source.cancel()

	menu.free(); video.free()
	for file in DirAccess.get_files_at(path): DirAccess.remove_absolute(path.path_join(file))
	for failure in failures: push_error(failure)
	print("Timeline points checks=%d failures=%d" % [checks, failures.size()])
	quit(1 if failures.size() > 0 else 0)

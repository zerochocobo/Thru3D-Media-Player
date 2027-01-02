extends "res://tests/test_media_server_stash.gd"
## Pictures of Stash on the pages it shares with Emby, in both layouts. User args: classic or modern draws one only.
const PAGES := ["home", "groups", "group", "people", "files", "versions", "filters"]

func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/media-server-stash")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1600, 1000); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 66; viewport.add_child(camera)
	var wanted := OS.get_cmdline_user_args()
	for kind in [Classic, Modern]:
		layout = "modern" if kind == Modern else "classic"
		if not wanted.is_empty() and layout not in wanted: continue
		for page in PAGES:
			preload("res://scripts/i18n.gd").use("zh")
			_page(kind, page)
			menu.reparent(camera, false)
			for node in _nodes(): _paint(node)
			menu._reset_navigation(); menu.refresh()
			for i in 3: await process_frame
			await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("%s-%s.png" % [layout, page]))
	menu.free(); viewport.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Media server stash render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _picture(id: String, type := "Primary") -> Dictionary: return {"has_cover": true, "cover_image": {"id": id, "image_type": type, "image_index": 0, "image_tag": "t"}}
func _films(from: int, count: int) -> Array:
	var names := ["海的尽头", "Letters from the Mountains", "雨后温室", "夜航", "The Long Way Round the Lake"]
	return range(from, from + count).map(func(i): return film(str(i), _picture(str(i)).merged({"title": names[i % 5], "position_ms": 200000 if i % 4 == 0 else 0, "watched": i % 5 == 1})))
func _groups() -> Array:
	return range(1, 10).map(func(i): return _picture(str(i), "Group").merged({"id": str(i), "kind": "container", "container": true, "type": "BoxSet", "title": "系列 %d" % i, "child_count": 3}))

func _page(kind: GDScript, page: String) -> void:
	_open(kind, {"recent_opened": _films(1, 5), "latest": [{"library": {"id": "", "title": ""}, "items": _films(6, 9)}],
		"libraries": [{"id": "groups", "title": "Collections", "collection_type": "boxsets"}.merged(_picture("1", "Group"))]})
	match page:
		"groups", "group", "filters":
			menu._activate(b.gallery.LIBRARY); answer("browse", {"entries": _groups(), "total": 9, "page": 1})
			if page == "group": menu._choose(menu.rows[1]); answer("browse", {"entries": _films(1, 3), "total": 3, "page": 1})
			if page == "filters": menu._activate(b.ACTION + 3)
		"people":
			menu._activate(b.ACTION + 17); menu._activate(b.people.PEOPLE)
			answer("browse", {"entries": range(6).map(func(i): return {"id": str(50 + i), "kind": "person", "name": "Actor %d" % i, "title": "Actor %d" % i, "favorite": true}.merged(_picture(str(50 + i), "Performer"))), "total": 6, "page": 1})
		"files", "versions":
			var more := {"description": "沿着湖边走了一整天。天黑之前，云散了。", "studio": {"id": "1", "name": "North Lake"}, "performers": [{"id": "5", "name": "Ann"}], "tags": [{"id": "1", "name": "VR"}, {"id": "2", "name": "Travel"}],
				"actors": [{"id": "5", "name": "Ann", "has_cover": false}, {"id": "6", "name": "Bo", "has_cover": false}], "year": 2026, "width": 7680, "height": 3840}
			if page == "files": more.merge({"part_index": 0, "parts": range(1, 7).map(func(i): return file("4", "11" if i == 1 else str(20 + i), "Lake_Trip_2026_180_SBS_part%d.mp4" % i, {"part_label": "#%d" % i, "duration_ms": 600000 * i}))})
			else: more.versions = [file("4", "11", "Lake_8K.mp4", {"version_name": "Lake_8K.mp4", "default_version": true}), file("4", "22", "Lake_4K.mp4", {"version_name": "Lake_4K.mp4", "default_version": false})]
			b.choose({"scene": _films(4, 1)[0]}); answer("detail", {"detail": _films(4, 1)[0].merged(more, true)})

func _nodes() -> Array:
	var nodes: Array = b.entries + b.home_data.get("latest", [{}])[0].get("items", []) + b.home_data.get("recent_opened", []) + b.home_data.get("libraries", []) + [b.detail] + b.detail.get("parts", [])
	return nodes.filter(func(node): return node.has("cover_image"))

func _paint(node: Dictionary) -> void:
	var person: bool = node.cover_image.image_type == "Performer"
	for shown in [node, b.display_node(node, "thumb"), b.display_node(node, "poster"), b.display_node(node, "list"), node.merged({"cover_image": node.cover_image.merged({"max_width": 1024})}, true)]:
		b.textures[b._request_image_key(b._image_request(shown))] = _still(hash(node.cover_image.id + node.cover_image.image_type), Vector2i(200, 300) if person else Vector2i(320, 180))

func _still(seed_value: int, size: Vector2i) -> ImageTexture:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	var tone := Color.from_hsv(float(absi(seed_value) % 360) / 360.0, 0.45, 0.75)
	for y in size.y:
		for x in size.x: image.set_pixel(x, y, tone.darkened(0.7 * y / size.y) if Vector2(x - size.x * 0.7, y - size.y * 0.35).length() > size.y * 0.16 else tone.lightened(0.5))
	return ImageTexture.create_from_image(image)

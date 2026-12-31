extends SceneTree
## Pictures of translated bubbles on the vertical strip and all around the reader. No recogniser is needed: the pages are
## drawn here and their bubbles are what is pure white.
class Harness extends "res://scripts/main.gd":
	var scene := false
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _in_model_scene() -> bool: return scene
class Words extends RefCounted:
	var epoch := 0; var revision := 0; var waiting := []; var pages := {}
	var where: Callable
	func narration_supported() -> bool: return true
	func comic_reader_configure(_a, _b) -> bool: return true
	func comic_reader_begin(v: int) -> bool: epoch = v; return true
	func comic_reader_sections(v: int) -> bool: epoch = v; waiting.clear(); pages.clear(); revision += 1; return true
	func comic_reader_forget(_e: int, s: int) -> bool: pages.erase(s); return true
	func comic_reader_clear() -> void: pass
	func comic_reader_stop() -> void: pass
	func comic_reader_translation_mode(_a, _b) -> bool: return true
	func comic_reader_translations(_a, _b, _c) -> bool: return true
	func comic_reader_page(_e: int, slot: int, w: int, h: int, rgb: PackedByteArray) -> bool: waiting.append([slot, w, h, rgb]); return true
	func comic_reader_status(_e: int, known: int) -> String:
		if not waiting.is_empty():
			var p: Array = waiting.pop_front(); revision += 1
			pages[p[0]] = {"revision": revision, "page": p[0], "page_size": [p[1], p[2]], "state": "ready", "blocks": find(p[1], p[2], p[3])}
		return JSON.stringify({"epoch": epoch, "revision": revision, "state": "ready", "pages": pages.values().filter(func(p): return p.revision > known)})
	# bubbles are pure white, on tinted paper
	func find(w: int, h: int, rgb: PackedByteArray) -> Array:
		var image := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, rgb); var blocks := []; var seen := {}
		for y in range(4, h, 12):
			for x in range(4, w, 12):
				if image.get_pixel(x, y).b < 0.985 or image.get_pixel(x, y).r < 0.985 or seen.has(Vector2i(x / 12, y / 12)): continue
				var x1 := x; var y1 := y
				while x1 + 4 < w and image.get_pixel(x1 + 4, y).b >= 0.985: x1 += 4
				while y1 + 4 < h and image.get_pixel(x, y1 + 4).b >= 0.985: y1 += 4
				for yy in range(y / 12, y1 / 12 + 1): for xx in range(x / 12, x1 / 12 + 1): seen[Vector2i(xx, yy)] = true
				if x1 - x < 40 or y1 - y < 24: continue
				var b := [x + 8, y + 8, x1 - 8, y1 - 8]; var rows := []; rows.resize(b[3] - b[1]); rows.fill([b[0], b[2]])
				blocks.append({"id": blocks.size(), "rect": b, "hit_rect": b, "hit_rows": rows, "language": "ja", "eligible": true, "text": "番%d-%d" % [x1 - x, blocks.size()]})
		return blocks
var out := ProjectSettings.globalize_path("res://../../build/second_ui/comic-wrap/")
var app: Node3D
func _initialize() -> void: run.call_deferred()
func grab(file: String) -> void:
	for i in 3: await process_frame; await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + file + ".png")
func sheet(name: String, size: Vector2i, page: int) -> Dictionary:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8); image.fill(Color.from_hsv(page * 0.17, 0.25, 0.85))
	for row in size.y / 300:
		var left := 60 if row % 2 else size.x / 2 - 20
		image.fill_rect(Rect2i(left - 4, row * 300 + 56, size.x / 2 - 32, 158), Color.BLACK); image.fill_rect(Rect2i(left, row * 300 + 60, size.x / 2 - 40, 150), Color.WHITE)
		for line in 3: image.fill_rect(Rect2i(left + 40, row * 300 + 90 + line * 36, size.x / 2 - 130, 8), Color(1, 0.995, 0.99))
	var path := out + name; image.save_png(path); return {"uri": "file://" + path, "title": name, "kind": "image"}
func settle(ms: int) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		app._sync_wrap(); app.photo._process(1.0 / 72.0); app.photo.comic.tick([ray], true, "Xiaoyu", 1.0, true); await process_frame
var ray: Variant = null
func run() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var sheets: Array[Dictionary] = []; var strips: Array[Dictionary] = []
	for i in 6: sheets.append(sheet("wp%d.png" % i, Vector2i(760, 1080), i))
	for i in 3: strips.append(sheet("ws%d.png" % i, Vector2i(800, 4200), i))
	var config := ConfigFile.new(); config.set_value("appearance", "background", "wireframe")
	app = Harness.new(); app.settings_path = "user://render-words.cfg"; config.save(app.settings_path)
	root.size = Vector2i(1200, 900); root.add_child(app)
	app.set_process(false); app.photo.set_process(false); app.display.preview = false; app.photo_active = true; app.player_menu = app.photo_menu
	app.photo.history_enabled = false; app.photo_magazine_controls.set_process(false)
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0)); app.xr_camera.current = true; app.xr_camera.fov = 80
	var comic: RefCounted = app.photo.comic; var own: Object = app.photo.platform
	for one in [["ring", sheets, 6], ["strip", strips, 5]]:
		app.photo.open_image(one[1][1].uri, one[1][1].title, one[1]); await settle(500); app.photo.set_layout_mode(one[2]); await settle(1500)
		app.photo.platform = Words.new(); comic.translation._next_at = 1 << 50; comic.translation.target = "en"; comic.translation.enabled = true; comic.refresh_mode()
		await settle(4500)
		for entry in comic.translation.entries: comic.translation.cache[entry.key] = {"text": "Wait!" if entry.text.ends_with("-1") else "The tide went out far today, and someone left footprints (%s)." % entry.text}
		comic.translation._overlay_dirty = true
		await settle(900); await grab("words-%s" % one[0])
		print(one[0], " live ", comic.sections.live.size(), " shown ", comic.sections.notes.shown, " density ", comic.sections.notes._density, " state ", comic.state)
		app.photo.wrap._slide_by(0.23); await settle(700); await grab("words-%s-slid" % one[0])
		app.scene = true; await settle(200); await grab("words-%s-scene" % one[0]); app.scene = false
		app.xr_camera.rotation = Vector3(deg_to_rad(-50), 0, 0) if one[0] == "strip" else Vector3(0, deg_to_rad(-85), 0)
		await settle(300); await grab("words-%s-edge" % one[0]); app.xr_camera.rotation = Vector3.ZERO
		ray = [Vector3(0.1, 1.4, 0), Vector3(-0.12 if one[0] == "strip" else 0.0, 0.02, -1).normalized()]
		comic.set_enabled(true); await settle(500); await grab("words-%s-frame" % one[0]); ray = null
		comic.sections.notes.viewport.get_texture().get_image().save_png(out + "words-%s-atlas.png" % one[0])
		comic.end_batch(); app.photo.platform = own; app.photo.close_image()
	app.queue_free(); await process_frame; quit()

extends SceneTree
## Select all and the delete dialogs in both layouts. Pictures go to BULK_DELETE_PREVIEW_DIR.
## Arguments: "modern" for that layout, languages to limit the run (default all).
const Menu := preload("res://scripts/modern_ui/library.gd")
const Actions := preload("res://scripts/library_file_actions.gd")
const Press := preload("res://tests/hold_press.gd")
const VIEWS := ["one", "all", "all_grid", "mixed", "ask_one", "ask_all", "holding", "moving", "stopping", "failed", "usb_all", "folder", "compact", "compact_all", "compact_ask"]
var checks := 0
var failures: Array[String] = []

class Platform extends Object:
	signal media_list(id: int, payload: String)
	var calls := 0
	var uris := {}
	var last := {}
	func media_file_management_enabled(_value: bool) -> void: pass
	func send(json: String) -> int: calls += 1; last = JSON.parse_string(json); uris[calls] = last.uri; return calls
	func media_file_delete(json: String) -> int: return send(json)
	func media_file_delete_prepare(json: String) -> int: return send(json)
	func media_file_delete_status(json: String) -> int: return send(json)
	func media_file_rename_prepare(json: String) -> int: return send(json)
	func media_file_rename(json: String) -> int: return send(json)
	func media_file_move(json: String) -> int: return send(json)
	func media_file_copy(_json: String) -> int: calls += 1; return calls
	func media_file_copy_cancel(_id: int) -> void: pass
	func respond(values: Dictionary) -> void:
		media_list.emit(calls, JSON.stringify(values.merged({"uri": uris[calls]})))

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var output := OS.get_environment("BULK_DELETE_PREVIEW_DIR")
	if output.is_empty(): quit(1); return
	DirAccess.make_dir_recursive_absolute(output)
	var args := Array(OS.get_cmdline_user_args())
	var viewport := SubViewport.new(); viewport.size = Vector2i(1500, 960); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 48; viewport.add_child(camera)
	var platform := Platform.new()
	var menu := Menu.new()
	menu.ui_prefs.layout = "modern" if args.has("modern") else "classic"
	camera.add_child(menu); menu.attach_platform(platform); menu.set_process(false)
	var languages: Array = args.filter(func(arg): return arg in menu.I18n.ids())
	if languages.is_empty(): languages = Array(menu.I18n.ids())
	for language in languages:
		menu.I18n.use(language)
		for view: String in VIEWS:
			menu.file_actions.pending = 0; menu.file_actions.mover.pending = 0; menu.file_actions.batch_running = false; menu.file_actions.uncertain = false
			menu.file_actions.reset(); menu.file_actions.set_enabled(true)
			menu.compact = view.begins_with("compact"); menu.section = Menu.Section.LOCAL
			menu.view_mode = "grid" if view.contains("grid") else "list"; menu._local_all_files = true; menu.status = ""
			menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
			menu._local_entries = [{"id": "/storage/emulated/0/Movies/concert", "title": "演唱会", "container": true, "delete_uri": "file:///storage/emulated/0/Movies/concert", "can_delete": true}]
			for i in 128:
				var title: String = "旅行 %02d - A long video title.mp4" % i
				if view in ["mixed", "ask_all", "holding"] and i % 60 == 1: title = "Disc %02d.iso" % i
				menu._local_entries.append({"title": title, "uri": "file:///storage/emulated/0/Movies/%02d.mp4" % i, "size": 1804857600, "modified": 100, "kind": "video",
					"can_delete": true, "can_rename": true, "move_blocked": view == "usb_all"})
			menu.current_file_provider = func(): return "file:///storage/emulated/0/Movies/00.mp4"
			menu.visible = true; menu.scroll = 0; menu.refresh()
			if view.contains("grid"): menu._activate(Actions.EDIT_MODE)
			menu.file_actions.toggle(menu.rows[0 if view == "folder" else 1])
			if view not in ["one", "ask_one", "folder", "compact"]:
				check(Press.on(menu, Actions.SELECT_ALL, 0.0), language + "-" + view + " offers Select all")
				check(menu.file_actions.selected_rows().size() == 128, language + "-" + view + " takes the files and leaves the folder")
			if view in ["ask_one", "ask_all", "holding", "moving", "stopping", "failed", "usb_all", "folder", "compact_ask"]: Press.on(menu, Actions.DELETE_FILE, 0.0)
			if view == "folder":
				platform.media_list.emit(platform.calls, JSON.stringify({"uri": platform.uris[platform.calls], "state": "ready", "preview": true, "plan": "p", "files": 25, "folders": 3, "recycled": 2, "bytes": 9126805504}))
			if view in ["moving", "stopping", "failed"]:
				check(Press.on(menu, Actions.TRASH), language + "-" + view + " starts after the hold")
				for i in 3: platform.respond({"state": "ready", "source": "file_move", "new_uri": "file:///x", "new_title": "x", "modified": 1})
				if view == "stopping": Press.on(menu, Actions.CANCEL, 0.0)
				if view == "failed": platform.respond({"state": "error", "source": "file_move", "error": "A file with that name already exists"})
			menu._draw()
			if view == "holding":
				for item in menu._buttons:
					if item.target != Actions.TRASH: continue
					var origin: Vector3 = item.node.to_global(Vector3(0, 0, 0.3))
					menu.press_pointer("right_hand", origin, -item.node.global_basis.z, true)
					for i in 12: menu._hold.tick(0.1)
					break
				check(menu.holding(), language + " is held halfway")
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			_layout(menu, language + "-" + view)
			check(viewport.get_texture().get_image().save_png(output.path_join(language + "-" + view + ".png")) == OK, view + " saves pixels")
			if view == "holding": menu.cancel_pointer("right_hand")
	menu.queue_free(); viewport.queue_free(); await process_frame; platform.free()
	print("Bulk delete rendering: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

## Texts stay on their buttons and the footer's parts stay apart, in every language.
func _layout(menu: Node3D, name: String) -> void:
	var own := [Actions.SELECT_ALL, Actions.Move.OPEN, Actions.Copy.OPEN, Actions.Rename.OPEN, Actions.DELETE_FILE, Actions.SUBTITLES, Actions.CANCEL, Actions.CONFIRM, Actions.TRASH]
	var boxes: Array = menu._buttons.filter(func(item): return item.target in own)
	for i in boxes.size():
		var caption: Label3D = boxes[i].node.get_child(0)
		var width: float = caption.font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size).x * caption.pixel_size
		check(width <= boxes[i].rect.size.x, "%s: '%s' fits its button" % [name, caption.text])
		for j in i: check(not boxes[i].rect.intersects(boxes[j].rect), "%s: buttons %d and %d are apart" % [name, boxes[i].target, boxes[j].target])
	for label in menu._labels:
		if not is_equal_approx(label.position.y, -0.515) and not is_equal_approx(label.position.y, -0.285): continue
		if label.horizontal_alignment != HORIZONTAL_ALIGNMENT_LEFT: continue
		var width: float = label.font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
		var area := Rect2(label.position.x, label.position.y - 0.01, width, 0.02)
		for box in boxes: check(not box.rect.intersects(area), "%s: '%s' is clear of button %d" % [name, label.text, box.target])

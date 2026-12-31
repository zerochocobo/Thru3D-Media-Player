extends SceneTree
## Renders the library and an open book with the eyes' move dot under them (eye_move_handle.gd), idle and looked at.
const Menu := preload("res://scripts/library_menu.gd")
const Handle := preload("res://scripts/eye_move_handle.gd")
const I18n := preload("res://scripts/i18n.gd")

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/eye-move-handle")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1050); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60
	viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	menu.settings_provider = func(): return {"version": "0.19.15"}
	I18n.use("zh")
	menu.toggle(); menu.section = Menu.Section.SETTINGS
	menu.refresh()
	var handle: Node3D = Handle.new(); viewport.add_child(handle)
	await process_frame
	for name in ["idle", "looked-at"]:
		var rays := {}
		if name != "idle": rays["right_hand"] = [camera.global_position, (menu.to_global(Handle.rest_point(menu)) - camera.global_position).normalized()]
		handle.place(menu, rays, camera.global_position, false)
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("library-%s.png" % name))
	menu.queue_free()
	await books(viewport, camera, handle, output)
	quit(0)

## From a seat 1.2 m over the floor, on a day and a night paper, two pages and one.
func books(viewport: SubViewport, camera: Camera3D, handle: Node3D, output: String) -> void:
	var book: Node3D = preload("res://scripts/book_reader.gd").new()
	camera.position = Vector3(0, 1.2, 0)
	book.head_provider = func(): return camera.global_transform
	book.floor_provider = func(): return 0.0
	viewport.add_child(book)
	var ground := MeshInstance3D.new(); ground.mesh = PlaneMesh.new(); ground.mesh.size = Vector2(12, 12)
	var wood := StandardMaterial3D.new(); wood.albedo_color = Color(0.30, 0.24, 0.20); wood.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ground.material_override = wood; viewport.add_child(ground)
	book.active = true; book.visible = true; book.count = 10; book.page = 2; book._arrive = 1.0
	for look in [["day", 0, false], ["night", 3, false], ["single", 0, true]]:
		book.paper = look[1]; book.single = look[2]; book._layout(); book.recenter(); book.set_process(false)
		for name in ["idle", "looked-at"]:
			var rays := {}
			handle.place(null, {}, camera.global_position, false)
			if name != "idle": rays["right_hand"] = [camera.global_position, (book.to_global(book.move_dot_point()) - camera.global_position).normalized()]
			handle.place(book, rays, camera.global_position, false)
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("book-%s-%s.png" % [look[0], name]))

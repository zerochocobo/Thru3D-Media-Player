extends SceneTree
## Renders the library with the eyes' move dot under it (eye_move_handle.gd), idle and looked at.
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
	quit(0)

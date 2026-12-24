extends "res://tests/test_scene_picture_editor.gd"
## Exercise the same placement and ray controls in the real eye-buffer renderer.
const I18n := preload("res://scripts/i18n.gd")
const Menu := preload("res://scripts/ray_menu.gd")
const Preferences := preload("res://scripts/modern_ui/preferences.gd")

func _shot(name: String) -> void:
	editor.tick(0)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image.save_png(output.path_join(name + ".png")) == OK, "Save " + name)

func _run() -> void:
	root.size = Vector2i(1200, 900)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color("14202c")
	root.add_child(world)
	var camera := Camera3D.new()
	camera.fov = 35
	root.add_child(camera)
	I18n.use("zh")
	await _start("render")
	holder.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.8), Vector3(0, 0.1, -1.2))
	await _shot("full")
	_edge(2, 0.16)
	_edge(0, 0.1)
	_field("feather", 0.33)
	editor.press(RIGHT, "trigger_click")
	editor.release(RIGHT)
	_field("stereo")
	editor.press(RIGHT, "trigger_click")
	editor.release(RIGHT)
	rig.rays.clear()
	await _shot("working")
	_field("strength", 1.0)
	editor.press(RIGHT, "trigger_click")
	editor.release(RIGHT)
	rig.rays.clear()
	_check(picture.picture.strength == 2.0, "Classic slider reaches 200%")
	picture.stereo_status = "ready"
	await _shot("classic-200")
	Menu.layout_prefs = Preferences.new()
	Menu.layout_prefs.layout = Preferences.MODERN
	editor.tick(0)
	for locale in I18n.ids():
		I18n.use(locale)
		editor.refresh()
		await _shot("cropped-" + locale)
	_aim(editor._handles[7].node.global_position)
	await _shot("edge-hover")
	session.set_decorating(false)
	await _shot("placed")
	rig.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Scene picture editor render: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)

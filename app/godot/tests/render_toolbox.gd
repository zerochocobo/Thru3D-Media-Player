extends SceneTree
## Desktop preview of the full sidebar (including receive toggle) and tool cards.
const Menu := preload("res://scripts/library_menu.gd")
const Palette := preload("res://scripts/ui_theme.gd")
const I18n := preload("res://scripts/i18n.gd")

class Platform extends "res://tests/test_dlna_menu.gd".Platform:
	func dlna_receiver_enable(_value: bool) -> bool: return true

func _initialize() -> void:
	call_deferred("_render")

func _render() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1100)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 65
	viewport.add_child(camera)
	var platform := Platform.new()
	var menu := Menu.new()
	camera.add_child(menu)
	menu.attach_platform(platform)
	menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX)
	var errors := 0
	for theme in ["default", "pearl"]:
		Palette.use(theme)
		for language in ["zh", "zh_Hant", "en", "ja"]:
			I18n.use(language)
			menu.refresh()
			await process_frame
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			for button in menu._buttons:
				if button.target < Menu.ToolCards.BASE or button.target >= Menu.ToolCards.BASE + Menu.ToolCards.ITEMS.size(): continue
				for node in button.node.get_children():
					if not node is Label3D: continue
					var size: Vector3 = node.get_aabb().size
					if size.x > button.rect.size.x or absf(node.position.y) + size.y / 2 > button.rect.size.y / 2:
						push_error("Card text overflows " + node.text)
						errors += 1
			var path := output.path_join("toolbox-%s-%s.png" % [theme, language])
			if viewport.get_texture().get_image().save_png(path) != OK: errors += 1
	menu.free()
	platform.free()
	viewport.queue_free()
	await process_frame
	print("Toolbox previews=8, errors=", errors)
	quit(1 if errors else 0)

extends SceneTree
## Desktop render of the PICO hand trial entry on Settings > Controls > Gestures, four languages.
const Menu := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Page := preload("res://scripts/controls_page.gd")
const Trial := preload("res://scripts/hand_trial.gd")
var failures: Array[String] = []
var checks := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/hand-trial/previews")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1050); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60
	viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	menu.settings_provider = func(): return {"version": "0.19.7"}
	menu.toggle(); menu.section = Menu.Section.SETTINGS; menu.tab = Menu.CONTROLS_TAB
	var page: Page = menu.controls_page
	page.mode = 1
	for language in ["zh", "en", "zh_Hant", "ja"]:
		I18n.use(language)
		for state in [Trial.COMPATIBLE, Trial.TRIAL, Trial.UNAVAILABLE]:
			var trial := Trial.new()
			trial.offered = true; trial.state = state
			page.hand_trial = trial; page.trial_armed = false
			for armed in [false, true] if state != Trial.UNAVAILABLE else [false]:
				page.trial_armed = armed
				menu.refresh(); page.trial_armed = armed; menu._draw()
				await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
				for button in menu._buttons:
					if button.target != Page.HAND_TRIAL: continue
					for child in button.node.get_children():
						if child is Label3D:
							var width: float = child.font.get_string_size(child.text, HORIZONTAL_ALIGNMENT_LEFT, -1, child.font_size).x * child.pixel_size
							check(width <= button.rect.size.x - 0.02, "Entry text fits its button: %s (%s)" % [child.text, language])
					check(menu._tips.has(Page.HAND_TRIAL) and not str(menu._tips[Page.HAND_TRIAL]).is_empty(), "The entry has a hover tip: " + language)
				viewport.get_texture().get_image().save_png(output.path_join("%s-%s%s.png" % [language, ["off", "unsupported", "on"][state], "-ask" if armed else ""]))
	if failures.is_empty(): print("PASS hand trial render: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED hand trial render: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)

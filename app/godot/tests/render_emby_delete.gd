extends SceneTree
# Pictures of the More dialog of an Emby film: what would be deleted, and why it is not offered.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Data := preload("res://tests/test_emby_versions.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
var checks := 0
var failures: Array[String] = []
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/emby-delete")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 72; viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "Emby · NAS", "provider": "emby"}
	b.capabilities = {"home_layout": "libraries", "artwork": true, "navigation": [], "favorite_scope": "server"}
	var fixture := Data.new(); var film: Dictionary = fixture.movie(); fixture.free()
	var plans := {
		"folder": {"token": "t", "folder": true, "count": 1, "names": ["Letters from the Mountains (2024)"]},
		"file": {"token": "t", "folder": false, "count": 1, "names": ["Letters from the Mountains (2024).mkv"]},
		"files": {"token": "t", "folder": false, "count": 9, "names": ["Letters from the Mountains (2024) - extended edition - Full Side by Side 3840x1080 HEVC.mkv", "Letters.zh.srt", "Letters.nfo", "poster.jpg", "fanart.jpg", "logo.png"]}}
	for language in ["zh", "de", "ja", "es", "ko"]:
		preload("res://scripts/i18n.gd").use(language)
		b.view = "detail"; b.detail = film.duplicate(true)
		for page in ["more", "folder", "file", "files", "reply", "outside", "part"]:
			b.detail.erase("delete_plan"); b.detail.erase("delete_refused")
			if page in ["reply", "outside", "part"]: b.detail.delete_refused = page; b.detail_actions = "more"
			else: b.detail.delete_plan = plans.get(page, plans.folder); b.detail_actions = "more" if page == "more" else "confirm"
			menu._reset_navigation(); menu.refresh()
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join(language + "-" + page + ".png"))
			var panel: Rect2 = Rect2()
			for part in menu._decorations:
				if part is MeshInstance3D and is_equal_approx(part.position.z, 0.032): panel = Rect2(Vector2(part.position.x, part.position.y) - part.mesh.size / 2, part.mesh.size)
			check(panel.has_area(), page + " dialog has a panel")
			var lines := []
			for child in menu.find_children("*", "Label3D", true, false):
				if child.render_priority != 32 or child.text.is_empty() or not child.is_visible_in_tree(): continue
				var box: AABB = child.get_aabb(); var at: Vector3 = menu.to_local(child.global_position) + box.position
				var rect := Rect2(at.x, at.y, box.size.x, box.size.y)
				check(panel.grow(0.002).encloses(rect), "%s/%s stays inside the dialog: %s" % [language, page, child.text.left(40)])
				for other in lines: check(not rect.grow(-0.004).intersects(other), "%s/%s lines do not overlap: %s" % [language, page, child.text.left(40)])
				lines.append(rect)
	menu.free(); platform.free(); viewport.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Emby delete render checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

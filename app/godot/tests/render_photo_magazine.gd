extends SceneTree
const Menu := preload("res://scripts/puzzle/puzzle_photo_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Handle := preload("res://scripts/eye_move_handle.gd")
class InlineHost extends Node3D:
	var photo: Node3D
	var xr_camera: Camera3D
	var photo_menu: Node3D
	var recent_menu: Node3D
	var music_menu: Node3D
	var puzzle_game: Node3D
	var photo_active := true
	var _background_app_paused := false
	var _grab := {}
	var interface_move := {"capture":{}}
	var photo_hands := {"owners":{}}
	var display := {"preview":false}
	var test_ray: Variant
	var eye_move_handle := Handle.new()
	var gaze_pinch := preload("res://scripts/gaze_pinch.gd").new()
	var eyes := false
	func _photo_gaze_mode() -> bool: return eyes
	func _input_focused() -> bool: return true
	func _ray(_hand: String) -> Variant: return test_ray

var output := "res://../../build/output/photo-magazine/previews"
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	var view := SubViewport.new(); view.size = Vector2i(1600,950); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS; view.msaa_3d = Viewport.MSAA_2X; root.add_child(view)
	var world := WorldEnvironment.new(); var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR; environment.background_color = Color("10151c")
	world.environment = environment; view.add_child(world)
	var camera := Camera3D.new(); camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.9; camera.position = Vector3(0,.20,2); view.add_child(camera); camera.current = true
	if OS.get_cmdline_user_args().has("--inline-only"):
		await render_spread(view, camera)
		view.free(); await process_frame
		for failure in failures: push_error(failure)
		print("Photo inline renders: %d checks, %d failures" % [checks, failures.size()])
		quit(0 if failures.is_empty() else 1)
		return
	await render_stereo_spread(view, camera)
	for language in ["en","zh","zh_Hant","ja"]:
		I18n.use(language)
		for scene in ["wall","layouts","rows","background-actions","background-actions-saving","background-actions-set","background-actions-error","magazine","archive","reading-order","magazine-rtl","magazine-depth","magazine-portrait","failed"]:
			var state := {"has_image":scene != "failed","count":168,"index":16,"title":"Magazine / 017.png", "layout":4 if scene in ["magazine","archive","reading-order","magazine-rtl","magazine-depth","magazine-portrait"] else 2,
				"depth_available":scene in ["magazine","magazine-depth"], "portrait_available":scene == "magazine", "depth_requested":scene in ["magazine-depth","magazine-portrait"],
				"depth_enabled":scene in ["magazine-depth","magazine-portrait"], "depth_strength":1.0, "portrait_requested":scene == "magazine-portrait", "portrait_enabled":scene == "magazine-portrait", "render_strength":1.0,
				"error":"Image unavailable" if scene == "failed" else "",
				"magazine_rtl":scene in ["reading-order","magazine-rtl"],
				"geometry":0,"wall_rows":3,"can_previous":true,"can_next":true,"gallery_focus":-1,
				"gallery_overview":scene == "wall", "archive_mode":scene == "archive", "magazine_pages":2 if scene == "magazine" else 1,
				"can_background":scene.begins_with("background-actions"), "audio_title":"", "source_size":"3000 × 2000"}
			if scene.begins_with("background-actions"):
				state["photo_background_applied"] = scene.ends_with("-set")
				state["photo_background_saving"] = scene.ends_with("-saving")
				state["background_notice"] = "Background unavailable" if scene.ends_with("-error") else ""
			var menu := Menu.new(); view.add_child(menu); menu.set_process(false); menu.state_provider = func(): return state
			menu.favorite_provider = func(): return {"enabled":true,"favorite":false}
			menu.visible = true; menu._layout_open = scene in ["layouts","rows","archive","reading-order"]; menu._wall_rows_open = scene == "rows"
			menu._magazine_order_open = scene == "reading-order"
			menu._depth_open = scene == "magazine-depth"
			if scene.begins_with("background-actions"):
				menu.section = 1
				menu._expanded_photo_group = Menu.PHOTO_BACKGROUND_GROUP
			menu.refresh()
			if scene == "magazine-depth":
				var rail: Rect2 = menu._buttons.filter(func(b): return b.target == Menu.DEPTH)[0].rect
				var off: Rect2 = menu._buttons.filter(func(b): return b.target == Menu.DEPTH_OFF)[0].rect
				for sample in [[off.end.y - 0.001, Menu.DEPTH_OFF], [(off.end.y + rail.position.y) / 2, Menu.NONE],
						[rail.position.y + 0.001, Menu.DEPTH], [rail.end.y - 0.001, Menu.DEPTH]]:
					var point := menu.to_global(Vector3(rail.get_center().x, sample[0], 1))
					check(menu.ray_hit(point, -menu.global_basis.z).get("target", Menu.NONE) == sample[1],
						language + "/magazine-depth ray hits expected target at " + str(sample[0]))
			for b in menu._buttons:
				var a := camera.unproject_position(b.node.to_global(Vector3(-b.rect.size.x*.5,-b.rect.size.y*.5,0)))
				var z := camera.unproject_position(b.node.to_global(Vector3(b.rect.size.x*.5,b.rect.size.y*.5,0)))
				check(a.x>=0 and z.x<view.size.x and z.y>=0 and a.y<view.size.y, language+"/"+scene+" button fits viewport")
				for other in menu._buttons:
					if other.target <= b.target: continue
					if b.rect.intersects(other.rect) and not is_equal_approx(b.node.position.z, other.node.position.z):
						# Existing quick sliders intentionally cover toolbar actions; verify ray ownership.
						var centre: Vector2 = b.rect.intersection(other.rect).get_center()
						var front: int = b.target if b.node.position.z > other.node.position.z else other.target
						check(menu.ray_hit(menu.to_global(Vector3(centre.x,centre.y,1)),-menu.global_basis.z).get("target",-1)==front,language+"/"+scene+" raised popup owns overlapping ray")
						continue
					check(not b.rect.intersects(other.rect), language+"/"+scene+" controls do not overlap: %s/%s" % [b.target,other.target])
			for frame in 3: await RenderingServer.frame_post_draw
			view.get_texture().get_image().save_png(output.path_join(language+"-"+scene+".png"))
			menu.free()
	print("Photo menu renders complete; rendering spread")
	await render_spread(view,camera)
	view.free(); await process_frame
	print("Photo magazine renders: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func render_stereo_spread(view: SubViewport, camera: Camera3D) -> void:
	var photo := preload("res://scripts/photo_display.gd").new()
	photo.history_enabled = false; view.add_child(photo); photo.view_camera = camera
	photo.gallery.set_mode(4)
	camera.position = Vector3(0, 0, 5); camera.size = 5
	# Different colours for every (page, eye) pair expose both a flat four-up
	# spread and the incorrect shortcut of treating each whole page as one eye.
	var colours := [[Color.RED, Color.GREEN], [Color.BLUE, Color.YELLOW]]
	var entries: Array[Dictionary] = []
	for i in 2:
		var source := Image.create(600, 400, false, Image.FORMAT_RGB8)
		source.fill(colours[i][0])
		source.fill_rect(Rect2i(300, 0, 300, 400), colours[i][1])
		var path := ProjectSettings.globalize_path(output.path_join("page-%d_SBS.png" % i))
		source.save_png(path)
		entries.append({"uri":"file://" + path, "title":path.get_file(), "kind":"image"})
	for rtl in [false, true]:
		photo.magazine.right_to_left = rtl
		if rtl: photo.magazine.reload()
		else: photo.open_image(entries[0].uri, entries[0].title, entries)
		var until := Time.get_ticks_msec() + 5000
		while photo.loading and Time.get_ticks_msec() < until: await create_timer(.01).timeout
		check(photo.stereo_sbs and not photo.loading and photo.error.is_empty(), "Direct Magazine open honours the SBS filename")
		photo.finish_transition(); photo._reveal_seconds = 0; photo._placeholder.visible = false
		photo.material.set_shader_parameter("reveal_progress", 1.0)
		photo.set_flat_world_pose(Transform3D.IDENTITY)
		for swapped in [false, true]:
			if photo.swap_eyes != swapped: photo.toggle_eye_order()
			for eye in 2:
				photo.material.set_shader_parameter("test_eye", eye)
				for frame in 3: await RenderingServer.frame_post_draw
				var spread := view.get_texture().get_image()
				var tag := "sbs-rtl%d-swap%d-eye%d" % [int(rtl), int(swapped), eye]
				spread.save_png(output.path_join(tag + ".png"))
				for side in 2:
					var point := Vector3(photo._flat.size.x * (0.5 * side - 0.25), 0, 0)
					var pixel := spread.get_pixelv(Vector2i(camera.unproject_position(photo.panel.to_global(point))))
					var expected: Color = colours[1 - side if rtl else side][1 - eye if swapped else eye]
					check(pixel.is_equal_approx(expected), "%s page %d rendered %s" % [tag, side, pixel])
	photo.close_image(); photo.free()
	camera.size = 1.9; camera.position = Vector3(0,.20,2)

func render_spread(view: SubViewport, camera: Camera3D) -> void:
	const Photo := preload("res://scripts/photo_display.gd")
	var photo := Photo.new(); photo.history_enabled = false; view.add_child(photo)
	photo.view_camera = camera; camera.position = Vector3(0,0,5); camera.size = 5.0
	var entries: Array[Dictionary] = []
	for i in 2:
		var pixels := Image.create(600,800,false,Image.FORMAT_RGB8)
		pixels.fill(Color("ebe6db"))
		# Full-bleed border and marks in the page-number margin expose unwanted edge fading.
		for rect in [Rect2i(0,0,600,16),Rect2i(0,784,600,16),Rect2i(0,0,16,800),Rect2i(584,0,16,800)]:
			pixels.fill_rect(rect,Color.WHITE)
		pixels.fill_rect(Rect2i(40,780,20,8),Color.BLACK)
		pixels.fill_rect(Rect2i(540,780,20,8),Color.BLACK)
		pixels.fill_rect(Rect2i(40,40,520,300), Color("d25440") if i == 0 else Color("3489ad"))
		for line in 11: pixels.fill_rect(Rect2i(40,380+line*30,450 if line%3 else 350,10),Color("43505a"))
		var path := ProjectSettings.globalize_path(output.path_join("page-%d.png" % i)); pixels.save_png(path)
		entries.append({"uri":"file://"+path,"title":"Page %d" % (i+1),"kind":"image"})
	photo.gallery.set_mode(4); photo.open_image(entries[0].uri,entries[0].title,entries)
	print("Spread requested")
	var until := Time.get_ticks_msec()+5000
	while photo.loading and Time.get_ticks_msec()<until: await create_timer(.01).timeout
	check(not photo.loading and photo.error.is_empty(),"Full magazine fixture loads through production decoder")
	print("Spread loaded")
	photo.finish_transition(); photo._reveal_seconds = 0; photo._placeholder.visible = false
	photo.material.set_shader_parameter("reveal_progress",1.0)
	photo.set_flat_world_pose(Transform3D.IDENTITY)
	for frame in 4: await RenderingServer.frame_post_draw
	var spread := view.get_texture().get_image()
	spread.save_png(output.path_join("spread.png"))
	var dimensions: Vector2 = photo._flat.size
	var left := camera.unproject_position(photo.panel.to_global(Vector3(-dimensions.x*.25,dimensions.y*.23,0)))
	var right := camera.unproject_position(photo.panel.to_global(Vector3(dimensions.x*.25,dimensions.y*.23,0)))
	var lc := spread.get_pixelv(Vector2i(left)); var rc := spread.get_pixelv(Vector2i(right))
	check(lc.r > lc.b and rc.b > rc.r,"Actual rendered spread preserves both colored page headers in reading order")
	for uv in [Vector2(.005,.5),Vector2(.995,.5),Vector2(.25,.005),Vector2(.75,.995),Vector2(.005,.005),Vector2(.995,.995)]:
		var point := Vector3((uv.x-.5)*dimensions.x,(.5-uv.y)*dimensions.y,0)
		if photo.screen_curve > 0:
			var radius: float = photo._curve_radius()
			var angle := point.x / radius
			point.x = sin(angle)*radius; point.z = radius*(1.0-cos(angle))
		var pixel := spread.get_pixelv(Vector2i(camera.unproject_position(photo.panel.to_global(point))))
		check(minf(pixel.r,minf(pixel.g,pixel.b)) > .95,"Full-bleed edge remains opaque at %s" % uv)
	await render_inline_controls(view,camera,photo)
	photo.toggle_inspect()
	check(photo.inspect,"The existing magnifier remains available for magazine reading")
	photo.close_image(); photo.free()

func render_inline_controls(view: SubViewport, camera: Camera3D, photo: Node3D) -> void:
	var host := InlineHost.new(); view.add_child(host)
	host.add_child(host.eye_move_handle)
	host.photo = photo; host.xr_camera = camera
	for field in ["photo_menu","recent_menu","music_menu"]:
		var panel := Node3D.new(); host.add_child(panel); panel.visible = false; host.set(field,panel)
	var controls := preload("res://scripts/photo_magazine_controls.gd").new()
	host.add_child(controls); controls.setup(host); controls.set_process(false)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE; camera.fov = 55; camera.position = Vector3(0,-.2,4)
	for language in ["en","zh","zh_Hant","ja"]:
		I18n.use(language)
		for variant in ["normal","large","far","rotated"]:
			camera.position.z = 5.2 if variant == "rotated" else 4.0
			photo.screen_rotation = 0; photo._apply_geometry()
			photo.set_screen_scale(1.5 if variant == "large" else 1.0)
			photo.set_flat_world_pose(Transform3D(Basis.from_euler(Vector3(0,.18,.08)) if variant == "far" else Basis.IDENTITY,Vector3(0,0,-2 if variant == "far" else 0)))
			if variant == "rotated":
				var centre: Vector3 = photo.panel.global_position
				check(photo.rotate_clockwise() and photo.panel.global_position.is_equal_approx(centre), "Rendered photo rotates about its centre")
			controls.sync()
			host.test_ray = [camera.global_position, (photo.panel.global_position - camera.global_position).normalized()]
			var now := Time.get_ticks_msec()
			controls.sync(now - controls.ENTER_MS); controls.sync(now)
			var b: Dictionary = controls._buttons.filter(func(item): return item.target == 2)[0]
			controls.update_pointer("right_hand",b.node.to_global(Vector3(0,0,1)),-controls.global_basis.z,true)
			for frame in 3: await RenderingServer.frame_post_draw
			var pixels := view.get_texture().get_image()
			pixels.save_png(output.path_join(language+"-inline-"+variant+".png"))
			for side in [-1.0, 1.0]:
				var point := Vector3(photo._flat.size.x * 0.25 * side, photo._flat.size.y * 0.23, 0)
				if photo.screen_curve > 0:
					var radius: float = photo._curve_radius()
					var angle := point.x / radius
					point.x = sin(angle) * radius; point.z = radius * (1.0 - cos(angle))
				var pixel: Color = pixels.get_pixelv(Vector2i(camera.unproject_position(photo.panel.to_global(point))))
				check(pixel.r > pixel.b if side < 0 else pixel.b > pixel.r, "Rendered source follows the central rotation and curved surface")
			check(controls._tooltip.visible,language+"/"+variant+" shows a translated tooltip below the icons")
			check(controls._tooltip.position.y + controls._tooltip.mesh.size.y*.5 < -.06, "Tooltip stays below the image and button row")
	# Exercise the production high-resolution capture pool as well as the eye-buffer fallback.
	var composition := preload("res://scripts/menu_composition.gd").new(); host.add_child(composition)
	composition.configure(host,camera,null,[controls],false,true); composition.set_process(false)
	composition.update()
	for frame in 3: await RenderingServer.frame_post_draw
	check(composition.active == controls and composition.slots.any(func(slot):return slot.used and not slot.empty), "Detached inline row receives a native composition slot with the main menu hidden")
	check(composition.slots.any(func(slot):return slot.used and slot.nodes.any(func(item):return item == controls._tooltip)), "Tooltip shares the existing high-resolution capture pool")
	for i in composition.slots.size():
		var slot: Dictionary = composition.slots[i]
		if slot.used: slot.raw.get_texture().get_image().save_png(output.path_join("inline-layer-%d.png" % i))
	photo.set_screen_scale(.65); controls.sync(); composition.update()
	check(not composition.geometry_dirty and composition.active == controls, "Changing picture scale rebuilds native capture bounds")
	composition.shutdown("fixture_complete")
	photo.screen_rotation = 0; photo._apply_geometry()
	await render_gaze_actions(view, host, controls)
	host.free(); photo.set_screen_scale(1.0)

func render_gaze_actions(view: SubViewport, host: InlineHost, controls: Node3D) -> void:
	var camera := host.xr_camera
	var photo := host.photo
	var dot := host.eye_move_handle
	var eye := camera.global_position
	host.eyes = true
	# Keep the same decoded image in place across layouts. Advancing a wall
	# animation here would replace it with the thumbnail and hide the panel.
	photo.gallery.set_process(false)
	controls.head_pointers["right_hand"] = true
	controls.eye_pointers["right_hand"] = true
	controls.HeadDot.unseen["right_hand"] = true
	photo.set_screen_scale(1.0)
	photo.set_flat_world_pose(Transform3D.IDENTITY)
	controls.sync()
	camera.look_at(controls.global_position)
	camera.fov = 26
	for sample in [[0,"zh","default"], [1,"en","default"], [2,"zh","pearl"], [3,"zh_Hant","custom"], [4,"ja","default"]]:
		var layout: int = sample[0]
		I18n.use(sample[1]); UiTheme.use(sample[2])
		photo.gallery.mode = layout; photo.gallery.focus = 0 if layout in [2,3] else -1
		controls.dismiss(); controls.sync()
		var ray := [eye, (controls.global_position - eye).normalized()]
		host.gaze_pinch.ray = ray
		dot.place(controls, {}, eye, false)
		var now := Time.get_ticks_msec()
		controls.sync(now)
		check(dot.visible and not controls.visible, "Only the move handle shows before dwell in layout %d" % layout)
		if layout == 0:
			for frame in 3: await RenderingServer.frame_post_draw
			view.get_texture().get_image().save_png(output.path_join("gaze-folded.png"))
		dot.place(controls, {"right_hand":ray}, eye, false)
		controls.sync(now + Handle.QuickActions.ENTER_MS + Handle.QuickActions.FADE_MS)
		check(controls.visible and dot.local.is_zero_approx(), "Gaze actions share the central handle in layout %d" % layout)
		if not controls.visible: continue
		var target: int = controls.RETURN_TO_WALL if layout in [2,3] else (2 if layout == 4 else controls.ROTATE_LEFT)
		var action: Dictionary = controls._buttons.filter(func(b): return b.target == target)[0]
		ray = [eye, (action.node.global_position - eye).normalized()]
		dot.place(controls, {"right_hand":ray}, eye, false)
		controls._tip_dwell["right_hand"] = {"target":target, "since":now - controls.TOOLTIP_GAZE_DWELL_MS}
		controls.update_pointer("right_hand", ray[0], ray[1], true)
		check(action.hover_marks[0].visible and controls._tooltip.visible, "Layout %d has a rim and translated tip" % layout)
		for frame in 3: await RenderingServer.frame_post_draw
		view.get_texture().get_image().save_png(output.path_join("gaze-%d.png" % layout))
	# Measure and save the full, two-row group in each real capture budget.
	for low in [false, true]:
		var capture := preload("res://scripts/menu_composition.gd").new(); host.add_child(capture)
		capture.configure(host, camera, null, [controls], low, true); capture.set_process(false)
		capture.update()
		for frame in 3: await RenderingServer.frame_post_draw
		var groups := capture.slots.filter(func(slot): return slot.used and not slot.empty and slot.nodes.has(controls._buttons[0].node))
		check(groups.size() == 1, "Gaze actions use a shared HD plane")
		if not groups.is_empty():
			var slot: Dictionary = groups[0]
			check(controls._buttons.all(func(b): return slot.nodes.has(b.node)), "All gaze buttons on the same HD plane")
			var px: float = controls.DIAMETER * controls.global_basis.x.length() * slot.raw.size.y / slot.camera.size
			print("Gaze button diameter in capture (low=",low,"): ",px)
			check(px >= (85 if low else 125), "Action capture preserves icon detail")
			slot.raw.get_texture().get_image().save_png(output.path_join("gaze-layer-%s.png" % ("low" if low else "normal")))
		capture.shutdown("fixture_complete"); capture.free()
	photo.gallery.mode = 4; photo.gallery.focus = -1
	photo.gallery.set_process(true)
	controls.HeadDot.unseen.erase("right_hand")
	UiTheme.use("default")

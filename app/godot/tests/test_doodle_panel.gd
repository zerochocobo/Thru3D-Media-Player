extends SceneTree
## Run with the desktop renderer and -- --capture for the four-language previews.
const DoodlePanel := preload("res://scripts/toolbox/doodle_panel.gd")
const Quick := preload("res://scripts/music_quick_controls.gd")
const Layers := preload("res://scripts/menu_composition.gd")
const Visuals := preload("res://scripts/input_visuals.gd")
const Wrist := preload("res://scripts/toolbox/doodle_wrist.gd")
const LEFT := Transform3D(Basis.IDENTITY, Vector3(-.21,-.31,-.49))
const RIGHT := Transform3D(Basis.IDENTITY, Vector3(.21,-.31,-.49))
const Palette := preload("res://scripts/ui_theme.gd")
const I18n := preload("res://scripts/i18n.gd")
const HAND := "right_hand"
var panel: DoodlePanel
var viewport: SubViewport
var events := []
var errors := 0
var checks := 0
var images := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	errors += 1
	push_error(message)

func _item(target: int) -> Dictionary:
	for item in panel._buttons:
		if item.target == target: return item
	return {}

func _ray(target: int) -> Vector3:
	var item := _item(target)
	check(not item.is_empty(), "Missing button %d" % target)
	return item.node.global_position.normalized() if not item.is_empty() else Vector3.FORWARD

func _click(target: int, expected := []) -> void:
	events.clear()
	check(panel.press_pointer(HAND, Vector3.ZERO, _ray(target), true), "Missed %d" % target)
	check(events == ([] if expected.is_empty() else [expected]), "Unexpected %s for %d" % [events, target])

func _check_clearance(wrist: Transform3D) -> void:
	# Look through a raised thumb on the inside of the grip, towards the bottom row.
	var thumb := wrist.origin + Vector3(.065 if wrist.origin.x < 0 else -.065, .08, -.05)
	for eye in [Vector3.LEFT * .032, Vector3.RIGHT * .032]:
		check(panel.pointer_hit(eye, eye.direction_to(thumb)).is_empty(), "Thumb clears the palette from each eye")
	var backdrop: int = panel._backdrop.material_override.render_priority
	var done: MeshInstance3D = _item(DoodlePanel.FINISH).node
	var pen := Vector3(-wrist.origin.x, -.20, -.30)
	check(panel.pointer_hit(pen, pen.direction_to(done.global_position)).get("target") == DoodlePanel.FINISH,
		"Opposite hand can point at Done")
	check(backdrop > Visuals.MODEL_PRIORITY and done.material_override.render_priority > backdrop
		and done.get_child(0).render_priority > done.material_override.render_priority,
		"Eye-buffer palette and Done caption draw over input models")

func _shot(name: String) -> void:
	if "--capture" not in OS.get_cmdline_user_args(): return
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var folder := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("doodle-%s-%s.png" % [name, I18n.language])
	check(viewport.get_texture().get_image().save_png(path) == OK, "Could not save " + path)
	images += 1
	for button in panel._buttons:
		var label: Label3D = button.node.get_child(0)
		if not label.text.is_empty():
			check(label.get_aabb().size.x <= button.rect.size.x, "Caption too wide " + label.text)
	for label in panel._labels:
		check(label.get_aabb().size.x <= 1.14, "Status too wide " + label.text)

func _run() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(1440, 1060)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 30.
	viewport.add_child(camera)
	panel = DoodlePanel.new()
	viewport.add_child(panel)
	panel.action.connect(func(command: String, value: Variant): events.append([command, value]))
	var state := {"draft":true, "empty":false, "can_place":true, "can_move":true, "triangles":12200,
		"undo":true, "redo":false, "diameter":.012, "color":DoodlePanel.COLORS[0], "brush":"round"}
	panel.open(state)
	panel.tick(Transform3D.IDENTITY, .016)
	check(panel.visible and not panel.presented(), "No wrist must never put a fallback in front of the viewer")
	panel.tick(Transform3D.IDENTITY, .016, LEFT)
	check(panel.presented() and panel.global_position.x < -.18, "Palette on left wrist")
	check(not panel.press_pointer("left_hand", Vector3.ZERO, _ray(DoodlePanel.NEW), true), "Wrist hand cannot click its own panel")
	check(panel.blocked(), "Draft prompt owns clicks")
	_click(DoodlePanel.NEW)
	panel.request_close()
	check(panel.blocked(), "Cancel new preserves the resume choice")
	_click(DoodlePanel.RESUME, ["resume", null])
	check(not panel.blocked(), "Drawing allowed after resuming")
	_check_clearance(LEFT)
	for i in DoodlePanel.BRUSHES.size(): _click(DoodlePanel.BRUSH + i, ["brush", DoodlePanel.BRUSHES[i]])
	for i in DoodlePanel.COLORS.size(): _click(DoodlePanel.COLOR + i, ["color", DoodlePanel.COLORS[i]])
	for i in DoodlePanel.DIAMETERS.size(): _click(DoodlePanel.DIAMETER + i, ["diameter", DoodlePanel.DIAMETERS[i]])
	_click(DoodlePanel.UNDO, ["undo", null])
	_click(DoodlePanel.REDO)
	var original: Node = _item(DoodlePanel.BRUSH).node
	state.triangles += 100
	panel.sync(state)
	check(is_instance_valid(original) and original == _item(DoodlePanel.BRUSH).node, "Mesh updates preserve controls")
	check(panel.press_pointer(HAND, Vector3.ZERO, panel.to_global(Vector3(-.591, 0, 0)).normalized(), true) and events.is_empty(), "Palette margins eat clicks")
	check(not panel.press_pointer(HAND, Vector3.ZERO, Vector3.RIGHT, true), "The rest of the scene is drawable")
	state.redo = true
	panel.sync(state)
	_click(DoodlePanel.REDO, ["redo", null])
	_click(DoodlePanel.STRAIGHT, ["straight", null])
	_click(DoodlePanel.MIRROR, ["mirror", null])
	_click(DoodlePanel.PICK, ["pick", null])
	_click(DoodlePanel.MUSIC, ["music", null])
	_click(Quick.PLAY, ["music", null])
	original = _item(DoodlePanel.BRUSH).node
	state.music = {"audio_current":"song", "audio_title":"Moonlight", "audio_paused":false, "audio_active":true}
	panel.sync(state)
	check(is_instance_valid(original) and original == _item(DoodlePanel.BRUSH).node, "Track changes preserve the palette")
	check(panel._track.text == "Moonlight", "Music title on wrist")
	_click(Quick.PLAY, ["music_toggle", null])
	_click(DoodlePanel.NEW)
	check(panel.blocked(), "Confirm even when starting from the live drawing")
	_click(DoodlePanel.CONFIRM_NEW, ["new", null])
	_click(DoodlePanel.MOVE, ["move", null])
	state.moving = true
	panel.sync(state)
	state.flying = true
	panel.sync(state)
	check(not _item(DoodlePanel.CLOSE).is_empty(), "Flying keeps the exit visible")
	_click(DoodlePanel.RETURN, ["move", null])
	state.moving = false
	state.flying = false
	panel.sync(state)
	_click(DoodlePanel.ADJUST, ["adjust", null])
	state.adjusting = true
	panel.sync(state)
	_click(DoodlePanel.BRING, ["bring", null])
	_click(DoodlePanel.LARGER, ["larger", null])
	_click(DoodlePanel.SMALLER, ["smaller", null])
	_click(DoodlePanel.RESET_POSE, ["reset_pose", null])
	original = _item(DoodlePanel.BRING).node
	state.scale = 1.25
	panel._scale_next = 0
	panel.sync(state)
	check(panel._scale_label.text == "1.25×" and _item(DoodlePanel.BRING).node == original, "Two-hand resize updates only scale")
	_click(DoodlePanel.RETURN, ["adjust", null])
	state.adjusting = false
	panel.sync(state)
	_click(DoodlePanel.FINISH)
	check(panel.blocked(), "Finishing owns the stage")
	_click(DoodlePanel.PLACE, ["place", false])
	_click(DoodlePanel.SIMPLIFY)
	_click(DoodlePanel.SAVE, ["save", true])
	_click(DoodlePanel.EXPORT, ["export", true])
	state.busy = true
	panel.sync(state)
	_click(DoodlePanel.EXPORT)
	panel.request_close()
	check(panel.blocked() and events.is_empty(), "Cannot exit during a save")
	state.busy = false
	state.can_place = false
	panel.sync(state)
	check(_item(DoodlePanel.PLACE).is_empty(), "Cannot place in a restricted scene")
	_click(DoodlePanel.SAVE, ["save", true])
	_click(DoodlePanel.EXPORT, ["export", true])
	panel.request_close()
	check(not panel.blocked(), "Back to drawing")
	_click(DoodlePanel.SWAP, ["swap", null])
	panel.sync(state.merged({"wrist":"right_hand"}))
	check(not panel.presented(), "Swap cannot leave old wrist clickable")
	panel.tick(Transform3D.IDENTITY, .016, RIGHT)
	check(panel.presented() and panel.global_position.x > .18, "Right wrist after swap")
	_check_clearance(RIGHT)
	events.clear()
	check(panel.press_pointer("left_hand", Vector3.ZERO, _ray(DoodlePanel.SWAP), true) and events == [["swap", null]], "Left hand can swap back")
	panel.sync(state)
	panel.tick(Transform3D.IDENTITY, .016, LEFT)
	var before := panel.global_transform
	panel.update_pointer(HAND, Vector3.ZERO, _ray(DoodlePanel.UNDO), true)
	panel.tick(Transform3D.IDENTITY, .016, LEFT.translated(Vector3.RIGHT * .01))
	check(before == panel.global_transform, "Steady target while pointing")
	panel.tick(Transform3D.IDENTITY, .016)
	check(before == panel.global_transform and panel.presented(), "Brief wrist tracking loss holds position")
	panel.tick(Transform3D.IDENTITY, Wrist.LOST_SECONDS)
	check(before == panel.global_transform and not panel.presented(), "Tracking loss hides in place")
	check(panel.pointer_hit(Vector3.ZERO, _ray(DoodlePanel.UNDO)).is_empty(), "Hidden palette has no ray hit")
	panel.tick(Transform3D.IDENTITY, .016, LEFT)
	panel.tick(Transform3D.IDENTITY, .016, LEFT.translated(Vector3.DOWN * .3))
	check(not panel.presented(), "Lowering the wrist hides the panel")
	panel.tick(Transform3D.IDENTITY, .016, LEFT)
	panel.tick(Transform3D.IDENTITY, .016, LEFT, true)
	check(not panel.presented() and not panel._backdrop.visible, "Painting hides XR and eye-buffer panels")
	panel.tick(Transform3D.IDENTITY, Wrist.REVEAL_SECONDS + .01, LEFT)
	_click(DoodlePanel.CLOSE, ["close", null])
	panel.tick(null, .016)
	check(not panel.presented(), "Tracking loss does not displace the palette")
	panel.dismiss()

	var floating := state.merged({"floating":true,"stick_toggle":true,"draft":false},true)
	panel.open(floating)
	panel.tick(Transform3D.IDENTITY, .016)
	var anchor := panel.global_transform
	check(panel.presented() and anchor.origin.x < 0 and anchor.origin.z < 0, "One right controller has a left-of-centre palette")
	check(_item(DoodlePanel.SWAP).is_empty() and not _item(DoodlePanel.HIDE_PALETTE).is_empty(), "Replace wrist swap with a stick hint")
	var turned := Transform3D(Basis(Vector3.UP,.45),Vector3.RIGHT*.1)
	panel.tick(turned, .016)
	check(panel.global_transform == anchor, "Head movement does not drag the buttons under the ray")
	_click(DoodlePanel.HIDE_PALETTE)
	check(not panel.composition_visible() and panel.pointer_hit(Vector3.ZERO, _ray(DoodlePanel.UNDO)).is_empty(), "Tucked palette stops capturing rays")
	panel.toggle_floating(turned)
	check(panel.presented() and panel.global_position.is_equal_approx(turned * anchor.origin), "Stick recalls at the current view")
	var behind := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
	panel.toggle_floating(behind)
	check(panel.presented() and panel.global_position.is_equal_approx(behind * anchor.origin), "One click recalls an out-of-view palette")
	panel.open(floating.merged({"stick_toggle":false},true))
	panel.tick(Transform3D.IDENTITY, .016)
	check(_item(DoodlePanel.HIDE_PALETTE).is_empty(), "No unreachable stick shortcut on a simple profile")
	panel.tuck_floating()
	panel.tick(Transform3D.IDENTITY, 2., null, true)
	panel.tick(Transform3D.IDENTITY, .3)
	check(not panel.presented(), "Simple controller gets an uninterrupted drawing interval")
	panel.tick(Transform3D.IDENTITY, 1.)
	check(panel.presented(), "Simple controller can reach tools again without a stick")
	panel.dismiss()

	for locale in ["zh","zh_Hant","en","ja"]:
		I18n.use(locale)
		for theme in ["default","pearl"]:
			Palette.use(theme)
			panel.open(state)
			panel.tick(Transform3D.IDENTITY, .016, LEFT)
			camera.global_transform = panel.global_transform.orthonormalized().translated_local(Vector3.BACK * .55)
			await _shot(theme + "-draft")
			panel._activate(DoodlePanel.NEW)
			await _shot(theme + "-new")
			panel.request_close()
			panel._activate(DoodlePanel.RESUME)
			await _shot(theme + "-paint")
			var warning := "Could not save draft. Close again to discard changes."
			panel.set_status(warning)
			check(panel._labels.back().text == I18n.t(warning), "Full draft warning fits in " + locale)
			await _shot(theme + "-warning")
			panel.set_status("")
			panel._activate(DoodlePanel.FINISH)
			panel.sync(state.merged({"status":"Drawing is nearly full"}))
			await _shot(theme + "-restricted")
			panel.sync(state.merged({"can_place":true, "status":"Saved to Download/Thru3D/Drawings"}, true))
			panel._activate(DoodlePanel.SIMPLIFY)
			await _shot(theme + "-save")
			panel.request_close()
			panel.sync(state.merged({"adjusting":true}, true))
			await _shot(theme + "-adjust")
			panel.sync(state.merged({"moving":true}, true))
			await _shot(theme + "-walk")
			panel.sync(state.merged({"moving":true, "flying":true}, true))
			await _shot(theme + "-fly")
			panel.sync(state.merged({"mirror":true,"straight":true,"brush":"lightning","color":DoodlePanel.COLORS[1]}, true))
			await _shot(theme + "-guides")
			panel.sync(state.merged({"picking":true}, true))
			await _shot(theme + "-picker")
			for name in ["ribbon","stars","eraser","butterflies"]:
				panel.sync(state.merged({"brush":name, "can_move":false}, true))
				await _shot(theme + "-" + name)
			panel.open(floating)
			panel.tick(Transform3D.IDENTITY, .016)
			camera.global_transform = panel.global_transform.orthonormalized().translated_local(Vector3.BACK)
			await _shot(theme + "-solo")
			panel.sync(floating.merged({"adjusting":true}, true))
			await _shot(theme + "-solo-adjust")
			camera.global_transform = Transform3D.IDENTITY
			panel.dismiss()
	I18n.use("zh")
	Palette.use("default")
	for low_end in [false, true]:
		await _layers(camera, state, low_end)
	viewport.free()
	await process_frame
	print("Spatial drawing palette: %d checks, %d previews, %d errors" % [checks, images, errors])
	quit(1 if errors else 0)

func _layers(camera: Camera3D, state: Dictionary, low_end: bool) -> void:
	var origin := Node3D.new()
	viewport.add_child(origin)
	var layers := Layers.new()
	viewport.add_child(layers)
	layers.configure(origin, camera, null, [], low_end, true)
	layers.register_menu(panel)
	panel.open(state.merged({"draft":false,"wrist":"right_hand" if low_end else "left_hand"}, true))
	var wrist := RIGHT if low_end else LEFT
	panel.tick(Transform3D.IDENTITY, .016, wrist)
	await process_frame
	await process_frame
	layers.update()
	check(layers.active == panel and layers.snapshot().layers == 1, "One shared native quad for the wrist surface")
	var active := layers.slots.filter(func(slot): return slot.used and not slot.empty)
	if not active.is_empty():
		check(active[0].layer.layer_viewport == active[0].submit, "Wrist quad owns its submit viewport")
		check(active[0].hole.material_override.render_priority > Visuals.MODEL_PRIORITY, "XR palette clears overlapping hands and controllers")
		if "--capture" in OS.get_cmdline_user_args():
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			_check_pixels(active[0], low_end)
		var quad: Node3D = active[0].layer
		var location := quad.global_position
		var paints := layers.repaints
		panel.tick(Transform3D.IDENTITY, .016, wrist.translated(Vector3.LEFT * .07))
		layers.update()
		check(quad.global_position.distance_to(location) > .01 and layers.repaints == paints, "Wrist motion changes the quad pose without repainting")
	panel.tick(Transform3D.IDENTITY, .016, wrist, true)
	layers.update()
	check(layers.active == null and layers.snapshot().layers == 0, "Painting parks the quad")
	# The origin owns the quads, while Layers owns the viewports. Detach and
	# free both synchronously before the next simulated headset is created.
	layers.shutdown("end of test")
	for slot in layers.slots:
		slot.layer.layer_viewport = null
	origin.free()
	layers.free()
	panel.dismiss()

func _check_pixels(slot: Dictionary, low_end: bool) -> void:
	var raw: Image = slot.raw.get_texture().get_image()
	var submitted: Image = slot.submit.get_texture().get_image()
	check(raw.get_data() == submitted.get_data(), "Submit viewport preserves palette pixels")
	var path := ProjectSettings.globalize_path("res://../../build/toolbox/doodle-quad-" + ("low" if low_end else "high") + ".png")
	check(raw.save_png(path) == OK, "Saved forced composition capture")
	images += 1
	var size: Vector2 = slot.layer.quad_size
	var pixels := Vector2(raw.get_size())
	var density := pixels.x / size.x
	check(density >= (3000. if low_end else 4400.), "Crisp wrist layer at %.1f px/m" % density)
	check(slot.hole.material_override.shader == Layers.OVERLAY_HOLE_SHADER, "Wrist stays readable over opaque scenes")
	for i in [1, 3, 5]:
		var target: int = DoodlePanel.COLOR + i
		var center: Vector3 = _item(target).node.global_position
		var local: Vector3 = slot.layer.to_local(center)
		var uv := Vector2(.5 + local.x / size.x, .5 - local.y / size.y)
		var pixel := Vector2i(uv * pixels)
		var color := raw.get_pixelv(pixel)
		var swatch: Color = DoodlePanel.COLORS[i]
		var dist := Vector3(color.r - swatch.r, color.g - swatch.g, color.b - swatch.b).length()
		check(color.a > .98 and dist < .04, "Captured swatch %d at %s has color %s" % [i, pixel, color])
		var hit := panel.pointer_hit(Vector3.ZERO, center.normalized())
		check(hit.get("target") == target, "Captured swatch and hit target coincide")
	print("Wrist quad ", raw.get_size(), " · ", size, " m · ", roundi(density), " px/m")

extends SceneTree
## Tapping the sides of a page turns it, the middle opens the controls, and every way of turning
## follows a right-to-left book. Ordinary photos keep the controls on any tap unless asked otherwise.
const Controls := preload("res://scripts/photo_magazine_controls.gd")
const PhotoMenu := preload("res://scripts/photo_menu.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo-tap-turn"
var entries: Array[Dictionary] = []
var app: Node3D
var photo: Node3D

class Harness extends "res://scripts/main.gd":
	var rays := {}
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _controller_allowed(_hand: String) -> bool: return true

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func settle() -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while photo.snapshot().loading and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	app._background_app_paused = false
	photo.finish_transition()
	if photo.gallery.mode == 1: photo.gallery._process(1.0) # the side cards follow the new middle
	check(not photo.snapshot().loading and photo.error.is_empty(), "Page is presented")

## [archive] stands for the pages of a PDF or an archive: the same pictures, read as a book.
func open(layout: int, archive: bool, rtl: bool, at: int = 2) -> void:
	idle()
	photo.close_image(); photo.auto_depth = false; photo.spatial_preferred = false
	photo.set_layout_mode(0)
	photo.open_image(entries[at].uri, entries[at].title, entries); await settle()
	photo.archive_mode = archive
	photo.set_projection(0); photo.set_stereo_layout(0); photo.set_screen_curve(0); photo.set_hand_scale(1.0)
	photo.set_flat_world_pose(app.xr_camera.global_transform * Transform3D(Basis.IDENTITY, Vector3(0, 0, -3)))
	photo.magazine.right_to_left = rtl
	photo.set_layout_mode(layout); await settle()
	idle()

func idle() -> void:
	app.rays.clear(); app._grab.clear(); app.interface_move.cancel(); app.photo_hands.cancel()
	app._controller_consumed.clear(); app._inspect_blocked.clear()
	for menu in [app.photo_menu, app.recent_menu, app.music_menu]: menu.dismiss()

## A point of the picture as it is really drawn, [across] and [up] in shares of what the viewer sees.
func spot(across: float, up: float = 0.0) -> Vector3:
	var turned := deg_to_rad(photo.screen_rotation)
	var size: Vector2 = photo._flat.size
	var seen := Vector2(absf(cos(turned)) * size.x + absf(sin(turned)) * size.y, absf(sin(turned)) * size.x + absf(cos(turned)) * size.y)
	return photo.panel.to_global(photo.surface_point(Vector3(across * seen.x, up * seen.y, 0).rotated(Vector3.FORWARD, -turned)))

func aim(point: Vector3, hand: String = "right_hand") -> void:
	var origin: Vector3 = app.xr_camera.global_position + Vector3(0.12, -0.2, -0.1)
	app.rays[hand] = [origin, (point - origin).normalized()]

func trigger(point: Vector3, hand: String = "right_hand") -> void:
	aim(point, hand)
	app._on_controller_button("trigger_click", hand)
	app._on_controller_release("trigger_click", hand)

func pinch(point: Vector3, hand: String = "right_hand", slide: float = 0.0, release_at: Variant = null) -> void:
	aim(point, hand)
	var pointer: RefCounted = app.hand_pointers[hand]
	var source: String = pointer.source
	pointer.source = "hand"; pointer.ray = app.rays[hand]; pointer.down = true
	var at := Vector3(0.1, 1.3, -0.4)
	app._dispatch_hand_input({hand:{"source":"hand", "pressed":true, "down":true, "tracked":true, "position":at}})
	if release_at != null: aim(release_at, hand)
	pointer.down = false
	app._dispatch_hand_input({hand:{"source":"hand", "released":true, "down":false, "tracked":true, "position":at + Vector3(slide, 0, 0)}})
	pointer.source = source

## Taps once and reports the page it leads to, with the controls it may have opened: [index, menu].
func result(input: String, across: float, hand: String = "right_hand") -> Array:
	if input == "pinch": pinch(spot(across), hand)
	else: trigger(spot(across), hand)
	var shown: bool = app.photo_menu.visible
	await settle()
	var landed: int = photo.index
	idle()
	return [landed, shown]

func page_checks() -> void:
	for layout in [0, 4]:
		for rtl in [false, true]:
			for input in ["pinch", "trigger"]:
				var name := "%s %s layout %d" % [input, "right-to-left" if rtl else "left-to-right", layout]
				# Magazine pages after the cover come in pairs: 1-2, 3-4.
				var at := 2 if layout == 0 else 3
				var step := 1 if layout == 0 else 2
				await open(layout, layout == 0, rtl, at)
				var from: int = photo.index
				var got: Array = await result(input, 0.35)
				check(got == [from + (-step if rtl else step), false], "%s: the right side turns, got %s from %d" % [name, got, from])
				await open(layout, layout == 0, rtl, at)
				got = await result(input, -0.35, "left_hand")
				check(got == [from + (step if rtl else -step), false], "%s: the left side turns, got %s from %d" % [name, got, from])
				got = await result(input, 0.0)
				check(got[1] and got[0] == photo.index, "%s: the middle opens the controls" % name)
				for across in [-0.17, 0.17]:
					var held: int = photo.index
					got = await result(input, across)
					check(got == [held, true], "%s: %s still belongs to the middle" % [name, across])
				for across in [-0.23, 0.23]:
					await open(layout, layout == 0, rtl, at)
					got = await result(input, across)
					check(got[0] != from and not got[1], "%s: %s already turns" % [name, across])

func shape_checks() -> void:
	# The sides are the ones the viewer sees, on a bent, turned, enlarged or moved page.
	for curve in [0.0, 60.0, 150.0]:
		for turned in [0.0, 90.0, 180.0, 270.0, 33.0]:
			for zoom in [1.0, 1.8]:
				await open(0, true, false)
				photo.set_hand_scale(zoom); photo.set_screen_curve(curve)
				photo.set_screen_rotation(turned)
				for across in [-0.48, -0.21, -0.19, 0.0, 0.19, 0.21, 0.48]:
					# An oblique outline has corners at its far ends, so stay on its middle line.
					if turned == 33.0 and absf(across) > 0.3: continue
					aim(spot(across))
					var ray: Array = app.rays.right_hand
					var side: int = photo.tap_side(ray[0], ray[1])
					check(side == (0 if absf(across) < 0.2 else int(signf(across))), "Curve %s turned %s zoom %s: %s reads as %d" % [curve, turned, zoom, across, side])
				aim(spot(0.0, 0.0) + Vector3(0, 60, 0))
				check(photo.tap_side(app.rays.right_hand[0], app.rays.right_hand[1]) == 0, "Beside the picture is no side of it")
	await open(0, true, false)
	photo.set_flat_world_pose(Transform3D(Basis(Vector3.UP, 1.1), app.xr_camera.global_position + Vector3(-2.4, 0.3, -1.2)))
	check(await result("trigger", 0.4) == [3, false] and await result("trigger", -0.4) == [2, false], "A page moved aside keeps its own sides")

func ordinary_checks() -> void:
	for layout in [0, 1]:
		for input in ["pinch", "trigger"]:
			await open(layout, false, true)
			for across in [-0.35, 0.0, 0.35]:
				check(await result(input, across) == [2, true], "Ordinary photo, %s layout %d: a tap at %s opens the controls" % [input, layout, across])
	check(not photo.tap_turns, "Switching by tapping is off by default")
	app._on_photo_adjustment("photo_tap_turns", true)
	var saved := ConfigFile.new()
	check(saved.load(app.settings_path) == OK and saved.get_value("photo", "tap_turns") == true, "The choice is saved")
	for input in ["pinch", "trigger"]:
		await open(0, false, true)
		check(await result(input, 0.35) == [3, false] and await result(input, -0.35) == [2, false], "Asked for, an ordinary photo switches by its sides; a book's direction does not reach it: " + input)
		check(await result(input, 0.0) == [2, true], "The middle still opens the controls: " + input)
	var fresh: Node3D = load("res://scripts/photo_display.gd").new()
	fresh.restore_view_settings(saved)
	check(fresh.tap_turns, "The choice survives a restart")
	saved.set_value("photo", "tap_turns", "yes"); fresh.restore_view_settings(saved)
	check(not fresh.tap_turns, "A damaged value falls back to off")
	fresh.free()
	app._on_photo_adjustment("photo_tap_turns", "yes")
	check(photo.tap_turns, "Only a switch value changes the choice")
	# Walls and surrounding pictures have their own taps.
	await open(2, false, false); photo.gallery._process(0.01)
	aim(photo.panel.global_position)
	check(photo.tap_side(app.rays.right_hand[0], app.rays.right_hand[1]) == 0, "A photo wall is not a page")
	await open(0, false, false)
	photo.set_projection(Geometry.Geometry.EQUIRECT_360)
	aim(app.xr_camera.global_position + Vector3(1, 0, -1))
	check(photo.tap_side(app.rays.right_hand[0], app.rays.right_hand[1]) == 0, "A panorama is not a page")
	photo.set_projection(0)
	app._on_photo_adjustment("photo_tap_turns", false)
	await open(0, false, false)
	check(await result("trigger", 0.35) == [2, true], "Turned off, a tap opens the controls again")

func gesture_checks() -> void:
	await open(0, true, false)
	pinch(spot(0.35), "right_hand", 0.0, spot(-0.35)); await settle()
	check(photo.index == 3, "A tap counts where the pinch closed, not where the ray went after it")
	await open(0, true, false)
	aim(spot(0.35)); app._on_controller_button("trigger_click", "right_hand")
	aim(spot(0.0)); app._update_grab()
	app._on_controller_release("trigger_click", "right_hand"); await settle()
	check(photo.index == 2 and not app.photo_menu.visible, "Dragging the picture with the trigger turns nothing")
	await open(0, true, false)
	app.photo_menu.toggle()
	trigger(spot(0.35)); await settle()
	check(photo.index == 2 and not app.photo_menu.visible, "A tap beside open controls only closes them")
	await open(0, true, false)
	photo.toggle_inspect(); aim(spot(0.35))
	check(photo.tap_side(app.rays.right_hand[0], app.rays.right_hand[1]) == 0, "The magnifier keeps its own tap")
	photo.close_inspect()
	await open(0, true, false)
	app.controller_bindings.pinch_hand = "right_hand"
	pinch(spot(0.35), "left_hand"); await settle()
	check(photo.index == 2, "The hand the user keeps off pictures turns nothing")
	app.controller_bindings.pinch_hand = "both"
	# Two quick taps: the second lands while the first page is still on its way.
	await open(0, true, false, 1)
	var point := spot(0.35)
	trigger(point); trigger(point)
	check(photo.pending_index == 3 and not app.photo_menu.visible, "A second tap during loading turns once more, got %d" % photo.pending_index)
	await settle()
	check(photo.index == 3, "Both turns arrive")
	# A spread has a first and a last page; there the side neither turns nor opens the controls.
	await open(4, false, false, 0)
	check(await result("trigger", -0.35) == [0, false], "Nothing lies before the cover")
	photo.select_image(5); await settle()
	check(await result("pinch", 0.35) == [5, false], "Nothing lies after the last page")
	# One picture alone has nothing to turn to.
	var all: Array = photo.queue.duplicate()
	await open(0, true, false)
	photo.queue.assign([all[2]]); photo.index = 0
	trigger(spot(0.35))
	check(app.photo_menu.visible, "A single page opens the controls anywhere")
	idle(); photo.queue.assign(all); photo.index = 2

func controls_button(target: int) -> Dictionary:
	for item in app.photo_magazine_controls._buttons:
		if item.target == target: return item
	return {}

func bar_button(target: int) -> Dictionary:
	for item in app.photo_menu._buttons:
		if item.target == target: return item
	return {}

func key(code: int) -> void:
	var event := InputEventKey.new(); event.keycode = code; event.pressed = true
	app._unhandled_key_input(event)

func direction_checks() -> void:
	var controls: Node3D = app.photo_magazine_controls
	for book in [[0, true], [4, true], [4, false], [0, false], [1, false]]:
		for rtl in [false, true]:
			var layout: int = book[0]
			var at := 3 if layout == 4 else 2
			var reversed: bool = rtl and (book[1] or layout == 4)
			var name := "Layout %d%s, %s" % [layout, " pages" if book[1] else "", "right-to-left" if rtl else "left-to-right"]
			var forward: int = -1 if reversed else 1 # the side the next page lies on
			await open(layout, book[1], rtl, at)
			var from: int = photo.index
			pinch(spot(0.0), "right_hand", -0.1 * forward)
			check(photo._transition_direction == forward, name + ": the next page slides in from its own side")
			await settle()
			check(photo.index > from, name + ": pulling the page away from the next side turns forward")
			pinch(spot(0.0), "left_hand", 0.1 * forward); await settle()
			check(photo.index == from, name + ": pulling it the other way returns")
			var click := "stick_right" if forward > 0 else "stick_left"
			check(app._reverse_photo_stick() == reversed, name + ": the stick follows the same direction (%s)" % click)
			key(KEY_RIGHT if forward > 0 else KEY_LEFT); await settle()
			check(photo.index > from, name + ": the arrow key toward the next page turns forward")
			key(KEY_LEFT if forward > 0 else KEY_RIGHT); await settle()
			check(photo.index == from, name + ": the other arrow key returns")
			aim(spot(0.0))
			controls.dismiss(); controls._entered_ms = -1; controls._last_near_ms = -1
			var now := Time.get_ticks_msec()
			controls.sync(now - Controls.ENTER_MS); controls.sync(now)
			var next := controls_button(Controls.NEXT_IMAGE)
			var previous := controls_button(Controls.PREVIOUS_IMAGE)
			check(signf(next.rect.get_center().x - previous.rect.get_center().x) == forward, name + ": the button under the picture stands on the page's side")
			aim(next.node.global_position); controls.sync()
			app._on_controller_button("trigger_click", "right_hand"); app._on_controller_release("trigger_click", "right_hand"); await settle()
			check(photo.index > from, name + ": that button turns forward")
			idle()
			app.photo_menu.toggle(); app.photo_menu.refresh()
			next = bar_button(PhotoMenu.PHOTO_NEXT); previous = bar_button(PhotoMenu.PHOTO_PREVIOUS)
			check(signf(next.node.position.x - previous.node.position.x) == forward, name + ": the bar keeps the same sides")
			var before: int = photo.index
			app.photo_menu._activate(PhotoMenu.PHOTO_PREVIOUS); await settle()
			check(photo.index < before, name + ": Previous on the bar goes back")
			idle()
	# The open bar moves its buttons as soon as the direction changes.
	await open(4, false, false, 3)
	app.photo_menu.toggle(); app.photo_menu.refresh()
	photo.magazine.right_to_left = true; app.photo_menu.refresh_values()
	check(bar_button(PhotoMenu.PHOTO_NEXT).node.position.x < bar_button(PhotoMenu.PHOTO_PREVIOUS).node.position.x, "An open bar follows a new direction")
	photo.magazine.right_to_left = false; idle()

func setting_checks() -> void:
	await open(0, false, false)
	app.photo_menu.toggle()
	app.photo_menu.section = 1; app.photo_menu._expanded_photo_group = PhotoMenu.PHOTO_BROWSE_GROUP; app.photo_menu.refresh()
	check(not bar_button(PhotoMenu.PHOTO_TAP_TURNS).is_empty(), "Photo browsing offers the switch")
	for wanted in [true, false]:
		app.photo_menu._activate(PhotoMenu.PHOTO_TAP_TURNS)
		check(photo.tap_turns == wanted and app.photo_menu.section == 1, "The switch works in place")
	idle()

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	for index in 6:
		var pixels := Image.create(240, 160, false, Image.FORMAT_RGBA8)
		pixels.fill(Color(0.1, 0.3 + index * 0.07, 0.65))
		var path := ProjectSettings.globalize_path(folder.path_join("%d.png" % index)); pixels.save_png(path)
		entries.append({"uri": "file://" + path, "title": "%d.png" % index, "kind": "image"})
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "wireframe")
	config.set_value("ui", "layout", "modern" if OS.get_cmdline_user_args().has("modern") else "classic")
	app = Harness.new()
	app.settings_path = folder.path_join("settings.cfg")
	check(config.save(app.settings_path) == OK, "Isolate the stationary photo scene")
	root.add_child(app)
	photo = app.photo
	app.set_process(false); photo.gallery.set_process(false); photo.history_enabled = false
	app.display.preview = false; app.photo_active = true; app.player_menu = app.photo_menu
	app.photo_magazine_controls.set_process(false)
	await page_checks(); await shape_checks(); await ordinary_checks()
	await gesture_checks(); await direction_checks(); await setting_checks()
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Photo tap turns: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

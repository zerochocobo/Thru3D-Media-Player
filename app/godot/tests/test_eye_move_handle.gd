extends SceneTree
## The dot under the open panel while the eyes point (eye_move_handle.gd): it sits under everything
## the menu draws, the eyes take it, a pinch on it moves the panel with the hand's ray as a grip
## does, and opening the pinch ends the move. Controllers and hands that point themselves see none.
const Menu := preload("res://scripts/ray_menu.gd")
const Handle := preload("res://scripts/eye_move_handle.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const Chinese := preload("res://scripts/chinese_input.gd")
const EYE := Vector3(0, 1.6, 0)
var checks := 0
var failures: Array[String] = []

class App extends "res://scripts/main.gd":
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var aim: Array = [Vector3(0, 1.6, 0), Vector3.FORWARD]
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _head_pose() -> Variant: return head
	func _ray(hand: String) -> Variant:
		_head_rays[hand] = true
		return aim

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func toward(point: Vector3) -> Array: return [EYE, (point - EYE).normalized()]

## An open book has no panel: the dot is under its pages and carries it, for every pointer with no grip.
func books(app: App) -> void:
	app._late.need("book")
	var book: Node3D = app.book
	var dot: Node3D = app.eye_move_handle
	app.recent_menu.visible = false; app.hand_pointers["right_hand"].down = false
	book.active = true; book.visible = true; book.count = 10; book.page = 2; book._arrive = 0.4
	book.head_provider = func(): return app.head
	var ground := {"y": -5.0}
	book.floor_provider = func(): return ground.y
	app.aim = [EYE, Vector3.RIGHT]
	book.recenter()
	app._update_eye_move_handle()
	check(not dot.visible, "A book still on its way has no dot")
	book._arrive = 1.0; book.recenter()
	for single in [false, true]:
		book.single = single; book._layout()
		for size in book.SIZES.size():
			for reach in book.REACHES.size():
				book.size_step = size; book.reach_step = reach; book._layout(); book._place()
				app._update_eye_move_handle()
				check(dot.visible and dot.menu == book and is_zero_approx(dot.local.x), "Its dot is under the middle of what is read (single %s, size %d, reach %d)" % [single, size, reach])
				var edge: Vector3 = book.model.to_global(Vector3(0, -book.model.page_size.y * 0.5 - 0.012, 0)); edge.x = dot.global_position.x
				var apart := rad_to_deg((edge - EYE).angle_to(dot.global_position - EYE))
				check(apart > Handle.KEEP_DEGREES and apart < 4.0, "clear of a pinch on the page, and near it (%.2f degrees, size %d, reach %d)" % [apart, size, reach])
				check(book.model.hit(EYE, (dot.global_position - EYE).normalized()).is_empty(), "off the pages")
	book.single = false; book.size_step = book.DEFAULT_SIZE; book.reach_step = book.DEFAULT_REACH; book._layout(); book._place()
	# Low over the floor, it comes nearer rather than below the boards.
	var free: Vector3 = book.to_global(book.move_dot_point())
	ground.y = free.y + 0.05
	var lifted: Vector3 = book.to_global(book.move_dot_point())
	check(is_equal_approx(lifted.y, ground.y + book.DOT_FLOOR) and rad_to_deg((lifted - EYE).angle_to(free - EYE)) < 0.05, "Over a floor the dot stays above it, seen at the same place")
	ground.y = -5.0
	app._update_eye_move_handle()
	# A page takes its pinch as before; the ring has the view to itself.
	app.aim = toward(book.model.to_global(Vector3(0.2, -0.27, 0)))
	app._update_eye_move_handle()
	check(not dot.hovered("right_hand") and not app._eye_handle_press("right_hand"), "The last line of a page is not the dot's")
	book.bar.open(); app._update_eye_move_handle()
	check(not dot.visible, "With the ring open there is no dot")
	book.bar.dismiss(); app._update_eye_move_handle()
	# Pinched by a hand, the eyes or the mouse, it carries the book.
	var turned: int = book.page
	for source in ["eyes", "hand", "mouse"]:
		app.gaze_pinch._gaze_reported = source == "eyes"
		app.gaze_pinch._driving = {"left_hand": true, "right_hand": true} if source == "eyes" else {}
		app.hand_pointers["right_hand"].source = "hand" if source == "hand" else "none"
		app.mouse_pointer.owning = source == "mouse"
		book.recenter(); app.aim = [EYE, Vector3.RIGHT]; app._update_eye_move_handle()
		check(dot.visible and dot.menu == book, "The dot is there: " + source)
		app.aim = toward(dot.global_position); app._update_eye_move_handle()
		check(app._gaze_lands("right_hand", app.aim), "The eyes land on it")
		var before: Transform3D = book.global_transform
		app._book_trigger = {"left_hand": true}
		if source == "mouse":
			app._external_press = true
			check(app._eye_handle_press("right_hand"), "The mouse takes it")
			app._external_press = false
		else:
			app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
			app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
		check(app.interface_move.capture.get("eye_handle", false) and app.interface_move.capture.targets[0].node == book, "It holds the book: " + source)
		check(app._book_trigger.is_empty() and not book.bar.visible, "and neither turns a page nor calls the ring")
		var swung: Vector3 = (app.aim[1] as Vector3).rotated(Vector3.UP, deg_to_rad(-25)).rotated(Vector3.RIGHT, deg_to_rad(8))
		for step in 10:
			app.aim = [EYE, (app.aim[1] as Vector3).slerp(swung, (step + 1) / 10.0).normalized()]
			app.hand_pointers["right_hand"].ray = app.aim
			app._update_interface_move(); app._update_eye_move_handle(); app._book_tick(0.011)
		check(book.global_position.x > before.origin.x + 0.8 and dot.held, "The book follows: %s (%s -> %s)" % [source, before.origin, book.global_position])
		check(dot.global_position.distance_to(book.to_global(dot.local)) < 0.001 and rad_to_deg((dot.global_position - EYE).angle_to(app.aim[1])) < 1.0, "its dot under the ray")
		check(absf(book.global_basis.x.normalized().y) < 0.001 and book.page == turned and book._turn.is_empty(), "upright, on the same page")
		check(is_equal_approx(book.global_position.distance_to(EYE), before.origin.distance_to(EYE)), "as far away as it was")
		app.hand_pointers["right_hand"].down = false
		if source == "mouse": app._on_pointer_release("trigger_click", "right_hand")
		app._update_eye_move_handle()
		check(app.interface_move.capture.is_empty() and book._carried is Transform3D, "Let go, it stays there: " + source)
		var kept: Transform3D = book.global_transform
		book._place()
		check(book.global_transform.is_equal_approx(kept), "also when it is placed again")
	app.mouse_pointer.owning = false; app.hand_pointers["right_hand"].source = "none"
	app.gaze_pinch._gaze_reported = true; app.gaze_pinch._driving = {"left_hand": true, "right_hand": true}
	# Put away by something else while held.
	app.aim = [EYE, Vector3.RIGHT]; app._update_eye_move_handle()
	app.aim = toward(dot.global_position); app._update_eye_move_handle()
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	book.active = false; book.visible = false
	app._update_eye_move_handle()
	check(app.interface_move.capture.is_empty() and not dot.visible, "A book put away takes its dot along")
	app.hand_pointers["right_hand"].down = false
	# A controller carries it by its grip and sees none.
	book.active = true; book.visible = true
	app.gaze_pinch._driving = {}; app.gaze_pinch._gaze_reported = false; app._update_eye_move_handle()
	check(not dot.visible, "A controller sees no dot under a book")
	app.gaze_pinch._driving = {"left_hand": true, "right_hand": true}; app.gaze_pinch._gaze_reported = true
	book.active = false; book.visible = false; book._carried = null; app._book_trigger.clear()

func run() -> void:
	# The handle by itself.
	var menu: Node3D = Menu.new()
	root.add_child(menu)
	menu.position = Vector3(0, 1.6, -1.5)
	menu._button(1, "A", Vector2(0, 0), Vector2(0.1, 0.06))
	menu._button(2, "Low", Vector2(0.2, -0.4), Vector2(0.1, 0.06))
	await process_frame
	menu.visible = true
	var rest: Variant = Handle.rest_point(menu)
	var backdrop: MeshInstance3D = menu._backdrop
	var floor_y: float = minf(backdrop.position.y - backdrop.mesh.size.y / 2, -0.43)
	check(rest != null and is_equal_approx(rest.y, floor_y - Handle.GAP), "The dot rests under the lowest thing the menu draws (%s, floor %s)" % [rest, floor_y])
	check(rest != null and is_equal_approx(rest.x, backdrop.position.x), "under the middle of the panel")
	var handle: Node3D = Handle.new()
	root.add_child(handle)
	var world: Vector3 = menu.to_global(rest)
	handle.place(menu, {"left_hand": toward(world), "right_hand": toward(world)}, EYE, false)
	check(handle.visible and handle.hovered("right_hand") and handle.hovered("left_hand"), "The eyes on the dot take it for both hands: either may pinch")
	handle.place(menu, {"right_hand": toward(world + Vector3(0.05, 0, 0))}, EYE, false)
	check(handle.hovered("right_hand"), "and keep it 1.9 degrees off")
	handle.place(menu, {"right_hand": toward(world + Vector3(0.08, 0, 0))}, EYE, false)
	check(not handle.hovered("right_hand") and handle.visible, "3 degrees off lets go; the dot stays")
	handle.place(menu, {"right_hand": toward(world + Vector3(0.05, 0, 0))}, EYE, false)
	check(not handle.hovered("right_hand"), "1.9 degrees does not take it afresh")
	handle.place(null, {}, EYE, false)
	check(not handle.visible, "No menu, no dot")
	menu.queue_free(); handle.queue_free()

	# In the player.
	var app := App.new(); app.settings_path = "user://eye_move_handle_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	if app.input_visuals: app.input_visuals.free(); app.input_visuals = null
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, EYE)
	var library: Node3D = app.recent_menu
	library.visible = true; library.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2)); library.refresh()
	await process_frame
	app._update_eye_move_handle()
	check(not app.eye_move_handle.visible, "A controller has its grip and gets no dot")
	# A bare hand pointing by itself has no grip either: the dot is its way to move the panel.
	app.hand_pointers["right_hand"].source = "hand"
	app.aim = [EYE, Vector3.RIGHT]
	app._update_eye_move_handle()
	check(app.eye_move_handle.visible and app.eye_move_handle.menu == library, "A bare hand with its own ray gets the dot")
	app.aim = toward(app.eye_move_handle.global_position)
	app._update_eye_move_handle()
	var own_before: Vector3 = library.global_position
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	check(app.interface_move.capture.get("eye_handle", false), "and its pinch on the dot holds the panel")
	app.aim = [EYE, (app.aim[1] as Vector3).rotated(Vector3.UP, deg_to_rad(-15)).normalized()]
	app.hand_pointers["right_hand"].ray = app.aim
	app._update_interface_move(); app._update_eye_move_handle()
	check(library.global_position.x > own_before.x + 0.2, "which follows the hand's ray")
	app.hand_pointers["right_hand"].down = false
	app._update_eye_move_handle()
	check(app.interface_move.capture.is_empty(), "to the pinch's end")
	# Hands locked out (the browser's hand lock): nothing could take the dot, so none is shown.
	app.hand_lock.release_guards["right_hand"] = true
	app._update_eye_move_handle()
	check(app.hand_lock.blocked("right_hand") and not app.eye_move_handle.visible, "Locked hands get no dot (blocked %s)" % app.hand_lock.blocked("right_hand"))
	app.hand_lock.release_guards.clear()
	app._update_eye_move_handle()
	check(app.eye_move_handle.visible, "and it is back when they are unlocked")
	app.hand_pointers["right_hand"].source = "none"
	library.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2)); library.refresh()
	await process_frame
	app.gaze_pinch.state = Gaze.ON; app.gaze_pinch._gaze_reported = true
	app.gaze_pinch._driving = {"left_hand": true, "right_hand": true}
	app.gaze_pinch._minute = Gaze._fresh_minute()
	app.aim = [EYE, Vector3.RIGHT]
	app._update_eye_move_handle()
	var dot: Node3D = app.eye_move_handle
	check(dot.visible and dot.menu == library, "With the eyes pointing the open library has its dot")
	var lowest := INF
	for button in library._buttons:
		if button.node.is_visible_in_tree(): lowest = minf(lowest, button.node.global_position.y - button.rect.size.y / 2)
	check(dot.global_position.y < lowest, "below every button (%s under %s)" % [dot.global_position.y, lowest])
	check(not app._eye_handle_press("right_hand"), "A pinch with the eyes elsewhere does not move it")
	app.aim = toward(dot.global_position)
	app._update_eye_move_handle()
	check(dot.hovered("right_hand"), "The eyes on the dot light it")
	var before: Vector3 = library.global_position
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	check(app.interface_move.capture.get("eye_handle", false) and app.interface_move.capture.hand == "right_hand", "A pinch on it takes hold of the panel")
	var turned: Vector3 = (app.aim[1] as Vector3).rotated(Vector3.UP, deg_to_rad(-20))
	for step in 10:
		app.aim = [EYE, (app.aim[1] as Vector3).slerp(turned, (step + 1) / 10.0).normalized()]
		app.hand_pointers["right_hand"].ray = app.aim
		app._update_interface_move(); app._update_eye_move_handle()
	check(library.global_position.x > before.x + 0.3, "The panel follows the hand's ray (%s -> %s)" % [before, library.global_position])
	check(dot.visible and dot.held and dot.global_position.distance_to(library.to_global(dot.local)) < 0.001, "and the dot goes with it")
	check(absf(rad_to_deg((dot.global_position - EYE).angle_to(app.aim[1]))) < 1.0, "staying under the ray")
	app.hand_pointers["right_hand"].down = false
	app._update_eye_move_handle()
	check(app.interface_move.capture.is_empty() and not dot.held, "Opening the pinch ends the move")
	var after: Vector3 = library.global_position
	app._update_interface_move()
	check(library.global_position.is_equal_approx(after), "and the panel stays")
	# A modal keyboard takes the same dot from the library. Dragging does not move the page.
	Chinese.open(app, "test", Callable(), func(): return true)
	var keyboard := Chinese.popup
	app._update_eye_move_handle()
	check(dot.visible and dot.menu == keyboard and dot.local.y < -.39, "The keyboard without a system switch gets its own dot")
	app.aim = toward(dot.global_position)
	app._update_eye_move_handle()
	var start := keyboard.global_position
	var pinch := {"pressed":true, "down":true, "source":"hand", "position":EYE + Vector3.FORWARD * .3}
	app._dispatch_hand_input({"right_hand":pinch})
	app.aim = [EYE, (app.aim[1] as Vector3).rotated(Vector3.UP, -.2)]
	app._update_eye_move_handle()
	check(dot.held and keyboard.global_position.distance_to(start) > .1, "A gaze pinch moves the keyboard")
	check(library.global_position.is_equal_approx(after) and app.interface_move.capture.is_empty(), "The library behind it stays put")
	app._dispatch_hand_input({"right_hand":{"released":true}})
	app._update_eye_move_handle()
	var position := keyboard.global_transform
	check(not dot.held and not keyboard.has_pointer_capture(), "Releasing the pinch leaves the keyboard in place")
	Chinese.close()
	check(not dot.visible, "Closing the keyboard immediately clears its dot")
	Chinese.open(app, "test", Callable(), func(): return true)
	check(keyboard.global_transform.is_equal_approx(position), "The keyboard remembers its placement when reopened")
	Chinese.close()
	app._update_eye_move_handle()
	check(dot.visible and dot.menu == library, "The library gets the dot back")
	# The clock pill above the dot: the eyes passing over it do not open Restart and Quit; a pinch does.
	var actions: Node = library.app_actions
	var clock := {"now": 1000}
	actions.now_provider = func(): return clock.now
	var pill: Node3D
	for button in library._buttons:
		if button.target == actions.STATUS: pill = button.node
	check(pill != null, "The library has its clock pill")
	if pill != null:
		var front: Vector3 = pill.global_position + library.global_basis.z * 0.3
		library.head_pointers["right_hand"] = true; library.eye_pointers["right_hand"] = true
		library.update_pointer("right_hand", front, -library.global_basis.z, true)
		clock.now += 600; library.update_pointer("right_hand", front, -library.global_basis.z, true)
		check(not actions.expanded, "The eyes resting on the clock do not open it")
		check(library.press_pointer("right_hand", front, -library.global_basis.z, true) and actions.expanded, "A pinch on it does")
		library.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
		library.press_pointer("right_hand", front, -library.global_basis.z, true); library.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
		check(not actions.expanded, "and another closes it")
		library.eye_pointers["right_hand"] = false; library.head_pointers["right_hand"] = false
		library.update_pointer("right_hand", front + Vector3(5, 0, 0), -library.global_basis.z, true)
		library.update_pointer("right_hand", front, -library.global_basis.z, true)
		clock.now += 600; library.update_pointer("right_hand", front, -library.global_basis.z, true)
		check(actions.expanded, "A controller's hover opens it as before")
	# Reading: with the eyes pointing a palm sweep (or a turn of the head) turns no page.
	if app.book:
		library.visible = false
		app.book.active = true; app.book.turns["palm"] = true
		check(not app._book_waving(), "No palm waves over a book while the eyes point")
		app.gaze_pinch._gaze_reported = false
		check(app._book_waving(), "With hands that point themselves the wave is as before")
		app.gaze_pinch._gaze_reported = true
		app.book.active = false; library.visible = true
	await books(app)
	library.visible = true; app.head = Transform3D(Basis.IDENTITY, EYE); app.aim = [EYE, Vector3.RIGHT]
	# A picture-in-picture window: the dot is under its bar, and only while the bar shows.
	library.visible = false
	app.video.pip.set_count(1, app.head)
	var small: Node3D = app.video.pip.windows[1]
	small.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -1.5))
	app.aim = [EYE, Vector3.RIGHT]
	app._update_pip_input(); app._update_eye_move_handle()
	check(not small.controls and not dot.visible, "A small window at rest has no dot under it")
	app.aim = toward(small.global_position)
	app._update_pip_input(); small.hover_since = Time.get_ticks_msec() - 500
	app._update_pip_input(); app._update_eye_move_handle()
	check(small.controls and dot.visible and dot.menu == small, "Looked at, its bar shows and the dot with it (controls %s, dot %s)" % [small.controls, dot.visible])
	var under: Vector3 = small.to_local(dot.global_position)
	check(under.y < -small.size.y / 2 - 0.125 and is_zero_approx(under.x), "under the middle of the bar (%s)" % under)
	app.aim = toward(dot.global_position)
	app._update_pip_input(); app._update_eye_move_handle()
	check(small.controls and dot.hovered("right_hand"), "The eyes on the dot keep the bar and light the dot")
	var small_before: Vector3 = small.global_position
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	check(app.video.pip.movement.capture.get("dot", false) and app.interface_move.capture.is_empty(), "A pinch on it takes hold of the window")
	var swung: Vector3 = (app.aim[1] as Vector3).rotated(Vector3.UP, deg_to_rad(-20))
	for step in 10:
		app.aim = [EYE, (app.aim[1] as Vector3).slerp(swung, (step + 1) / 10.0).normalized()]
		app.hand_pointers["right_hand"].ray = app.aim
		app._update_pip_input(); app._update_eye_move_handle()
	check(small.global_position.x > small_before.x + 0.3, "The window follows the hand's ray (%s -> %s)" % [small_before, small.global_position])
	check(dot.visible and dot.held and dot.global_position.distance_to(small.to_global(dot.local)) < 0.001, "and the dot goes with it")
	app.hand_pointers["right_hand"].down = false
	app._update_eye_move_handle()
	check(app.video.pip.movement.capture.is_empty() and not dot.held, "Opening the pinch ends the move (%s, held %s)" % [app.video.pip.movement.capture.keys(), dot.held])
	app.aim = [EYE, Vector3.LEFT]
	app._update_pip_input(); small.last_hover = Time.get_ticks_msec() - 1000
	app._update_pip_input(); app._update_eye_move_handle()
	check(not small.controls and not dot.visible, "The eyes away, the bar goes and the dot with it (controls %s, dot %s)" % [small.controls, dot.visible])
	# Aim with the eyes, then drag the image's left edge with a held pinch.
	small.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -1.5))
	small.show_image(ImageTexture.create_from_image(Image.create(320,160,false,Image.FORMAT_RGBA8)))
	app.aim = toward(small.to_global(Vector3(-small.size.x / 2,0,0)))
	app._update_pip_input(); app._update_eye_move_handle()
	check(small._resize_handles[6].halo.visible and not dot.hovered("right_hand"), "The gaze picks the image edge clear of the move dot")
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aim
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	check(app.video.pip.resize.get("edge") == 2 and app.video.pip.movement.capture.is_empty(), "A gaze pinch on an edge starts trimming")
	app.aim = Gaze.drag_ray({"origin":EYE, "direction":app.aim[1], "point":Vector3.ZERO},Vector3(0.08,0,0),1.0)
	app.hand_pointers["right_hand"].ray = app.aim
	app._update_pip_input(); app._update_eye_move_handle()
	check(small.image_rect.position.x > 0.05 and is_equal_approx(small.image_rect.end.x,1.0), "Only the chosen edge moves with the hand")
	app.hand_pointers["right_hand"].down = false
	app._dispatch_hand_input({"right_hand": {"released": true, "down": false, "source": "hand", "tracked": true}})
	check(app.video.pip.resize.is_empty() and small.image_rect.position.x > 0, "Opening the pinch commits the crop")
	small.restore_image(); small.restore_video()
	# A controller has its grip: no dot under the bar it shows.
	app.gaze_pinch._driving = {}; app.gaze_pinch._gaze_reported = false
	app.aim = toward(small.global_position)
	app._update_pip_input(); small.hover_since = Time.get_ticks_msec() - 500
	app._update_pip_input(); app._update_eye_move_handle()
	check(small.controls and not dot.visible, "A controller's ray shows the bar without a dot (controls %s)" % small.controls)
	app.gaze_pinch._driving = {"left_hand": true, "right_hand": true}; app.gaze_pinch._gaze_reported = true
	app.video.pip.clear()
	library.visible = true; app.aim = [EYE, Vector3.RIGHT]
	app._update_eye_move_handle()
	library.set_meta("space_locked", true)
	app._update_eye_move_handle()
	check(not dot.visible, "A panel locked in place has no dot")
	library.remove_meta("space_locked")
	app.gaze_pinch.choose(false)
	app._update_eye_move_handle()
	check(not dot.visible, "Eye pointing set aside: no dot")
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Eye move handle: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

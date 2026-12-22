extends "res://tests/test_pc_scene.gd"
## Exercise the production update paths with a synthetic headset and no remote PC.
const FloatingWindow := preload("res://scripts/floating_window.gd")
var checks := 0
var failures: Array[String] = []

class Output extends "res://scripts/web_browser_page.gd":
	var submitted := Transform3D.IDENTITY
	func present(pose: Transform3D, _size: Vector2, _crop: Rect2, _shape: Dictionary = {}) -> bool:
		submitted = pose
		return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func turn(app: Node) -> Transform3D:
	var before: Transform3D = app._head_pose()
	app.xr_camera.position += Vector3(.075,-.02,.06)
	app.xr_camera.transform.basis *= Basis.from_euler(Vector3(.09,.14,-.13))
	return app._head_pose() * before.affine_inverse()

func check_stream(app: Node, label: String, panel: Node3D = null) -> void:
	var screen: Node3D = app.pc_desktop.screen
	app._process_main(.016)
	var before := screen.global_transform
	var controls := panel.global_transform if panel else Transform3D.IDENTITY
	var local: Vector3 = screen.position_at(Vector2(.35,.6))
	if screen.shape.is_empty(): local.z = 0 # The cursor is drawn 5 mm above the flat hit plane.
	var point: Vector3 = screen.to_global(local)
	var change := turn(app)
	app._process_main(.016)
	check(screen.global_transform.is_equal_approx(change * before), label + " follows while streaming")
	check(screen.desktop.submitted.is_equal_approx(change * before), label + " submits current pose")
	if panel:
		check(panel.global_transform.is_equal_approx(change * controls), label + " controls follow")
	var eye: Vector3 = app._head_pose().origin
	var hit: Vector2 = screen.hit([eye,(change * point - eye).normalized()])
	check(hit.distance_to(Vector2(.35,.6)) < .0001, label + " hit stays on the same pixel")

func streaming(app: Main) -> void:
	app.recent_menu._activate(app.recent_menu.NAV_BASE + app.recent_menu.Section.TOOLBOX)
	app._open_toolbox("pc")
	var pc: Node = app.pc_desktop
	pc.platform = self
	var screen: Node3D = pc.screen
	screen.pixels = Vector2i(1920,1080)
	screen.desktop = Output.new()
	screen.ready_for_input = true
	screen.reset_pose(app._head_pose())
	screen.show()
	pc._live(true)
	pc._controls()
	_press(app,pc,pc.FOLLOW)
	check_stream(app,"PC menu",pc)
	pc._live()
	check_stream(app,"No menu")
	screen.window_curve = 60
	screen.resize()
	check_stream(app,"Curved desktop")
	pc._open_keyboard()
	check(Chinese.active(),"Independent keyboard opened")
	check_stream(app,"Keyboard",Chinese.popup)
	pc._live()
	for apply in [false,true]:
		var offset: Transform3D = app._head_pose().affine_inverse() * screen.global_transform
		pc._pick()
		check_stream(app,"Crop",pc)
		pc._draft = Rect2(.1,.1,.65,.65)
		pc._finish_pick(apply)
		check(pc.state == "live" and screen.global_transform.is_equal_approx(app._head_pose()*offset),
			"Apply and cancel both restore the old desktop at the new head pose")
	screen.position.x += .19
	screen.set_distance(2.1,app._head_pose())
	check_stream(app,"Repositioned desktop")
	screen.project({"width":16.0,"height":9.0,"viewer":Vector3.ZERO,
		"anchor":Transform3D(Basis.IDENTITY,Vector3(0,0,-12)),
		"beach":false,"free":false,"arc":30.0,"limit":76.0,"reach":12.0},{})
	var fixed := screen.global_transform
	turn(app)
	app._process_main(.016)
	check(screen.global_transform.is_equal_approx(fixed),"Projection remains fixed")
	screen.reset_pose(app._head_pose())
	check_stream(app,"Return from projection")
	pc._controls()
	_press(app,pc,pc.FOLLOW)
	pc._live()
	fixed = screen.global_transform
	turn(app)
	app._process_main(.016)
	check(screen.global_transform.is_equal_approx(fixed),"Turning off holds the last desktop pose")

func windows(app: Main) -> void:
	var session: RefCounted = app.view_follow
	var baseline: int = session._windows.size()
	var extra := FloatingWindow.new()
	app.add_child(extra)
	extra.show()
	extra.position = Vector3(.2,.1,-1.5)
	var child := Node3D.new()
	extra.add_child(child)
	child.position.x = .1
	app._on_session_control("follow")
	var before := child.global_transform
	var delta := turn(app)
	app._update_view_follow()
	check(child.global_transform.is_equal_approx(delta * before),"New floating root follows once without wiring")
	extra.set_meta("space_locked",true)
	before = extra.global_transform
	turn(app)
	app._update_view_follow()
	check(extra.global_transform.is_equal_approx(before),"Explicit space lock wins")
	extra.remove_meta("space_locked")
	extra.hide()
	turn(app)
	extra.show()
	extra.position.z -= .32
	before = extra.global_transform
	app._update_view_follow()
	check(extra.global_transform.is_equal_approx(before),"Reopening establishes a fresh offset")
	extra.free()
	check(session._windows.size() == baseline,"Removing a window releases its session entry")
	app.xr_camera.transform = Transform3D(Basis.from_euler(Vector3(1.45,.3,.63)),Vector3(.3,1.4,-.4))
	var head: Transform3D = app._head_pose()
	var video: Node = app.video
	var mirror: Node = app.airplay_session
	video.pip.set_count(2,head)
	mirror.pip._open(1,head)
	mirror._place_new_window(mirror.pip.windows[1])
	Chinese.open(app,"browser",func(_a,_b): return true,func(): return true)
	var popup := Chinese.popup
	var roots := [video.pip.windows[1],video.pip.windows[2],mirror.pip.windows[1],popup]
	var offsets := []
	for window in roots:
		var offset: Transform3D = head.affine_inverse() * window.global_transform
		check(offset.origin.z < -.5 and offset.basis.y.normalized().y > .7,"Opens in view while lying down")
		offsets.append(offset)
	app._update_view_follow()
	turn(app)
	app._update_view_follow()
	for i in roots.size():
		check(roots[i].global_transform.is_equal_approx(app._head_pose()*offsets[i]),"Independent window %s follows" % i)
	var moved: Node3D = roots[0]
	head = app._head_pose()
	var start: Transform3D = moved.global_transform
	var hand := "right_hand"
	var aim := head.looking_at(start.origin,head.basis.y)
	check(video.pip.begin_dot_move(moved,hand,aim,head,Vector3.ZERO),"Capture the PiP move handle")
	aim.basis = Basis(head.basis.y,.18) * aim.basis
	video.pip.update_input({}, {hand:aim},head,Time.get_ticks_msec())
	video.pip.release(hand,"trigger_click")
	check(not start.is_equal_approx(moved.global_transform) and not video.pip.capturing(),"Drag commits and releases")
	check(moved.global_basis.y.dot(head.basis.y) > .7, "Dragging preserves the tilted viewer's up axis")
	before = moved.global_transform
	delta = turn(app)
	app._update_view_follow()
	check(moved.global_transform.is_equal_approx(delta * before),"Explicit move replaces only that offset")
	check(roots[1].global_transform.is_equal_approx(app._head_pose()*offsets[1]),"Other windows retain their offsets")
	app._on_session_control("follow")
	before = moved.global_transform
	turn(app)
	app._update_view_follow()
	check(moved.global_transform.is_equal_approx(before),"Disabled windows keep their world pose")
	Chinese.close()
	video.pip.clear()
	mirror.pip.clear()

func run() -> void:
	for layout in ["classic","modern"]:
		var app := Main.new()
		app.display = RoomDisplay.new()
		app.settings_path = "user://follow-%s.cfg" % layout
		var config := ConfigFile.new()
		config.set_value("appearance","background","wireframe")
		config.set_value("ui","layout",layout)
		config.save(app.settings_path)
		root.add_child(app)
		await process_frame
		app.set_process(false)
		check(app.ui_prefs.layout == layout,"Loaded " + layout)
		windows(app)
		await process_frame
		streaming(app)
		app.queue_free()
		await process_frame
	print("Floating windows: %d checks, %d failures" % [checks,failures.size()])
	for failure in failures: push_error(failure)
	quit(int(not failures.is_empty()))

extends SceneTree
## Head-origin dots stay off playing films. A mouse keeps its cursor on photos and in idle scenes.
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/ray_menu.gd")
const PipWindow := preload("res://scripts/video_pip_window.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const EYE := Vector3(0, 1.6, 0)
var checks := 0
var failures: Array[String] = []

class App extends "res://scripts/main.gd":
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var aim: Array = [Vector3(0, 1.6, 0), Vector3.FORWARD]
	## "controller", "eyes", "mouse" or "head".
	var source := "controller"
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _head_pose() -> Variant: return head
	func _move_pose(hand: String) -> Variant: return _head_pose() if hand == "right_hand" else null
	func _ray(hand: String) -> Variant:
		_head_rays[hand] = hand == "right_hand" and source != "controller"
		return aim if hand == "right_hand" else null
	func point_with(value: String) -> void:
		source = value
		gaze_pinch._driving = {"right_hand": value == "eyes"}
		mouse_pointer.owning = value == "mouse"
		_ray("right_hand")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func world_drawn(app: App) -> bool:
	app.controller_feedback.wake("right_hand")
	app._update_controller_feedback(0.01)
	return app.controller_feedback.hands.right_hand.nodes.values().any(func(node): return node.visible)

func run() -> void:
	var app := App.new(); app.settings_path = "user://head_dot_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	if app.input_visuals: app.input_visuals.free(); app.input_visuals = null
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, EYE)
	films(app)
	photos(app)
	menus(app)
	books(app)
	pips()
	attic()
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Head dot: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

## Watching with no menu: a grip still reveals a controller's ray over a flat film, never a head's dot.
func films(app: App) -> void:
	var video: Node3D = app.video
	video.local_uri = "file:///head-dot.mp4"; video.media.begin(7); video.media.state = "playing"
	for geometry in [0, 1, 2, 3]:
		video.geometry = geometry; video._apply_geometry(); video.panel.visible = true
		for source in ["eyes", "mouse", "head"]:
			app.point_with(source)
			app._reveal_ray("right_hand")
			check(app._ray_reveal.is_empty() and not world_drawn(app), "No dot on a film: %s, projection %d" % [source, geometry])
	video.geometry = 0; video._apply_geometry(); video.panel.visible = true
	app.point_with("controller"); app._reveal_ray("right_hand")
	check(app._ray_reveal.has("right_hand") and world_drawn(app), "A grip still reveals a controller's ray on a flat film")
	app.point_with("mouse")
	check(not world_drawn(app) and app._ray_reveal.is_empty(), "A mouse taking over ends the reveal instead of showing its dot")
	# A disc's own menu is pointed at on the picture.
	video.disc.menu_session = true
	check(world_drawn(app), "A disc menu keeps the dot")
	video.disc.menu_session = false
	video.local_uri = ""; video.media.state = "closed"

func photos(app: App) -> void:
	app.photo_active = true; app.player_menu = app.photo_menu
	var was: String = app.photo.local_uri
	app.photo.local_uri = "file:///head-dot.png"
	app.point_with("controller")
	check(not world_drawn(app), "A controller draws no ray on a photo")
	app._reveal_ray("right_hand")
	check(world_drawn(app), "A grip shows it, as over a film")
	app.photo.local_uri = was
	for source in ["eyes", "mouse", "head"]:
		app.point_with(source)
		check(world_drawn(app) == (source == "mouse"), "Only the mouse keeps a head-origin dot on a photo: " + source)
	app.photo.gallery.mode = 2
	check(app.photo.gallery.overview() and world_drawn(app), "Picking on the photo wall keeps the dot")
	app.photo.gallery.mode = 0
	app.photo_active = false; app.player_menu = app.video_menu

## With a menu up every head ray has its dot on it; off it, the eyes' dot goes and a cursor's stays.
func menus(app: App) -> void:
	var menu: Node3D = app.recent_menu
	menu.visible = true; menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2)); menu.refresh()
	check(app._active_menu() == menu, "The library is the active menu")
	var button: Dictionary = menu._buttons[0]
	var on := [EYE, (button.node.global_position - EYE).normalized()]
	for source in ["eyes", "mouse", "head"]:
		app.point_with(source)
		app.aim = on; app._update_menu_pointer("right_hand")
		var pointer: Dictionary = menu._pointer("right_hand")
		check(pointer.dot.visible and not pointer.line.visible, "The dot shows on a menu: " + source)
		app.aim = [EYE, Vector3.RIGHT]; app._update_menu_pointer("right_hand")
		check(pointer.dot.visible == (source != "eyes"), "Off the menu only a cursor keeps its dot: " + source)
	app.point_with("controller"); app._update_menu_pointer("right_hand")
	var plain: Dictionary = menu._pointer("right_hand")
	check(plain.line.visible and plain.dot.visible, "A controller off the menu is as before")
	app.aim = [EYE, Vector3.FORWARD]
	# A still mouse lets the controls (and its dot) go, however much the viewer moves.
	app.point_with("mouse")
	for frame in 100: app._update_controller_feedback(0.01)
	for frame in 300:
		app.head.origin.x = 0.05 * sin(frame * 0.2)
		app._update_controller_feedback(0.01)
	check(app.controller_feedback.activity_age("right_hand") > 2.5, "Moving the head is not using the mouse")
	app.mouse_pointer.move(200, 0, app._head_pose())
	app._update_controller_feedback(0.01)
	check(app.controller_feedback.activity_age("right_hand") < 0.1, "Moving the mouse is")
	app.head = Transform3D(Basis.IDENTITY, EYE); menu.dismiss()

func books(app: App) -> void:
	var book: Node3D = app.book
	book.active = true; book.visible = true; book.count = 10; book.page = 2
	book.model.rebuild()
	book.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -1.5))
	var spot: Vector3 = book.model.to_global(Vector3(book.model.page_size.x * 0.5, 0, 0))
	app.aim = [EYE, (spot - EYE).normalized()]
	app.point_with("controller"); app._book_tick(0.01)
	check(book.wand.visible and book._spot.visible and book.pointing, "A controller reads with the wand and its point")
	for bar in [false, true]:
		if bar: book.bar.open()
		for source in ["eyes", "mouse", "head"]:
			app.point_with(source); app._book_tick(0.01)
			check(not book.wand.visible and not book._spot.visible, "No point or wand on the book: %s, ring %s" % [source, bar])
			check(book.pointing, "The page still answers a press: " + source)
	book.bar.dismiss(); book.active = false; book.visible = false
	app.aim = [EYE, Vector3.FORWARD]

func pips() -> void:
	var window := PipWindow.new(); root.add_child(window)
	window.controls = true; window.refresh(); window.visible = true; window._resize_available = false
	var button: Dictionary = window._buttons[0]
	var clear := Vector3(0, 0, 1)
	window.head_pointers = {"right_hand": true}
	window.update_pointer("right_hand", button.node.global_position + clear, Vector3.FORWARD, true)
	check(window._pointer("right_hand").dot.visible and not window._pointer("right_hand").line.visible, "The dot shows on a small window's buttons")
	# The eyes' dot switched off for menus: the small window's buttons keep it.
	HeadDot.unseen["right_hand"] = true
	window.update_pointer("right_hand", button.node.global_position + clear, Vector3.FORWARD, true)
	check(window._pointer("right_hand").dot.visible and window._hover["right_hand"] == button.target, "With the eyes' dot off it still shows on a small window's buttons")
	check(button.node.material_override.get_shader_parameter("hovered") == true, "and the button is lit")
	window.controls = false; window.refresh()
	window.update_pointer("right_hand", clear, Vector3.FORWARD, true)
	check(not window._pointer("right_hand").dot.visible, "but not on its picture")
	HeadDot.unseen.clear()
	check(not window._pointer("right_hand").dot.visible, "No dot on the small window's picture")
	window.head_pointers = {}
	window.update_pointer("right_hand", clear, Vector3.FORWARD, true)
	check(window._pointer("right_hand").line.visible, "A controller's ray on it is as before")
	window.free()

func attic() -> void:
	var room := Workshop.new(); room.archive.directory = ""; root.add_child(room)
	room.align_to(Transform3D(Basis.IDENTITY, Workshop.SEAT)); room.visible = true
	var centre: Vector3 = room.targets["Atlas"][0] + room.node_offset("Atlas")
	var from: Vector3 = room.room.to_global(Workshop.SEAT)
	var ray := [from, (room.room.to_global(centre) - from).normalized()]
	for movie in [false, true]:
		room.movie = movie
		room.aim("right_hand", ray, 0.016)
		check(room.focus_lamps.right_hand.visible, "The wand's dot marks a thing in the attic")
		room.aim("right_hand", ray, 0.016, true)
		check(room.focus_lamps.right_hand.visible != movie, "A head's dot marks it only with no film: %s" % movie)
	room.movie = false
	room.aim("right_hand", ray, 0.016)
	check(room.press("right_hand", ray) and room.volume.visible, "The attic's book opens")
	room.release("right_hand", ray)
	var page: Vector3 = room.volume.model.to_global(Vector3(0.1, 0, 0))
	ray = [from, (page - from).normalized()]
	room.aim("right_hand", ray, 0.016)
	check(room.focus_lamps.right_hand.visible, "The wand's dot rests on the open page")
	room.aim("right_hand", ray, 0.016, true)
	check(not room.focus_lamps.right_hand.visible, "A head's dot stays off the open page")
	room.free()

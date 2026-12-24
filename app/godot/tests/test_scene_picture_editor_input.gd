extends SceneTree
## Exercise Main's real controller arbitration and release guards on both layouts.
const R := "right_hand"
const L := "left_hand"
const TRIGGER := "trigger_click"
const BACK := "by_button"
const GRIP := "grip_click"
const FULL := Rect2(0, 0, 1, 1)
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
var output := ProjectSettings.globalize_path("res://../../build/scene-picture-editor/input")
var checks := 0
var failures: Array[String] = []

class Harness extends "res://scripts/main.gd":
	var rays := {}
	var focused := true
	func _input_focused() -> bool: return focused
	func _controller_allowed(_hand: String) -> bool: return focused
	func _controller_ray(hand: String) -> Variant: return rays.get(hand)
	func point(hand: String, at: Vector3) -> void:
		rays[hand] = [at + Vector3.BACK * 0.4, Vector3.FORWARD]
		scene_decor.picture_editor.tick(0)

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var app := Harness.new()
	app.settings_path = output.path_join("settings.cfg")
	root.add_child(app)
	app.set_process(false)
	app.recent_menu.dismiss()
	app.player_menu.dismiss()
	var decor: Node = app.scene_decor
	decor.library.directory = output.path_join("decor")
	decor.library.load_catalog()
	decor.present(false, true)
	decor.take_back("all")
	# Inject a decoded fixture synchronously. The desktop preview's next
	# background refresh may replace the simulated passthrough place.
	const ID := "fa3bef11"
	DirAccess.make_dir_recursive_absolute(decor.library.directory.path_join("sources"))
	decor.library.items[ID] = {"title": "Grid", "file": ID + ".png", "kind": "image", "bytes": 1, "added": 0}
	var path: String = decor.library.source_path(ID)
	var image := Image.create(400, 200, false, Image.FORMAT_RGB8)
	image.fill(Color.CORAL)
	image.save_png(path)
	decor.props._hang_picture(ImageTexture.create_from_image(image), false, path, {"id": ID, "local": null, "head": Transform3D.IDENTITY})
	decor.set_decorating(true)
	check(decor.decorating and not decor.props.selected.is_empty(), "A picture is ready to edit")
	if not failures.is_empty(): return finish(app)
	var item: Dictionary = decor.props.selected
	var editor: Node3D = decor.picture_editor
	var pose := Transform3D(Basis.IDENTITY, Vector3(0, 0, -1.6))
	item.node.global_transform = pose
	app.video.local_uri = "file:///fixture.mp4"
	app.video.media.state = "playing"
	for layout in [Prefs.CLASSIC, Prefs.MODERN]:
		app.ui_prefs.layout = layout
		app.point(R, pose * Vector3(0.5, 0, 0))
		check(editor.visible and app._active_menu() == null, layout + " editor in the scene")
		check(app._route_controller_button(TRIGGER, R) == "handled.picture_edit", "Right trigger reaches the edge before video actions")
		app.point(R, pose * Vector3(0.22, 0, 0))
		check(editor.capturing() and item.picture.crop != FULL, "Drag has a live crop")
		var preview: Rect2 = item.picture.crop
		app.point(L, pose * Vector3(-0.5, 0, 0))
		for action in [TRIGGER, GRIP, BACK]:
			app._route_controller_button(action, L)
			app._route_controller_release(action, L)
			check(editor.capturing() and item.picture.crop == preview and not decor.props.holding(), "Other hand cannot alter the crop via " + action)
		check(app._route_controller_button(BACK, R) == "handled.picture_edit", "B cancels before exiting decoration")
		app._route_controller_release(BACK, R)
		check(app._route_controller_release(TRIGGER, R) == "routed.consumed_release", "Canceled trigger-up does not reach playback")
		check(not editor.capturing() and item.picture.crop == FULL and item.node.global_transform.is_equal_approx(pose), "Canceled preview restores the exact pose")
		check(app.video.media.state == "playing" and app._active_menu() == null and decor.decorating, "Playback and menus are untouched")
		app.point(R, pose * Vector3(0.5, 0, 0))
		app._route_controller_button(TRIGGER, R)
		app.point(R, pose * Vector3(0.34, 0, 0))
		app.focused = false
		editor.tick(0)
		app._route_controller_release(TRIGGER, R)
		app.focused = true
		check(not editor.capturing() and item.picture.crop == FULL and app.video.media.state == "playing", "Focus loss also rolls back and swallows the release")
		app.player_menu.visible = true
		app.point(R, pose * Vector3(0.5, 0, 0))
		check(not editor.visible and not editor.press(R, TRIGGER), "A visible menu always wins")
		app.player_menu.dismiss()
		app.point(R, pose.origin)
		decor.props.pose_source = func(_hand: String) -> Transform3D: return pose
		check(app._route_controller_button(GRIP, R) == "handled.scene_prop_grab" and decor.props.holding(), "Grip still moves the picture")
		check(app._route_controller_release(GRIP, R) == "handled.scene_prop_release" and not decor.props.holding(), "Ordinary grip release returns to editing")
		decor.props.pose_source = Callable()
	app.video.local_uri = ""
	app.video.media.state = "idle"
	finish(app)

func finish(app: Node) -> void:
	app.queue_free()
	for failure in failures: push_error(failure)
	print("Scene picture controller routes: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

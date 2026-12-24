extends "res://tests/test_scene_decor.gd"
## Controller interaction on a real placed picture. Only the device ray and
## Android conversion are stand-ins. No headset, account or user files needed.
const RIGHT := "right_hand"
const LEFT := "left_hand"
const Handles := preload("res://scripts/picture_handles.gd")

class Rig extends FakeApp:
	var rays := {}
	var menu := false
	func _device_ray(hand: String) -> Variant: return rays.get(hand)
	func _picture_editor_ray(hand: String) -> Variant: return _device_ray(hand)
	func _picture_editing_available() -> bool: return not menu

class Stereo extends RefCounted:
	signal decor_stereo_ready(token: int, payload: String)
	var requests := 0
	var last_strength := 0.0
	func request_decor_stereo(_id: int, _path: String, _key: String, _edge: int, strength: float) -> bool:
		requests += 1
		last_strength = strength
		return true
	func cancel_decor_stereo(_id: int) -> void: pass

var rig := Rig.new()
var platform := Stereo.new()
var session := Decor.new()
var editor: Node3D
var picture: Dictionary
var holder: Node3D

func _start(name: String) -> void:
	output = ProjectSettings.globalize_path("res://../../build/scene-picture-editor/").path_join(name)
	_wipe(output)
	DirAccess.make_dir_recursive_absolute(output)
	var image := Image.create(600, 360, false, Image.FORMAT_RGB8)
	for y in image.get_height():
		image.fill_rect(Rect2i(0, y, 600, 1), Color("162343").lerp(Color("43819b"), float(y) / 360.0))
	for x in range(0, 600, 50): image.fill_rect(Rect2i(x, 0, 1, 360), Color("6998b0"))
	for y in range(0, 360, 50): image.fill_rect(Rect2i(0, y, 600, 1), Color("6998b0"))
	for y in range(-92, 93):
		var width := roundi(sqrt(93 * 93 - y * y))
		image.fill_rect(Rect2i(300 - width, 180 + y, 2 * width, 1), Color("f8bf74"))
	var path := output.path_join("grid.png")
	image.save_png(path)
	rig.add_child(rig.xr_origin)
	rig.add_child(rig.xr_camera)
	root.add_child(rig)
	session.library.directory = output.path_join("decor")
	rig.add_child(session)
	session.setup(rig)
	session.set_picture_platform(platform)
	session.present(false, false)
	session.library.add("file://" + path, "grid.png")
	await _settle(session)
	editor = session.picture_editor
	picture = session.props.selected
	holder = picture.node
	holder.transform = Transform3D(Basis.from_euler(Vector3(0.1, 0.3, 0.12)).scaled(Vector3.ONE * 0.75), Vector3(0, 0, -1.2))
	editor.tick(0)

func _aim(point: Vector3) -> void:
	rig.rays[RIGHT] = [point + holder.global_basis.z.normalized() * 0.45, -holder.global_basis.z.normalized()]
	editor.tick(0)

func _field(key: String, fraction: float = 0.5) -> void:
	for button in editor._buttons:
		if editor.fields.targets.get(button.target, {}).get("key") != key: continue
		var slider: Dictionary = editor.fields.sliders.get(button.target, {})
		var x := 0.0 if slider.is_empty() else float(slider.left) + float(slider.width) * fraction
		_aim(button.node.to_global(Vector3(x, 0, 0)))
		return
	_check(false, "Missing field " + key)

func _edge(index: int, fraction: float) -> void:
	var before: Transform3D = holder.global_transform
	var size := Vector2(picture.extent.x, picture.extent.y)
	var local := Handles.edge_point(index, size)
	var fixed := before * Vector3(-local.x, -local.y, 0)
	var target := before * Vector3(local.x, local.y, 0)
	_aim(target)
	_check(_near(editor.aim(RIGHT), target), "Decorating ray ends at edge %d" % index)
	_check(editor.press(RIGHT, "trigger_click") and editor.capturing(), "Edge %d takes the trigger" % index)
	_check(not editor.release(LEFT) and editor.capturing(), "Other hand cannot commit a crop")
	_aim(target - before.basis * Vector3(local.x, local.y, 0) * 2.0 * fraction)
	_check(editor.release(RIGHT), "Owner releases edge %d" % index)
	local = Handles.edge_point(index, Vector2(picture.extent.x, picture.extent.y))
	_check(_near(holder.to_global(Vector3(-local.x, -local.y, 0)), fixed), "Opposite edge remains still")
	_check(holder.global_basis.is_equal_approx(before.basis), "Cropping never rescales a rotated prop")

func _run() -> void:
	await _start("interaction")
	_check(editor.visible and editor._handles.size() == 5, "Selecting an image shows its own four margins and scale corner")
	var pose := holder.global_transform
	for i in 4: _edge(i, 0.1)
	_check(picture.picture.crop.is_equal_approx(Rect2(0.1, 0.1, 0.81, 0.81)), "Four independent cuts use the source, not an already cropped texture")
	var saved := Library.new()
	saved.directory = session.library.directory
	saved.load_catalog()
	_check(saved.placed("dark").size() == 1 and float(saved.placed("dark")[0].picture.crop[2]) < 0.82, "Release persisted the per-placement crop")
	saved.free()
	_edge(3, 1.0)
	_check(is_equal_approx(picture.picture.crop.size.x, Handles.MIN_SPAN), "The PiP minimum also applies to the decoration")
	_edge(3, -5.0)
	_check(is_equal_approx(picture.picture.crop.end.x, 1.0), "Pulling the edge out uncrops the original")
	for button in editor._buttons:
		if button.target == editor.RESTORE:
			_aim(button.node.global_position)
			_check(editor.press(RIGHT, "trigger_click"), "Undo is a button")
			break
	_check(picture.picture.crop == Handles.FULL and pose.is_equal_approx(holder.global_transform), "Undo restores both source and position")
	var corner := Vector3(0.5, -0.3, 0)
	var anchor := pose * -corner
	_aim(pose * corner)
	editor.press(RIGHT, "trigger_click")
	_aim(pose * (corner * 2))
	editor.release(RIGHT)
	_check(is_equal_approx(holder.global_basis.get_scale().x, 1.125) and _near(holder.to_global(-corner), anchor), "Corner scales uniformly about the opposite corner")
	var before := holder.global_transform
	_aim(holder.to_global(Vector3(0, 0.3, 0)))
	editor.press(RIGHT, "trigger_click")
	_aim(before * Vector3(0, 0.1, 0))
	_check(picture.picture.crop != Handles.FULL and not session._preview.is_empty(), "A live trim previews before release")
	_check(editor.press(RIGHT, "by_button") and picture.picture.crop == Handles.FULL and before.is_equal_approx(holder.global_transform), "B cancels only the active edit")
	editor.tick(0)
	_field("feather", 0.5)
	editor.press(RIGHT, "trigger_click")
	_check(is_equal_approx(picture.picture.feather, 0.15), "Feather previews in the scene")
	rig.menu = true
	editor.tick(0)
	_check(not editor.visible and not editor.capturing() and picture.picture.feather == 0 and not editor.press(RIGHT, "trigger_click"), "Opening a menu cancels preview and gives up all targets")
	rig.menu = false
	editor.tick(0)
	_field("feather", 0.3)
	editor.press(RIGHT, "trigger_click")
	editor.release(RIGHT)
	_check(is_equal_approx(picture.picture.feather, 0.09), "Feather release commits")
	_field("stereo")
	editor.press(RIGHT, "trigger_click")
	_check(not picture.picture.stereo and platform.requests == 0, "3D waits for release")
	editor.release(RIGHT)
	editor.tick(0)
	_check(picture.picture.stereo and platform.requests == 1 and is_equal_approx(platform.last_strength, 0.6), "Toggle requests a single conversion at the original 60% default")
	_field("strength", 0.8)
	editor.press(RIGHT, "trigger_click")
	_check(platform.requests == 1, "Strength preview does not issue jobs while dragging")
	editor.release(RIGHT)
	_check(is_equal_approx(picture.picture.strength, 1.62) and platform.requests == 2, "Release submits the final strength above 100%")
	_field("strength", 0.2)
	editor.press(RIGHT, "trigger_click")
	rig.rays.clear()
	editor.tick(0)
	_check(not editor.capturing() and is_equal_approx(picture.picture.strength, 1.62), "Tracking loss rolls back a slider")
	_field("strength", 1.0)
	editor.press(RIGHT, "trigger_click")
	editor.release(RIGHT)
	_check(picture.picture.strength == 2.0 and platform.last_strength == 2.0 and platform.requests == 3, "Right endpoint submits 200% to the stereo provider")
	var reopened := Library.new()
	reopened.directory = session.library.directory
	reopened.load_catalog()
	_check(reopened.placed("dark")[0].picture.strength == 2.0, "200% survives a catalogue reload")
	reopened.free()
	_aim(holder.global_position)
	session.props.pose_source = func(_hand: String) -> Transform3D: return holder.global_transform.orthonormalized()
	_check(session.props.press(RIGHT), "Gripping the picture still grabs it")
	editor.tick(0)
	_check(not editor.visible and not editor.press(RIGHT, "trigger_click"), "A held picture does not compete for the trigger")
	session.props.release(RIGHT)
	session.props.pose_source = Callable()
	session.props.selected = {}
	_aim(holder.global_position)
	_check(editor.press(RIGHT, "trigger_click") and editor.visible, "A trigger can reselect a placed picture")
	session.set_decorating(false)
	_check(not editor.visible and not editor.press(RIGHT, "trigger_click") and picture.picture.stereo, "Ending editing hides controls, keeps effect and releases input")
	rig.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Scene picture editor: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)

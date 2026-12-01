extends SceneTree
## PtWindow passthrough: drawing on a flat screen and a sphere, the smallest window, the compositor mask,
## the mask layer's shape, and the passthrough button's mode choices.
const PtWindow := preload("res://scripts/passthrough_window.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Library := preload("res://scripts/background_library.gd")
const Menu := preload("res://scripts/scenery_menu.gd")

var failures: Array[String] = []
var checks := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

## Just enough of the video for the window: a panel, its geometry and a picture that plays.
class Surface extends Node3D:
	const SPHERE_RADIUS := 50.0
	var panel := MeshInstance3D.new()
	var geometry := 0
	var local_uri := "file:///clip.mp4"
	var _flat := QuadMesh.new()
	var screen_curve := 0.0
	func _init() -> void:
		_flat.size = Vector2(3.2, 1.8)
		panel.mesh = _flat
		add_child(panel)
	func has_active_presentation() -> bool: return true
	func _curve_radius() -> float: return 4.0

func _initialize() -> void: run.call_deferred()
func run() -> void:
	var surface := Surface.new(); root.add_child(surface)
	surface.panel.position = Vector3(0, 1.5, -3)
	var window := PtWindow.new()
	window.begin(surface, false)
	check(window.drawing() and window.kind == "plane", "No saved window: the first press draws one on the screen")
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0))
	check(window.press("right_hand", head.origin, (Vector3(-0.8, 1.9, -3) - head.origin).normalized()), "Pressing on the screen's plane starts the window")
	window.drag(head.origin, (Vector3(0.4, 1.1, -3) - head.origin).normalized())
	check(window.rect.position.is_equal_approx(Vector2(-0.8, -0.4)) and window.rect.size.is_equal_approx(Vector2(1.2, 0.8)), "Dragging spans the corners in panel space")
	check(not window.release("left_hand", head), "Only the drawing hand sets the window")
	check(window.release("right_hand", head) and window.shown(), "Releasing sets the window")
	check(window.saved.get("plane") == window.rect, "The window is remembered for the next opening")
	var hole: MeshInstance3D = surface.panel.get_node("PassthroughWindowHole")
	check(hole.visible and (hole.mesh as QuadMesh).size.is_equal_approx(Vector2(1.2, 0.8)), "The eye-buffer hole covers the window")

	# Before the press the pointed spot shows a viewfinder; the guide is wide enough to see.
	window.begin(surface, true)
	var aim := [head.origin, Vector3(0, 0, -1)]
	var pieces := window.guide_segments({"right_hand": aim}, head.origin)
	check(pieces.size() == 9, "Before the press: the ray and a four-cornered viewfinder")
	var bracket: float = (pieces[1][0] as Vector3).distance_to(Vector3(0, 1.5, -3))
	check(bracket > 0.08 and bracket < 0.2, "The viewfinder is a couple of degrees across from 3 m")
	window.draw_guide(surface, {"right_hand": aim}, head.origin)
	var guide: MeshInstance3D = surface.get_node("PassthroughWindowGuide")
	var vertices: PackedVector3Array = guide.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	check(vertices.size() == 9 * 6, "Every guide line is a ribbon, not a one-pixel line")
	var far_width := vertices[2].distance_to(vertices[5])
	check(far_width > 0.01 and far_width < 0.03, "A ribbon 3 m away is about a quarter degree wide")
	window.press("right_hand", head.origin, Vector3(0, 0, -1))
	window.drag(head.origin, (Vector3(0.4, 1.1, -3) - head.origin).normalized())
	check(window.guide_segments({"right_hand": aim}, head.origin).size() == 5, "While dragging: the ray and the outline, no viewfinder")
	window.cancel_draw()

	# A click without dragging still gives the smallest window (15 x 10 degrees from 3 m).
	window.begin(surface, true)
	check(window.drawing(), "Redraw always draws")
	window.press("right_hand", head.origin, Vector3(0, 0, -1))
	window.release("right_hand", head)
	var smallest := Vector2(2.0 * 3.0 * tan(PtWindow.MIN_ANGLE.x * 0.5), 2.0 * 3.0 * tan(PtWindow.MIN_ANGLE.y * 0.5))
	check(window.rect.size.is_equal_approx(smallest) and window.rect.get_center().is_equal_approx(Vector2.ZERO), "A click grows to the smallest window about the point")

	# Cancelling a redraw returns to the window shown before; with none it ends.
	window.begin(surface, true)
	check(window.cancel_draw() and window.shown() and window.rect.size.is_equal_approx(smallest), "B while redrawing keeps the previous window")
	window.saved.clear()
	window.begin(surface, false)
	check(not window.cancel_draw() and not window.on(), "B on a first drawing ends window passthrough")

	# Showing reuses the saved window without drawing.
	window.saved["plane"] = Rect2(-0.5, -0.3, 1.0, 0.6)
	window.begin(surface, false)
	check(window.shown() and window.rect == Rect2(-0.5, -0.3, 1.0, 0.6), "A saved window shows at once")

	# The mask: the screen's texture coordinates, 1 outside, 0 well inside, soft at the edge.
	var mask := window.mask()
	var image: Image = mask.image
	var size: Vector2i = mask.size
	check(size.x == PtWindow.PLANE_MASK_WIDTH and size.y == 288, "The flat mask keeps the screen's aspect")
	check(is_equal_approx(image.get_pixel(5, 5).a, 1.0), "Outside the window the video stays")
	check(is_zero_approx(image.get_pixel(size.x / 2, size.y / 2).a), "Inside the window the room shows")
	var edge := roundi((0.5 + (-0.5) / 3.2) * size.x)
	var soft := image.get_pixel(edge + 1, size.y / 2).a
	check(soft > 0.0 and soft < 1.0, "The edge is soft")
	check(window.mask().revision == mask.revision, "An unchanged window keeps its mask")

	# A sphere: yaw/pitch, across the back the shorter way, mask wrapping round.
	surface.geometry = Geometry.Geometry.HALF_EQUIRECT
	check(not window.valid_for(surface), "A change of shape ends the window")
	window.begin(surface, true)
	check(window.kind == "sphere", "A VR picture draws on its sphere")
	var behind := Basis(Vector3.UP, PI)
	window.press("left_hand", surface.panel.global_position, behind * Vector3(0.2, 0, -1).normalized())
	window.drag(surface.panel.global_position, behind * Vector3(-0.2, 0.1, -1).normalized())
	check(window.rect.size.x < 1.0, "Across the back of the sphere the window takes the short way")
	window.release("left_hand", head)
	var wrapped := window.mask()
	var sphere_image: Image = wrapped.image
	check(is_zero_approx(sphere_image.get_pixel(2, 256).a) and is_zero_approx(sphere_image.get_pixel(1021, 256).a), "The sphere's mask wraps across its seam")
	check(is_equal_approx(sphere_image.get_pixel(512, 256).a, 1.0), "In front, away from the window, the video stays")
	var narrow := PtWindow.at_least(Rect2(0.0, 1.45, 0.01, 0.01), PtWindow.MIN_ANGLE, true)
	check(narrow.end.y <= PtWindow.PITCH_LIMIT + 0.0001 and narrow.size.is_equal_approx(PtWindow.MIN_ANGLE), "Near the pole the window stays whole")

	# Without a video: a sphere round the viewer, placed by the head's heading only.
	var view := PtWindow.FreeView.new(); root.add_child(view)
	view.place(Transform3D(Basis(Vector3.UP, 0.5) * Basis(Vector3.RIGHT, 0.4), Vector3(0.2, 1.6, 0.1)))
	check(view.global_position.is_equal_approx(Vector3(0.2, 1.6, 0.1)) and absf((-view.global_basis.z).y) < 0.0001, "The free view stands at the head, level")
	var free := PtWindow.new()
	free.begin(view, false)
	check(free.kind == "free" and free.drawing(), "Without a video the window is drawn round the viewer")
	free.press("right_hand", view.global_position, -view.global_basis.z)
	free.drag(view.global_position, (-view.global_basis.z + view.global_basis.x * 0.5 + Vector3.UP * 0.3).normalized())
	check(free.release("right_hand", head) and free.saved.has("free") and free.rect.size.x > 0.4, "It is drawn like a VR window and remembered on its own")
	var free_hole: MeshInstance3D = view.get_node("PassthroughWindowHole")
	check(free_hole.visible and "depth_test_disabled" in (free_hole.material_override as ShaderMaterial).shader.code, "Its hole cuts through nearer scenery")
	check(free.mask().size == PtWindow.SPHERE_MASK, "Its mask math is the sphere's")
	free.end()

	# The mask layer beneath the video: a whole sphere, or the screen's own quad, both eyes.
	var layer := VideoLayer.new(null)
	var origin := XROrigin3D.new(); root.add_child(origin)
	var values := layer.window_mask_values(surface, origin, Vector2(1024, 512))
	check(values.size() == VideoLayer.STRIDE and int(values[0]) == 2 and int(values[1]) == 0, "A sphere's mask is one equirect layer for both eyes")
	check(is_equal_approx(values[14], TAU) and is_equal_approx(values[15], PI * 0.5), "It covers the whole sphere")
	check(int(values[26]) == VideoLayer.MAGNIFIER_SLOT and int(values[27]) == VideoLayer.MASK_WRITE | VideoLayer.SOURCE_ALPHA, "It writes the mask")
	surface.geometry = Geometry.Geometry.FLAT
	values = layer.window_mask_values(surface, origin, Vector2(512, 288))
	check(int(values[0]) == 0 and Vector2(values[13], values[14]).is_equal_approx(Vector2(3.2, 1.8)), "A flat mask is the screen's quad")
	var last_hole: MeshInstance3D = window._hole
	window.end()
	check(not window.on() and (not is_instance_valid(last_hole) or last_hole.is_queued_for_deletion()), "Ending removes the hole")

	# The passthrough button: resting on it lays out the modes; choosing one only sets the mode.
	var library := Library.new(); library.directory = "user://test_passthrough_window"; root.add_child(library)
	var menu := Menu.new(); menu.library = library
	menu.state_provider = func(_mode): return {"selected": "", "choice": "dark", "busy": false}
	root.add_child(menu); menu.open("image")
	var state := {"passthrough_visible": true, "passthrough_mode": "full", "passthrough_redraw": true}
	menu.session_controls_provider = func(): return state
	var requests: Array = []
	menu.session_control_requested.connect(func(operation): requests.append(operation))
	menu.refresh_session_controls(true)
	check(menu._buttons.all(func(item): return not item.target in menu.PASSTHROUGH_CHOICES), "The modes stay folded away")
	menu._hover["right_hand"] = menu.TEMP_PASSTHROUGH
	menu._sync_passthrough_choices()
	check(not menu._passthrough_choices_open, "A passing ray does not open them")
	menu._passthrough_hover_since -= menu.PASSTHROUGH_DWELL_MS
	menu._sync_passthrough_choices()
	var shown: Array = menu._buttons.filter(func(item): return item.target in menu.PASSTHROUGH_CHOICES).map(func(item): return item.target)
	check(shown == [menu.PASSTHROUGH_FULL, menu.PASSTHROUGH_WINDOW], "Resting on the button shows full and window passthrough")
	var button: Dictionary = menu._buttons.filter(func(item): return item.target == menu.TEMP_PASSTHROUGH)[0]
	var full: Dictionary = menu._buttons.filter(func(item): return item.target == menu.PASSTHROUGH_FULL)[0]
	check(full.node.position.y < button.node.position.y, "They open beneath the button")
	check(menu._tips.get(menu.TEMP_PASSTHROUGH, "") == "", "The button's tip steps aside for them")
	check(menu._activate_footer(menu.PASSTHROUGH_WINDOW) and requests == ["passthrough_mode_window"], "Choosing window mode only sets the mode")
	state["passthrough_mode"] = "window"
	menu.refresh_session_controls(true)
	check(menu._buttons.any(func(item): return item.target == menu.PASSTHROUGH_REDRAW), "PtWindow mode offers a redraw")
	check(menu._passthrough_choices_open, "The choices stay open after choosing")
	menu._hover["right_hand"] = menu.PASSTHROUGH_WINDOW
	menu._sync_passthrough_choices()
	check(menu._passthrough_choices_open, "Moving onto a choice keeps them open")
	menu._hover["right_hand"] = menu.NONE
	menu._sync_passthrough_choices()
	menu._passthrough_left_at -= menu.PASSTHROUGH_GRACE_MS
	menu._sync_passthrough_choices()
	check(not menu._passthrough_choices_open, "Leaving them for a moment folds them away")
	menu._passthrough_choices_open = true; menu.refresh_session_controls(true)
	requests.clear()
	check(menu._activate_footer(menu.PASSTHROUGH_REDRAW) and requests == ["passthrough_redraw"] and not menu._passthrough_choices_open, "Redraw starts drawing and folds the choices")
	menu._passthrough_choices_open = false
	menu.refresh_session_controls(true)
	button = menu._buttons.filter(func(item): return item.target == menu.TEMP_PASSTHROUGH)[0]
	check(menu._tips.get(menu.TEMP_PASSTHROUGH, "") == menu.I18n.t("Enable window passthrough"), "In window mode the button says so")
	requests.clear()
	check(menu._activate_footer(menu.TEMP_PASSTHROUGH) and requests == ["temporary_passthrough"], "The button itself still toggles passthrough")

	menu.free(); library.free(); surface.free(); origin.free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Passthrough window: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

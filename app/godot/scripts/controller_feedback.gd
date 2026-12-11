extends Node3D
const PointerRay := preload("res://scripts/pointer_ray.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
## Controller activity and world rays are independent of menu nodes and input ownership.
## Shared with the transport's auto-hide deadline; finish fading at that deadline.
const IDLE_SECONDS := 5.0
const FADE_SECONDS := 0.25
const WAKE_METRES := 0.08
const WAKE_RADIANS := PI / 9.0 # 20 degrees of aim direction; roll never counts.
const RELEASE_METRES := 0.06
const RELEASE_RADIANS := PI / 12.0
const ACTIVE_METRES := 0.02
const ACTIVE_RADIANS := PI / 36.0
const WINDOW_SECONDS := 1.0
const CONFIRM_SECONDS := 0.1
const SETTLE_SECONDS := 0.3
const MAX_SAMPLE_GAP := 0.1
signal woken(hand: String, reason: String)
var hands := {}
## Hands aimed by the head (external keyboard/gamepad): a reticle dot, never a beam from the eyes.
var beamless := {}

func _state(hand: String) -> Dictionary:
	if not hands.has(hand):
		hands[hand] = {"age": IDLE_SECONDS, "pointer_age": IDLE_SECONDS, "opacity": 0.0, "nodes": {}, "clock": 0.0,
			"reference": {}, "samples": [], "candidate": {}, "settled": 0.0, "settle_frames": 0, "reason": ""}
	return hands[hand]

func wake(hand: String, reason: String = "button") -> void:
	var state := _state(hand)
	var was_idle: bool = state.age >= IDLE_SECONDS and state.opacity <= 0.0
	state.age = 0.0; state.candidate.clear(); state.reason = reason
	if reason != "shortcut": state.pointer_age = 0.0
	if was_idle: woken.emit(hand, reason)

## Tracking/focus/reference changes establish a new baseline, never an activity event.
func rebase() -> void:
	for state in hands.values(): _clear_motion(state)

func _clear_motion(state: Dictionary) -> void:
	state.reference = {}; state.samples.clear(); state.candidate.clear()
	state.settled = 0.0; state.settle_frames = 0

func _turn(a: Dictionary, b: Dictionary) -> float:
	return (a.direction as Vector3).angle_to(b.direction)

func _motion(hand: String, state: Dictionary, sample: Dictionary, menu_open: bool, step: float) -> void:
	var position: Variant = sample.get("position")
	var direction: Variant = sample.get("direction")
	if not position is Vector3 or not position.is_finite() or not direction is Vector3 \
		or not direction.is_finite() or direction.length_squared() < 0.00001 or step > MAX_SAMPLE_GAP:
		_clear_motion(state); return
	var current := {"position": position, "direction": direction.normalized(), "time": state.clock}
	if state.reference.is_empty():
		state.reference = current; state.settle_frames = 1; return
	if state.settled < SETTLE_SECONDS:
		if position.distance_to(state.reference.position) >= ACTIVE_METRES or _turn(current, state.reference) >= ACTIVE_RADIANS:
			state.reference = current; state.settled = 0.0; state.settle_frames = 1; return
		state.settled += step; state.settle_frames += 1
		if state.settled < SETTLE_SECONDS or state.settle_frames < 3: return
		state.reference = current; state.samples.assign([current]); return
	# Keep recent samples across the hide boundary so the start of a deliberate
	# gesture is not discarded on the very frame the idle deadline expires.
	state.samples.append(current)
	while not state.samples.is_empty() and state.clock - state.samples[0].time > WINDOW_SECONDS:
		state.samples.pop_front()
	if state.age < IDLE_SECONDS or menu_open:
		if position.distance_to(state.reference.position) >= ACTIVE_METRES or _turn(current, state.reference) >= ACTIVE_RADIANS:
			wake(hand, "motion_active"); state.reference = current
		state.candidate.clear(); return
	if not state.candidate.is_empty():
		var candidate: Dictionary = state.candidate
		var distance: float = position.distance_to(candidate.reference.position)
		var angle := _turn(current, candidate.reference)
		if distance < RELEASE_METRES and angle < RELEASE_RADIANS:
			state.candidate.clear(); return
		candidate.frames += 1
		if state.clock - candidate.time >= CONFIRM_SECONDS and candidate.frames >= 3:
			var reason: String = candidate.reason
			wake(hand, reason); state.reference = current; state.samples.clear()
		return
	var reference: Dictionary = state.samples[0]
	var distance: float = position.distance_to(reference.position)
	var angle := _turn(current, reference)
	if distance >= WAKE_METRES or angle >= WAKE_RADIANS:
		state.candidate = {"reference": reference, "time": state.clock, "frames": 1,
			"reason": "translation" if distance >= WAKE_METRES else "aim_turn"}

func update_hand(hand: String, pose: Variant, ray: Variant, point: Variant, engaged: bool, menu_open: bool, delta: float, world_enabled: bool = true, activity: Dictionary = {}, idle_menu: bool = false, pointer_engaged: bool = true, presentation_allowed: bool = true, always_visible: bool = false) -> float:
	var state := _state(hand)
	var step := maxf(0.0, delta) if is_finite(delta) else 0.0
	state.age += step; state.pointer_age += step; state.clock += step
	# Watching video has no input visuals until an interaction panel is opened.
	# Clicks, shortcuts, motion and tracking recovery cannot bypass this gate.
	if not presentation_allowed:
		_clear_motion(state); state.opacity = 0.0
		_hide(state); return 0.0
	if not pose is Transform3D or not pose.is_finite():
		_clear_motion(state); state.opacity = 0.0
		_hide(state); return 0.0
	_motion(hand, state, activity, menu_open, step)
	if engaged: wake(hand, "input_held" if pointer_engaged else "shortcut")
	# Video menus share the activity deadline; stationary hover is not activity.
	# Photo visibility bypasses idle fading without resetting video's activity clocks.
	state.opacity = 1.0 if always_visible or (menu_open and not idle_menu) else clampf((IDLE_SECONDS - state.age) / FADE_SECONDS, 0.0, 1.0)
	var pointer_opacity: float = state.opacity if always_visible else minf(state.opacity, clampf((IDLE_SECONDS - state.pointer_age) / FADE_SECONDS, 0.0, 1.0))
	var valid: bool = world_enabled and not menu_open and pointer_opacity > 0.0 and ray != null \
		and ray[0].is_finite() and ray[1].is_finite() and ray[1].length_squared() > 0.00001
	if not valid: _hide(state); return state.opacity
	if state.nodes.is_empty(): state.nodes = _make_pointer()
	var nodes: Dictionary = state.nodes
	var origin: Vector3 = ray[0]
	var hit: bool = point is Vector3 and point.is_finite()
	var endpoint: Vector3 = point if hit else origin + ray[1].normalized() * 3.0
	var offset := endpoint - origin
	var length := offset.length()
	if length < 0.001: _hide(state); return state.opacity
	var head := bool(beamless.get(hand, false))
	nodes.line.visible = not head
	PointerRay.draw(nodes.line, origin, endpoint)
	var color := Color(1.0, 0.73, 0.24) if engaged else Color(0.85, 0.94, 1.0)
	nodes.line.material_override.set_shader_parameter("ray_color", Color(color, pointer_opacity * (0.5 if hit else 0.3)))
	for key in ["rim", "dot"]:
		nodes[key].visible = (hit or head) and HeadDot.shown(hand)
		if hit or head:
			nodes[key].global_position = endpoint - offset / length * 0.008
			var size := clampf(length * 0.0055, 0.006, 0.4)
			if head:
				nodes[key].scale = Vector3.ONE * size * HeadDot.SCALE * (HeadDot.RIM_SCALE if key == "rim" else 1.0)
				nodes[key].material_override.albedo_color = HeadDot.rim_color(pointer_opacity) if key == "rim" else HeadDot.color(pointer_opacity, engaged)
				continue
			nodes[key].scale = Vector3.ONE * size * (1.65 if key == "rim" else 1.0)
			nodes[key].material_override.albedo_color = Color(Color(0.025, 0.035, 0.045) if key == "rim" else color, pointer_opacity)
	return state.opacity

func opacity(hand: String) -> float:
	return float(hands.get(hand, {}).get("opacity", 0.0))

func awake(hand: String) -> bool:
	return float(hands.get(hand, {}).get("pointer_age", IDLE_SECONDS)) < IDLE_SECONDS

func activity_age(hand: String) -> float:
	return float(hands.get(hand, {}).get("age", IDLE_SECONDS))

func _hide(state: Dictionary) -> void:
	for node in state.nodes.values(): node.visible = false

func _make_pointer() -> Dictionary:
	var result := {}
	for key in ["line", "rim", "dot"]:
		if key == "line":
			var line := PointerRay.create(Color.WHITE, 120)
			add_child(line); result[key] = line
			continue
		var node := MeshInstance3D.new()
		var mesh := SphereMesh.new(); mesh.radius = 1.0; mesh.height = 2.0
		mesh.radial_segments = 16; mesh.rings = 8; node.mesh = mesh
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.no_depth_test = true
		# Video layers are underlays. Draw after their eye-buffer holes and menu masks.
		material.render_priority = 120 + result.size()
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visible = false; add_child(node); result[key] = node
	return result

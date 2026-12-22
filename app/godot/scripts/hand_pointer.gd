extends RefCounted
## Prefer the runtime's hand aim/select; joint recognition is a portability fallback.
## All distances below are in tracking-space metres; only the output ray is world-scaled.
const POSITION_FLAGS := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID | XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED
## Joint fallback ported from MRTK3 (BSD-3-Clause, third_party/player-licenses/mrtk3.txt):
## thumb-index tip distance over index finger length, pressed at 0.25 and released
## above 0.30 (MRTKHandsAggregatorConfig + ArticulatedHandController hysteresis).
const JOINTS := [XRHandTracker.HAND_JOINT_THUMB_TIP, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE,
	XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_DISTAL]
## Fingertips occlude each other while pinching; runtimes then infer rather than track them.
const JOINT_FLAGS := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
const PRESS_RATIO := 0.25
const RELEASE_RATIO := 0.30
## MRTK3 switches on one frame. Two consecutive samples keep that response while a lone
## noisy PICO frame cannot click; brief joint dropouts hold the state instead of cancelling.
const CONFIRM_SAMPLES := 2
const JOINT_HOLD_SECONDS := 0.25
## A joint pinch that opens and closes again this soon after a release is one flickering pinch,
## not a second click (Space Pro 14% of pinches re-pressed within 300 ms, PICO 4 Pro 1%):
## the fingers must open again before the next press.
const REPRESS_SECONDS := 0.25
## A tool may accept a fast second joint pinch in its work area, only
## after the fingertips clearly separated for two consecutive samples.
const WIDE_OPEN_RATIO := 0.50
## MRTK3 StabilizedRay half-life, in metres of sample movement rather than seconds.
const RAY_HALF_LIFE := 0.01
var source := "none"
var provider := "none"
var ray: Variant = null
var down := false
var armed := false
var _confirmed := 0
var _lost := 0.0
## PICO hand pointing only. Keep the visible start relative to the hit ray
## through brief tip occlusion, never across a change of input.
var _tip_offset: Variant = null
var space_aim := ""
var _aim_gap := 0.0
var _wrist_yaw := 0.0
var _wrist_gap := 0.0
var _menu_down := false
var _since_release := INF
## Optional work-area check on the filtered ray. Menus keep the full debounce.
var allow_quick_pinch: Callable
var _wide_samples := 0
## Set while a re-close right after a release is held back until the fingers open again.
var absorbing := false
## PICO: the runtime's pinch_ext/value with PICO's own thresholds (its OpenXR pack presses above 0.8
## and releases at 0.25) instead of the runtime's boolean, which flickered with the fingers apart on
## PICO 4 Ultra. Set by the player; other runtimes keep their own boolean.
const RUNTIME_PRESS_VALUE := 0.8
const RUNTIME_RELEASE_VALUE := 0.25
static var runtime_value_pinch := false
## PICO documents XR_EXT_hand_interaction only for PICO 4 Ultra, with a 5.13.0 pinch-ray
## defect. A profile that stays silent while joints are tracked is distrusted for this run.
const RUNTIME_SILENCE_SECONDS := 0.5
const RUNTIME_MISSED_PINCHES := 2
const AUDIT_CLOSED_SECONDS := 0.06
var runtime_trusted := true
var _runtime_confirmed := false
var _runtime_silent := 0.0
var _audit_closed := 0.0
var _audit_selected := false
var _audit_missed := 0

const HAND_PROFILES := ["/interaction_profiles/ext/hand_interaction_ext", "/interaction_profiles/microsoft/hand_interaction"]
const SIMPLE_PROFILE := "/interaction_profiles/khr/simple_controller"

static func is_hand_profile(tracker: XRPositionalTracker, allow_simple: bool = false) -> bool:
	return tracker != null and (tracker.get_tracker_profile() in HAND_PROFILES or
		(allow_simple and tracker.get_tracker_profile() == SIMPLE_PROFILE))

## Godot Vendors exposes XR_FB_hand_tracking_aim on a dedicated tracker (default pose).
## Action profiles expose the runtime's mapped aim and trigger_click on left/right_hand.
static func runtime_sample(tracker: XRPositionalTracker, space: Transform3D, scale: float, meta: bool) -> Dictionary:
	var result := {"source": "hand", "provider": "meta_aim" if meta else "hand_profile"}
	if tracker == null: return result
	var selected: Variant = tracker.get_input("index_pinch" if meta else "trigger_click")
	var value: Variant = null if meta or not runtime_value_pinch else tracker.get_input("trigger")
	if value is float and is_finite(value):
		# update() applies the release threshold once the pointer is down.
		result["pinch_value"] = value
		selected = value > RUNTIME_PRESS_VALUE
	if not selected is bool: return result
	result["pinched"] = selected
	if meta:
		result["menu_pressed"] = tracker.get_input("menu_pressed") == true
		# Palm-facing system/menu gestures own the hand: never select or drag content.
		if tracker.get_input("system_gesture") == true or tracker.get_input("menu_gesture") == true:
			return result
	var pose_name := "default" if meta else "aim"
	if not tracker.has_pose(pose_name): return result
	var pose := tracker.get_pose(pose_name)
	if not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return result
	var transform := pose.transform
	if not transform.is_finite() or not space.is_finite() or not is_finite(scale) or scale <= 0: return result
	var direction := space.basis * -transform.basis.z
	if direction.length_squared() < 0.001: return result
	result["ray"] = [space * (transform.origin * scale), direction.normalized()]
	result["pose"] = Transform3D((space.basis*transform.basis).orthonormalized(),result.ray[0])
	return result

## Stateless reading of a hand profile's select, for gestures that only need "is it pinched".
static func runtime_pinched(tracker: XRPositionalTracker) -> bool:
	var value: Variant = tracker.get_input("trigger") if runtime_value_pinch else null
	if value is float and is_finite(value): return value > RUNTIME_PRESS_VALUE
	return tracker.get_input("trigger_click") == true

static func is_optical(tracker: XRHandTracker) -> bool:
	return tracker != null and tracker.has_tracking_data and tracker.hand_tracking_source in [
		XRHandTracker.HAND_TRACKING_SOURCE_UNKNOWN, XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED]

## Motion gestures need the physical pinch, not the origin of the runtime's aim ray.
## Missing joints must not invalidate the independent official click/select path.
static func pinch_position(tracker: XRHandTracker, space: Transform3D, scale: float, infer_tips: bool = false) -> Variant:
	if not is_optical(tracker) or not space.is_finite() or not is_finite(scale) or scale <= 0: return null
	# The pinching fingers can hide one another. Drawing accepts valid
	# estimates only while the index knuckle itself is still tracked.
	var required := POSITION_FLAGS
	if infer_tips and tracker.get_hand_joint_flags(XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL) & POSITION_FLAGS == POSITION_FLAGS:
		required = JOINT_FLAGS
	var point := Vector3.ZERO
	for joint in [XRHandTracker.HAND_JOINT_THUMB_TIP, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP]:
		if tracker.get_hand_joint_flags(joint) & required != required: return null
		var tip := tracker.get_hand_joint_transform(joint).origin
		if not tip.is_finite(): return null
		point += tip * 0.5
	return space * (point * scale)

## Reference placement needs a tracked palm position, independently of wrist/aim orientation.
static func palm_position(tracker: XRHandTracker, space: Transform3D, scale: float) -> Variant:
	if not is_optical(tracker) or not space.is_finite() or not is_finite(scale) or scale<=0: return null
	var joint := XRHandTracker.HAND_JOINT_PALM
	if tracker.get_hand_joint_flags(joint)&POSITION_FLAGS!=POSITION_FLAGS: return null
	var point := tracker.get_hand_joint_transform(joint).origin
	return space*(point*scale) if point.is_finite() else null

## The physical wrist carries roll even when the runtime stabilizes its aim ray.
static func grip_pose(tracker: XRHandTracker, space: Transform3D, scale: float) -> Variant:
	if not is_optical(tracker) or not space.is_finite() or not is_finite(scale) or scale<=0: return null
	var joint := XRHandTracker.HAND_JOINT_WRIST
	var flags := POSITION_FLAGS | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_VALID | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_TRACKED
	if tracker.get_hand_joint_flags(joint)&flags!=flags: return null
	var pose := tracker.get_hand_joint_transform(joint)
	if not pose.is_finite() or absf(pose.basis.determinant())<0.001: return null
	return Transform3D((space.basis*pose.basis).orthonormalized(),space*(pose.origin*scale))

const OPEN_FINGERS := [
	[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP],
	[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP],
	[XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_RING_FINGER_TIP],
	[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_INTERMEDIATE, XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP]]

## Palm motion uses optical joints independently of the optional pointing/aim pose.
static func palm_sample(tracker: XRHandTracker, hand: String, head: Transform3D, space: Transform3D, scale: float,
		meta_aim: XRPositionalTracker = null, interaction: XRPositionalTracker = null) -> Dictionary:
	if not is_optical(tracker) or not head.is_finite() or not space.is_finite() or not is_finite(scale) or scale <= 0: return {}
	var required := [XRHandTracker.HAND_JOINT_PALM, XRHandTracker.HAND_JOINT_WRIST, XRHandTracker.HAND_JOINT_THUMB_TIP,
		OPEN_FINGERS[0][0], OPEN_FINGERS[0][2], OPEN_FINGERS[3][0]]
	var points := {}
	for joint in required:
		if tracker.get_hand_joint_flags(joint) & POSITION_FLAGS != POSITION_FLAGS: return {}
		var point := tracker.get_hand_joint_transform(joint).origin
		if not point.is_finite(): return {}
		points[joint] = point
	var index: Vector3 = points[OPEN_FINGERS[0][0]]
	var pinky: Vector3 = points[OPEN_FINGERS[3][0]]
	var width := index.distance_to(pinky)
	if width < 0.035 or width > 0.13: return {}
	var wrist: Vector3 = points[XRHandTracker.HAND_JOINT_WRIST]
	var extended := 0
	for finger in OPEN_FINGERS:
		var valid := true
		for joint in finger:
			if tracker.get_hand_joint_flags(joint) & POSITION_FLAGS != POSITION_FLAGS:
				valid = false; break
			var point := tracker.get_hand_joint_transform(joint).origin
			if not point.is_finite(): valid = false; break
			points[joint] = point
		if not valid: continue
		var root: Vector3 = points[finger[0]]; var middle: Vector3 = points[finger[1]]; var tip: Vector3 = points[finger[2]]
		if (middle-root).length() >= 0.006 and (tip-middle).length() >= 0.006 \
			and (middle-root).normalized().dot((tip-middle).normalized()) >= 0.35 \
			and tip.distance_to(wrist) >= root.distance_to(wrist) + width * 0.30: extended += 1
	# A relaxed open hand often has a bent/partly occluded little finger.
	var open := extended >= 3
	var pinched: bool = points[XRHandTracker.HAND_JOINT_THUMB_TIP].distance_to(points[XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP]) < width * 0.3
	var blocked := false
	var provider := "joints"
	if meta_aim != null:
		provider = "meta_aim"
		pinched = pinched or meta_aim.get_input("index_pinch") == true
		blocked = meta_aim.get_input("system_gesture") == true or meta_aim.get_input("menu_gesture") == true or meta_aim.get_input("menu_pressed") == true
	elif is_hand_profile(interaction, true):
		provider = "hand_profile"
		pinched = pinched or runtime_pinched(interaction)
	var position: Vector3 = space * (points[XRHandTracker.HAND_JOINT_PALM] * scale)
	var normal: Vector3 = space.basis * (index-pinky).cross(points[XRHandTracker.HAND_JOINT_PALM]-wrist)
	if hand == "left_hand": normal = -normal
	var forward := -head.basis.z; forward.y = 0
	if forward.length_squared() < 0.001 or normal.length_squared() < 0.000001: return {}
	forward = forward.normalized()
	var right := forward.cross(Vector3.UP)
	var offset := (position-head.origin) / scale
	var in_front := offset.dot(forward) >= 0.08 and offset.dot(forward) <= 1.1 \
		and absf(offset.dot(right)) <= 0.8 and offset.y >= -0.8 and offset.y <= 0.4
	var facing_dot := normal.normalized().dot((head.origin-position).normalized())
	# Side-on sweeps are natural too; runtime system gestures retain priority.
	var facing := facing_dot < 0.65
	return {"tracked": true, "open": open, "pinched": pinched, "blocked": blocked,
		"eligible": in_front and facing and open and not pinched and not blocked,
		"position": position, "provider": provider, "space": space,
		"extended": extended, "in_front": in_front, "facing_dot": facing_dot}

## `trust_runtime` is the pointer's audit of the hand profile (see `_audit_runtime`).
static func sample(tracker: XRHandTracker, hand: String, head: Transform3D, space: Transform3D, scale: float,
		meta_aim: XRPositionalTracker = null, interaction: XRPositionalTracker = null, trust_runtime: bool = true) -> Dictionary:
	if not is_optical(tracker): return {}
	# A temporarily invalid official pose cancels, rather than changing recognizer mid-pinch.
	if meta_aim != null: return runtime_sample(meta_aim, space, scale, true)
	var joints := joint_sample(tracker, hand, head, space, scale)
	if trust_runtime and is_hand_profile(interaction, true):
		var result := runtime_sample(interaction, space, scale, false)
		# Joint geometry audits runtimes that advertise hand selection without delivering it.
		if joints.has("ratio"): result["joint_ratio"] = joints.ratio
		return result
	return joints

## Thumb-index distance normalized by index finger length; INF when joints cannot say.
static func pinch_ratio(tracker: XRHandTracker) -> float:
	var points: Array[Vector3] = []
	for joint in JOINTS:
		if tracker == null or tracker.get_hand_joint_flags(joint) & JOINT_FLAGS != JOINT_FLAGS: return INF
		var point := tracker.get_hand_joint_transform(joint).origin
		if not point.is_finite(): return INF
		points.append(point)
	var finger := points[2].distance_to(points[3]) + points[3].distance_to(points[4]) + points[4].distance_to(points[1])
	if finger < 0.04 or finger > 0.14: return INF
	return points[0].distance_to(points[1]) / finger

## MRTK3 HandRay dynamic pivot: a head-relative shoulder estimate that follows the hand.
static func ray_pivot(hand: String, head: Transform3D, knuckle: Vector3, scale: float) -> Vector3:
	var basis := head.basis.orthonormalized()
	var local := basis.inverse() * (knuckle - head.origin) / scale
	var right := hand == "right_hand"
	var x := clampf((0.03 if right else -0.03) + 0.65 * local.x, 0.08 if right else -0.15, 0.15 if right else -0.08)
	var y := clampf(-0.1 + minf(0.65 * local.y, 0), -0.6, -0.2)
	return head.origin + basis * (Vector3(x, y, -0.08) * scale)

static func joint_sample(tracker: XRHandTracker, hand: String, head: Transform3D, space: Transform3D, scale: float,
		allow_knuckle_only := false) -> Dictionary:
	# Preserve optical ownership on invalid joints; never fall back to an emulated trigger.
	var result := {"source": "hand", "provider": "joints"}
	var ratio := pinch_ratio(tracker)
	if not is_finite(ratio):
		if not allow_knuckle_only or tracker == null: return result
		if tracker.get_hand_joint_flags(XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL) & POSITION_FLAGS != POSITION_FLAGS: return result
	if not head.is_finite() or not space.is_finite() or not is_finite(scale) or scale <= 0: return result
	# The knuckle does not move as the fingers close, so selecting does not pull the ray.
	var knuckle := space * (tracker.get_hand_joint_transform(XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL).origin * scale)
	var direction := knuckle - ray_pivot(hand, head, knuckle, scale)
	var forward := -head.basis.z
	forward.y = 0
	if forward.length_squared() < 0.001: return result
	# Resting hands and hands behind the head must not accidentally open the player.
	if not knuckle.is_finite() or direction.length() < 0.05 * scale or (knuckle - head.origin).dot(forward.normalized()) < 0.08 * scale:
		return result
	result["ray"] = [knuckle, direction.normalized()]
	result["ratio"] = ratio
	result["scale"] = scale
	return result

## PICO with eye pointing paused. Keep the raised-hand check, pinch and tip
## marker independent of aim. A runtime ray starting at the eyes must not
## reintroduce gaze when the viewer explicitly switched it off.
func prefer_space_aim(sample: Dictionary, interaction: XRPositionalTracker, space: Transform3D,
		scale: float, head: Vector3, delta: float) -> void:
	if not sample.has("ray"): return
	if sample.provider != "hand_profile":
		sample["space_aim"] = "joints"
		return
	var using_aim := space_aim in ["native", "held"]
	# Never switch to a different hit ray in the middle of a drag or on release.
	if down and not using_aim:
		sample["space_aim"] = "joints"
		return
	var aim: Variant = runtime_sample(interaction, space, scale, false).get("ray")
	var reason := "unavailable"
	if aim != null:
		var origin: Vector3 = aim[0]
		var to_head := origin.distance_to(head)
		if to_head > 0.10 * scale and origin.distance_to(sample.ray[0]) < to_head:
			sample["ray"] = aim
			sample["smooth"] = false
			sample["space_aim"] = "native"
			return
		reason = "near_head"
	if down and using_aim:
		_aim_gap += maxf(delta, 0.0)
		if _aim_gap < JOINT_HOLD_SECONDS:
			sample["ray"] = ray
			sample["smooth"] = false
			sample["space_aim"] = "held"
			return
		sample.erase("ray") # Cancel the capture, never release on the other target.
	elif using_aim:
		# Seed the joint filter at the knuckle, not partway from the last aim pose.
		sample["smooth"] = false
	sample["space_aim"] = reason

## PICO 4 family: requesting hand interaction can cost the controllers their
## poses. Use the palm's long axis for yaw only when pointing with joints.
## The middle knuckle stays put as the index and thumb close.
static func wrist_yaw(tracker: XRHandTracker, basis: Basis, direction: Vector3) -> Variant:
	const WRIST := XRHandTracker.HAND_JOINT_WRIST
	const MIDDLE := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL
	if tracker.get_hand_joint_flags(WRIST) & POSITION_FLAGS != POSITION_FLAGS or \
			tracker.get_hand_joint_flags(MIDDLE) & POSITION_FLAGS != POSITION_FLAGS: return null
	var axis := tracker.get_hand_joint_transform(MIDDLE).origin - tracker.get_hand_joint_transform(WRIST).origin
	if not axis.is_finite() or axis.length() < 0.04 or axis.length() > 0.14: return null
	var palm := (basis * axis).normalized()
	var forward := Vector3(direction.x, 0, direction.z)
	palm.y = 0
	# An upright palm has no reliable horizontal heading. Ease out as it turns back.
	if palm.length() < 0.2 or forward.length_squared() < 0.001: return null
	var weight := smoothstep(0.2, 0.55, palm.length()) * smoothstep(0.0, 0.4, forward.normalized().dot(palm.normalized()))
	return clampf(forward.signed_angle_to(palm, Vector3.UP) * 0.9, -PI / 4, PI / 4) * weight

func _steer_joints(raw: Array, yaw: Variant, delta: float, first: bool) -> Array:
	var dt := maxf(delta, 0.0)
	_wrist_gap = _wrist_gap + dt if yaw == null else 0.0
	# Never drop the correction under a held pinch or on its release frame.
	if yaw != null or (not down and _wrist_gap >= JOINT_HOLD_SECONDS):
		var target := float(yaw) if yaw != null else 0.0
		# Follow deliberate turns quickly, but damp tremor and ease out a lost axis.
		var turn := smoothstep(1.0, 5.0, rad_to_deg(absf(target - _wrist_yaw))) if yaw != null else 0.0
		var response := lerpf(0.035, 0.012, turn)
		_wrist_yaw = target if first else lerpf(_wrist_yaw, target, 1.0 - exp(-dt / response))
	return [raw[0], raw[1].rotated(Vector3.UP, _wrist_yaw)]

func update(input: Dictionary, delta: float) -> Dictionary:
	space_aim = input.get("space_aim", "")
	if space_aim != "held": _aim_gap = 0.0
	var next_source := str(input.get("source", "none"))
	var next_provider := str(input.get("provider", "joints" if next_source == "hand" else next_source))
	var native := next_source == "hand" and next_provider in ["meta_aim", "hand_profile"]
	var next_ray: Variant = input.get("ray")
	var ratio := float(input.get("ratio", INF))
	if native and next_provider == "hand_profile" and input.get("pinch_value") is float:
		var value: float = input.pinch_value
		input = input.duplicate()
		input["pinched"] = value > (RUNTIME_RELEASE_VALUE if down and next_provider == provider else RUNTIME_PRESS_VALUE)
	if next_ray != null and (not next_ray[0].is_finite() or not next_ray[1].is_finite() or next_ray[1].length_squared() < 0.001):
		next_ray = null
	if next_source == "hand" and ((native and not input.get("pinched") is bool) or (not native and not is_finite(ratio))): next_ray = null
	if next_source == "hand" and next_provider == "hand_profile" and runtime_trusted: _audit_runtime(input, delta)
	var changed := next_source != source or next_provider != provider
	if changed: _tip_offset = null
	# A still-tracked knuckle can keep aiming when the tips disappear together.
	# Only continue an established hand ray. PICO still owns both click edges.
	var partial: bool = native and next_ray != null and input.get("knuckle_only", false)
	if partial:
		_lost += maxf(delta, 0.0)
		if _tip_offset == null or ray == null or _lost >= JOINT_HOLD_SECONDS: next_ray = null
	if changed or next_ray == null: _wide_samples = 0
	if not native and next_source == "hand" and not changed and ray != null and next_ray == null:
		_lost += clampf(delta, 0, 0.1)
		if _lost < JOINT_HOLD_SECONDS:
			return {"pressed": false, "released": false, "cancelled": false, "menu": false}
	if not partial: _lost = 0
	var cancelled := changed or (ray != null and next_ray == null)
	if cancelled:
		down = false
		armed = false
		_confirmed = 0
		_since_release = INF
		absorbing = false
	_since_release += clampf(delta, 0, 0.1)
	source = next_source
	provider = next_provider
	var was_tracked := ray != null
	if changed or next_ray == null or not input.has("wrist_yaw"):
		_wrist_yaw = 0.0
		_wrist_gap = 0.0
	if next_ray != null and input.has("wrist_yaw"):
		next_ray = _steer_joints(next_ray, input.wrist_yaw, delta, changed or not was_tracked)
	# A runtime's click on our own joint ray (gaze_pinch.gd hand_sample) asks for the joint ray's filter.
	if next_ray != null and source == "hand" and (not native or input.get("smooth", false)) and was_tracked and not changed:
		var half := RAY_HALF_LIFE * float(input.get("scale", 1.0))
		ray = [_decay(ray[0], next_ray[0], half), _decay(ray[1], next_ray[1], RAY_HALF_LIFE).normalized()]
	else:
		ray = next_ray
	# A joint dropout returns above with both ray and marker intact. Only
	# Space Pro's knuckle-only samples may carry the offset onto a new ray.
	var tip: Variant = input.get("tip_midpoint")
	if ray != null and tip is Vector3:
		_tip_offset = tip - ray[0]
	elif ray == null or not partial:
		_tip_offset = null
	var menu_down: bool = native and next_provider == "meta_aim" and input.get("menu_pressed", false) == true
	var event := {"pressed": false, "released": false, "cancelled": cancelled,
		"menu": menu_down and not _menu_down and not changed}
	_menu_down = menu_down
	if source != "hand" or ray == null: return event
	if native:
		# Runtime selection is already recognized/debounced. Do not add joint thresholds,
		# the fallback's 60ms delay, or another ray filter to the official result.
		var pinched: bool = input.pinched
		if not armed:
			if not pinched: armed = true
		elif pinched != down:
			down = pinched
			event["pressed" if down else "released"] = true
		return event
	# Reacquisition while pinching cannot activate anything. First open, then pinch.
	var opening := ratio > RELEASE_RATIO
	if ratio >= WIDE_OPEN_RATIO:
		_wide_samples = mini(_wide_samples + 1, CONFIRM_SAMPLES)
	elif _wide_samples < CONFIRM_SAMPLES:
		_wide_samples = 0
	if armed and not down and not absorbing and ratio <= PRESS_RATIO and _since_release < REPRESS_SECONDS:
		absorbing = _wide_samples < CONFIRM_SAMPLES or not allow_quick_pinch.is_valid() or not allow_quick_pinch.call(ray)
		if absorbing: _wide_samples = 0
	elif absorbing and opening: absorbing = false
	var closing := ratio <= PRESS_RATIO and not absorbing
	if (not armed and opening) or (armed and not down and closing) or (down and opening):
		_confirmed += 1
		if _confirmed >= CONFIRM_SAMPLES:
			_confirmed = 0
			if not armed:
				armed = true
			elif down:
				down = false
				event.released = true
				_since_release = 0.0
			else:
				down = true
				_wide_samples = 0
				event.pressed = true
	else:
		_confirmed = 0
	return event

func beam_start() -> Vector3:
	return ray[0] + _tip_offset if _tip_offset != null else ray[0]

func has_beam_tip() -> bool:
	return source == "hand" and ray != null and _tip_offset != null

func clear_beam_tip() -> void:
	_tip_offset = null

## MRTK3 StabilizedRay.DynamicExpDecay: jitter is damped, deliberate motion passes.
static func _decay(from: Vector3, to: Vector3, half_life: float) -> Vector3:
	return from.lerp(to, 1.0 - pow(0.5, from.distance_to(to) / half_life))

func _audit_runtime(input: Dictionary, delta: float) -> void:
	var joint_ratio := float(input.get("joint_ratio", INF))
	# Without a tracked joint pinch there is no better recognizer to fall back to.
	if not is_finite(joint_ratio):
		_runtime_silent = 0; _audit_closed = 0
		return
	if input.get("ray") == null or not input.get("pinched") is bool:
		_runtime_silent += clampf(delta, 0, 0.1)
		if _runtime_silent >= RUNTIME_SILENCE_SECONDS: runtime_trusted = false
		return
	_runtime_silent = 0
	if input.pinched:
		_audit_selected = true; _runtime_confirmed = true
	if _runtime_confirmed: return
	if joint_ratio <= PRESS_RATIO:
		_audit_closed += clampf(delta, 0, 0.035)
	elif joint_ratio > RELEASE_RATIO:
		if _audit_closed >= AUDIT_CLOSED_SECONDS and not _audit_selected:
			_audit_missed += 1
			if _audit_missed >= RUNTIME_MISSED_PINCHES: runtime_trusted = false
		_audit_closed = 0; _audit_selected = false

## Sweeps are displacement gestures. Finger articulation never arms this recognizer.
static func sweep_sample(tracker: XRHandTracker, head: Transform3D, space: Transform3D, scale: float,
		meta_aim: XRPositionalTracker = null, interaction: XRPositionalTracker = null) -> Dictionary:
	if not is_optical(tracker) or not head.is_finite() or not space.is_finite() or not is_finite(scale) or scale <= 0: return {}
	var palm := XRHandTracker.HAND_JOINT_PALM
	if tracker.get_hand_joint_flags(palm) & POSITION_FLAGS != POSITION_FLAGS: return {}
	var local := tracker.get_hand_joint_transform(palm).origin
	if not local.is_finite(): return {}
	var position := space * (local * scale)
	var offset := head.basis.inverse() * (position - head.origin) / scale
	var pinched := false; var blocked := false
	var provider := "joints"
	if meta_aim:
		provider = "meta_aim"; pinched = meta_aim.get_input("index_pinch") == true
		blocked = meta_aim.get_input("system_gesture") == true or meta_aim.get_input("menu_gesture") == true or meta_aim.get_input("menu_pressed") == true
	elif is_hand_profile(interaction, true):
		provider = "hand_profile"; pinched = runtime_pinched(interaction)
	var thumb := XRHandTracker.HAND_JOINT_THUMB_TIP; var index := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
	if tracker.get_hand_joint_flags(thumb) & POSITION_FLAGS == POSITION_FLAGS and tracker.get_hand_joint_flags(index) & POSITION_FLAGS == POSITION_FLAGS:
		pinched = pinched or tracker.get_hand_joint_transform(thumb).origin.distance_to(tracker.get_hand_joint_transform(index).origin) < 0.022
	return {"tracked": true, "position": position, "provider": provider, "space": space,
		"eligible": offset.z < -0.08 and offset.z > -1.2 and absf(offset.x) < 0.95 and offset.y > -0.85 and offset.y < 0.5,
		"pinched": pinched, "blocked": blocked}

extends Node3D
## The two tower faces consume one already-presented flat movie. No decoding,
## presentation clock, caption surface or extra viewport belongs to the towers.
signal showing_changed(showing: bool)

const Layers := preload("res://scripts/video_layer.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const LIFT := 0.035 # Same clearance from the opaque backing as the cinema screen.

var showing := false
var _video: Node3D
var _layers: Layers
var _faces: Array[MeshInstance3D] = []
var _anchors: Array[Transform3D] = []
var _size := Vector2.ZERO
var _placed_size := Vector2.ZERO
var _lease: Binding
var _picture := ShaderMaterial.new()
var _cached_from := Transform3D.IDENTITY
var _cached_origin := Transform3D.IDENTITY
var _cached_main := PackedFloat32Array()
var _cached_copies := PackedFloat32Array()

## The bridge validates records before Godot calls xrEndFrame. Only this
## engine line reports the eventual compositor rejection. Keep YVR's
## thread-safe counter, but ignore session, timing and validation errors.
class SideWatch extends Layers.YvrVrLayer.FrameWatch:
	const LIMIT := REFUSED + "! [XR_ERROR_LAYER_LIMIT_EXCEEDED]"
	const INVALID := REFUSED + "! [XR_ERROR_LAYER_INVALID]"
	func _log_message(message: String, error: bool) -> void:
		if not message.begins_with(REFUSED): return
		var line := message.strip_edges()
		if line == LIMIT or line == INVALID:
			super._log_message(message, error)

var _watch: SideWatch
var _watch_session := -1
var _checked_frame := -1
var _refusals := 0

## The desktop preview feeds a Godot texture instead of a leased native frame.
## Borrow its RID only for the shared material, never as an owned GL wrapper.
class PreviewBinding extends Binding:
	func color_texture() -> RID:
		var image: Variant = material.get_shader_parameter("color_texture") if material else null
		return image.get_rid() if image is Texture2D else RID()

var _preview := PreviewBinding.new()

func _init() -> void:
	process_priority = 100 # After the player claims or retires this frame's lease.
	set_process(false)
	for side in ["Left", "Right"]:
		var face := MeshInstance3D.new()
		face.name = side
		face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		face.visible = false
		add_child(face)
		_faces.append(face)

## Called by the scene after placing the flat main picture. Both anchors
## describe the physical backing in world metres with +Z towards the audience.
func sync(video: Node3D, left: Transform3D, right: Transform3D, size := Vector2(16, 9)) -> void:
	if not is_instance_valid(video) or size.x <= 0.0 or size.y <= 0.0 or not size.is_finite() \
			or not left.is_finite() or not right.is_finite():
		clear()
		return
	if _video != video or _layers != video.video_layer:
		clear()
		_video = video
		_layers = video.video_layer
		if _layers: _layers.set_side_screens(self)
		set_process(true)
	if size != _size or _anchors.is_empty() or left != _anchors[0] or right != _anchors[1]:
		_anchors.assign([left, right])
		_size = size
		_placed_size = Vector2.ZERO

func clear() -> void:
	set_process(false)
	_stop_watch()
	if _layers: _layers.set_side_screens(null)
	_layers = null
	_video = null
	_unshare()
	_present(null)
	for face in _faces: face.mesh = null
	_placed_size = Vector2.ZERO
	_cached_main.clear()
	_cached_copies.clear()

func _exit_tree() -> void:
	clear()

func _stop_watch() -> void:
	if not _watch: return
	OS.remove_logger(_watch)
	_watch = null
	_refusals = 0

func _playing() -> bool:
	return _video.requested_play and _video.media.state == "playing"

func _refused() -> bool:
	if not _watch: return false
	if _layers.generation != _watch_session or not _layers.side_screens_shown(self) or not _playing():
		_stop_watch()
		return false
	# Several show() calls or log lines can belong to one frame. Require
	# three consecutive refused frames, not three lines in one update.
	var frame := Engine.get_process_frames()
	if frame == _checked_frame: return false
	var refused := _watch.take() > 0
	_refusals = _refusals + 1 if refused and frame == _checked_frame + 1 else 0
	_checked_frame = frame
	if _refusals < 3: return false
	_stop_watch()
	_layers.reject_side_screens(self)
	DiagnosticLog.record("concert_side_layers_refused", {"generation": _watch_session})
	return true

func _unshare() -> void:
	if _lease: _lease.unshare(_picture)
	_lease = null
	_preview.material = null

func restore_visibility() -> void:
	for face in _faces: face.visible = showing

func _present(target: Material) -> void:
	if target == _faces[0].material_override and showing == (target != null): return
	for face in _faces:
		face.material_override = target
	if showing != (target != null):
		showing = target != null
		restore_visibility()
		showing_changed.emit(showing)

func _place() -> bool:
	if not is_visible_in_tree() or not is_instance_valid(_video) or not _video.panel \
			or _video.geometry != Geometry.Geometry.FLAT or _video.screen_curve > 0.0 \
			or _video.panel.mesh != _video._flat or _video.parked or _video.browser_screen_owned \
			or _video.alpha_requested or _video.packed_file or _video._cinema_alpha_overlay:
		return false
	var size: Vector2 = _video._flat.size
	if not size.is_finite() or size.x <= 0.0 or size.y <= 0.0: return false
	if _placed_size != size:
		var fit := minf(_size.x / size.x, _size.y / size.y)
		for i in 2:
			var pose := _anchors[i].orthonormalized()
			pose.origin += pose.basis.z * LIFT
			pose.basis = pose.basis.scaled(Vector3.ONE * fit)
			_faces[i].mesh = _video._flat
			_faces[i].global_transform = pose
		_placed_size = size
		_cached_main.clear()
	return true

## Called inside VideoLayer.show, after computing every eye's final imageRect
## and content alignment. Carry the sub-quad offset and rotation through the
## change of plane. Replacing its pose outright would break mirrored or
## rotated films and independently aligned stereo eyes.
func layer_copies(surface: Node3D, origin: Node3D, main: PackedFloat32Array) -> PackedFloat32Array:
	if surface != _video or not _place() or _refused(): return PackedFloat32Array()
	var panel: Transform3D = surface.panel.global_transform
	var space := origin.global_transform
	if panel == _cached_from and space == _cached_origin and main == _cached_main:
		return _cached_copies
	var inverse := space.affine_inverse()
	var from := inverse * panel
	var scale := from.basis.get_scale()
	if scale.x <= 0.0 or not is_equal_approx(scale.x, scale.y): return PackedFloat32Array()
	var to_local_basis := from.basis.orthonormalized().transposed()
	var copies := PackedFloat32Array()
	for face in _faces:
		var to := inverse * face.global_transform
		var turn := to.basis.orthonormalized() * to_local_basis
		var ratio := to.basis.get_scale().x / scale.x
		var records := main.duplicate()
		for j in range(0, records.size(), Layers.STRIDE):
			var centre := Vector3(main[j+2], main[j+3], main[j+4])
			var rotation := Quaternion(main[j+5], main[j+6], main[j+7], main[j+8])
			centre = to.origin + turn * (centre - from.origin) * ratio
			var q := (turn.get_rotation_quaternion() * rotation).normalized()
			records[j+2] = centre.x; records[j+3] = centre.y; records[j+4] = centre.z
			records[j+5] = q.x; records[j+6] = q.y; records[j+7] = q.z; records[j+8] = q.w
			records[j+13] *= ratio; records[j+14] *= ratio
		copies.append_array(records)
	_cached_main = main
	_cached_origin = space
	_cached_from = panel
	_cached_copies = copies
	return copies

func _process(_delta: float) -> void:
	if not is_instance_valid(_video):
		clear()
		return
	var target: Material
	if _place() and _video.panel.is_visible_in_tree():
		if _video.video_layer_shown:
			if _layers and _layers.side_screens_shown(self): target = _video.panel.material_override
		elif _video.panel.material_override == _video.material and _share_picture():
			target = _picture
	if target and _video.video_layer_shown and _playing():
		if not _watch:
			_watch = SideWatch.new()
			_watch_session = _layers.generation
			_checked_frame = Engine.get_process_frames()
			OS.add_logger(_watch)
	else:
		_stop_watch()
	if target != _picture and _lease: _unshare()
	_present(target)

func _share_picture() -> bool:
	var binding: Binding = _video._binding
	if binding.layer: return false
	if binding.material == null: binding = _preview
	if binding != _lease: _unshare()
	if binding == _preview: _preview.material = _video.material
	if not binding.material or not binding.shown_texture().is_valid(): return false
	_lease = binding
	var parameters := binding.shared_parameters()
	# PiP and all subtitles belong to the main screen. Use the exact shader
	# variant that is already displaying the picture (including OES and depth).
	parameters.separate_subtitles = true
	binding.share_with(_picture, parameters, false, binding.material.shader)
	_picture.render_priority = binding.material.render_priority
	return true

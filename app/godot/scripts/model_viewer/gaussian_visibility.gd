extends RefCounted
## One in-flight job per model. Only the completed order crosses the thread
## boundary. The immutable atlases never travel through the per-pose worker.
const GUARD := 0.09 # radians, wider than the sort trigger
const ROTATE_COS := 0.99939 # 2 degrees
const ORDER_WIDTH := 1024

var cloud: RefCounted
var _selection_lock: Mutex
var selected := 0
var eligible := 0
var candidates := 0
var projected_area := 0.0
var groups := 0
var worker_us := 0
var updates := 0
var order_changed := false
var _replace_order := false
var focal := 0.0
var tangents := Vector2.ZERO
var eye := 0.0
var quality := 1.25
var focus := false
var full_detail := false
var distance_lod := false
var balanced := false
var _last_balanced := false
var _last_distance := false
var _last_focus := false
var _task := -1
var _front := PackedByteArray()
var _back := PackedByteArray()
var _stats := PackedFloat32Array()
var _cost := 0
var _last := Transform3D.IDENTITY
var _last_lens := Vector4.ZERO
var _last_budget := -1
var _last_quality := -1.0
# The headset's projection is common to the room and every decoration.
# Store only values, never a camera, viewport or XR session reference.
static var _lens_interface := 0
static var _refresh_lens_at := 0
static var _stereo_tangents := Vector2.ZERO
static var _stereo_eye := 0.0
static var _stereo_focal := 0.0
var _centre := Vector3.ZERO

func setup(model: Dictionary) -> void:
	cloud = model.cloud
	_selection_lock = model.selection_lock
	_centre = (model.bounds as AABB).get_center()

func front_bytes() -> PackedByteArray:
	return _front

func is_running() -> bool:
	return _task >= 0

func _lens(viewport: Viewport) -> void:
	var xr := XRServer.primary_interface if viewport.use_xr else null
	if xr and xr.is_initialized() and xr.get_view_count() >= 2:
		_stereo(xr, Time.get_ticks_msec())
	else:
		_project(viewport.get_visible_rect().size, viewport.get_camera_3d(), null)

func _stereo(xr: Object, now: int) -> void:
	if _lens_interface != xr.get_instance_id() or now >= _refresh_lens_at:
		_project(Vector2(xr.get_render_target_size()), null, xr)
		_stereo_tangents = tangents
		_stereo_eye = eye
		_stereo_focal = focal
		_lens_interface = xr.get_instance_id()
		_refresh_lens_at = now + 250
	else:
		tangents = _stereo_tangents
		eye = _stereo_eye
		focal = _stereo_focal

func _project(size: Vector2, camera: Camera3D, xr: Object) -> void:
	var stereo := xr != null
	var span := Vector2.ZERO
	var pixels := 0.0
	if stereo or camera:
		for i in (2 if stereo else 1):
			var p: Projection = xr.get_projection_for_view(i, 1.0, .05, 100.0) if stereo else camera.get_camera_projection()
			if not Vector4(p.x.x, p.y.y, p.z.x, p.z.y).is_finite() or absf(p.x.x) < .01 or absf(p.y.y) < .01: continue
			span = span.max(Vector2((1.0 + absf(p.z.x)) / absf(p.x.x), (1.0 + absf(p.z.y)) / absf(p.y.y)))
			pixels = maxf(pixels, .5 * maxf(size.x * absf(p.x.x), size.y * absf(p.y.y)))
	var margin := 0.0
	eye = 0.0
	if stereo:
		var left: Transform3D = xr.get_transform_for_view(0, Transform3D.IDENTITY)
		var right: Transform3D = xr.get_transform_for_view(1, Transform3D.IDENTITY)
		eye = clampf(left.origin.distance_to(right.origin) * .5 + .025, .065, .25)
		margin = GUARD + left.basis.z.angle_to(right.basis.z) * .5
	if span == Vector2.ZERO:
		span = Vector2(1.6, 1.6)
		pixels = maxf(size.x, size.y)
	tangents = Vector2(tan(minf(1.53, atan(span.x) + margin)), tan(minf(1.53, atan(span.y) + margin)))
	focal = maxf(1.0, pixels)

func update(viewport: Viewport, head: Transform3D, model: Transform3D, budget: int) -> void:
	if is_running() or not head.is_finite() or not model.is_finite() or head.basis.determinant() == 0.0: return
	_lens(viewport)
	var relative := head.orthonormalized().inverse() * model
	var lens := Vector4(tangents.x, tangents.y, eye, focal)
	if _last_distance == distance_lod and _last_balanced == balanced and _last_focus == focus and _last_budget == budget and is_equal_approx(quality, _last_quality) and _last_lens.is_equal_approx(lens):
		var centre := relative * _centre
		var delta := clampf(centre.length() * .012, .005, .04)
		var old := _last.basis
		var basis := relative.basis
		var aligned := old.z.normalized().dot(basis.z.normalized()) >= ROTATE_COS and old.x.normalized().dot(basis.x.normalized()) >= ROTATE_COS
		if aligned and centre.distance_squared_to(_last * _centre) < delta * delta and absf(basis.x.length() / old.x.length() - 1.0) < .012:
			return
	_last = relative
	_last_lens = lens
	_last_budget = budget
	_last_quality = quality
	_last_focus = focus
	_last_distance = distance_lod
	_last_balanced = balanced
	var row := relative.basis.transposed()
	var pos := relative.origin
	var params := PackedFloat32Array([row.x.x,row.x.y,row.x.z, row.y.x,row.y.y,row.y.z,
		-row.z.x,-row.z.y,-row.z.z, pos.x,pos.y,-pos.z, tangents.x,tangents.y,eye,focal,quality])
	if full_detail:
		# Older native builds understand the density field only.
		params[16] = 100.0
		params.append(2.0)
	elif focus: params.append(1.0)
	_task = WorkerThreadPool.add_task(_run.bind(params.to_byte_array(), budget, full_detail and distance_lod, balanced), false, "Gaussian visibility")

func _run(params: PackedByteArray, budget: int, distance_policy := false, intermediate := false) -> void:
	var start := Time.get_ticks_usec()
	# The depth bins and sort scratch belong to the shared cloud. Only
	# workers ever wait here. Each copy owns its returned order.
	_selection_lock.lock()
	var method := &"viewer_balanced" if intermediate else &"viewer_distance"
	_back = cloud.call(method if distance_policy else &"select_visible", params, budget)
	_stats = cloud.call(&"metrics").to_float32_array()
	_selection_lock.unlock()
	# The current GPU order can survive an invisible interval. Compare on
	# the worker, outside the shared lock, so a pure translation with the
	# same selection need not touch the order texture again.
	_replace_order = _stats.size() >= 13 and _stats[11] > 0.0 and _front != _back
	_cost = Time.get_ticks_usec() - start

func poll() -> bool:
	if not is_running() or not WorkerThreadPool.is_task_completed(_task): return false
	flush()
	if _back.is_empty() or _stats.size() < 13:
		_last_budget = -1
		return false
	order_changed = _replace_order
	if order_changed: _front = _back
	_back = PackedByteArray()
	groups = int(_stats[8])
	candidates = int(_stats[9])
	eligible = int(_stats[10])
	selected = int(_stats[11])
	projected_area = _stats[12]
	worker_us = _cost
	updates += 1
	return true

func flush() -> void:
	if is_running():
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1

extends RefCounted
## Convert a whole photograph. Only reuse a silhouette if the user already chose
## portrait passthrough. The model viewer owns the result after the handoff.
const Raw := preload("res://scripts/raw_image.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const WIDTH := 2048
const EDGE := 1024
const ALPHA_MIN := 0.14
## Cap each depth step at four sample spacings. At a 30° turn this
## leaves about two spacings of parallax for the elongated splat to span.
const MAX_DEPTH_SLOPE := 4.0
const Model := preload("res://scripts/portrait_model.gd")
const SIDE := 512

var budget := 120000
var requested := false
var worker: Thread
var _epoch := 0
var _job_epoch := -1
var _id := 0
var _token := 0
var _started := 0
var _mask_path := ""
var _detail := false
var _downloading := false

func detail_state(host) -> Dictionary:
	var model = host.portrait_model
	if not model.available(host.platform): return {}
	return {"state": model.state(), "size": ceili(Model.BYTES / 1000000.0),
		"detail": requested and _detail, "percent": model.percent() if _downloading else 0}

func cancel(host) -> void:
	if not requested: return
	requested = false
	if _downloading: host.portrait_model.cancel(Model.ID)
	_downloading = false
	_detail = false
	_epoch += 1
	if _token and Methods.supports(host.platform, "cancel_photo_scene_depth"):
		host.platform.cancel_photo_scene_depth(_id, _token)
	_token = 0
	_mask_path = ""

func close(host) -> void:
	cancel(host)
	if worker:
		worker.wait_to_finish()
		worker = null

func begin(host, detail: bool = false) -> void:
	requested = true
	_detail = detail
	_started = Time.get_ticks_msec()
	_id = host._display_request
	if host.portrait_enabled:
		_mask_path = str(host._display_depth_data.get("portrait_data", {}).get("source_mask",""))
		if _mask_path.is_empty():
			_fail(host, "mask")
			return
	if detail and host.portrait_model.state() != Model.READY:
		_downloading = host.portrait_model.available(host.platform) and host.portrait_model.start()
		if not _downloading: _fail(host, "download_start", "Download failed")

func accepts(id: int, token: int) -> bool:
	return requested and _id == id and token > 0 and token == _token

func tick(host) -> void:
	if worker and not worker.is_alive():
		var model: Dictionary = worker.wait_to_finish()
		worker = null
		if requested and _job_epoch == _epoch:
			if model.has("failure"):
				if model.failure == "Download failed": host.portrait_model.invalidate()
				_fail(host, model.get("stage", "prediction"), model.failure)
				return
			if model.is_empty():
				_fail(host, "geometry")
				return
			cancel(host)
			if _id == host._display_request and not host.loading:
				host.splat_created.emit(model)
			return
	if not requested: return
	if _id != host._display_request or host.loading or host.gallery.overview():
		cancel(host)
		host.changed.emit()
		return
	if _downloading:
		var state: String = host.portrait_model.state()
		if state == Model.LOADING: return
		_downloading = false
		if state != Model.READY:
			_fail(host, "download", "Download failed")
			return
		_started = Time.get_ticks_msec()
		host.changed.emit()
	if Time.get_ticks_msec() - _started > 60000:
		_fail(host, "timeout")
		return
	if worker or _token or host._depth_busy: return
	var data: Dictionary = host._display_depth_data
	if data.has("image") and (data.get("model","quality") == "quality" or not Methods.supports(host.platform,"prepare_photo_scene_depth")):
		receive(host, data)
	else:
		host._spatial_token += 1
		_token = host._spatial_token
		if not Methods.supports(host.platform,"prepare_photo_scene_depth") or not host.platform.prepare_photo_scene_depth(_id, _token):
			_fail(host, "depth_request")

func receive(host, data: Dictionary) -> void:
	_token = 0
	if not data.has("image"):
		_fail(host, "depth_read")
		return
	var source: Image = host._display_result.get("image", host._full_image)
	if not source: source = host._texture.get_image()
	if not source or source.is_empty():
		_fail(host, "photo_read")
		return
	var size := Vector2(float(source.get_width()) / source.get_height(), 1)
	size *= 2.0 / maxf(size.x, size.y)
	_job_epoch = _epoch
	worker = Thread.new()
	var options := {}
	if _detail: options = {"platform": host.platform, "path": host.portrait_model.file_path()}
	var create := build.bind(source, data.image, data.rect, _mask_path, Vector3(0,0,3), size, budget, options)
	var low := budget <= 120000
	var job := func() -> Dictionary:
		return preload("res://scripts/model_viewer/gaussian_native.gd").generated(create.call(), low)
	if worker.start(job, Thread.PRIORITY_LOW) != OK:
		worker = null
		_fail(host, "worker")

func _fail(host, stage: String, reason: String = "Could not create 3D model") -> void:
	DiagnosticLog.record("photo_splat_failed", {"stage":stage, "detail":_detail, "cutout":host.portrait_enabled, "reason":reason})
	cancel(host)
	host.portrait_error = reason
	host.changed.emit()

## .splat stores camera axes (right/down/forward), linear sigmas and WXYZ.
## The colour padding tags stretched photos (+radial variance) and
## surface scans (-tangent variance). Zero keeps the axis-aligned path.
static func encode(core: Image, count: int, strength: float) -> PackedByteArray:
	if not core or core.get_format() != Image.FORMAT_RGBAF or count < 1 or count > 300000 or not is_finite(strength) or strength <= 0: return PackedByteArray()
	# Repacking a trained model as discs would discard its rotations.
	if strength == 1.0 and core.has_meta("scan_splat"):
		var original: PackedByteArray = core.get_meta("scan_splat")
		if original.size() == count*32: return original
	var src := core.get_data().to_float32_array()
	if src.size() < count * 16: return PackedByteArray()
	var out := PackedByteArray()
	out.resize(count * 32)
	for i in count:
		var a := i * 16
		var b := i * 32
		# Non-positive variances would produce records the SPLAT reader drops.
		if not (src[a+4] > 0 and src[a+7] > 0 and src[a+9] > 0): return PackedByteArray()
		out.encode_float(b, src[a])
		out.encode_float(b+4, -src[a+1])
		out.encode_float(b+8, -src[a+2] * strength)
		var radial := src[a+15]
		if radial < 0.0:
			if not _encode_disc(src,a,out,b,strength): return PackedByteArray()
		elif radial > 0.0:
			# C = radial I + v v^T. The last column of C - radial I
			# points along v. Flip Y/Z for SPLAT, then use the equivalent
			# opposite direction so the quaternion is near the identity.
			var axis := Vector3(-src[a+6], src[a+8], (src[a+9] - radial) * strength)
			var q := Quaternion(Vector3.BACK, axis.normalized())
			var radius := sqrt(radial)
			out.encode_float(b+12, radius)
			out.encode_float(b+16, radius)
			out.encode_float(b+20, sqrt(src[a+4] + src[a+7] - 2.0 * radial + src[a+9] * strength * strength))
			out[b+28] = clampi(roundi(q.w * 128.0) + 128, 0, 255)
			out[b+29] = clampi(roundi(q.x * 128.0) + 128, 0, 255)
			out[b+30] = clampi(roundi(q.y * 128.0) + 128, 0, 255)
			out[b+31] = 128 # rotating from +Z gives q.z == 0
		else:
			out.encode_float(b+12, sqrt(src[a+4]))
			out.encode_float(b+16, sqrt(src[a+7]))
			out.encode_float(b+20, sqrt(src[a+9]) * strength)
			out.encode_u32(b+28, 0x808080ff)
		out[b+24] = clampi(roundi(src[a+12] * 255), 0, 255)
		out[b+25] = clampi(roundi(src[a+13] * 255), 0, 255)
		out[b+26] = clampi(roundi(src[a+14] * 255), 0, 255)
		out[b+27] = clampi(roundi(src[a+10] * 255), 2, 255)
	return out

## For tangent variance t, normal variance s and unit normal n:
## C = t I - (t-s) n n^T. Pick the largest diagonal of t I - C so the
## column stays well conditioned even when the disc is exactly edge-on.
static func _encode_disc(src: PackedFloat32Array, a: int, out: PackedByteArray, b: int, strength: float) -> bool:
	var t := -src[a+15]
	var s := src[a+4]+src[a+7]+src[a+9]-2.0*t
	if not is_finite(s) or s <= 0.0: return false
	var diag := Vector3(t-src[a+4], t-src[a+7], t-src[a+9])
	var axis: Vector3
	match diag.max_axis_index():
		0: axis = Vector3(diag.x,-src[a+5],-src[a+6])
		1: axis = Vector3(-src[a+5],diag.y,-src[a+8])
		_: axis = Vector3(-src[a+6],-src[a+8],diag.z)
	if not axis.is_finite(): return false
	var normal := axis.normalized() * Vector3(1,-1,-1) if axis.length_squared()>0 else Vector3.BACK
	if normal.z < 0.0: normal = -normal
	var rotation := Quaternion(Vector3.BACK,normal)
	var major := t
	var minor := s
	if strength != 1.0:
		# Scaling camera depth breaks circular symmetry. Diagonalize only
		# the plane spanned by the normal and Z; its perpendicular stays at t.
		var h := Vector2(normal.x,normal.y).length()
		var u := Vector3(normal.x,normal.y,0)/h if h>0 else Vector3.RIGHT
		var xx := t-(t-s)*h*h
		var zz := (t-(t-s)*normal.z*normal.z)*strength*strength
		var xz := -(t-s)*h*normal.z*strength
		var angle := 0.5*atan2(2.0*xz,xx-zz)
		var z := Vector3.BACK
		rotation = Basis(u*cos(angle)+z*sin(angle),z.cross(u),z*cos(angle)-u*sin(angle)).get_rotation_quaternion()
		major = 0.5*(xx+zz+sqrt((xx-zz)*(xx-zz)+4.0*xz*xz))
		minor = t*s*strength*strength/major
	out.encode_float(b+12, sqrt(major))
	out.encode_float(b+16, sqrt(t))
	out.encode_float(b+20, sqrt(minor))
	out[b+28] = clampi(roundi(rotation.w*128.0)+128,0,255)
	out[b+29] = clampi(roundi(rotation.x*128.0)+128,0,255)
	out[b+30] = clampi(roundi(rotation.y*128.0)+128,0,255)
	out[b+31] = clampi(roundi(rotation.z*128.0)+128,0,255)
	return true

static func _detail_input(rgb: Image) -> PackedByteArray:
	# get_region() can retain the mip chain at level zero. JNI expects exactly
	# one packed RGB frame, including when a cutout needs the original level.
	var input := rgb.duplicate() as Image
	input.clear_mipmaps()
	input.resize(SIDE, SIDE, Image.INTERPOLATE_BILINEAR)
	input.convert(Image.FORMAT_RGB8)
	return input.get_data()

static func build(source: Image, depth: Image, rect: Vector4, mask_path: String, eye: Vector3, size: Vector2, limit: int, options: Dictionary = {}) -> Dictionary:
	# Empty only for a deliberately unmasked photo. Never fall back to showing
	# the full scene on a failed person cutout.
	var mask: Image
	if mask_path.is_empty():
		mask = Image.create_empty(128, 128, false, Image.FORMAT_R8)
		mask.fill(Color.WHITE)
	else:
		mask = Raw.read(mask_path, 4096, 8388608)
	if not mask or not source or not depth or not eye.is_finite() or eye.z < 0.15 or size.x <= 0 or size.y <= 0: return {}
	if source.is_empty() or depth.get_format() != Image.FORMAT_RF or limit < 32 or limit > 300000: return {}
	mask.convert(Image.FORMAT_R8)
	var thumb := mask.duplicate() as Image
	thumb.resize(128, 128, Image.INTERPOLATE_BILINEAR)
	var inside := 0
	for a in thumb.get_data():
		if a > 20: inside += 1
	if inside < 2: return {}
	var ratio := float(source.get_width()) / source.get_height()
	var count := limit * 0.94 * 16384.0 / inside
	var w := clampi(floori(sqrt(count * ratio)), 1, EDGE)
	var h := clampi(floori(w / ratio), 1, EDGE)
	w = clampi(roundi(h * ratio), 1, EDGE)
	mask.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var alpha := mask.get_data()
	var samples := 0
	for a in alpha:
		if a > ALPHA_MIN * 255: samples += 1
	if samples > limit:
		var shrink := sqrt(0.96 * limit / samples)
		w = maxi(1, floori(w * shrink))
		h = maxi(1, floori(h * shrink))
		mask.resize(w, h, Image.INTERPOLATE_BILINEAR)
		alpha = mask.get_data()
	# Reuse an existing mip where possible. Do not duplicate a full-resolution
	# camera original and its entire mip chain just to downsample the colours.
	var level := 0
	var dims := source.get_size()
	while level < source.get_mipmap_count() and dims.x >= 2*w and dims.y >= 2*h:
		level += 1
		dims = Vector2i(dims.x / 2, dims.y / 2)
	var rgb: Image
	if level > 0:
		var start := source.get_mipmap_offset(level)
		var end := source.get_mipmap_offset(level+1) if level < source.get_mipmap_count() else source.get_data_size()
		rgb = Image.create_from_data(dims.x, dims.y, false, source.get_format(), source.get_data().slice(start,end))
	else:
		rgb = source.get_region(Rect2i(Vector2i.ZERO, dims))
	# Keep only the two small resizes alive during the CPU inference peak.
	var input := PackedByteArray()
	if not options.is_empty() and not options.has("prediction"):
		input = _detail_input(rgb)
	rgb.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var detail := PackedByteArray()
	var content := Vector2i(SIDE, SIDE)
	if not options.is_empty():
		if ratio > 1: content.y = maxi(1, roundi(SIDE / ratio))
		else: content.x = maxi(1, roundi(SIDE * ratio))
		if options.has("prediction"):
			detail = options.prediction
		else:
			# Validate again before opening a cached graph, even for same-length corruption.
			if FileAccess.get_sha256(options.path) != Model.SHA: return {"failure": "Download failed"}
			detail = options.platform.photo_splat_detail(options.path, input, content.x, content.y)
		if detail.size() != SIDE * SIDE * 5: return {"failure": "Could not create 3D model", "stage":"native_detail"}
	var crop := Rect2i(roundi(rect.x * depth.get_width()), roundi(rect.y * depth.get_height()),
		roundi(rect.z * depth.get_width()), roundi(rect.w * depth.get_height()))
	if crop.size.x < 1 or crop.size.y < 1: return {}
	var field := depth.get_region(crop)
	field.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var values := field.get_data().to_float32_array()
	if values.size() != alpha.size(): return {}
	var person := PackedFloat32Array()
	var top := h
	var bottom := 0
	for i in alpha.size():
		if alpha[i] < 128: continue
		if not is_finite(values[i]): return {}
		person.append(values[i])
		top = mini(top, i / w)
		bottom = maxi(bottom, i / w)
	if person.size() < 24: return {}
	person.sort()
	var centre := person[person.size() / 2]
	# Reject runaway relief on nearly flat, noisy predictions. Do not use the background
	# range to set the depth of a person standing against distant scenery.
	var spread := maxf(0.12, person[int(person.size() * 0.97)] - person[int(person.size() * 0.03)])
	var extent := minf(eye.z * 0.22, size.y * (bottom - top + 1) / h * 0.20)
	var relief := PackedFloat32Array()
	if not detail.is_empty():
		relief = _relief(detail, content, w, h, values, size.y, centre, spread, extent)
		if relief.is_empty(): return {"failure":"No person detected"}
	else:
		relief.resize(values.size())
		for i in values.size():
			relief[i] = extent * 0.65 * tanh((values[i] - centre) * 2.1 / spread)
	var pitch := maxf(size.x / w, size.y / h)
	_limit_gradient(relief, alpha, w, pitch * MAX_DEPTH_SLOPE)
	var points := PackedVector3Array()
	var texels := PackedFloat32Array()
	texels.resize(16 * limit)
	var bounds := AABB()
	for i in alpha.size():
		var opacity := alpha[i] / 255.0
		# Suppress faint background residue on a cutout while keeping soft edges.
		if not mask_path.is_empty() and opacity < .55:
			opacity *= smoothstep(.15, .55, opacity)
		if opacity <= ALPHA_MIN: continue
		if points.size() == limit or not is_finite(values[i]): return {}
		var x := i % w
		var y := i / w
		var z := relief[i]
		var k := 1.0 - z / eye.z
		var p := Vector2((x + 0.5) / w - 0.5, 0.5 - (y + 0.5) / h) * size
		p = p * k + Vector2(eye.x, eye.y) * (1.0 - k)
		var point := Vector3(p.x, p.y, z)
		var at := points.size() * 16
		bounds = AABB(point, Vector3.ZERO) if at == 0 else bounds.expand(point)
		points.append(point)
		var color := rgb.get_pixel(x, y)
		var sx := 0.79 * k * size.x / w
		var sy := 0.79 * k * size.y / h
		texels[at] = p.x
		texels[at+1] = p.y
		texels[at+2] = z
		texels[at+4] = sx * sx
		texels[at+7] = sy * sy
		texels[at+9] = 0.16 * sx * sy
		if alpha[i] >= 128:
			# Adapt the far-side stretch of ease_fill_shaders.h to a movable
			# model. Both axes matter when a hand turns it. Never bridge a
			# transparent cutout or the end of one row to the next.
			var left := relief[i-1] if x > 0 and alpha[i-1] >= 128 else z
			var right := relief[i+1] if x+1 < w and alpha[i+1] >= 128 else z
			var up := relief[i-w] if y > 0 and alpha[i-w] >= 128 else z
			var down := relief[i+w] if y+1 < h and alpha[i+w] >= 128 else z
			var rise := maxf(maxf(left, right), maxf(up, down)) - z
			var fall := z - minf(minf(left, right), minf(up, down))
			var reach := maxf(rise * 0.72, fall * 0.26)
			if reach > pitch * k:
				# Stretch along the original camera ray, so the extra depth
				# projects to zero in the source view even at the corners.
				var v := (eye - point) * (reach / (eye.z - z))
				var radial := sx * sy
				texels[at+4] = radial + v.x * v.x
				texels[at+5] = v.x * v.y
				texels[at+6] = v.x * v.z
				texels[at+7] = radial + v.y * v.y
				texels[at+8] = v.y * v.z
				texels[at+9] = radial + v.z * v.z
				texels[at+15] = radial # unused colour padding, for export
		texels[at+10] = opacity * opacity
		texels[at+12] = color.r
		texels[at+13] = color.g
		texels[at+14] = color.b
	var rows := ceili(points.size() * 4.0 / WIDTH)
	texels.resize(WIDTH * rows * 4)
	return {"points": points, "bounds": bounds, "image": Image.create_from_data(
		WIDTH, rows, false, Image.FORMAT_RGBAF, texels.to_byte_array())}

## Same max(z[j] - slope * distance) envelope as photo_limit_gradient
## (native/rvm/photo_depth.h), in model units. Two sweeps extend the far
## surface toward the near one in O(pixels). A model can turn in either axis.
static func _limit_gradient(z: PackedFloat32Array, alpha: PackedByteArray, w: int, slope: float) -> void:
	for i in z.size():
		if alpha[i] < 128: continue
		if i % w != 0 and alpha[i-1] >= 128: z[i] = maxf(z[i], z[i-1] - slope)
		if i >= w and alpha[i-w] >= 128: z[i] = maxf(z[i], z[i-w] - slope)
	for i in range(z.size()-1, -1, -1):
		if alpha[i] < 128: continue
		if i % w != w-1 and alpha[i+1] >= 128: z[i] = maxf(z[i], z[i+1] - slope)
		if i+w < z.size() and alpha[i+w] >= 128: z[i] = maxf(z[i], z[i+w] - slope)

## Keep the person's position in the scene. Fit the new local depth range using
## only solid person pixels. The guide NEVER multiplies the model's opacity.
static func _relief(raw: PackedByteArray, content: Vector2i, w: int, h: int, scene: PackedFloat32Array,
		height: float, centre: float, spread: float, extent: float) -> PackedFloat32Array:
	var full := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RF, raw.slice(0, 4*SIDE*SIDE))
	var crop := full.get_region(Rect2i((Vector2i(SIDE,SIDE)-content)/2, content))
	var matte := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_R8, raw.slice(4*SIDE*SIDE))
	crop.resize(w, h, Image.INTERPOLATE_BILINEAR)
	matte.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var field := crop.get_data().to_float32_array()
	var a := matte.get_data()
	var human := PackedFloat32Array()
	var anchors := PackedFloat32Array()
	var first := h
	var last := 0
	for i in field.size():
		if not is_finite(field[i]) or not is_finite(scene[i]): return PackedFloat32Array()
		if a[i] < 178: continue
		human.append(field[i])
		anchors.append(scene[i])
		first = mini(first, i/w)
		last = maxi(last, i/w)
	if human.size() < maxi(64, w*h/500): return PackedFloat32Array()
	human.sort()
	anchors.sort()
	var mid := human[human.size()/2]
	var band := human[int(.97*human.size())] - human[int(.03*human.size())]
	if band < .001: return PackedFloat32Array()
	var base := extent * .65 * tanh((anchors[anchors.size()/2] - centre) * 2.1 / spread)
	var gain := minf(extent, height * (last-first+1) / h * .18)
	for i in field.size():
		var original := extent * .65 * tanh((scene[i] - centre) * 2.1 / spread)
		# In the pinned single-task Base export, larger values mean closer.
		# Its sign is opposite to the multi-task Large ONNX used for comparison.
		var local := gain * tanh((field[i] - mid) * 1.8 / band)
		field[i] = lerpf(original, base + local, .85 * smoothstep(.10, .90, a[i]/255.0))
	return field

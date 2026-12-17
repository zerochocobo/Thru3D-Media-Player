extends Node3D
## A colour proof of the current scan. Only a textured quad enters the XR
## composition. Project once on demand, sharing neither camera nor depth buffer.
signal preview_changed

const SIZE := Vector2(.52, .36)
const W := 576
const H := 400
const RADIUS := 7
const REGION_PX := 36.0
const PIXELS := Vector2(W, H)

var _plane: MeshInstance3D
var _thread: Thread
var _model := {}
var _view := {}
var _region := {}
var _step := 0
var _tilt := 0
var _slice := Vector2(-INF,INF)
var _pending := false
var _renderer: Object
var render_failed := false

func _init() -> void:
	set_meta("menu_overlay_own", true)
	visible = false
	set_process(false)

func reset() -> void:
	visible = false
	_model = {}
	_renderer = null
	render_failed = false
	_view = {}
	_region = {}
	_step = 0
	_tilt = 0
	_pending = false
	if _plane:
		_plane.free()
		_plane = null

func _exit_tree() -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	reset()

func show_model(model: Dictionary, crop: Variant = null, renderer: Object = null, keep_view := false) -> void:
	var yaw := _step if keep_view else 0
	var pitch := _tilt if keep_view else 0
	reset()
	_step = yaw
	_tilt = pitch
	if not model.get("points") is PackedVector3Array or model.points.is_empty(): return
	if not model.get("image") is Image or not model.get("bounds") is AABB: return
	_model = model
	_renderer = renderer
	_slice = _depth_range(crop, 0)
	_request()

func turn(steps: int) -> void:
	if _model.is_empty() or steps % 12 == 0: return
	_step = posmod(_step + steps, 12)
	_request()

func tilt(steps: int) -> void:
	var next := clampi(_tilt + steps, -3, 3)
	if _model.is_empty() or next == _tilt: return
	_tilt = next
	_request()

## In the two orthographic crop views, discard only the hidden dimension.
## Keep the full extent and the dimmed margins on the two editable axes.
static func _depth_range(crop: Variant, pitch: int) -> Vector2:
	if not crop is AABB: return Vector2(-INF,INF)
	var axis := Vector3.AXIS_Y if pitch == 3 else Vector3.AXIS_Z
	return Vector2(crop.position[axis],crop.end[axis])

func set_view(yaw: int, pitch: int, crop: Variant = null) -> void:
	if _model.is_empty(): return
	var next := posmod(yaw, 12)
	var vertical := clampi(pitch, -3, 3)
	var depth_range := _depth_range(crop,vertical)
	if _step == next and _tilt == vertical and _slice == depth_range: return
	_slice = depth_range
	_step = next
	_tilt = vertical
	_request()

## Requested orientation, including while the worker is producing its image.
## Coordinates are local panel metres, from the lower-left to upper-right.
func projection_rect(box: AABB) -> Rect2:
	if _model.is_empty() or not box.is_finite(): return Rect2()
	var bounds: AABB = _model.bounds
	var scale := _scale(bounds, _tilt)
	var rotation := _rotation(_step, _tilt)
	var result := Rect2()
	for i in 8:
		var p := rotation * (box.get_endpoint(i) - bounds.get_center())
		var xy := Vector2(p.x,p.y) * scale / PIXELS * SIZE
		result = Rect2(xy,Vector2.ZERO) if i == 0 else result.expand(xy)
	return result

static func _scale(bounds: AABB, tilt_steps: int) -> float:
	var span := Vector2(bounds.size.x, bounds.size.z).length()
	var pitch := tilt_steps * PI/6.0
	var height := bounds.size.y*absf(cos(pitch)) + span*absf(sin(pitch))
	return .92 / maxf(.000001, maxf(span/W, height/H))

static func _rotation(step: int, tilt_steps: int) -> Basis:
	return Basis(Vector3.RIGHT, tilt_steps * PI/6.0)*Basis(Vector3.UP, step * PI/6.0)

## Local panel metres, +Y up. Use only a complete frame and its matching
## depth buffer. In particular, don't unproject an old image at a new angle.
func pick(local_xy: Vector2) -> Dictionary:
	if _renderer or not visible or _thread != null or _view.is_empty() or not local_xy.is_finite(): return {}
	var offset := local_xy / SIZE * PIXELS
	var pixel := PIXELS*.5 + Vector2(offset.x, -offset.y)
	if not Rect2(Vector2.ZERO, PIXELS).has_point(pixel): return {}
	var z := _surface_depth(clampi(roundi(pixel.x),0,W-1), clampi(roundi(pixel.y),0,H-1))
	if not is_finite(z): return {}
	var scale: float = _view.scale
	var rotation: Basis = _view.rotation
	var p := Vector3(offset.x/scale, offset.y/scale, z)
	return {"point": rotation.transposed()*p + _view.center, "radius": REGION_PX/scale, "uv": local_xy}

func _surface_depth(x: int, y: int) -> float:
	var depth: PackedFloat32Array = _view.depth
	var centre := depth[y*W+x]
	# A rear face can show through a gap. Only move the depth forward
	# when several opposite directions agree on a closer rim. A single
	# nearby ledge or a stray splat must not steal the selection.
	var rim := PackedFloat32Array()
	var tolerance := clampf(12.0/float(_view.scale),.008,.035)
	for i in 8:
		var axis := Vector2.from_angle(i*PI/8.0)
		var a := -INF
		var b := -INF
		for r in range(4,int(REGION_PX)+1,2):
			var dx := roundi(axis.x*r)
			var dy := roundi(axis.y*r)
			if x<absi(dx) or x+absi(dx)>=W or y<absi(dy) or y+absi(dy)>=H: break
			a = maxf(a,depth[(y+dy)*W+x+dx])
			b = maxf(b,depth[(y-dy)*W+x-dx])
		if minf(a,b)>centre+tolerance and absf(a-b)<=tolerance*2:
			rim.append((a+b)*.5)
	if rim.size()>=3:
		rim.sort()
		# Prefer the frontmost coherent group. Never average two
		# separate layers into a fictitious depth between surfaces.
		for i in range(rim.size()-1,1,-1):
			if rim[i]-rim[i-2]<=tolerance: return rim[i-1]
	if is_finite(centre): return centre
	# A hole is often the very reason for selecting this part. Keep the
	# pointer's ray and estimate only its depth from the nearest filled rim.
	var samples := PackedFloat32Array()
	for radius: int in [6, 16, 32]:
		samples.clear()
		for dy in range(-radius, radius+1, 2):
			if y+dy < 0 or y+dy >= H: continue
			for dx in range(-radius, radius+1, 2):
				if x+dx < 0 or x+dx >= W or dx*dx+dy*dy > radius*radius: continue
				var z := depth[(y+dy)*W+x+dx]
				if is_finite(z): samples.append(z)
		if samples.size() >= 4:
			samples.sort()
			return samples[samples.size() >> 1]
	return -INF

func select_region(region: Dictionary) -> void:
	var radius := float(region.get("radius", 0.0))
	if region.get("point") is Vector3 and region.point.is_finite() and is_finite(radius) and radius > 0.0:
		_region = {"point": region.point, "radius": radius}
	elif _region.is_empty(): return
	else: _region = {}
	if not _view.is_empty(): _present()

# The trained model needs translucent, oriented ellipses. Keep the
# depth-selectable disc renderer exclusively for capture and cropping.
static func _trained(renderer: Object, core: Image, count: int, bounds: AABB, yaw: int, pitch: int) -> Dictionary:
	var b := _rotation(yaw,pitch)
	var c := bounds.get_center()
	var header := PackedFloat32Array([b.x.x,b.y.x,b.z.x,b.x.y,b.y.y,b.z.y,b.x.z,b.y.z,b.z.z,
		c.x,c.y,c.z,_scale(bounds,pitch)])
	var pixels: PackedByteArray = renderer.toolbox_photo_scan(6,header.to_byte_array(),core.get_data().slice(0,count*64))
	if pixels.size() != W*H*4: return {}
	var image := Image.create_from_data(W,H,false,Image.FORMAT_RGBA8,pixels)
	image.generate_mipmaps()
	return {"image":image}

func _request() -> void:
	if _thread:
		_pending = true
		return
	_thread = Thread.new()
	var job := _project.bind(_model.points, _model.image, _model.bounds, _step, _tilt, _slice)
	if _renderer: job = _trained.bind(_renderer, _model.image, _model.points.size(), _model.bounds, _step, _tilt)
	if _thread.start(job) != OK:
		render_failed = true
		_thread = null
		return
	set_process(true)

func _process(_delta: float) -> void:
	if _thread == null or _thread.is_alive(): return
	var result: Dictionary = _thread.wait_to_finish()
	_thread = null
	set_process(false)
	if _pending:
		_pending = false
		_request()
		return
	if _model.is_empty(): return
	render_failed = result.is_empty()
	if render_failed:
		preview_changed.emit()
		return
	_view = result
	if _plane == null:
		var quad := QuadMesh.new()
		quad.size = SIZE
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.render_priority = 13
		_plane = MeshInstance3D.new()
		_plane.mesh = quad
		_plane.material_override = material
		_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_plane)
	_present()

func _present() -> void:
	var image: Image = _view.image
	if not _region.is_empty():
		var p: Vector3 = _view.rotation * (_region.point - _view.center)
		var at := PIXELS*.5 + Vector2(p.x,-p.y)*float(_view.scale)
		var radius := clampf(_region.radius*_view.scale, 8.0, 72.0)
		if Rect2(Vector2.ZERO, PIXELS).grow(radius).has_point(at):
			image = image.duplicate()
			_ring(image, at, radius)
	# A fresh texture identity also invalidates cached menu compositions.
	_plane.material_override.albedo_texture = ImageTexture.create_from_image(image)
	visible = true
	preview_changed.emit()

## Match the physical target in tool_scan_focus. Never fill a hole at the
## selected point with the centre dot. A dark outline keeps gold visible.
static func _ring(image: Image, at: Vector2, radius: float) -> void:
	var edge := Color("062a37")
	var ink := Color("ffc930")
	var dot := at.x >= 0 and at.x < W and at.y >= 0 and at.y < H and image.get_pixel(int(at.x),int(at.y)).a > .5
	var extent := ceili(radius)+4
	for y in range(maxi(0,roundi(at.y)-extent), mini(H,roundi(at.y)+extent+1)):
		for x in range(maxi(0,roundi(at.x)-extent), mini(W,roundi(at.x)+extent+1)):
			var d := Vector2(x,y).distance_to(at)
			var line := minf(absf(d-radius), d*.65) if dot else absf(d-radius)
			if line > 3.5: continue
			var color := ink.lerp(edge, smoothstep(1.1,2.0,line))
			image.set_pixel(x,y,color.lerp(image.get_pixel(x,y), smoothstep(2.3,3.5,line)))
	image.generate_mipmaps()

## Surface discs record their tangent variance in the last channel. Use
## that radius for the small proof even when a side faces the camera.
## Yaw in object space first, then pitch about the viewer's horizontal axis.
## The horizontal diagonal keeps the scale fixed during yaw even at the poles.
static func _project(points: PackedVector3Array, source: Image, bounds: AABB, step: int,
		tilt_steps: int, depth_range := Vector2(-INF,INF)) -> Dictionary:
	if source.get_format() != Image.FORMAT_RGBAF or source.get_width()*source.get_height() < points.size()*4: return {}
	var data := source.get_data().to_float32_array()
	var center := bounds.get_center()
	var scale := _scale(bounds, tilt_steps)
	var basis := _rotation(step, tilt_steps)
	var image := Image.create(W, H, false, Image.FORMAT_RGBA8)
	var depth := PackedFloat32Array()
	depth.resize(W*H)
	depth.fill(-INF)
	var discs: Array[PackedInt32Array] = []
	for r in range(RADIUS + 1):
		var disc := PackedInt32Array()
		for y in range(-r, r+1):
			for x in range(-r, r+1):
				if x*x + y*y <= r*r: disc.append(y*W+x)
		discs.append(disc)
	var axis := Vector3.AXIS_Y if tilt_steps == 3 else Vector3.AXIS_Z
	for i in points.size():
		var value := points[i][axis]
		if value < depth_range.x or value > depth_range.y: continue
		var p := basis * (points[i] - center)
		var x := roundi(W*.5 + p.x*scale)
		var y := roundi(H*.5 - p.y*scale)
		if x < RADIUS or x >= W-RADIUS or y < RADIUS or y >= H-RADIUS: continue
		var j := 16*i
		var color := Color(data[j+12], data[j+13], data[j+14])
		var radius := clampi(roundi(1.6 * sqrt(maxf(-data[j+15], data[j+4])) * scale), 1, RADIUS)
		var base := y*W+x
		for offset in discs[radius]:
			var index := base + offset
			if p.z > depth[index]:
				depth[index] = p.z
				@warning_ignore("integer_division")
				image.set_pixel(index % W, index / W, color)
	image.generate_mipmaps()
	return {"image": image, "depth": depth, "scale": scale, "rotation": basis, "center": center}

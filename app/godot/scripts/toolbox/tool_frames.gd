extends RefCounted
## A camera packet is little-endian header length, UTF-8 calibration, then RGB8
## planes. Pixel centres have integer coordinates. Godot looks down negative Z.

static func unpack(data: PackedByteArray) -> Dictionary:
	if data.size() < 5: return {}
	var start := 4 + data.decode_u32(0)
	if start > 16384 or start >= data.size(): return {}
	var cfg: Variant = JSON.parse_string(data.slice(4,start).get_string_from_utf8())
	if not cfg is Dictionary: return {}
	var w := int(cfg.get("w",0))
	var h := int(cfg.get("h",0))
	if w < 2 or w > 4096 or h < 2 or h > 4096: return {}
	var count := 2 if cfg.get("stereo",false) else 1
	if data.size() != start + count*w*h*3: return {}
	var lenses := camera_lenses(cfg,w,h,count)
	if lenses.is_empty(): return {}
	return {"w":w,"h":h,"start":start,"bytes":data,"lenses":lenses,"age":int(cfg.get("age_ms",0))}

static func camera_lenses(cfg: Dictionary, w: int, h: int, count: int) -> Array:
	var lenses := []
	for i in count:
		var prefix := "" if i == 0 else "right_"
		var q: Array = cfg.get(prefix+"q",[])
		var t: Array = cfg.get(prefix+"t",[])
		if q.size() != 4 or t.size() != 3: return []
		var rotation := Quaternion(q[0],q[1],q[2],q[3])
		var position := Vector3(t[0],t[1],t[2])
		if not position.is_finite() or not rotation.is_finite() or absf(rotation.length()-1) > .02: return []
		var lens := {"w":w,"h":h}
		for field in ["fx","fy","cx","cy"]:
			lens[field] = float(cfg.get(prefix+field,-1))
			if not is_finite(lens[field]) or lens[field] <= 0: return []
		lenses.append({"lens":lens,"pose":Transform3D(Basis(rotation.normalized()),position)})
	return lenses

static func _rotation(b: Basis) -> Array:
	return [b.x.x,b.y.x,b.z.x,b.x.y,b.y.y,b.z.y,b.x.z,b.y.z,b.z.z]

static func _rectified_axes(left: Transform3D, right: Transform3D) -> Basis:
	var x := (right.origin-left.origin).normalized()
	var y := (left.basis.z+right.basis.z).cross(x).normalized()
	return Basis(x,y,x.cross(y))

## Before a shutter press only use pose metadata, never a camera image.
## The finder is on the optical axis of the exact same rectified pair as
## the scanner's depth selection. Quest cameras can pitch down by over 10°.
static func finder_pose(calibration: Dictionary) -> Transform3D:
	var eyes: Array[Transform3D] = []
	for prefix in ["","right_"]:
		var q: Array = calibration.get(prefix+"q",[])
		var t: Array = calibration.get(prefix+"t",[])
		if q.size() != 4 or t.size() != 3: return Transform3D.IDENTITY
		var rotation := Quaternion(q[0],q[1],q[2],q[3])
		var pos := Vector3(t[0],t[1],t[2])
		if not pos.is_finite() or not rotation.is_finite() or absf(rotation.length()-1) > .02: return Transform3D.IDENTITY
		eyes.append(Transform3D(Basis(rotation.normalized()),pos))
	var axes := _rectified_axes(eyes[0],eyes[1])
	if not is_equal_approx(axes.determinant(),1.0) or axes.z.z < .7: return Transform3D.IDENTITY
	return Transform3D(axes,(eyes[0].origin+eyes[1].origin)*.5)

static func _inside(lens: Dictionary, basis: Basis, w: int, h: int, f: float) -> bool:
	for x in [-.5,.5]:
		for y in [-.5,.5]:
			var ray := basis*Vector3(x*w/f,y*h/f,-1)
			if ray.z > -.05: return false
			var u: float = lens.cx-lens.fx*ray.x/ray.z
			var v: float = lens.cy+lens.fy*ray.y/ray.z
			if u < 0 or v < 0 or u >= lens.w-1 or v >= lens.h-1: return false
	return true

## Both eyes use the same focal length and principal point. Find the largest
## centred common crop, including when the two cameras are toed out.
static func rectification(packet: Dictionary, max_width: int) -> Dictionary:
	if packet.is_empty() or packet.lenses.size() != 2: return {}
	var left: Transform3D = packet.lenses[0].pose
	var right: Transform3D = packet.lenses[1].pose
	var delta := right.origin-left.origin
	if delta.length() < .015 or delta.length() > .25 or delta.x <= 0: return {}
	var rect := _rectified_axes(left,right)
	if not is_equal_approx(rect.determinant(),1.0): return {}
	var w := mini(max_width,packet.w)
	var h := maxi(2,roundi(float(w)*packet.h/packet.w))
	var f := .0
	var configs := []
	for eye in packet.lenses:
		var lens: Dictionary = eye.lens.duplicate()
		var rotation: Basis = eye.pose.basis.inverse()*rect
		f = maxf(f,maxf(lens.fx,lens.fy)*w/packet.w)
		while not _inside(lens,rotation,w,h,f):
			f *= 1.035
			if f > 5*w: return {}
		lens.merge({"r":_rotation(rotation),"width":w,"height":h})
		configs.append(lens)
	for config in configs: config.f = f
	return {"w":w,"h":h,"fx":f,"fy":f,"cx":(w-1)*.5,"cy":(h-1)*.5,
		"baseline":delta.length(),"pose":Transform3D(rect,left.origin),"configs":configs}

## Run synchronously on the capture worker only for an accepted keyframe.
## Double the sampling density with the same rays, never upscale the 512px preview.
static func _detail_eye(platform: Object, packet: Dictionary, lens: Dictionary) -> Image:
	var config := lens.duplicate()
	config.width *= 2
	config.height *= 2
	config.f *= 2
	var pixels: PackedByteArray = platform.toolbox_resample(packet.bytes.slice(packet.start,packet.start+packet.w*packet.h*3),JSON.stringify(config))
	if pixels.size()!=config.width*config.height*3: return null
	return Image.create_from_data(config.width,config.height,false,Image.FORMAT_RGB8,pixels)

static func process(platform: Object, packet: Dictionary, head: Transform3D, centre: Basis, scanner: RefCounted, scene: bool, panorama: bool, stereo_sphere: bool = false, focus: Dictionary = {}) -> Dictionary:
	var offset: int = packet.start
	var length: int = packet.w*packet.h*3
	if panorama:
		var left: Dictionary = packet.lenses[0]
		var lens: Dictionary = left.lens.duplicate()
		lens.r = _rotation((head.basis*left.pose.basis).inverse()*centre)
		if not stereo_sphere:
			# The optical centre also travels when the wearer only turns their head.
			var eye_m: Vector3 = centre.inverse()*(head*left.pose.origin)
			lens.eye_m = [eye_m.x,eye_m.y,eye_m.z]
		if stereo_sphere:
			if packet.lenses.size() != 2: return {}
			var right: Dictionary = packet.lenses[1]
			var delta: Vector3 = right.pose.origin-left.pose.origin
			if delta.x <= 0 or delta.length() < .015 or delta.length() > .25: return {}
			# Use the physical baseline for each slit, even when the optical
			# axes toe out or point downwards relative to the headset.
			var axis := centre.inverse()*head.basis*delta.normalized()
			if absf(axis.y) > sin(deg_to_rad(8.0)): return {"tilted":true}
			lens.yaw = atan2(axis.z,axis.x)
			lens.right = right.lens.duplicate()
			lens.right.r = _rotation((head.basis*right.pose.basis).inverse()*centre)
			length *= 2
		var grid: PackedByteArray = platform.toolbox_sphere(packet.bytes.slice(offset,offset+length),JSON.stringify(lens))
		if grid.size() != 48*24: return {}
		if grid.count(0) != grid.size(): return {"grid":grid}
		return finish_sphere(platform,false,stereo_sphere)
	# The native bank counts unique views independently of the stereo guide.
	var retained := -1
	var no_preview := {}
	if scanner and not scene and scanner.get("photo_scan"):
		var eye: Dictionary = packet.lenses[0]
		var lens: Dictionary = eye.lens
		var world: Transform3D = head*eye.pose
		var cv := Basis(Vector3.RIGHT,Vector3.DOWN,Vector3.FORWARD)*world.basis.transposed()
		var meta := [packet.w,packet.h,lens.fx,lens.fy,lens.cx,lens.cy]
		meta.append_array(_rotation(cv))
		meta.append_array([world.origin.x,world.origin.y,world.origin.z])
		var status: PackedByteArray = platform.toolbox_photo_scan(1,PackedFloat32Array(meta).to_byte_array(),packet.bytes.slice(offset,offset+length))
		if status.size() != 1 or status[0] > 120: return {"photo_error":true}
		retained = status[0]
		no_preview = {"added":0,"matched_pct":0,"retained":retained}
	var frame := rectification(packet,512 if scanner else packet.w)
	if frame.is_empty(): return no_preview
	for i in 2:
		var rgb: PackedByteArray = platform.toolbox_resample(packet.bytes.slice(offset,offset+length),JSON.stringify(frame.configs[i]))
		if rgb.size() != frame.w*frame.h*3: return no_preview
		frame["left" if i == 0 else "right"] = Image.create_from_data(frame.w,frame.h,false,Image.FORMAT_RGB8,rgb)
		offset += length
	if scanner:
		frame.pose = head*frame.pose
		frame.scene = scene
		if not focus.is_empty(): frame.focus = focus
		elif not scene and not scanner.get("photo_scan") and packet.w>=frame.w*2 and packet.h>=frame.h*2:
			frame.detail_eye = _detail_eye.bind(platform,packet,frame.configs[0])
		var added: int = scanner.add(frame)
		var result := {"added":added,"matched_pct":frame.get("matched_pct",0),"too_far":frame.get("too_far",false),
			"reason":frame.get("reason","")}
		if retained >= 0: result.retained = retained
		if not scene and focus.is_empty() and frame.has("target"):
			# Follow the optical centre even when this pair yielded no surface.
			var eye: Vector3 = frame.pose.origin+frame.pose.basis.x*(frame.baseline*.5)
			result.target = frame.target
			result.direction = (eye-frame.target).normalized()
			result.evidence = frame.get("evidence",{})
		if frame.has("outside_stage"): result.outside_stage = frame.outside_stage
		if added > 0:
			result.snapshot = scanner.preview()
			if not focus.is_empty():
				result.focus_hits = frame.get("focus_hits",0)
		return result
	var pair := Image.create(frame.w*2,frame.h,false,Image.FORMAT_RGB8)
	var area := Rect2i(0,0,frame.w,frame.h)
	pair.blit_rect(frame.left,area,Vector2i.ZERO)
	pair.blit_rect(frame.right,area,Vector2i(frame.w,0))
	return {"rgb":pair.get_data(),"w":frame.w*2,"h":frame.h}

static func scan_preview(scanner: RefCounted, crop: Variant, need_original: bool) -> Dictionary:
	if crop is AABB:
		var reduced: Dictionary = scanner.finish(36000,crop)
		if not reduced.is_empty():
			if need_original: return {"mini":reduced,"original":scanner.crop_preview(36000)}
			return {"mini":reduced}
	return {"mini":scanner.crop_preview(36000),"full":true}

static func finish_sphere(platform: Object, fill_caps: bool, stereo_sphere: bool = false) -> Dictionary:
	var op := "finish_caps" if fill_caps else "finish"
	var rgb: PackedByteArray = platform.toolbox_sphere(PackedByteArray(),op)
	# The stitcher chooses the canvas after camera fallback. RGB8 holds either
	# one 2:1 eye or a square top/bottom pair, including on older plugins.
	var width := roundi(sqrt(rgb.size() * (1.0 if stereo_sphere else 2.0) / 3.0))
	var height := width if stereo_sphere else width >> 1
	if width < 48 or width > 4096 or width % 2 != 0 or rgb.size() != width*height*3: return {}
	return {"rgb":rgb,"w":width,"h":height}

## Each nonzero tile has at least one missing pixel. Only the central belt
## (elevation -15° to +15°) is mandatory for the optional fill operation.
## Keep this in sync with ToolboxPixels.Sphere. Never count a yaw sweep alone.
const COLS := 48
const ROWS := 24
const BELT_BEGIN := 10
const BELT_END := 14

static func ring_complete(grid: PackedByteArray) -> bool:
	if grid.size() != COLS*ROWS: return false
	for i in range(BELT_BEGIN*COLS,BELT_END*COLS):
		if grid[i] != 0: return false
	return true

static func _longitude(to_head: Basis) -> float:
	var forward := to_head.transposed()*Vector3.FORWARD
	return atan2(forward.x,-forward.z)

static func ring_target(grid: PackedByteArray, to_head: Basis) -> Vector2:
	if grid.size() != COLS*ROWS: return Vector2(-1,-1)
	var heading := _longitude(to_head)
	var distance := INF
	var target := Vector2(-1,-1)
	for x in COLS:
		for y in range(BELT_BEGIN,BELT_END):
			if grid[y*COLS+x] == 0: continue
			var u := (x+.5)/COLS
			var angle := absf(angle_difference(heading,u*TAU-PI))
			if angle < distance:
				target = Vector2(u,.5)
				distance = angle
			break
	return target

static func guide(grid: PackedByteArray, to_head: Basis) -> String:
	if grid.size() != COLS*ROWS: return ""
	var missing := 0
	for i in range(BELT_BEGIN*COLS,BELT_END*COLS): missing += grid[i]
	if missing == 0: return "100%"
	var total := 255*COLS*(BELT_END-BELT_BEGIN)
	var percent := mini(99,floori(100.0*(total-missing)/total))
	var target := ring_target(grid,to_head)
	var delta := angle_difference(_longitude(to_head),target.x*TAU-PI)
	if absf(delta) < deg_to_rad(7.5): return "%d%%" % percent
	return "%d%%  %s" % [percent,"→" if delta > 0 else "←"]

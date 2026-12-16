extends RefCounted
## Bounded, in-memory colour observations for an object scan. Keep only
## accepted object cells. Never retain the camera packet or a full frame.
const LIMIT := 32
# Reserve enough room for every remaining 4x4 cell packet before spending
# spare memory on detail. Includes the signed depth grid and packet headers.
const PACKET_LIMIT := 40*1024*1024
const STANDARD_BYTES := 128*128*52

class View:
	var camera: Transform3D
	var direction: Vector3
	var lens: Vector2
	var centre: Vector2
	var size: Vector2i
	var pitch := 4
	var quality: float
	var exposure := 0.0
	var rgb: Image
	# Positive = stereo measurement, negative = interpolated, zero = absent.
	var depth := PackedFloat32Array()

var views: Array[View] = []
var cancel := Semaphore.new()

func remember(camera: Transform3D, target: Vector3, lens: Vector2, centre: Vector2, grid: Rect2i,
		photo: Image, keep: PackedInt32Array, measured: PackedFloat32Array, depth: PackedFloat32Array,
		detail_eye: Callable = Callable()) -> void:
	if grid.size.x>128 or grid.size.y>128: return
	var direction := (camera.origin-target).normalized()
	var slot := -1
	var closest := cos(deg_to_rad(8.0))
	var weakest := 0
	var count := 0
	for i in keep:
		if measured[i]>0: count += 1
	if count<8: return
	# A close, well measured view wins over a distant or mostly filled one.
	var quality := sqrt(float(count))/maxf(.30,camera.origin.distance_to(target))
	for j in views.size():
		var dot := views[j].direction.dot(direction)
		if dot>closest and camera.origin.distance_to(views[j].camera.origin)<.22:
			closest = dot
			slot = j
		if views[j].quality<views[weakest].quality: weakest = j
	if slot>=0:
		if views[slot].quality*1.08>=quality: return
	elif views.size()>=LIMIT:
		# Retain different sides even if the first side was scanned many times.
		var crowded := -1.0
		for j in views.size():
			for k in j:
				var dot := views[j].direction.dot(views[k].direction)
				if dot>crowded:
					crowded = dot
					slot = j if views[j].quality<views[k].quality else k
		if crowded<cos(deg_to_rad(14.0)):
			if quality<=views[weakest].quality: return
			slot = weakest
	var view := View.new()
	view.camera = camera
	view.direction = direction
	view.quality = quality
	view.size = grid.size
	view.lens = lens*.5
	view.centre = (centre-Vector2(grid.position))*.5
	view.depth.resize(grid.get_area())
	for i in keep:
		view.depth[i] = depth[i] if measured[i]>0 else -depth[i]
	# Each cell covers four pixels centred on the left eye's +0.5 offset.
	var rect := Rect2i(grid.position*2-Vector2i.ONE,grid.size*4)
	if not Rect2i(Vector2i.ZERO,photo.get_size()).encloses(rect): return
	var source := photo
	if detail_eye.is_valid():
		# Crop on depth cell boundaries so the calibrated projection still
		# lands exactly at the centres of the retained 8x8 RGB patches.
		var lo := grid.size
		var hi := Vector2i.ZERO
		for i in keep:
			var cell := Vector2i(i%grid.size.x,i/grid.size.x)
			lo = lo.min(cell)
			hi = hi.max(cell)
		lo = (lo-Vector2i.ONE).max(Vector2i.ZERO)
		hi = (hi+2*Vector2i.ONE).min(grid.size)
		var area := Rect2i(lo,hi-lo)
		# A later camera may replace even a very small cropped view with a
		# full standard grid. Reserve that fallback for every other slot.
		var budget := PACKET_LIMIT-8-LIMIT*80-(LIMIT-1)*STANDARD_BYTES
		for j in views.size():
			if j!=slot:
				var other := views[j]
				budget -= maxi(0,other.size.x*other.size.y*(4+3*other.pitch*other.pitch)-STANDARD_BYTES)
		if area.get_area()*196<=budget:
			var full: Image = detail_eye.call()
			if full and full.get_size()==photo.get_size()*2:
				source = full
				view.pitch = 8
				view.centre -= Vector2(lo)
				view.size = area.size
				rect = Rect2i(rect.position*2+lo*8,area.size*8)
				var cropped := PackedFloat32Array()
				cropped.resize(area.get_area())
				for y in area.size.y:
					for x in area.size.x:
						cropped[y*area.size.x+x] = view.depth[(y+lo.y)*grid.size.x+x+lo.x]
				view.depth = cropped
	var alpha := PackedByteArray()
	alpha.resize(2*view.depth.size())
	for i in view.depth.size():
		if view.depth[i]!=0: alpha[2*i+1] = 255
	var mask := Image.create_from_data(view.size.x,view.size.y,false,Image.FORMAT_LA8,alpha)
	mask.resize(rect.size.x,rect.size.y,Image.INTERPOLATE_NEAREST)
	view.rgb = Image.create(rect.size.x,rect.size.y,false,source.get_format())
	view.rgb.blit_rect_mask(source.get_region(rect),mask,Rect2i(Vector2i.ZERO,rect.size),Vector2i.ZERO)
	if slot<0: views.append(view)
	else: views[slot] = view

## Reproject after the last pose is known. Weight sharp, face-on samples.
## A surface measured in front occludes this point. A surface measured
## behind is evidence of empty space only away from depth discontinuities.
func paint(points: PackedVector3Array, normals: PackedVector3Array, axes: Basis, data: PackedFloat32Array) -> void:
	if views.size()<2: return
	var n := points.size()
	var sums := PackedVector4Array()
	var strongest := PackedVector4Array()
	var support := PackedByteArray()
	var empty := PackedByteArray()
	sums.resize(n)
	strongest.resize(n)
	support.resize(n)
	empty.resize(n)
	for view in views:
		if cancel.try_wait():
			cancel.post()
			return
		var pose := Transform3D(axes,Vector3.ZERO)*view.camera
		var projected := pose.affine_inverse()*points
		var width := view.size.x
		var height := view.size.y
		var depth := view.depth
		var lens := view.lens
		var centre := view.centre
		var photo := view.rgb
		var votes := PackedVector4Array()
		var indices := PackedInt32Array()
		var offsets := PackedFloat32Array()
		for i in n:
			var p := projected[i]
			var z := -p.z
			if z<.22 or z>2.05: continue
			var xy := centre+Vector2(p.x,p.y)*lens/z
			var x := roundi(xy.x)
			var y := roundi(xy.y)
			if x<1 or y<1 or x>=width-1 or y>=height-1: continue
			var j := x+width*y
			var d := depth[j]
			if d==0: continue
			var error := absf(d)-z
			var tolerance := clampf(z*z*.032,.006,.030)
			if absf(error)>tolerance:
				if d>0 and error>2*tolerance and depth[j-1]>z+tolerance and depth[j+1]>z+tolerance \
						and depth[j-width]>z+tolerance and depth[j+width]>z+tolerance:
					empty[i] += 1
				continue
			var normal := normals[i]
			var facing := .55 if normal==Vector3.ZERO else normal.dot((pose.origin-points[i]).normalized())
			if facing<.26: continue
			if d>0: support[i] += 1
			var pixel := Vector2i(((xy+Vector2(.5,.5))*view.pitch).floor())
			var c := photo.get_pixelv(pixel)
			var weight := facing*facing/(z*z+.08)
			weight *= weight*(1.0-.70*absf(error)/tolerance)
			if d<0: weight *= .36
			indices.append(i)
			votes.append(Vector4(c.r,c.g,c.b,weight))
			# Estimate only a global exposure shift, with no new colour cast.
			if d>0 and facing>.65 and offsets.size()<512 and i%7==0:
				var k := i*16+12
				offsets.append((data[k]-c.r)*.25+(data[k+1]-c.g)*.5+(data[k+2]-c.b)*.25)
		var offset := 0.0
		if offsets.size()>=18:
			offsets.sort()
			if offsets[offsets.size()*3/4]-offsets[offsets.size()/4]<.12:
				offset = clampf(offsets[offsets.size()/2],-.09,.09)
		view.exposure = offset
		for j in indices.size():
			var i := indices[j]
			var v := votes[j]
			v.x = clampf(v.x+offset,0,1)
			v.y = clampf(v.y+offset,0,1)
			v.z = clampf(v.z+offset,0,1)
			sums[i] += Vector4(v.x*v.w,v.y*v.w,v.z*v.w,v.w)
			if v.w>strongest[i].w: strongest[i] = v
	for i in n:
		var at := i*16
		var total := sums[i]
		var oriented := normals[i]!=Vector3.ZERO
		if empty[i]>=2 and empty[i]>support[i]:
			data[at+10] = .09 if support[i]==0 else .32
		elif not oriented and support[i]<2:
			data[at+10] = .46 if empty[i]>0 else .73
		if total.w<=0: continue
		var best := strongest[i]
		var mean := Vector3(total.x,total.y,total.z)/total.w
		var key := Vector3(best.x,best.y,best.z)
		var original := Vector3(data[at+12],data[at+13],data[at+14])
		# Favour the sharpest projection when it agrees with the other views.
		# A single observation cannot repaint an unrelated occlusion edge.
		var difference := mean.distance_to(key)
		var sample := mean.lerp(key,.55*(1.0-smoothstep(.05,.22,difference)))
		var amount := .86 if support[i]>=2 else .54
		if total.w<=best.w*1.15:
			amount *= 1.0-smoothstep(.10,.29,original.distance_to(sample))
		var colour := original.lerp(sample,amount)
		data[at+12] = colour.x
		data[at+13] = colour.y
		data[at+14] = colour.z

## Grid coordinate i maps to (i+0.5)*pitch-0.5. The camera looks along -Z.
func pack(axes: Basis) -> PackedByteArray:
	var extended := views.size()>18
	var packet_bytes := 8
	for v in views:
		if v.pitch!=4: extended = true
		packet_bytes += 80+v.depth.size()*(4+3*v.pitch*v.pitch)
	if packet_bytes>PACKET_LIMIT: return PackedByteArray()
	var blob := PackedByteArray()
	blob.resize(8)
	blob.encode_u32(0,0x32565354 if extended else 0x31565354)
	blob.encode_u32(4,views.size())
	for v in views:
		var inverse := (Transform3D(axes,Vector3.ZERO)*v.camera).affine_inverse()
		var a := inverse.basis
		var t := inverse.origin
		var at := blob.size()
		blob.resize(at+(12 if extended else 8))
		blob.encode_u32(at,v.size.x)
		blob.encode_u32(at+4,v.size.y)
		if extended: blob.encode_u32(at+8,v.pitch)
		blob.append_array(PackedFloat32Array([v.lens.x,v.lens.y,v.centre.x,v.centre.y,v.exposure,
			a.x.x,a.y.x,a.z.x,t.x,a.x.y,a.y.y,a.z.y,t.y,a.x.z,a.y.z,a.z.z,t.z]).to_byte_array())
		blob.append_array(v.depth.to_byte_array())
		if v.rgb.get_format()!=Image.FORMAT_RGB8: v.rgb.convert(Image.FORMAT_RGB8)
		blob.append_array(v.rgb.get_data())
	return blob

extends RefCounted
## Worker-only local stereo scanner. The input is a synchronized, rectified
## pair with a common pinhole calibration in pixels, baseline in metres and
## left camera-to-world pose (Godot, -Z forward). No raw frames are retained.
const Splat := preload("res://scripts/photo_portrait_splat.gd")
# Command numbers match scan::Quality in the optional Android photo trainer.
enum Quality { FULL=2, DRAFT=3, STANDARD=4, CONTINUE=5 }
const EDGE := 256
const BORDER := 4
const SCENE_FAR := 20.0 # Per-view optical depth, not a radius around the first pose.
const REFINE_BELOW := 4.0
const SCENE_DETAIL_DEPTH := 5.0
const MAX_VOXELS := 120000
const MIN_VALID := 20
const MIN_FOCUS := 8
const PREVIEW_LIMIT := 3072

var _scene := false
var photo_scan := false
var _origin := Transform3D.IDENTITY
var _object_export := Basis.IDENTITY
var _has_side := false
var _down := 0.0
var _target := Vector3.ZERO
var _radius := 0.0
var _floor_y := -INF
var _floor_rgb := Vector3.ZERO
var _recent: Array[Dictionary] = []
var _photos := preload("res://scripts/toolbox/tool_scan_photos.gd").new()
var _cell := 0.0
var _cells := {}
var _positions := PackedVector3Array()
var _colors := PackedColorArray()
var _sizes := PackedFloat32Array()
var _hits := PackedInt32Array()
var _normals := PackedVector3Array()
var _surface_slots := {}
var _preview_indices := PackedInt32Array()
var _preview_seen := 0
var _new_from := 0

## Distinguish faint horizontal texture from a flat field of sensor noise.
## Decide once for the whole pair so left and right use identical gain.
static func _subtle(photo: Image, grid: Rect2i, stride: int) -> bool:
	var gray := photo.duplicate() as Image
	gray.convert(Image.FORMAT_L8)
	var pixels := gray.get_data()
	var w := gray.get_width()
	var faint := 0
	var hard := 0
	var total := 0
	for row in range(0,grid.size.y,3):
		var offset := (grid.position.y+row*stride)*w+grid.position.x
		for col in range(0,grid.size.x,3):
			var i := offset+col*stride
			var contrast := absi(pixels[i-2]-pixels[i+2])
			if contrast>15: hard += 1
			elif contrast>=3: faint += 1
			total += 1
	return faint*7>total and hard*10<total and faint>hard*2

# Remove slowly changing exposure differences between the two cameras.
static func _luma(photo: Image, subtle := false) -> PackedByteArray:
	var gray := photo.duplicate() as Image
	gray.convert(Image.FORMAT_L8)
	var w := gray.get_width()
	var h := gray.get_height()
	var light := gray.get_data()
	# A direct 8:1 bilinear resize samples only four pixels per tile. It
	# aliases the two views differently even at a perfectly matched point.
	for level in [2,4,8]:
		gray.resize(w/level,h/level,Image.INTERPOLATE_BILINEAR)
	gray.resize(w,h,Image.INTERPOLATE_BILINEAR)
	var avg := gray.get_data()
	for i in light.size():
		if subtle: light[i] = clampi(96+int((int(light[i])-(int(avg[i])*7>>3))*2.5),0,255)
		else: light[i] = clampi(96+int(light[i])-(int(avg[i])*3>>2),0,255)
	return light

## Small-window matching along each epipolar line. Reverse best scores share
## the same row, so occluded points need no second full disparity search.
static func _match(a: PackedByteArray, b: PackedByteArray, w: int, stride: int,
		grid: Rect2i, far: int) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(grid.get_area())
	var reverse := PackedInt32Array()
	var winner := PackedInt32Array()
	reverse.resize(w)
	winner.resize(w)
	var cost := PackedInt32Array()
	cost.resize(far+1)
	var line := w*2
	var width := grid.size.x
	for row in grid.size.y:
		reverse.fill(100000)
		var offset := (grid.position.y+row*stride)*w
		for col in width:
			var x := grid.position.x+col*stride
			var i := offset+x
			var n := mini(far,x-BORDER)
			if n<2: continue
			var best := 100000
			var d := 0
			# Reject uniform regions before searching. Only horizontal texture
			# constrains a match on rectified rows.
			var edge := absi(a[i-2]-a[i+2])+absi(a[i-line-2]-a[i-line+2])+absi(a[i+line-2]-a[i+line+2])
			if edge < 9: continue
			for shift in n+1:
				var k := i-shift
				var score := absi(a[i-line-2]-b[k-line-2])+absi(a[i-line]-b[k-line])+absi(a[i-line+2]-b[k-line+2]) \
					+absi(a[i-2]-b[k-2])+absi(a[i]-b[k])+absi(a[i+2]-b[k+2]) \
					+absi(a[i+line-2]-b[k+line-2])+absi(a[i+line]-b[k+line])+absi(a[i+line+2]-b[k+line+2]) \
					+absi(a[i-w-1]-b[k-w-1])+absi(a[i-w+1]-b[k-w+1])+absi(a[i+w-1]-b[k+w-1])+absi(a[i+w+1]-b[k+w+1])
				cost[shift] = score
				if score < best:
					best = score
					d = shift
				if score < reverse[x-shift]:
					reverse[x-shift] = score
					winner[x-shift] = x
			if d==0 or d==n or best>280: continue
			var other := 100000
			for j in n+1:
				if absi(j-d)>1: other = mini(other,cost[j])
			if other<best*1.22+12: continue
			var curvature := cost[d-1]+cost[d+1]-2*best
			if curvature<20: continue
			var fine := clampf(.5*(cost[d-1]-cost[d+1])/curvature,-.5,.5)
			result[row*width+col] = d+fine
		for col in width:
			var j := row*width+col
			if result[j]<=0: continue
			var x := grid.position.x+col*stride
			if winner[x-roundi(result[j])]!=x: result[j]=0
	return result

## Refine disparities at the full rectified resolution. Integer
## searches still run on the half-size grid, including the occlusion check.
## Fit the residual shift from the two gradients about their midpoint,
## removing the mean exposure difference. A three-tap horizontal filter
## reduces sensitivity to sensor noise at the edge of a flat region.
static func _refine(samples: PackedFloat32Array, left: Image, right: Image, stride: int, grid: Rect2i, subtle := false) -> void:
	var w := left.get_width()
	var a := left.duplicate() as Image
	var b := right.duplicate() as Image
	a.convert(Image.FORMAT_L8)
	b.convert(Image.FORMAT_L8)
	var l := a.get_data()
	var r := b.get_data()
	var offsets := PackedInt32Array()
	for y in range(-4,5,2):
		for x in range(-4,5,2): offsets.append(y*w+x)
	var count := offsets.size()
	for i in samples.size():
		var d := samples[i]
		if d <= 0: continue
		var x := 2*(grid.position.x+i%grid.size.x*stride)
		var y := 2*(grid.position.y+i/grid.size.x*stride)
		var shift := roundi(d*2)
		samples[i] = 0
		if x-shift <= 4: continue
		var start := y*w+x
		var sx := 0
		var sy := 0
		var xx := 0
		var xy := 0
		var yy := 0
		for offset in offsets:
			var j := start+offset
			var k := j-shift
			var gradient := l[j+1]-l[j-1]+r[k+1]-r[k-1]
			var delta := r[k+1]+r[k-1]-l[j+1]-l[j-1]+2*(r[k]-l[j])
			sx += gradient
			sy += delta
			xx += gradient*gradient
			xy += gradient*delta
			yy += delta*delta
		xx = count*xx-sx*sx
		# Weak gradients make the shift uncertain. A large photometric
		# residual points to occlusion, noise or different surfaces.
		if xx < (10 if subtle else 55)*count*count: continue
		xy = count*xy-sx*sy
		yy = count*yy-sy*sy
		var t := float(xy)/xx
		if absf(t) > .95 or yy-t*xy > xx*.22+count*count*96: continue
		samples[i] = .5*(shift+t)

## Dark sensor noise can dominate weak texture. Apply a separable [1,2,1]
## filter to a private luminance copy, never to the RGB used for splats.
static func _soft_luma(source: Image) -> Image:
	var mono := source.duplicate() as Image
	mono.clear_mipmaps()
	mono.convert(Image.FORMAT_L8)
	var w := mono.get_width()
	var pixels := mono.get_data()
	var tmp := pixels.duplicate()
	for row in mono.get_height():
		var start := row*w
		for i in range(start+1,start+w-1):
			tmp[i] = (pixels[i-1]+2*pixels[i]+pixels[i+1]+2)>>2
	for i in range(w,pixels.size()-w):
		pixels[i] = (tmp[i-w]+2*tmp[i]+tmp[i+w]+2)>>2
	return Image.create_from_data(w,mono.get_height(),false,Image.FORMAT_L8,pixels)

## Strong vents can disable subtle mode for an entire dark appliance.
## Retry only sparse frames and only accept independent stereo measurements.
static func _rescue_dim(depth: PackedFloat32Array, left: Image, right: Image,
		photo: Image, pair: Image, stride: int, grid: Rect2i, limit: int, bf: float) -> int:
	var measured := 0
	for d in depth:
		if d<=0: continue
		measured += 1
		if measured*100>depth.size()*12: return 0
	var light := 0.0
	var count := 0
	for row in range(0,grid.size.y,3):
		for col in range(0,grid.size.x,3):
			light += photo.get_pixel(grid.position.x+col*stride,grid.position.y+row*stride).get_luminance()
			count += 1
	if light>count*.32: return 0
	var a := _soft_luma(left)
	var b := _soft_luma(right)
	var small_a := a.duplicate() as Image
	var small_b := b.duplicate() as Image
	var w := photo.get_width()
	small_a.resize(w,photo.get_height(),Image.INTERPOLATE_BILINEAR)
	small_b.resize(w,photo.get_height(),Image.INTERPOLATE_BILINEAR)
	# _match rejects non-mutual winners. Keep the full-resolution refinement
	# near that winner and recheck the centre in both eyes after smoothing.
	var samples := _match(_luma(small_a,true),_luma(small_b,true),w,stride,grid,limit)
	var coarse := samples.duplicate()
	_refine(samples,a,b,stride,grid,true)
	for i in samples.size():
		if absf(samples[i]-coarse[i])>.5: samples[i] = 0
	var candidates := _smooth(samples,grid.size.x,true,true)
	for i in candidates.size():
		var d := candidates[i]
		if d<=0: continue
		var x := grid.position.x+i%grid.size.x*stride
		var y := grid.position.y+i/grid.size.x*stride
		if d<bf/2.0 or d>bf/.23 or not _agrees(photo,pair,x,y,d) \
				or absf(small_a.get_pixel(x,y).r-small_b.get_pixel(roundi(x-d),y).r)>.055:
			candidates[i] = 0
	_remove_islands(candidates,grid.size.x)
	var added := 0
	for i in candidates.size():
		if depth[i]<=0 and candidates[i]>0:
			depth[i] = candidates[i]
			added += 1
	return added

## Require support on a surface, but never interpolate across an occlusion.
static func _smooth(samples: PackedFloat32Array, width: int, refined: bool = false, strict := false) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(samples.size())
	var offsets := PackedInt32Array([-width-1,-width,-width+1,-1,1,width-1,width,width+1])
	for i in range(width+1,samples.size()-width-1):
		var d := samples[i]
		if d==0 or i%width==0 or i%width==width-1: continue
		var tolerance := maxf(.68,d*.09)
		if refined and d <= REFINE_BELOW: tolerance = maxf(.10,d*.12)
		if strict: tolerance = minf(.50,d*.025)
		var total := 2*d
		var count := 2
		for j in offsets:
			var other := samples[i+j]
			if other>0 and absf(other-d)<tolerance:
				total += other
				count += 1
		if count>=5 or (refined and not strict and count>=4): out[i]=total/count
	return out

## A close patch on an occlusion edge can have a good matching cost even
## when the centre is on the *other* surface. Verify the centre separately.
static func _agrees(left: Image, right: Image, x: int, y: int, d: float) -> bool:
	if x < d: return false
	var delta := left.get_pixel(x,y) - right.get_pixel(roundi(x-d),y)
	return absf(delta.r)+absf(delta.g)+absf(delta.b) < .42

## Reject isolated depth islands before interpolating. A single bad match
## can otherwise generate many splats and inflate the model's bounding box.
static func _remove_islands(samples: PackedFloat32Array, width: int) -> void:
	var visited := PackedByteArray()
	visited.resize(samples.size())
	var stack := PackedInt32Array()
	var offsets := PackedInt32Array([-width-1,-width,-width+1,-1,1,width-1,width,width+1])
	for start in samples.size():
		if samples[start]<=0 or visited[start]: continue
		visited[start] = 1
		stack.clear()
		stack.append(start)
		var k := 0
		while k<stack.size():
			var i := stack[k]
			k += 1
			var d := samples[i]
			for step in offsets:
				var j := i+step
				if visited[j] or samples[j]<=0 or absf(samples[j]-d)>d*.085: continue
				visited[j] = 1
				stack.append(j)
		if stack.size()<6:
			for i in stack: samples[i] = 0

## A small disparity error can move distant surfaces by several voxels.
## Fit disparity (inverse depth) over each axis in turn. A plane in world
## space has a linear disparity along each row and column even on a slope.
static func _denoise(samples: PackedFloat32Array, width: int) -> PackedFloat32Array:
	for axis in [1,width]:
		var step: int = axis
		var result := samples.duplicate()
		var length := width if step==1 else samples.size()/width
		for i in samples.size():
			var d := samples[i]
			if d<=0 or d>8: continue
			var u := i%width if step==1 else i/width
			var count := 0
			var total := 0.0
			var sx := 0
			var xx := 5
			var dx := 0.0
			for x in range(maxi(-5,-u),mini(6,length-u)):
				var other := samples[i+x*step]
				if other<=0 or absf(other-d)>d*.15: continue
				total += other
				count += 1
				sx += x
				xx += x*x
				dx += x*other
			if count>=3:
				result[i] = (xx*total-sx*dx)/(xx*count-sx*sx)
		samples = result
	return samples

## Bounded holes on one surface. Require two independent measured ends
## and a photometric check in the other eye, with no extrapolation. Never
## let a synthesized point act as an anchor in the next direction.
static func _complete(samples: PackedFloat32Array, left: Image, right: Image, grid: Rect2i, stride: int, object := false) -> PackedFloat32Array:
	var w := grid.size.x
	var out := samples.duplicate()
	for step in [1,w,w+1,w-1]:
		var offset: int = step
		var span := (148 if object and (offset==1 or offset==w) else 72)/stride
		for i in samples.size():
			var d := samples[i]
			if d<=0 or samples[i+offset]>0: continue
			var length := 2
			var j := i+2*offset
			while length<=span and j<samples.size() and samples[j]==0:
				length += 1
				j += offset
			if j>=samples.size() or length>span: continue
			if j%w-i%w!=(offset if offset==1 else offset-w)*length or absf(samples[j]-d)>d*.09: continue
			var slope := (samples[j]-d)/length
			var edge_a := left.get_pixelv(grid.position+Vector2i(i%w,i/w)*stride) if object else Color.BLACK
			var edge_b := left.get_pixelv(grid.position+Vector2i(j%w,j/w)*stride) if object else Color.BLACK
			if object and length*stride>72:
				# Long, smooth faces require consistent colour and disparity
				# on both sides. Do not stretch across a contrasting opening.
				var first := grid.position+Vector2i(i%w,i/w)*stride
				var last := grid.position+Vector2i(j%w,j/w)*stride
				var a := left.get_pixelv(first)
				var b := left.get_pixelv(last)
				var consistent := true
				for k in range(1,8):
					var p := Vector2i(Vector2(first).lerp(Vector2(last),k/8.0).round())
					var c := left.get_pixelv(p)-a.lerp(b,k/8.0)
					if absf(c.r)+absf(c.g)+absf(c.b)>.52 or not _agrees(left,right,p.x,p.y,d+slope*length*k/8):
						consistent = false
						break
				if not consistent: continue
			for n in range(1,length):
				var index := i+n*offset
				if out[index]>0: continue
				var x := grid.position.x+index%w*stride
				var y := grid.position.y+index/w*stride
				var shift := d+slope*n
				if _agrees(left,right,x,y,shift):
					if object:
						# Different chroma on both sides of a cutout is an
						# occlusion cue even if a flat backdrop matches either eye.
						var color := left.get_pixel(x,y)
						var da := color-edge_a
						var db := color-edge_b
						if maxf(absf(da.r-da.b),absf(da.g-da.b))>.46 and maxf(absf(db.r-db.b),absf(db.g-db.b))>.46:
							continue
					out[index] = shift
	return out

## Reproject into recent stereo grids. A depth hit at the *same ray* is a
## better anchor than a neighbouring point in a 3D block on a curved object.
## Store unclipped metric observations, never an RGB camera image.
func _align_object(points: PackedVector3Array, ids: PackedInt32Array, pose: Transform3D,
		fx: float, fy: float, cx: float, cy: float, grid: Rect2i, stride: int,
		photo: Image, measured: PackedFloat32Array, detail_eye: Callable = Callable()) -> PackedByteArray:
	var refined := PackedByteArray()
	refined.resize(points.size())
	var inverse := pose.affine_inverse()
	var depths := PackedFloat32Array()
	depths.resize(points.size())
	for i in ids: depths[i] = -(inverse*points[i]).z
	_photos.remember(_origin*pose,_origin*_target,Vector2(fx,-fy),Vector2(cx,cy),grid,photo,ids,measured,depths,detail_eye)
	var duplicate := false
	for view in _recent:
		var previous: Transform3D = view.inverse
		if previous.basis.transposed().z.dot(pose.basis.z)<.55: continue
		var eye := previous*pose.origin
		if eye.length_squared()<.025*.025:
			duplicate = true
			continue
		var old: PackedFloat32Array = view.depth
		var width: int = view.size.x
		var lens: Vector2 = view.pixel
		var centre: Vector2 = view.centre
		for i in ids:
			if refined[i]: continue
			var p := previous*points[i]
			if p.z>=-.22 or p.z-eye.z>=-.12: continue
			var xy := centre-Vector2(p.x,p.y)*lens/p.z
			var x := floori(xy.x)
			var y := floori(xy.y)
			if x<0 or y<0 or x>=width-1 or y>=view.size.y-1: continue
			var j := x+y*width
			var a := old[j]
			var b := old[j+1]
			var c := old[j+width]
			var d := old[j+width+1]
			var low := minf(minf(a,b),minf(c,d))
			if low<=0 or maxf(maxf(a,b),maxf(c,d))-low>low*.024: continue
			var z := lerpf(lerpf(a,b,xy.x-x),lerpf(c,d,xy.x-x),xy.y-y)
			var residual := z+p.z
			if absf(residual)>clampf(z*z*.047,.005,.033): continue
			# A close scan has less metric error per disparity pixel. Preserve
			# measured relief, especially at arm's length and on oblique faces.
			var gain := clampf(.9*depths[i]/z,.2,.94)
			points[i] += (points[i]-pose.origin)*(gain*residual/(eye.z-p.z))
			refined[i] = 1
	if not duplicate:
		_recent.append({"inverse":inverse,"depth":depths,"size":grid.size,"pixel":Vector2(fx,-fy)/stride,
			"centre":(Vector2(cx,cy)-Vector2(grid.position))/stride})
		if _recent.size()>12: _recent.pop_front()
	return refined

## A wall two to four metres away can otherwise become many layers, even
## with subpixel matching. Project this view back into a few previous depth
## grids. Only blend observations that agree in depth. Keep each point on
## its original colour ray and never use an old observation to fill a gap.
func _stabilize(points: PackedVector3Array, ids: PackedInt32Array, pose: Transform3D,
		fx: float, fy: float, cx: float, cy: float, grid: Rect2i, stride: int) -> void:
	var pixel := Vector2(fx,-fy)/stride
	var centre := (Vector2(cx,cy)-Vector2(grid.position))/stride
	var depth := PackedFloat32Array()
	depth.resize(points.size())
	var current := pose.affine_inverse()
	var sums := PackedFloat32Array()
	var votes := PackedByteArray()
	sums.resize(points.size())
	votes.resize(points.size())
	for i in ids: depth[i] = -(current*points[i]).z
	for view in _recent:
		var inv: Transform3D = view.inverse
		var past: PackedFloat32Array = view.depth
		var size: Vector2i = view.size
		var lens: Vector2 = view.pixel
		var principal: Vector2 = view.centre
		var eye := inv*pose.origin
		if (inv.basis*pose.basis.z).z<.65: continue
		for i in ids:
			var q := inv*points[i]
			if q.z>=-.3 or q.z-eye.z>-.25: continue
			var xy := principal-Vector2(q.x,q.y)*lens/q.z
			var x := roundi(xy.x)
			var y := roundi(xy.y)
			if x<0 or y<0 or x>=size.x or y>=size.y: continue
			var old := past[y*size.x+x]
			if old<=0: continue
			var factor := (old+eye.z)/(eye.z-q.z)
			if absf(factor-1.0)>.12: continue
			sums[i] += factor-1.0
			votes[i] += 1
	for i in ids:
		if votes[i]>0:
			points[i] += (points[i]-pose.origin)*(sums[i]/(1+votes[i]))
	# Store the unblended estimates so old errors cannot keep propagating.
	_recent.append({"inverse":current,"depth":depth,"pixel":pixel,"centre":centre,"size":grid.size})
	if _recent.size()>4: _recent.pop_front()

## Once locked, keep the horizontal footprint independent of height.
## A chair's back can stand well above its seat. Expanding equally in
## all directions to reach it would admit a wall directly behind it.
func _in_volume(world: Vector3) -> bool:
	var delta := world-_target
	var reach := minf(_radius*2.05,maxf(.38,_radius+.075))
	if delta.x*delta.x+delta.z*delta.z>reach*reach: return false
	var height := clampf(_radius*2.8,.72,1.20)
	return delta.y<=height and delta.y>=-maxf(height,_down+_radius)

## Count only observed samples that survived the final object crop. A
## filled depth or several colour samples at one grid site add no evidence.
func _evidence(keep: PackedInt32Array, measured: PackedFloat32Array, points: PackedVector3Array,
		size: Vector2i, eye: Vector3) -> Dictionary:
	var lo := size
	var hi := Vector2i.ZERO
	var cols := PackedInt32Array()
	cols.resize(size.x)
	var count := 0
	var low := INF
	var high := -INF
	for i in keep:
		var p := Vector2i(i%size.x,i/size.x)
		lo = lo.min(p)
		hi = hi.max(p)
		if measured[i]<=0: continue
		cols[p.x] += 1
		count += 1
		low = minf(low,points[i].y)
		high = maxf(high,points[i].y)
	if count==0: return {"measured":0,"area":0,"bottom":false}
	# Ignore isolated side pixels when splitting the object into columns.
	var trim := count/40
	while lo.x<hi.x and cols[lo.x]<=trim:
		trim -= cols[lo.x]
		lo.x += 1
	trim = count/40
	while hi.x>lo.x and cols[hi.x]<=trim:
		trim -= cols[hi.x]
		hi.x -= 1
	var extent := hi-lo+Vector2i.ONE
	var cells := PackedInt32Array()
	cells.resize(16)
	var foot := PackedInt32Array()
	var body := PackedInt32Array([0,0,0,0])
	var side := (eye-_target).normalized().y<sin(deg_to_rad(48.0))
	var band := clampf(_radius*.16,.022,.065)
	# With no visible support (e.g. a hanging card), the lower fifth
	# of a side view must extend below the target and fit in the frame.
	var supported := is_finite(_floor_y)
	var lower := _floor_y+band if supported else minf(low+(high-low)*.2,_target.y-_radius*.10)
	var upper := maxf(lower+band,_target.y-_radius*.05)
	var area := 0
	for i in keep:
		if measured[i]<=0: continue
		var x := clampi((i%size.x-lo.x)*4/extent.x,0,3)
		var y := (i/size.x-lo.y)*4/extent.y
		var cell := y*4+x
		cells[cell] += 1
		if cells[cell]==2: area += 1
		if points[i].y>=upper: body[x] += 1
		if y>=2 and points[i].y<=lower and points[i].y>=_floor_y-.025: foot.append(i%size.x)
	# A foot straddling a tile boundary must pass the same test as one
	# inside a tile. Require support from the body and two separated groups
	# of at least three measurements, independent of the tile origin.
	var bottom := false
	if side and foot.size()>=6 and (supported or hi.y<size.y-2):
		var supported_x := PackedInt32Array()
		for col in foot:
			var x := clampi((col-lo.x)*4/extent.x,0,3)
			if body[x]>=3: supported_x.append(col)
		if supported_x.size()>=6:
			supported_x.sort()
			bottom = supported_x[-3]-supported_x[2]>=maxi(2,ceili(extent.x*.125))
	return {"measured":count,"area":area,"bottom":bottom}

## The mini model uses finish() coordinates, which may have been levelled
## after a side view. Undo that rotation before undoing the tracking origin.
func focus_world(point: Vector3) -> Vector3:
	return _origin.affine_inverse()*(_object_export.inverse()*point)

## Limit extra stereo work to the projection of the selected patch. Keep
## the full disparity search so foreground occluders can win over the
## selected surface. A few pixels of padding permit edge and support tests.
func _focus_grid(request: Dictionary, pose: Transform3D, size: Vector2i, lens: Vector2,
		principal: Vector2, baseline: float) -> Rect2i:
	if _cells.is_empty() or _scene or not request.get("point") is Vector3: return Rect2i()
	if not (request.get("radius") is float or request.get("radius") is int): return Rect2i()
	var point: Vector3 = request.point
	var radius := float(request.radius)
	if not point.is_finite() or not (radius>=.01 and radius<=.15): return Rect2i()
	var p := pose.affine_inverse()*point
	var z := -p.z
	if z<.23 or z>2.0: return Rect2i()
	var centre := principal+Vector2(p.x,-p.y)*lens/z
	var eye := centre.x-lens.x*baseline/z
	if eye<BORDER or centre.x>=size.x-BORDER or centre.y<BORDER or centre.y>=size.y-BORDER: return Rect2i()
	# Even a 2 cm selection needs enough surrounding stereo to verify
	# the layer on both sides. Only the selection itself can be written.
	var extent := maxf(.060,radius)
	var reach := (lens+(centre-principal).abs())*extent/(z-extent)
	var half := Vector2i(reach.ceil()).min(Vector2i(30,30))+Vector2i(4,4)
	var region := Rect2i(Vector2i(centre.round())-half,2*half+Vector2i.ONE)
	return region.intersection(Rect2i(Vector2i(BORDER,BORDER),size-Vector2i.ONE*BORDER*2))

## Re-estimate depth on the current ray from fresh observations that touch the
## previous scan around the hole. An unrelated occluder or a background
## visible only through the centre cannot move the selection by itself.
static func _focus_depth(samples: Array[PackedFloat32Array], depth: float, extent: float) -> float:
	var estimates := PackedFloat32Array()
	for sector in 4:
		var a := samples[sector]
		var b := samples[sector+4]
		if a.size()<3 or b.size()<3: continue
		a.sort()
		b.sort()
		var za := a[a.size()/2]
		var zb := b[b.size()/2]
		if absf(za-zb)>extent*.8: continue
		estimates.append((za+zb)*.5)
	if estimates.size()<2: return 0.0
	estimates.sort()
	var middle := estimates.size()/2
	var z := (estimates[middle]+estimates[(estimates.size()-1)/2])*.5
	if absf(z-depth)>minf(extent,.085): return 0.0
	var votes := 0
	for value in estimates:
		if absf(value-z)<.010: votes += 1
	return z if votes>=2 else 0.0

## Only new stereo samples can be merged. Multiple measured islands can
## contribute when they agree with the same layer across a weak texture.
func _add_focus(frame: Dictionary, disparity: PackedFloat32Array, grid: Rect2i,
		pose: Transform3D, photo: Image, lens: Vector2, principal: Vector2, bf: float) -> int:
	var point: Vector3 = frame.focus.point
	var radius := float(frame.focus.radius)
	var radius2 := radius*radius
	var anchor := _origin*point
	var target := pose.affine_inverse()*point
	var depth := -target.z
	var pitch := depth/minf(lens.x,lens.y)
	var extent := maxf(.060,radius)
	var depth_range := maxf(.075,extent)
	var search2 := extent*extent+depth_range*depth_range
	var cell := clampf(maxf(_cell*1.6,pitch*2.5),.009,.016)
	var surface := {}
	var registered := false
	for p in _positions:
		var delta := p-anchor
		var distance := delta.length_squared()
		if distance>search2: continue
		if distance<=radius2: registered = true
		surface[Vector3i((p/cell).round())] = true
	if surface.is_empty(): return 0
	var samples: Array[PackedFloat32Array] = []
	for k in 8: samples.append(PackedFloat32Array())
	var width := grid.size.x
	var points := PackedVector3Array()
	points.resize(disparity.size())
	var valid := PackedByteArray()
	valid.resize(disparity.size())
	for i in disparity.size():
		var d := disparity[i]
		if d<=0: continue
		var z := bf/d
		if absf(z-depth)>depth_range: continue
		var uv := grid.position+Vector2i(i%width,i/width)
		var ray := (Vector2(uv)-principal)/lens
		var q := Vector3(ray.x*z,-ray.y*z,-z)
		var world := pose*q
		if not _in_volume(world): continue
		if world.y<=_floor_y+.012:
			if world.y<_floor_y-.025: continue
			var c := photo.get_pixelv(uv)
			if Vector3(c.r,c.g,c.b).distance_squared_to(_floor_rgb)<.08: continue
		points[i] = _origin*world
		valid[i] = 1
		var offset := Vector2(q.x,q.y)-Vector2(target.x,target.y)*(z/depth)
		var distance := offset.length_squared()
		if distance<extent*extent*.09 or distance>extent*extent: continue
		if not surface.has(Vector3i((points[i]/cell).round())): continue
		var sector := posmod(roundi(offset.angle()/(TAU/8)),8)
		samples[sector].append(z)
	var corrected := _focus_depth(samples,depth,extent)
	if corrected>0.0 and absf(corrected-depth)>.010:
		anchor = _origin*(pose*(target*(corrected/depth)))
		depth = corrected
		pitch = depth/minf(lens.x,lens.y)
	elif not registered and corrected<=0.0: return 0
	var seed_depth := clampf(radius*.30,.012,.021)
	var queue := PackedInt32Array()
	for i in valid.size():
		if not valid[i]: continue
		var distance := points[i].distance_squared_to(anchor)
		if distance>radius2:
			valid[i] = 0
		elif (distance<radius2*.36 or corrected>0.0) and absf(bf/disparity[i]-depth)<seed_depth:
			queue.append(i)
			valid[i] = 0
	if queue.is_empty(): return 0
	var reach := minf(radius*.35,maxf(.005,pitch*2.8))
	var offsets := PackedInt32Array([-width-1,-width,-width+1,-1,1,width-1,width,width+1])
	var cursor := 0
	while cursor<queue.size():
		var i := queue[cursor]
		cursor += 1
		for step in offsets:
			var j := i+step
			# _smooth leaves a one-cell border of invalid samples.
			if not valid[j] or points[j].distance_squared_to(points[i])>reach*reach: continue
			valid[j] = 0
			queue.append(j)
	if queue.size()<MIN_FOCUS: return 0
	# A small repair must never coarsen the rest of the scan. Allocate
	# only remaining slots and do not move edge voxels
	# whose existing centres lie outside the selected volume.
	var pending := {}
	var keep := PackedInt32Array()
	for i in queue:
		var key := Vector3i((points[i]/_cell).floor())
		var index: int = _cells.get(key,-1)
		if index>=0:
			if _positions[index].distance_squared_to(anchor)>radius2: continue
		elif not pending.has(key):
			if _cells.size()+pending.size()>=MAX_VOXELS: continue
			pending[key] = true
		keep.append(i)
	if keep.size()<MIN_FOCUS: return 0
	_new_from = _positions.size()
	for i in keep:
		var uv := grid.position+Vector2i(i%width,i/width)
		_merge(points[i],photo.get_pixelv(uv),pitch*.72,1)
	frame["focus_hits"] = keep.size()
	frame["target"] = _target
	frame["distance"] = depth
	return keep.size()

func add(frame: Dictionary) -> int:
	frame.erase("evidence")
	frame.erase("outside_stage")
	frame.erase("target")
	var local := frame.has("focus")
	frame["reason"] = "focus_miss" if local else "few_depth"
	if not _cells.is_empty() and not _scene: frame["target"] = _target
	if local: frame["focus_hits"] = 0
	else: frame.erase("focus_hits")
	frame["matched_pct"] = 0
	frame["too_far"] = false
	var left := frame.get("left") as Image
	var right := frame.get("right") as Image
	if not left or not right or left.is_empty() or right.is_empty() or left.get_size()!=right.get_size(): return 0
	if left.is_compressed() or right.is_compressed(): return 0
	if not frame.get("pose") is Transform3D: return 0
	var pose: Transform3D = frame.pose
	if not pose.is_finite() or absf(pose.basis.determinant()-1.0)>.01 or (pose.basis.get_scale()-Vector3.ONE).length()>.01: return 0
	var scene := bool(frame.get("scene",false))
	if not _cells.is_empty() and scene!=_scene: return 0
	var size := left.get_size()
	var scale := minf(1.0,float(EDGE)/maxi(size.x,size.y))
	var w := roundi(size.x*scale)
	var h := roundi(size.y*scale)
	if mini(w,h)<40: return 0
	var fx := float(frame.get("fx",0))*w/size.x
	var fy := float(frame.get("fy",0))*h/size.y
	var cx := (float(frame.get("cx",-1))+.5)*w/size.x-.5
	var cy := (float(frame.get("cy",-1))+.5)*h/size.y-.5
	var baseline := float(frame.get("baseline",0))
	if not (fx>0 and fx<w*4 and fy>0 and fy<h*4 and cx>=0 and cx<w and cy>=0 and cy<h and baseline>.005 and baseline<.30): return 0
	var photo := left.duplicate() as Image
	var pair := right.duplicate() as Image
	photo.clear_mipmaps()
	pair.clear_mipmaps()
	photo.resize(w,h,Image.INTERPOLATE_BILINEAR)
	pair.resize(w,h,Image.INTERPOLATE_BILINEAR)
	var stride := 3 if scene else 2
	var border := Vector2i(BORDER,BORDER) if scene else Vector2i(maxi(BORDER,w/6),maxi(BORDER,h/6))
	var grid := Rect2i(border,(Vector2i(w,h)-2*border)/stride)
	if local:
		if scene or not frame.focus is Dictionary: return 0
		grid = _focus_grid(frame.focus,pose,Vector2i(w,h),Vector2(fx,fy),Vector2(cx,cy),baseline)
		if grid.get_area()<MIN_FOCUS: return 0
		stride = 1
	var bf := baseline*fx
	var near := .30 if scene else .23
	var n := clampi(ceili(bf/near)+1,3,mini(76,w/2))
	var refined := size == Vector2i(2*w,2*h)
	var subtle := refined and not scene and _subtle(photo,grid,stride)
	var matches := _match(_luma(photo,subtle),_luma(pair,subtle),w,stride,grid,n)
	if refined: _refine(matches,left,right,stride,grid,subtle)
	var disparities := _smooth(matches,grid.size.x,refined)
	var far := SCENE_FAR if scene and refined else (5.0 if scene else 2.0)
	# Distinguish a textured but distant centre from a featureless one
	# before clipping. Never lock onto a closer object at the frame edge.
	if not scene and _cells.is_empty():
		var distant := 0
		var within := 0
		for i in disparities.size():
			var d := disparities[i]
			if d<=0 or absf(grid.position.y+i/grid.size.x*stride-cy)>=h*.07: continue
			if absf(grid.position.x+i%grid.size.x*stride-cx-d*.5)>=w*.07: continue
			if d<bf/far: distant += 1
			else: within += 1
		frame["too_far"] = distant>=8 and within<4
		if frame.too_far:
			frame.reason = "too_far"
			return 0
	if refined:
		for i in disparities.size():
			if disparities[i]<=0: continue
			if disparities[i]<bf/far or disparities[i]>bf/near:
				disparities[i] = 0
				continue
			var x := grid.position.x+i%grid.size.x*stride
			var y := grid.position.y+i/grid.size.x*stride
			if not _agrees(photo,pair,x,y,disparities[i]): disparities[i] = 0
		_remove_islands(disparities,grid.size.x)
		disparities = _denoise(disparities,grid.size.x)
		if not scene and not local:
			_rescue_dim(disparities,left,right,photo,pair,stride,grid,n,bf)
	# Report measured coverage, independent of gap filling, object crop,
	# support removal and the number of colour samples per depth cell.
	var measured := 0
	for i in disparities.size():
		if disparities[i]>=bf/far and disparities[i]<=bf/near: measured += 1
		else: disparities[i] = 0.0
	frame["matched_pct"] = roundi(100.0*measured/disparities.size())
	if local:
		if measured<MIN_FOCUS: return 0
		var hits := _add_focus(frame,disparities,grid,pose,photo,Vector2(fx,fy),Vector2(cx,cy),bf)
		if hits>0: frame.reason = ""
		return hits
	if measured<MIN_VALID: return 0
	var measured_only := disparities
	if refined:
		disparities = _complete(disparities,photo,pair,grid,stride,not scene)
		_remove_islands(disparities,grid.size.x)
	var centers := PackedFloat32Array()
	var ranges := PackedFloat32Array()
	var positions := PackedVector3Array()
	positions.resize(disparities.size())
	var sample := PackedInt32Array()
	for i in disparities.size():
		var d := disparities[i]
		if d<=0: continue
		var depth := bf/d
		if depth<near or depth>far: continue
		var x := grid.position.x + (i%grid.size.x)*stride
		var y := grid.position.y + (i/grid.size.x)*stride
		var p := Vector3((x-cx)*depth/fx,(cy-y)*depth/fy,-depth)
		positions[i] = pose*p
		sample.append(i)
		ranges.append(depth)
		if absf(x-cx-d*.5)<w*.07 and absf(y-cy)<h*.07: centers.append(depth)
	if sample.size()<MIN_VALID: return 0
	var first := _cells.is_empty()
	# A smooth side, or a gap between the seat and the backrest, often
	# leaves the centre empty. It is only required to establish a lock.
	if first and not scene and centers.size()<4:
		frame.reason = "no_target"
		return 0
	var selected := centers if centers.size()>=4 else ranges
	selected.sort()
	var focus := selected[selected.size()/2]
	var radius := clampf(.25*minf(w/fx,h/fy)*focus,.085,.60)
	# Focus measures the nearest visible surface. Shift the crop inward
	# slightly so later views of the back of the object have room to fit.
	var center := pose*Vector3(baseline*.5,0,-focus-radius*.28)
	if not first and not scene:
		center = _target
		radius = _radius
	# A near-vertical first view measures the top of a tall object. A
	# sphere at that focus often ends above the feet, so later side views
	# cannot contribute any base points. Extend only downwards by at most
	# one radius. Keep the original horizontal lock and upper hemisphere.
	var down := _down
	if first and not scene and (pose.origin-center).normalized().y>=sin(deg_to_rad(48.0)):
		down = minf(radius,.50)
	# When lowering the headset to capture the side, the support usually
	# leaves the frame. Do not take back a floor that an earlier view saw.
	var floor_y := _floor_y
	var floor_rgb := _floor_rgb
	if not scene and not is_finite(floor_y):
		var ring := PackedInt32Array()
		var drop := down if first else maxf(down,clampf(radius*1.8,.42,.7))
		floor_y = _support_plane(positions,sample,grid.size.x,center,radius,ring,drop)
		if is_finite(floor_y):
			for i in ring:
				var uv := grid.position+Vector2i(i%grid.size.x,i/grid.size.x)*stride
				var c := photo.get_pixelv(uv)
				floor_rgb += Vector3(c.r,c.g,c.b)
			floor_rgb /= ring.size()
	var keep := PackedInt32Array()
	var in_volume := 0
	for i in sample:
		var world := positions[i]
		if not scene:
			if first:
				var delta := world-center
				delta.y += clampf(-delta.y,0.0,down)
				if delta.length_squared()>radius*radius: continue
			elif not _in_volume(world): continue
			in_volume += 1
			if not first and not is_finite(floor_y) and world.y<center.y-radius-down and not _at_base(positions,i,grid.size.x,world.y):
				continue
		# A gap across the lower silhouette can join two object edges
		# through empty space. Its source pixels show the floor behind
		# them. Reject these false bridges only for interpolated depth.
		var gap := measured_only[i]==0 and world.y<=floor_y+minf(.18,radius*.5)
		if gap or world.y<=floor_y+.050:
			# The plane alone cannot distinguish a short foot or an
			# overhanging plinth. Keep distinct colours, and use a tighter
			# height test near the object than on the exposed perimeter.
			if world.y<floor_y-.05: continue
			var uv := grid.position+Vector2i(i%grid.size.x,i/grid.size.x)*stride
			var c := photo.get_pixelv(uv)
			var outer := Vector2(world.x-center.x,world.z-center.z).length_squared()>radius*radius*.52
			if Vector3(c.r,c.g,c.b).distance_squared_to(floor_rgb)<.08:
				if gap and world.y>floor_y+.012: continue
				if outer: continue
				if (gap or world.y<=floor_y) and not _at_base(positions,i,grid.size.x,floor_y): continue
		keep.append(i)
	var above_support := keep.size()
	if refined and not scene:
		keep = _trim_silhouette(keep,positions,photo,grid,stride)
	if keep.size()<MIN_VALID:
		frame.reason = "outside"
		if not scene:
			# First filter taking this view below the fusion threshold.
			frame.outside_stage = "volume" if in_volume<MIN_VALID else ("support" if above_support<MIN_VALID else "silhouette")
		return 0
	_floor_y = floor_y
	_floor_rgb = floor_rgb
	if scene and refined: _stabilize(positions,keep,pose,fx,fy,cx,cy,grid,stride)
	if first:
		_origin = pose.affine_inverse()
		if scene:
			# Rectified cameras point slightly down even when looking level.
			# Use gravity for the model's up axis so long walls stay upright.
			var z := pose.basis.z.slide(Vector3.UP)
			if z.length_squared() < .001: z = pose.basis.x.cross(Vector3.UP)
			var aligned := Basis.looking_at(-z.normalized(),Vector3.UP)
			_origin = Transform3D(aligned,pose.origin).affine_inverse()
		_scene = scene
		_target = center
		_radius = radius
		_down = down
		_cell = .013 if scene else clampf(focus/fx*lerpf(.56,.82,smoothstep(.40,.65,focus)),.001,.0045)
	# A top-down start is common for an appliance on the floor. Keep it
	# facing the viewer until a side is actually observed. Use that first
	# side as the front, level to gravity. The live preview stays in world
	# space, and no voxel needs to be transformed or rehashed on capture.
	if not scene and not _has_side and (pose.origin-_target).normalized().y<sin(deg_to_rad(48.0)):
		var toward := _target-(pose.origin+pose.basis.x*(baseline*.5))
		toward.y = 0.0
		if toward.length_squared()>.001:
			_object_export = (Basis.looking_at(toward,Vector3.UP).inverse()*_origin.basis.inverse()).orthonormalized()
			_has_side = true
	frame["distance"] = focus
	frame["target"] = _target
	frame.reason = ""
	if not scene:
		frame["evidence"] = _evidence(keep,measured_only,positions,grid.size,pose.origin+pose.basis.x*(baseline*.5))
		frame.evidence.kept = keep.size()
		if frame.evidence.measured<40 or frame.evidence.area<6: frame.reason = "weak_area"
	var valid := PackedByteArray()
	valid.resize(positions.size())
	for i in keep: valid[i] = 1
	var detail := 2 if scene or size.x<w*2 else 4
	var eye := _origin*pose.origin
	var overlap := PackedByteArray()
	if refined and not scene: overlap = _align_object(positions,keep,pose,fx,fy,cx,cy,grid,stride,left,measured_only,frame.get("detail_eye",Callable()))
	var points := 0
	_new_from = _positions.size()
	for i in keep:
		var x := grid.position.x + (i%grid.size.x)*stride
		var y := grid.position.y + (i/grid.size.x)*stride
		var depth := bf/disparities[i]
		var pitch := stride*depth/minf(fx,fy)
		var reach := maxf(.65,disparities[i]*.08)
		if refined and disparities[i] <= REFINE_BELOW: reach = disparities[i]*.09
		# Only interpolate a patch when its four corners are on one
		# surface. Retain coarser coverage up to a real depth boundary.
		# Give the existing point budget to measured distant features and
		# nearby detail, not three extra interpolated samples per far patch.
		var steps := 1 if scene and depth > SCENE_DETAIL_DEPTH else detail
		if steps > 1:
			for j in [i+1,i+grid.size.x,i+grid.size.x+1]:
				if not valid[j] or absf(disparities[j]-disparities[i])>reach:
					steps = 1
					break
		var p := positions[i]
		var normal := Vector3.ZERO
		if refined and not scene and steps>1:
			var row_width := grid.size.x
			var a := positions[i+1]-p
			var b := positions[i+row_width]-p
			# A wider baseline stabilizes the normal on a smooth patch.
			if valid[i-1] and absf(disparities[i-1]-disparities[i])<reach: a = positions[i+1]-positions[i-1]
			if valid[i-row_width] and absf(disparities[i-row_width]-disparities[i])<reach: b = positions[i+row_width]-positions[i-row_width]
			normal = (_origin.basis*b.cross(a)).normalized()
			var point := _origin*p
			var facing := normal.dot((eye-point).normalized())
			if facing<.48: normal = Vector3.ZERO
			steps = 3 if depth<.5 and measured_only[i]>0 else 2
			if normal!=Vector3.ZERO and overlap[i] and measured_only[i]>0 and _cells.size()<MAX_VOXELS*.9:
				steps = 4 if depth<.5 or pitch>=.011 else 3
		if steps == 1:
			var px := int((x+.5)*size.x/w)
			var py := int((y+.5)*size.y/h)
			_merge(_origin*p,left.get_pixel(px,py),pitch*.72,1)
			points += 1
			if _cells.size()>=MAX_VOXELS: _coarsen()
			continue
		var right_p := positions[i+1]
		var bottom := positions[i+grid.size.x]
		var corner := positions[i+grid.size.x+1]
		for row in steps:
			var v := float(row)/steps
			var start := p.lerp(bottom,v)
			var stop := right_p.lerp(corner,v)
			var py := int((y+.5+v*stride)*size.y/h)
			for col in steps:
				var u := float(col)/steps
				var px := int((x+.5+u*stride)*size.x/w)
				_merge(_origin*start.lerp(stop,u),left.get_pixel(px,py),pitch*.78/steps,1,normal)
				points += 1
				if _cells.size()>=MAX_VOXELS: _coarsen()
	return points

## A stereo window astride a silhouette may put the paint of the far
## surface onto the near edge. Drop the fringe only if it agrees with the
## outside and differs from the neighbouring surface on the inside.
static func _trim_silhouette(ids: PackedInt32Array, points: PackedVector3Array,
		image: Image, grid: Rect2i, stride: int) -> PackedInt32Array:
	var width := grid.size.x
	var valid := PackedByteArray()
	valid.resize(points.size())
	for i in ids: valid[i] = 1
	var kept := PackedInt32Array()
	var steps := PackedInt32Array([-1,1,-width,width])
	for i in ids:
		var remove := false
		for step in steps:
			if valid[i+step] or not valid[i-step]: continue
			var x := i%width
			var y := i/width
			var axis := Vector2i(signi(step),0) if absi(step)==1 else Vector2i(0,signi(step))
			var uv := grid.position+Vector2i(x,y)*stride
			var mid := image.get_pixelv(uv)
			var outer := image.get_pixelv(uv+axis*stride*2)
			var delta := mid-outer
			if maxf(absf(delta.r-delta.b),absf(delta.g-delta.b))>.15: continue
			var inner := image.get_pixelv(uv-axis*stride)
			var edge := mid-inner
			if maxf(absf(edge.r-edge.b),absf(edge.g-edge.b))>.30:
				remove = true
				break
		if not remove: kept.append(i)
	return kept

## A foot may have the same colour as the floor. Prefer a narrow strip
## of extra contact surface to cutting away the bottom of a vertical face.
static func _at_base(points: PackedVector3Array, i: int, width: int, floor_y: float) -> bool:
	var p := points[i]
	for n in range(1,10):
		var j := i-n*width
		if j<0: break
		var q := points[j]
		if q==Vector3.ZERO or q.y<floor_y+.021 or q.y-p.y<.018: continue
		if Vector2(q.x-p.x,q.z-p.z).length_squared()<.055*.055: return true
	return false

## A shelf or wide foot can be the dominant horizontal surface under a
## product. Look for support only at the outer rim and beyond the crop.
static func _support_plane(world: PackedVector3Array, sample: PackedInt32Array, width: int,
		center: Vector3, radius: float, ring := PackedInt32Array(), down := 0.0) -> float:
	var bins := PackedInt32Array()
	var candidates := PackedInt32Array()
	var step := radius/32.0
	bins.resize(32+ceili(down/step))
	for i in sample:
		if i<width or i+width>=world.size(): continue
		var p := world[i]
		var depth := (center.y-p.y)/step
		if depth<3 or depth>=bins.size(): continue
		var horizontal := Vector2(p.x-center.x,p.z-center.z).length_squared()
		if horizontal<radius*radius*.81 or horizontal>radius*radius*4: continue
		var a := world[i-width]
		var b := world[i+width]
		if a==Vector3.ZERO or b==Vector3.ZERO or absf(a.y-b.y)>step*2: continue
		# The absolute height tolerance alone mistakes dense samples
		# on the upright face of a product for its supporting tabletop.
		if absf(a.y-b.y)>.38*a.distance_to(b): continue
		bins[int(depth)] += 1
		candidates.append(i)
	var best := maxi(8,sample.size()/120)
	var peak := -1
	for i in range(4,bins.size()-1):
		var count := bins[i-1]+bins[i]+bins[i+1]
		if count>best:
			best = count
			peak = i
	if peak<0: return -INF
	var heights := PackedFloat32Array()
	var spread := AABB()
	for i in candidates:
		var p := world[i]
		if absi(int((center.y-p.y)/step)-peak)>1: continue
		spread = AABB(p,Vector3.ZERO) if heights.is_empty() else spread.expand(p)
		ring.append(i)
		heights.append(p.y)
	if maxf(spread.size.x,spread.size.z)<radius: return -INF
	heights.sort()
	var median := heights[heights.size()/2]
	for i in heights.size(): heights[i] = absf(heights[i]-median)
	heights.sort()
	return median+clampf(3*heights[heights.size()/2],.003,.020)

## Tangent coordinates in the projection with the smallest foreshortening.
## Opposite sides of a thin panel must not share the same surface address.
static func _column(p: Vector3, normal: Vector3, spacing: float) -> Vector3i:
	var axis := normal.abs().max_axis_index()
	return Vector3i(floori(p[(axis+1)%3]/spacing),floori(p[(axis+2)%3]/spacing),
		axis + (3 if normal[axis]<0 else 0))

func _merge(p: Vector3, c: Color, sigma: float, hits: int, normal := Vector3.ZERO) -> void:
	var key := Vector3i((p/_cell).floor())
	var index: int = _cells.get(key,-1)
	if normal!=Vector3.ZERO:
		var slot := _column(p,normal,_cell)
		var prior: int = _surface_slots.get(slot,-1)
		if prior>=0 and index<0 and _normals[prior].dot(normal)>.8:
			var distance := (p-_positions[prior]).dot(_normals[prior])
			if absf(distance)<minf(_cell*3,.012):
				index = prior
				p = _positions[index]
		if prior<0: _surface_slots[slot] = index if index>=0 else _positions.size()
	if index<0:
		_cells[key] = _positions.size()
		_positions.append(p)
		_colors.append(c)
		_sizes.append(sigma)
		_normals.append(normal)
		_hits.append(hits)
	else:
		_hits[index] += hits
		var weight := float(hits)/_hits[index]
		_positions[index] = _positions[index].lerp(p,weight)
		_colors[index] = _colors[index].lerp(c,weight)
		_sizes[index] = lerpf(_sizes[index],sigma,weight)
		if normal!=Vector3.ZERO:
			_normals[index] = _normals[index].lerp(normal,weight).normalized()

func _coarsen() -> void:
	var points := _positions
	var colors := _colors
	var sizes := _sizes
	var hits := _hits
	var normals := _normals
	_cell *= 1.35
	_positions = PackedVector3Array()
	_colors = PackedColorArray()
	_sizes = PackedFloat32Array()
	_hits = PackedInt32Array()
	_normals = PackedVector3Array()
	_surface_slots.clear()
	_cells.clear()
	for i in points.size(): _merge(points[i],colors[i],sizes[i],hits[i],normals[i])
	# Merging voxels invalidates their indices but does not add new coverage.
	_preview_seen = 0
	_preview_indices.clear()
	_new_from = _positions.size()

## Worker side. A deterministic reservoir samples the entire scan. New
## voxels replace just a few dots instead of reshuffling every previous view.
## Pack one MultiMesh buffer for the render thread, never share mutable data.
func preview() -> Dictionary:
	var total := _positions.size()
	if total < MIN_VALID: return {}
	var capacity := PREVIEW_LIMIT
	for i in range(_preview_seen, total):
		if i < capacity:
			_preview_indices.append(i)
		else:
			var slot := absi(hash(i)) % (i + 1)
			if slot < capacity: _preview_indices[slot] = i
	_preview_seen = total
	var world := _origin.affine_inverse()
	var bounds := AABB()
	var data := PackedFloat32Array()
	data.resize(capacity * 16)
	for i in _preview_indices.size():
		var index := _preview_indices[i]
		var p := world * _positions[index]
		var c := _colors[index]
		var sigma := _sigma(index)
		bounds = AABB(p, Vector3.ZERO) if i == 0 else bounds.expand(p)
		# Row-major 3x4 instance transform, followed by custom RGB and
		# a flag for points discovered in the most recent accepted view.
		var offset := i * 16
		data[offset] = sigma
		data[offset + 3] = p.x
		data[offset + 5] = sigma
		data[offset + 7] = p.y
		data[offset + 10] = sigma
		data[offset + 11] = p.z
		data[offset + 12] = c.r
		data[offset + 13] = c.g
		data[offset + 14] = c.b
		data[offset + 15] = 1.0 if index >= _new_from else 0.0
	return {"count": total, "visible": _preview_indices.size(), "bounds": bounds.grow(.06), "instances": data,
		"sphere_pct": roundi(100.0*_normals.count(Vector3.ZERO)/total)}

func _sigma(i: int) -> float:
	return maxf(_cell*.51,_sizes[i])

## Work in the same levelled coordinates as the mini model, without
## changing the original voxels. A count alone needs no index buffer.
func _crop_count(box: AABB, indices: Variant = null) -> int:
	if not box.is_finite() or not box.end.is_finite() or not box.has_volume(): return 0
	var count := 0
	for i in _positions.size():
		if not box.has_point(_object_export*_positions[i]): continue
		if indices != null: indices.append(i)
		count += 1
	return count

func count_in_crop(box: AABB) -> int:
	return _crop_count(box)

## The crop controls need the entire volume even if the small preview
## skips a foot or another extremity. Keep export bounds tied to emitted points.
func crop_preview(limit: int) -> Dictionary:
	var model := finish(limit)
	if not model.is_empty() and model.points.size() < _positions.size():
		var extent: AABB = model.bounds
		for p in _positions:
			extent = extent.expand(_object_export*p)
		model.bounds = extent
	return model

## Same four-texel layout as photo_portrait_splat.gd. For a measured
## tangent plane, C = variance * I - (variance - thickness²) * n nᵀ.
func finish(limit: int, crop: Variant = null, use_photos: bool = false) -> Dictionary:
	var total := _positions.size()
	var selected := PackedInt32Array()
	if crop != null:
		if not crop is AABB: return {}
		total = _crop_count(crop,selected)
	var count := mini(total,mini(limit,300000))
	if count<MIN_VALID: return {}
	var points := PackedVector3Array()
	points.resize(count)
	var texels := PackedFloat32Array()
	var rows := ceili(count*4.0/Splat.WIDTH)
	texels.resize(rows*Splat.WIDTH*4)
	var bounds := AABB()
	var density := sqrt(float(total)/count)
	var paint := not _scene and use_photos and _photos.views.size()>=2
	var normals := PackedVector3Array()
	if paint: normals.resize(count)
	for i in count:
		var j := int((i+.5)*total/count)
		if crop != null: j = selected[j]
		var p := _object_export*_positions[j]
		var color := _colors[j]
		var variance := pow(_sigma(j)*density,2)
		points[i] = p
		bounds = AABB(p,Vector3.ZERO) if i==0 else bounds.expand(p)
		var at := i*16
		texels[at] = p.x
		texels[at+1] = p.y
		texels[at+2] = p.z
		texels[at+4] = variance
		texels[at+7] = variance
		texels[at+9] = variance
		if _normals[j]!=Vector3.ZERO:
			var normal := (_object_export*_normals[j]).normalized()
			if paint: normals[i] = normal
			var excess := variance*(1.0-.32*.32)
			texels[at+4] -= excess*normal.x*normal.x
			texels[at+5] = -excess*normal.x*normal.y
			texels[at+6] = -excess*normal.x*normal.z
			texels[at+7] -= excess*normal.y*normal.y
			texels[at+8] = -excess*normal.y*normal.z
			texels[at+9] -= excess*normal.z*normal.z
			texels[at+15] = -variance
		texels[at+10] = 1.0
		texels[at+12] = color.r
		texels[at+13] = color.g
		texels[at+14] = color.b
	if paint: _photos.paint(points,normals,_object_export,texels)
	return {"points":points,"bounds":bounds,"image":Image.create_from_data(Splat.WIDTH,rows,false,Image.FORMAT_RGBAF,texels.to_byte_array())}

## Called in the worker after stopping both cameras. No camera data
## leaves the process. An unavailable native fitter leaves the original
## multi-view colours intact, and a preview never consumes observations.
func finalize_scan(crop: Variant, platform: Object, quality: int = Quality.FULL) -> Dictionary:
	var started := Time.get_ticks_msec()
	if photo_scan:
		_photos.views.clear()
		if not platform or _photos.cancel.try_wait(): return {}
		var transform := Transform3D(_object_export,Vector3.ZERO)*_origin
		var b := transform.basis
		var p := transform.origin
		var box: AABB = crop if crop is AABB else AABB()
		var meta := PackedFloat32Array([b.x.x,b.y.x,b.z.x,b.x.y,b.y.y,b.z.y,b.x.z,b.y.z,b.z.z,
			p.x,p.y,p.z,1.0 if crop is AABB else 0.0,box.position.x,box.position.y,box.position.z,box.end.x,box.end.y,box.end.z])
		var data: PackedByteArray = platform.toolbox_photo_scan(quality,meta.to_byte_array(),PackedByteArray())
		var trained := preload("res://scripts/model_viewer/gaussian_file.gd").new().from_scan(data)
		if trained.is_empty(): return {}
		trained.fit_stats = {"optimized":true,"fit_version":3,"quality":quality,"final":trained.points.size(),"ms":Time.get_ticks_msec()-started}
		return preload("res://scripts/model_viewer/gaussian_native.gd").generated(trained)
	var model := finish(MAX_VOXELS,crop,true)
	var views := _photos.views.size()
	var high_res := 0
	for view in _photos.views:
		if view.pitch == 8: high_res += 1
	var initial := 0 if model.is_empty() else int(model.points.size())
	var fit := false
	if views>=2 and not model.is_empty() and platform and not _photos.cancel.try_wait():
		var size: int = model.points.size()*64
		var core: PackedByteArray = model.image.get_data().slice(0,size)
		var result: PackedByteArray = platform.toolbox_scan_refine(core,_photos.pack(_object_export))
		if result.size()>=size and result.size()<=MAX_VOXELS*64 and result.size()%64==0:
			fit = _install_fit(model,result,crop)
	_photos.views.clear()
	if not model.is_empty():
		model.fit_stats = {"views":views,"detail_views":high_res,"optimized":fit,"fit_version":2 if fit else 0,
			"initial":initial,"final":model.points.size(),"ms":Time.get_ticks_msec()-started}
	return preload("res://scripts/model_viewer/gaussian_native.gd").generated(model)

func cancel_fit() -> void:
	_photos.cancel.post()

## Rebuild colours, the renderer's independent sorting positions, and the
## grab box together. Discard points contradicted by multiple observations.
static func _install_fit(model: Dictionary, raw: PackedByteArray, crop: Variant = null) -> bool:
	if raw.is_empty() or raw.size()%64 or raw.size()>MAX_VOXELS*64: return false
	var data := raw.to_float32_array()
	var points := PackedVector3Array()
	var bounds := AABB()
	for i in range(0,data.size(),16):
		var p := Vector3(data[i],data[i+1],data[i+2])
		if not p.is_finite() or not (data[i+10]>0 and data[i+10]<=1): return false
		if data[i+10]<.01: continue
		if crop is AABB and not crop.has_point(p): continue
		if not (data[i+4]>0 and data[i+7]>0 and data[i+9]>0): return false
		for channel in range(4,16):
			if not is_finite(data[i+channel]): return false
		var at := points.size()*16
		if at!=i:
			for j in 16: data[at+j] = data[i+j]
		bounds = AABB(p,Vector3.ZERO) if at==0 else bounds.expand(p)
		points.append(p)
	if points.size()<MIN_VALID: return false
	var rows := ceili(points.size()*4.0/Splat.WIDTH)
	data.resize(rows*Splat.WIDTH*4)
	model.points = points
	model.bounds = bounds
	model.image = Image.create_from_data(Splat.WIDTH,rows,false,Image.FORMAT_RGBAF,data.to_byte_array())
	return true

extends SceneTree
## Synthetic static relief, not a person or a headset accuracy claim.
## Real add/finish, no measured depth or target information fed to the scanner.
## Take the first camera on its own and the same five angles at both ranges.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const W := 512
const C := (W-1)*.5
const F := 359.0
const BASELINE := .06345
const ANGLES := [0,-10,10,-18,18]
const HEIGHTS := [0,1,2,4,8] # Peak to valley in mm, common wavelength 40 mm.
const PERIODS := [2,4,8,16] # Orthogonal chroma gratings, in mm per full cycle.
const TINT := Color(.735,.535,.425)
const CONTRAST := .045
const SIDE := 80 # 80 x 80 cells of 2 mm, on the central 160 x 160 mm.
var _failures := 0

static func _base(x: float, y: float) -> float:
	return -1.7*x*x-.85*y*y

static func _height(x: float, y: float) -> float:
	# Blend rows to keep the mould continuous. Score only their interiors.
	var t := clampf((y+.080)/.032-.5,0,4)
	var i := int(t)
	var ramp := clampf((t-i-.375)*4,0,1)
	var amplitude := lerpf(HEIGHTS[i],HEIGHTS[mini(i+1,4)],ramp)*.0005
	return _base(x,y)+amplitude*sin(TAU*x/.040)

static func _mottle(x: float, y: float, pitch: float) -> float:
	# A fixed, low contrast diffuse texture, independent of the relief.
	var p := Vector2(x,y)/pitch
	var k := Vector2i(p.floor())
	var f := p-Vector2(k)
	var a := lerpf(hash(k)&255,hash(k+Vector2i.RIGHT)&255,f.x)
	var b := lerpf(hash(k+Vector2i.DOWN)&255,hash(k+Vector2i.ONE)&255,f.x)
	return lerpf(a,b,f.y)/255.0-.5

static func _eye(pose: Transform3D, right: bool, index: int, stipple: bool) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 417+2*index+int(right)
	var image := Image.create(W,W,false,Image.FORMAT_RGB8)
	image.fill(Color(.22,.23,.24))
	var eye := pose.origin+pose.basis.x*(BASELINE if right else .0)
	var skew := float([.15,.35,.18,.42,.12][index]) if right else .0
	var step := pose.basis.x/F
	for y in W:
		var start := pose.basis*Vector3(-C/F,(C-y+skew)/F,-1)
		for x in W:
			var ray := start+step*x
			if ray.z>-.4: continue
			var hit := eye-ray*(eye.z/ray.z)
			if absf(hit.x)>.145 or absf(hit.y)>.145: continue
			# Independent bounded ray/height-field intersection in each eye.
			var near := (.006-eye.z)/ray.z
			var far := (-.042-eye.z)/ray.z
			for iteration in 13:
				var d := .5*(near+far)
				hit = eye+ray*d
				if hit.z>_height(hit.x,hit.y): near = d
				else: far = d
			if absf(hit.x)>.106 or absf(hit.y)>.106: continue
			var shade := .12*_mottle(hit.x,hit.y,.008)+.045*_mottle(hit.x,hit.y,.003)
			if stipple: shade *= 2.5
			shade += rng.randf_range(-.006,.006)+(.009 if right else .0)
			var period := .001*float(PERIODS[clampi(floori((hit.x+.080)/.040),0,3)])
			# Approximate a one-pixel box filter across the horizontal lines.
			var phase := PI*near/(F*period)
			var ink := CONTRAST*sin(TAU*hit.y/period)*sin(phase)/phase
			image.set_pixel(x,y,TINT+Color(shade+ink,shade,shade-ink,0))
	return image

## In-phase least squares gain with a free intercept, and Pearson r.
## No phase alignment, outlier trimming, registration fit or depth rescaling.
static func _fit(samples: PackedVector3Array) -> Vector3:
	if samples.size()<2: return Vector3(NAN,NAN,NAN)
	var mean := Vector3.ZERO
	for s in samples: mean += s
	mean /= samples.size()
	var xx := .0
	var yy := .0
	var xy := .0
	var xz := .0
	for s in samples:
		var d := s-mean
		xx += d.x*d.x
		yy += d.y*d.y
		xy += d.x*d.y
		xz += d.x*d.z
	if xx<1e-9: return Vector3(NAN,NAN,NAN)
	return Vector3(xy/xx,xy/sqrt(maxf(xx*yy,1e-12)),xz/xx)

func _score(scan: RefCounted, distance: float, views: int) -> void:
	var model: Dictionary = scan.finish(120000)
	if model.is_empty():
		push_error("No model at %.2f m after %d frames" % [distance,views])
		_failures += 1
		return
	var texels := (model.image as Image).get_data().to_float32_array()
	var depth := PackedFloat32Array()
	var count := PackedInt32Array()
	depth.resize(SIDE*SIDE)
	count.resize(SIDE*SIDE)
	var colour: Array[PackedVector3Array] = []
	for band in PERIODS.size(): colour.append(PackedVector3Array())
	var jitter := PackedFloat32Array()
	for i: int in model.points.size():
		var p: Vector3 = scan.focus_world(model.points[i])
		var u := floori((p.x+.080)/.002)
		var v := floori((p.y+.080)/.002)
		if u<0 or u>=SIDE or v<0 or v>=SIDE: continue
		var bin := u+v*SIDE
		depth[bin] += 1000*(p.z-_base(p.x,p.y))
		count[bin] += 1
		jitter.append(1000*absf(p.z-_height(p.x,p.y)))
		if u%20<2 or u%20>=18: continue
		var band := u/20
		var k := TAU*1000.0/float(PERIODS[band])
		var at := 16*i
		var tint := (texels[at+12]-texels[at+14]-TINT.r+TINT.b)/(2*CONTRAST)
		# Per-splat analytical Gaussian response, not a screen rendering.
		var falloff := exp(-.5*k*k*texels[at+7])
		colour[band].append(Vector3(sin(k*p.y),tint,tint*falloff))
	if jitter.is_empty():
		push_error("The model missed the entire test area")
		_failures += 1
		return
	jitter.sort()
	if distance<.4 and views==ANGLES.size() and jitter[jitter.size()/2]>1.5:
		push_error("Median error over 1.5 mm on the close synthetic target")
		_failures += 1
	print("%.2f m x %d: %.2f mm/pixel, %d splats ROI |z error| median/P90=%.2f/%.2f mm" % [
		distance,views,1000*distance/F,jitter.size(),jitter[jitter.size()/2],jitter[int(jitter.size()*.90)]])
	for row in HEIGHTS.size():
		# Each occupied 2 mm cell has equal weight, including those generated
		# by surface interpolation. Empty cells count only against coverage.
		var samples := PackedVector3Array()
		var error := .0
		for v in range(row*16+2,row*16+14):
			for u in SIDE:
				var bin := u+v*SIDE
				if not count[bin]: continue
				var wave := sin(TAU*((u+.5)*.002-.080)/.040)
				var z := depth[bin]/count[bin]
				error += absf(z-wave*.5*float(HEIGHTS[row]))
				samples.append(Vector3(wave,z,0))
		var fit := _fit(samples)
		if distance<.4 and views==ANGLES.size() and HEIGHTS[row]==8:
			if not fit.is_finite() or fit.y<.70 or fit.x*2<3.5 or samples.size()<SIDE*9:
				push_error("The close scan loses the 8 mm relief or fails to cover it")
				_failures += 1
		print("  relief %d mm: fitted %+.2f mm, r=%.2f, MAE=%.2f mm, cells=%.1f%%" % [
			HEIGHTS[row],fit.x*2,fit.y,error/samples.size() if not samples.is_empty() else NAN,
			100.0*samples.size()/(SIDE*12)])
	for band in PERIODS.size():
		var fit := _fit(colour[band])
		print("  ink %d mm period: raw=%+.2f, r=%.2f, sigma estimate=%+.2f" % [PERIODS[band],fit.x,fit.y,fit.z])

func _initialize() -> void:
	# Optional contrast control on identical geometry and pose. Run again
	# with -- --stipple to simulate a printed pattern on the matte surface.
	var stipple := OS.get_cmdline_user_args().has("--stipple")
	print("Neutral mottle gain: ",2.5 if stipple else 1.0)
	for distance: float in [.36,.80]:
		var scan := Scan.new()
		for i in ANGLES.size():
			var axes := Basis(Vector3.UP,deg_to_rad(ANGLES[i]))
			var pose := Transform3D(axes,axes.z*distance-axes.x*BASELINE*.5)
			var frame := {"pose":pose,"fx":F,"fy":F,"cx":C,"cy":C,"baseline":BASELINE,
				"left":_eye(pose,false,i,stipple),"right":_eye(pose,true,i,stipple)}
			var n := scan.add(frame)
			print("  angle=%d, accepted=%d, matched=%d%%, direct=%d" % [
				ANGLES[i],n,frame.matched_pct,frame.get("evidence",{}).get("measured",0)])
			if n<=0: _failures += 1
			if i==0 or i==ANGLES.size()-1: _score(scan,distance,i+1)
	print("Relief benchmark: ",_failures," failures")
	quit(1 if _failures else 0)

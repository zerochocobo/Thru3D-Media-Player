extends SceneTree
## Synthetic rectified stereo, in metres. No model, camera or external data.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const W := 512
const WIDTH_PAD := W + 16
const SUBPIXELS := 8
const PROFILES := [
	{"label":"QUEST", "height":512, "f":359.0, "baseline":.06345},
	{"label":"PICO", "height":384, "f":325.0, "baseline":.064},
]
const DISTANCES := [3.0, 5.0, 8.0, 10.0, 12.0, 15.0, 20.0]

var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",label)

## Interpolate non-repeating random knots to a continuous texture with
## eight samples per pixel. The two cameras sample this same plane directly.
func texture(seed_value: int) -> PackedByteArray:
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	var knots := PackedByteArray()
	knots.resize((WIDTH_PAD/4)*(W/4))
	for i in knots.size(): knots[i] = random.randi_range(36,211)
	var image := Image.create_from_data(WIDTH_PAD/4,W/4,false,Image.FORMAT_L8,knots)
	image.resize(WIDTH_PAD*SUBPIXELS,W,Image.INTERPOLATE_CUBIC)
	return image.get_data()

## For the two-plane test a foreground half-plane ends at x=255.5 in
## the left image. Its edge shifts farther to the left in the right eye,
## exposing a previously occluded strip of background.
func eye(h: int, wall: PackedByteArray, card: PackedByteArray, shift: float, near_shift: float,
		right: bool, noisy: bool) -> Image:
	var pixels := PackedByteArray()
	pixels.resize(W*h)
	var rng := RandomNumberGenerator.new()
	rng.seed = 16007 if right else 30103
	var mixed := not card.is_empty()
	var d := floori(shift*SUBPIXELS)
	var f := shift*SUBPIXELS-d
	var n := floori(near_shift*SUBPIXELS)
	var g := near_shift*SUBPIXELS-n
	for y in h:
		var pitch := WIDTH_PAD*SUBPIXELS
		var row := y*pitch
		var shift_y := noisy and right and y+1<h
		for x in W:
			var i := row+x*SUBPIXELS
			var level: float
			if mixed and x+near_shift<(W-1)*.5:
				level = lerpf(card[i+n],card[i+n+1],g)
				if shift_y: level = lerpf(level,lerpf(card[i+pitch+n],card[i+pitch+n+1],g),.2)
			else:
				level = lerpf(wall[i+d],wall[i+d+1],f)
				if shift_y: level = lerpf(level,lerpf(wall[i+pitch+d],wall[i+pitch+d+1],f),.2)
			if right: level = level*.98+6.0
			if noisy: level += rng.randi_range(-3,3)
			pixels[y*W+x] = clampi(roundi(level),0,255)
	var image := Image.create_from_data(W,h,false,Image.FORMAT_L8,pixels)
	image.convert(Image.FORMAT_RGB8)
	return image

func report(label: String, depths: PackedFloat32Array, reference: float, required: bool) -> void:
	var total := depths.size()
	var outliers := 0
	var relative := PackedFloat32Array()
	for value in depths:
		var error := absf(value/reference - 1.0)
		relative.append(error)
		if error>.20: outliers += 1
	if total:
		depths.sort()
		relative.sort()
		print("%s n=%d median=%.3fm median_rel=%.2f%% p90_rel=%.2f%% bad20=%d (%.2f%%)" % [
			label,total,depths[total/2],100*relative[total/2],100*relative[int(total*.9)],outliers,100.0*outliers/total])
	else: print(label," n=0 median=n/a bad20=n/a")
	if required:
		check(total>=1200,label+" usable coverage")
		check(total>0 and relative[total/2]<.04,label+" median relative depth error below 4%")
		check(total>0 and outliers<total*.01,label+" fewer than 1% gross outliers")

func run_case(profile: Dictionary, distance: float, wall: PackedByteArray, noisy: bool,
		card := PackedByteArray(), front := 3.0) -> void:
	var h: int = profile.height
	var f: float = profile.f
	var bf: float = f*profile.baseline
	var disparity := bf/distance if distance>0 else 0.0
	var frame := {"left":eye(h,wall,card,0,0,false,noisy), "right":eye(h,wall,card,disparity,bf/front,true,noisy),
		"fx":f,"fy":f,"cx":(W-1)*.5,"cy":(h-1)*.5,"baseline":profile.baseline,"scene":true,"pose":Transform3D.IDENTITY}
	var scanner := Scan.new()
	var start := Time.get_ticks_msec()
	var added := scanner.add(frame)
	var elapsed := Time.get_ticks_msec()-start
	var result := scanner.finish(120000)
	var points: PackedVector3Array = result.get("points",PackedVector3Array())
	var label := "%s %2dm disparity=%.3f %dms%s" % [profile.label,distance,disparity,elapsed," noisy" if noisy else ""]
	if distance==0:
		print(profile.label," zero disparity n=",points.size())
		check(added==0 and result.is_empty(),profile.label+" zero disparity must not become far geometry")
		return
	if distance>25.0:
		print(label," n=",points.size())
		check(points.size()<64,label+" out-of-range texture must not form an apparent nearby wall")
		return
	var far := PackedFloat32Array()
	var near := PackedFloat32Array()
	var edge := 0
	var bridges := 0
	for p in points:
		if not card.is_empty() and p.x < 0: near.append(-p.z)
		else: far.append(-p.z)
		# Only consider points whose left-eye projection is within two grid
		# steps of the known edge. Midair points here indicate a false bridge.
		if not card.is_empty() and absf(f*p.x/p.z)<12.0:
			edge += 1
			if -p.z>front*1.12 and -p.z<distance*.88: bridges += 1
	if not card.is_empty():
		print(label," mixed edge=",edge," bridges=",bridges)
		check(edge>20 and bridges<3,label+" no surface interpolated across the depth boundary")
		report(profile.label+" mixed near %dm"%front,near,front,true)
		label = profile.label+" mixed far %dm"%distance
	# Observe 20m separately: truncation may bias the surviving points.
	report(label,far,distance,distance<=15.0)

func _initialize() -> void:
	var wall := texture(37787)
	var card := texture(77153)
	for profile in PROFILES:
		for noisy in [false,true]:
			for distance in DISTANCES: run_case(profile,distance,wall,noisy)
		run_case(profile,12.0,wall,true,card,3.0)
		run_case(profile,14.0,wall,true,card,8.0)
		run_case(profile,26.0,wall,true)
		run_case(profile,40.0,wall,true)
		run_case(profile,0.0,wall,true)
	print("Scan range: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)

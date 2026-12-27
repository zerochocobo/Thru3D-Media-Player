extends Node3D
## Four independently retriggerable stage cues, in venue metres. Each batch
## shares its quad and its timing program. Nothing advances on a particle node.
signal started(index: int)
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const FX := preload("res://environments/galaxy_concert/show_fx.gdshader")
const DURATION := [4.88,4.52,3.42,5.36]
const LABEL := ["SparkFountains","Vapour","FireJets","LaserFans"]
# Volleys of each cue, the seconds between them and how long a volley keeps launching.
const VOLLEYS := [2,3,4,1]
const GAP := [1.29,1.17,.79,0.]
const BURST := [.90,.50,.0,.0]
# Light thrown on the stage, the stands and the crowd, in the display-referred
# units of the house fill. Vapour only reflects light and a laser beam stays narrow.
const GLOW := {0:Vector3(.50,.31,.10), 2:Vector3(.95,.45,.11)}

var _left := PackedFloat64Array([0.,0.,0.,0.])
var _batch: Array[MultiMeshInstance3D] = []
var _active := 0

func setup(low_end: bool) -> void:
	if not _batch.is_empty(): return
	var rng := RandomNumberGenerator.new()
	rng.seed = 573037
	# A small repeating field gives rising puffs and flame tongues soft turbulence.
	var pixels := PackedByteArray()
	pixels.resize(64*64)
	for i in pixels.size(): pixels[i] = rng.randi() & 255
	var noise := ImageTexture.create_from_image(Image.create_from_data(64,64,false,Image.FORMAT_L8,pixels))
	var quad := QuadMesh.new()
	for cue in DURATION.size():
		var poses := PackedVector3Array()
		var timing := PackedColorArray()
		for side: int in [-1,1]:
			# Mount on the apron, not on the video faces. The inner jets are
			# deliberately short, the outer ones clear the lower wing trusses.
			if cue != 3:
				for i in 6:
					var x: float = [4.7,9.9,13.2,18.75,23.4,28.6][i]
					var p := Layout.STAGE_OFFSET+Vector3(side*x,2.14,7.93)
					var reach := 6.28 if i >= 3 else 3.36
					if cue == 1:
						if i < 3: continue
						reach = 5.3
					_emit(poses,timing,rng,p,cue,reach,i,low_end)
			# Upper cues sit on paired roof practicables and the outer wing
			# towers, with a short stagger travelling from the centre out.
			for i in 5:
				# Every other roof lamp from stage.gd's 3 x 1.45 m rig.
				var p := Layout.STAGE_OFFSET+Vector3((2.175+i*8.7)*side,30.72,.76)
				if i > 2:
					p = Layout.wing(side)*Vector3((3.83+(i-3)*4.08)*side,9.66,.73)
				if cue == 3 and i == 0: continue
				_emit(poses,timing,rng,p,cue,23. if cue == 3 else 6.3,i,low_end)
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_custom_data = true
		mesh.mesh = quad
		mesh.instance_count = poses.size()
		for i in poses.size():
			mesh.set_instance_transform(i,Transform3D(Basis.IDENTITY,poses[i]))
			mesh.set_instance_custom_data(i,timing[i])
		var paint := ShaderMaterial.new()
		paint.shader = FX
		paint.set_shader_parameter("cue",cue)
		paint.set_shader_parameter("grain",noise)
		var block := MultiMeshInstance3D.new()
		block.name = LABEL[cue]
		block.visible = false
		block.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		block.multimesh = mesh
		block.material_override = paint
		block.custom_aabb = AABB(Vector3(-86.,-15.,-12.), Vector3(172.,58.,31.))
		add_child(block)
		_batch.append(block)

static func _emit(poses: PackedVector3Array, timing: PackedColorArray, rng: RandomNumberGenerator,
		p: Vector3, cue: int, height: float, rank: int, low_end: bool) -> void:
	var count: int = ([38,12,3,7] if low_end else [72,20,5,11])[cue]
	for j: int in VOLLEYS[cue]:
		var start := _start(cue,j,rank)
		var interval: float = BURST[cue]
		for k in count:
			var seed := rng.randf()
			var lane := (2.*k/(count-1))-1.
			var peak := height
			var launch := start
			if cue < 2:
				lane = rng.randf_range(-1.,1.)
				launch += interval*(k+seed)/count
				if cue == 0: peak *= .34+.66*rng.randf()
			elif cue == 2:
				peak *= (1.-.28*absf(lane))*(.86+.14*seed)
				launch += .044*seed
			else:
				seed = rank*.51
			poses.append(p)
			timing.append(Color(launch,peak,lane,seed))
		if cue != 3:
			poses.append(p)
			timing.append(Color(start,interval+.43,-2.,0.))
		if cue == 1:
			poses.append(p)
			timing.append(Color(start,height,-3.,rng.randf()))

## The nozzles fire from the centre outwards, then back again on the next volley.
static func _start(cue: int, volley: int, rank: int) -> float:
	var delay := .067*rank
	return (.335-delay if volley%2 else delay) + volley*float(GAP[cue])

## Light from the burning cues on the middle of the stage (rank 1) or its sides
## (rank 4). Follows the envelopes in show_fx.gdshader, so it ends with the flame.
func glow(rank: int) -> Vector3:
	var sum := Vector3.ZERO
	if _active == 0: return sum
	for cue: int in GLOW:
		if _left[cue] <= 0.: continue
		var power := 0.
		for j: int in VOLLEYS[cue]:
			var t: float = DURATION[cue]-_left[cue]-_start(cue,j,rank)
			if t <= 0.: continue
			if cue == 0: power += smoothstep(0.,.28,t)*(1.-smoothstep(BURST[0],BURST[0]+.85,t))
			else: power += smoothstep(0.,.17,t)*(1.-smoothstep(.27,.56,t))
		sum += GLOW[cue]*minf(power,1.)
	return sum

func fire(index: int) -> bool:
	if index < 0 or index >= _batch.size() or _left[index] > 0.: return false
	_left[index] = DURATION[index]
	_active += 1
	_batch[index].visible = true
	_batch[index].material_override.set_shader_parameter("elapsed",0.)
	started.emit(index)
	return true

func remaining(index: int) -> float:
	if index < 0 or index >= DURATION.size(): return 0.
	return clampf(_left[index]/DURATION[index],0.,1.)

func advance(delta: float, fan: Color) -> void:
	if _active == 0: return
	for i in _batch.size():
		if _left[i] <= 0.: continue
		_left[i] = maxf(0.,_left[i]-maxf(0.,delta))
		if _left[i] <= 0.:
			_batch[i].visible = false
			_active -= 1
			continue
		var paint: ShaderMaterial = _batch[i].material_override
		paint.set_shader_parameter("elapsed",DURATION[i]-_left[i])
		if i == 1 or i == 3:
			paint.set_shader_parameter("accent",Vector3(fan.r,fan.g,fan.b))

func clear() -> void:
	for i in _batch.size():
		_left[i] = 0.
		_batch[i].visible = false
	_active = 0

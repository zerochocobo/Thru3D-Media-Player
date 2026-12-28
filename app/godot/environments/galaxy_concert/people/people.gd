extends Node3D
## The six nearest neighbours plus 47 other guests inside a four-metre radius.
## Templates face -Z. The ensemble contains eight outfits at two triangle budgets.
const MOTION := preload("res://environments/galaxy_concert/people/fans.gdshader")
const HALO := preload("res://environments/galaxy_concert/people/halo.gdshader")
const REFLECT := Transform3D(Basis.FLIP_X, Vector3.ZERO)
const FRONT := {Vector2i(-2,0):4, Vector2i(2,0):1, Vector2i(-2,1):5, Vector2i(-1,1):0,
	Vector2i(1,1):16, Vector2i(2,1):2}
# Keep repeated outfits away from the closest hood in the same sight line.
# Both pairs use the same waving hand and retain their existing instance batches.
const REAR := {
	# Break the twin raised sleeves behind the right-hand aisle.
	Vector2i(3,0):10, Vector2i(6,0):9,
	Vector2i(1,3):12, Vector2i(6,2):11, Vector2i(2,4):15, Vector2i(-2,4):11,
	# Separate the fox and lamb hoods clustered in the centre
	# when looking back. Exchange pairs rather than adding model instances.
	Vector2i(-1,4):12, Vector2i(4,3):10, Vector2i(-2,3):8, Vector2i(-5,3):10,
	Vector2i(-6,2):9, Vector2i(3,2):14, Vector2i(4,2):11,
	Vector2i(0,3):14, Vector2i(-4,2):8,
}
# Preserve the existing head pitch and wave response. Only front-rail
# guests use exact quarter values. A 1.0 identifies the photographer.
const POSE_BIAS := [.46/12.,2.46/12.,1.52/12.,2.04/12.,.64/12.,.48/12.,1.32/12.,1.30/12.]

var material := ShaderMaterial.new()
var glow := ShaderMaterial.new()
var count := 0
var ensemble: PackedScene
var _last_clock := -1.
var _shoulder_wave := 0.


## The venue supplies both resources. The standalone workshop has only this folder.
func _init(cast: PackedScene = null, outfits: Texture2D = null) -> void:
	ensemble = cast if cast else load("res://environments/galaxy_concert/people/ensemble.scn")
	var atlas := outfits if outfits else load("res://environments/galaxy_concert/people/costumes.webp")
	material.shader = MOTION
	material.set_shader_parameter("costumes", atlas)


static func seats() -> Dictionary:
	var batches := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 381926
	for row in 5:
		for column in range(-7, 8):
			var seat := Vector2i(column, row)
			var p := Vector3(column * .56, 0, row * .92)
			if p.length() < 1.05 or p.length() >= 4.0: continue
			var variant: int = FRONT.get(seat, REAR.get(seat, 8 + posmod(column * 3 + row * 5 + int(row > 2), 8)))
			var scale_y := rng.randf_range(.93, 1.01) + (variant%2) * .038
			if row == 1 and absi(column) == 1: scale_y = .955 if column < 0 else .984
			var yaw := atan2(p.x, p.z + 38.0) + rng.randf_range(-.15,.15)
			if row >= 2:
				scale_y += .024*sin(column*2.13 + row*3.72)
				yaw += .13*sin(column*3.89 - row*1.4)
			p.x += rng.randf_range(-.018,.018)
			p.z += 38.0 + rng.randf_range(-.065,.065)
			if row == 0:
				# They dance now. Keep the whole swing clear of the wing screens.
				p.x += .085 * signf(column)
				p.z += .012
			if row == 0 and absi(column) == 2:
				# Leave enough room to lean 25 cm and still see the wing screens.
				p.z += .166
			# Separate the sight lines to the phone and the white-shirted guest
			# without moving either of them into the next row.
			if variant == 2: p.z -= .13
			if variant == 16: p.z += .052
			var data := Color(rng.randf(), rng.randf(), rng.randf(), rng.randf())
			if seat == Vector2i(3,0):
				# A small coral badge tee, a lower grip and room for both elbows.
				scale_y -= .021
				p.z -= .037
				data.g = .86
				data.b = .19
			var axes := Basis(Vector3.UP, yaw).scaled_local(Vector3(.93, scale_y, .98))
			data.a *= .98
			if variant < 8: data.a = .75 if column > 0 else .25
			# The two adjacent wrists on the left otherwise pass through each
			# other during a cheer. This seat is already a one-person batch.
			if seat == Vector2i(-3,0): data.a = .25
			# Pack into the unused fractional range on each side of the hand bit.
			# 1.0 remains reserved for the photographer.
			data.a = (.75 if data.a >= .5 else .25) + POSE_BIAS[variant % 8]
			if variant == 16: data.a = 1.
			# Separate the flank groups so an invisible row cannot straddle the
			# viewer and be submitted in the forward-looking frustum.
			var group: int = variant
			if row < 2 and absi(column) > 2:
				group += 32 if column > 0 else 64
			# Opposite arms share vertex buffers, but their winding is reversed.
			if batches.has(group) and (batches[group][0][1].a >= .5) != (data.a >= .5):
				group += 128
			if not batches.has(group): batches[group] = []
			batches[group].append([Transform3D(axes, p), data])
	return batches


func _ready() -> void:
	glow.shader = HALO
	var prototype := ensemble.instantiate()
	var batches := seats()
	var lamps := []
	for group in batches:
		var guests: Array = batches[group]
		var template := prototype.get_child(group % 32) as MeshInstance3D
		count += guests.size()
		_batch("Group%02d" % group, guests, template.mesh, material)
		if template.mesh.has_meta("tube"):
			for guest in guests: lamps.append([guest[0],guest[1],template.mesh.get_meta("tube")])
	prototype.free()
	var quads := _batch("LampGlow", lamps, QuadMesh.new(), glow)
	quads.custom_aabb = AABB(Vector3(-4.5,.74,37.25), Vector3(9.,1.8,5.0))


func _batch(label: String, guests: Array, mesh: Mesh, paint: ShaderMaterial) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	# Compatibility multiplies vertex skinning weights by instance colours.
	batch.use_colors = true
	batch.use_custom_data = true
	batch.mesh = mesh
	batch.instance_count = guests.size()
	# Godot flips face culling on negative node determinants. Cancel the
	# reflection in each instance so poses and normals keep their world
	# transforms. The vertex shader already mirrors the arm and its normal.
	var flipped: bool = paint == material and guests[0][1].a >= .5
	for i in guests.size():
		var pose: Transform3D = guests[i][0]
		batch.set_instance_transform(i, REFLECT * pose if flipped else pose)
		batch.set_instance_color(i, guests[i][2] if guests[i].size() == 3 else Color.WHITE)
		batch.set_instance_custom_data(i, guests[i][1])
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = batch
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if paint == material:
		# Only the arm side of the mirrored mesh can reach the outer edge.
		# Do not grow the Z range into the player's forward view.
		var envelope: AABB = (mesh as ArrayMesh).custom_aabb
		var outer: float = envelope.end.x + .158
		var low: float = -minf(.47,outer) if flipped else -outer
		var high: float = outer if flipped else minf(.47,outer)
		envelope.position.x = low
		envelope.size.x = high-low
		envelope.size.y += .072
		var visible_box: AABB = guests[0][0]*envelope
		for i in range(1,guests.size()):
			visible_box = visible_box.merge(guests[i][0]*envelope)
		if flipped:
			node.transform = REFLECT
			visible_box = REFLECT * visible_box
		node.custom_aabb = visible_box
	node.material_override = paint
	add_child(node)
	return node


func step(clock: float, wave: float, sync: float, color: Color, spill: Color) -> void:
	# The hand responds first. One low-pass sample moves the torso a little
	# later, with individual timing and amplitude selected in the shader.
	var dt := clock - _last_clock
	var target := clampf(wave,-1.,1.)
	if _last_clock < 0. or dt < 0. or dt > .25 or sync <= 0.:
		_shoulder_wave = target
	else:
		_shoulder_wave = lerpf(_shoulder_wave,target,1.-exp(-dt*11.5))
	_last_clock = clock
	for paint: ShaderMaterial in [material, glow]:
		paint.set_shader_parameter("clock", clock)
		paint.set_shader_parameter("wave", target)
		if sync > 0.: paint.set_shader_parameter("shoulder_wave",_shoulder_wave)
		paint.set_shader_parameter("follow", clampf(sync, 0., 1.))
		paint.set_shader_parameter("fan", Vector3(color.r, color.g, color.b))
	material.set_shader_parameter("screen", Vector3(spill.r, spill.g, spill.b))

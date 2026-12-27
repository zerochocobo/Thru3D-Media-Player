extends Node3D
## Both hands share the machined handle and luminous insert. +Y points up the tube,
## from the grip through the index-finger side of the palm.
const CORE := preload("res://environments/galaxy_concert/tube.gdshader")
const HALO := preload("res://environments/galaxy_concert/tube_glow.gdshader")
const TIP := .344
# Raise the tip past the first level to take the stick up, and drop it below the
# second to put it away. A hand resting near either one must not make it flicker.
const RAISE := -.37
const LOWER := -.50

var _core := ShaderMaterial.new()
var _halo := ShaderMaterial.new()
var _hands: Array[Node3D] = []
var _last := Color.TRANSPARENT
var _previous: Array[Vector3] = [Vector3.ZERO,Vector3.ZERO]
var _axis: Array[Vector3] = [Vector3.RIGHT,Vector3.RIGHT]
var _distance := PackedFloat64Array([0.,0.])

func _init() -> void:
	_core.shader=CORE
	_halo.shader=HALO
	var profile := [[-.081,0.,.12],[-.081,.014,0.],[-.079,.016,.22],[-.069,.016,.06],
		[-.068,.015,.31],[-.062,.015,.12],[.045,.014,.085],[.048,.016,.18],
		[.052,.017,.58],[.054,.017,.06],[.058,.018,.08],[.063,.0183,.85],
		[.067,.019,.32],[.069,.019,.04],[.079,.019,.049],[.081,.019,.36],
		[.083,.017,1.],[.087,.0168,1.],[TIP-.012,.0163,1.],[TIP-.009,.0166,1.],
		[TIP-.005,.016,1.],[TIP-.002,.013,1.],[TIP,.006,.9],[TIP+.0003,0.,1.]]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in profile.size()-1:
		# Each turned section has its own slope. Keep the cylindrical insert
		# straight and take the longitudinal normal all the way to both poles.
		var rise := float(profile[i+1][0])-float(profile[i][0])
		var taper := float(profile[i][1])-float(profile[i+1][1])
		for j in 24:
			for corner in [0,1,2,0,2,3]:
				var index := i + (1 if corner==1 or corner==2 else 0)
				var angle := TAU*(j+int(corner>=2))/24.
				var level: Array=profile[index]
				var radial := Vector3(sin(angle),0.,cos(angle))
				surface.set_normal((radial*rise+Vector3.UP*taper).normalized())
				surface.set_uv(Vector2(level[2],level[0]))
				surface.add_vertex(radial*float(level[1])+Vector3.UP*float(level[0]))
	surface.index()
	var mesh := surface.commit()
	var fringe := QuadMesh.new()
	fringe.size=Vector2(.119,.326)
	for id in 2:
		var grip := MeshInstance3D.new()
		grip.name="Left" if id==0 else "Right"
		grip.mesh=mesh
		grip.material_override=_core
		grip.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		grip.visible=false
		add_child(grip)
		var halo := MeshInstance3D.new()
		halo.position.y=.214
		halo.mesh=fringe
		halo.material_override=_halo
		halo.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		halo.extra_cull_margin=.1
		grip.add_child(halo)
		_hands.append(grip)

func color(tint: Color) -> void:
	if tint==_last: return
	_last=tint
	var rgb := Vector3(tint.r,tint.g,tint.b)
	_core.set_shader_parameter("fan",rgb)
	_halo.set_shader_parameter("fan",rgb)

static func horizontal(right: Vector3) -> Vector3:
	var level := Vector3(right.x,0.,right.z)
	return level.normalized() if level.is_finite() and level.length_squared()>.04 else Vector3.RIGHT

func place(index: int, grip: Variant, eye: Vector3, right := Vector3.RIGHT) -> float:
	var object := _hands[index]
	if grip is Transform3D and grip.is_finite() and grip.basis.determinant()>.05:
		var d := eye.distance_to(grip.origin)
		var tip: Vector3 = grip.origin+grip.basis.y*TIP
		var nearest := Geometry3D.get_closest_point_to_segment(eye,grip.origin-grip.basis.y*.081,tip)
		# Resting controllers, missing poses and implausible tracking origins don't
		# contribute. Suppress a rod near the eyes rather than showing a clipped end.
		if d>.15 and d<1.34 and tip.y>eye.y+(LOWER if object.visible else RAISE) and eye.distance_to(nearest)>.155:
			# Measure *displacement* along the observer's current horizontal. Turning
			# the head with the grip still then contributes exactly zero. A sideways
			# wave along world Z remains as easy to detect as one facing the stage.
			var axis := horizontal(right)
			# The crowd leans along world +X. Agree with that axis even after
			# turning all the way around without lowering the baton. Preserve
			# the last sign within about six degrees of either side aisle.
			if absf(axis.x) > .10:
				if axis.x < 0.: axis = -axis
			elif object.visible and axis.dot(_axis[index]) < 0.:
				axis = -axis
			if object.visible:
				_distance[index] += (tip-_previous[index]).dot(axis)
			else:
				_distance[index] = 0.
			_previous[index] = tip
			_axis[index] = axis
			object.global_transform = grip
			object.visible = true
			return _distance[index]
	object.visible=false
	return INF

func clear() -> void:
	for item in _hands: item.visible=false

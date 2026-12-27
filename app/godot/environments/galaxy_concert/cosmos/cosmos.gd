extends Node3D
## The concert owns the clock and the two background bindings. Only the
## selected scene holds the ESO panorama, the mesh package or its materials.

const SKY := preload("res://environments/galaxy_concert/cosmos/sky.gdshader")
const BACKDROP := preload("res://environments/galaxy_concert/cosmos/backdrop.gdshader")
const SECONDS := 480.0
const SHOWER_GAP := 20.0
const SHOWER_THRESHOLD := .20
const NO_SHOWER := Vector3(-1.,0.,0.)

var sky: Sky
var backdrop_material: ShaderMaterial
var _clock := 0.0
var _motion := true
var _animated: Array[ShaderMaterial] = []
var _responsive: Array[ShaderMaterial] = []
var _last_color := Color.TRANSPARENT
var _last_response := -1.0
var _rig: Node3D
var _meteors: ShaderMaterial
var _shower_wait := 0.
var _shower_side := 1.

func setup(low_end := false, galaxy: Texture2D = null, dome: PackedScene = null) -> void:
	# Direct loads only in the standalone sky preview. The venue passes its worker results.
	if not galaxy: galaxy=load("res://backgrounds/eso0932a.jpg")
	if not dome: dome=load("res://environments/galaxy_concert/cosmos/firmament.scn")
	if _rig:
		_rig.free()
		_animated.clear()
		_responsive.clear()
	_last_color=Color.TRANSPARENT
	_last_response=-1.0
	_meteors=null
	_shower_wait=0.
	_shower_side=1.
	# Aim the core above the right half of the LED wall and lay the
	# dark dust lane across the stage lights. Keep the horizon level.
	var aim:=Basis(Vector3.UP,deg_to_rad(-23.))*Basis(Vector3.RIGHT,deg_to_rad(42.))
	var normal:=-aim.z
	var east:=aim.x.rotated(normal,deg_to_rad(15.))
	var celestial:=Basis(east,normal.cross(east),normal).transposed()
	var star_field := ShaderMaterial.new()
	star_field.shader=SKY
	backdrop_material=ShaderMaterial.new()
	backdrop_material.shader=BACKDROP
	for material in [star_field,backdrop_material]:
		material.set_shader_parameter("celestial",celestial)
		material.set_shader_parameter("galaxy",galaxy)
	sky=Sky.new()
	sky.radiance_size=Sky.RADIANCE_SIZE_32
	sky.sky_material=star_field
	_rig=dome.instantiate()
	add_child(_rig)
	for item: MeshInstance3D in _rig.get_children():
		if low_end and item.name in [&"Cascade",&"Crown",&"Meteors"]:
			item.hide()
			continue
		if item.name==&"Peaks": continue
		var mat:=item.material_override as ShaderMaterial
		_animated.append(mat)
		if item.name==&"Meteors": _meteors=mat
		if item.name in [&"Veils",&"Crown",&"Stars"]:
			_responsive.append(mat)
	advance(0.)

func set_motion_enabled(enabled: bool) -> void:
	_motion=enabled

## Diagnostic A/B. Freezing time leaves the raster cost unchanged.
func set_sky_only(enabled: bool) -> void:
	if _rig: _rig.visible=not enabled

func advance(delta: float, response := 0., accent := Color("42f5e3")) -> void:
	if not _motion and _last_response>=0.: return
	_clock=fposmod(_clock+delta,SECONDS)
	var cycle:=_clock*TAU/SECONDS
	for mat in _animated:
		mat.set_shader_parameter("cycle",cycle)
	var power:=clampf(response,0.,1.)
	if _meteors:
		if _shower_wait>0.:
			_shower_wait=maxf(0.,_shower_wait-delta)
			if _shower_wait==0.: _meteors.set_shader_parameter("shower",NO_SHOWER)
		# The audience light wave has reached the upper tiers. Borrow three
		# idle ribbons, skipping the current and next natural meteor slots.
		if _shower_wait==0. and _last_response<SHOWER_THRESHOLD and power>=SHOWER_THRESHOLD and accent.v>0.:
			var first:=floori(13.*_clock/SECONDS)+2
			_meteors.set_shader_parameter("shower",Vector3(cycle,first,_shower_side))
			_meteors.set_shader_parameter("accent",accent)
			_shower_wait=SHOWER_GAP
			_shower_side=-_shower_side
	if power!=_last_response or accent!=_last_color:
		for mat in _responsive:
			mat.set_shader_parameter("response",power)
			mat.set_shader_parameter("accent",accent)
		_last_response=power
		_last_color=accent

extends Node3D
## Local, per-visit state. The workshop owns the clock, ray routing and film.
const Conditions = preload("conditions.gd")
var keepsakes := preload("../keepsakes/keepsakes.gd").new()
var encounter := preload("../encounters/encounter.gd").new()
var audio := preload("../ambience/room_audio.gd").new()
var drift := MeshInstance3D.new()
var particles := ShaderMaterial.new()
var exterior: ShaderMaterial
var surfaces: Array[ShaderMaterial]
var id: String
var mode: String
var weather_mode: String
var weather := 0.
var phase := Vector4.ZERO
var shade := 0.
var fill := Vector3.ONE
var sky := Vector3.ONE
var last_light := Vector3.ONE
var next_visit := 0.
var seconds := -1.
var response_age := -1.
var response_time := 0.
var rng := RandomNumberGenerator.new()
var _weather_goal := 0.
var _forecast_in := 0.
var _phase_goal := Vector4.ZERO
var _clock_in := 0.
var _update_in := 0.
var _movie := false
var _fine := true

func setup(style: String, high: bool, config: ConfigFile, relief: ShaderMaterial, moving: Array[ShaderMaterial]) -> void:
	id = style
	exterior = relief
	_fine = high
	surfaces = moving.duplicate()
	exterior.set_shader_parameter("fine",high)
	exterior.set_shader_parameter("ocean",id=="deep_sea")
	exterior.set_shader_parameter("orbital",id=="starship")
	rng.seed = hash(id)
	_build_weather(high)
	rng.randomize()
	add_child(keepsakes)
	keepsakes.setup(id,high)
	keepsakes.action.connect(_action)
	add_child(audio)
	audio.setup(id)
	add_child(encounter)
	encounter.setup(id,high)
	next_visit = rng.randf_range(8.,14.)
	configure(config,true)

func _build_weather(high: bool) -> void:
	var kind: int = {"snow_cabin":1,"deep_sea":2,"crystal_cave":2,"desert_tent":3,"starship":3,"sun_temple":3}.get(id,0)
	var tint: Vector3 = [Vector3(.66,.73,.79),Vector3(.98,.97,1.),Vector3(.39,.93,.91),Vector3(.97,.74,.47)][kind]
	if id=="starship": tint = Vector3(.56,.85,1.)
	particles.shader = preload("drift.gdshader")
	particles.set_shader_parameter("mode",kind)
	particles.set_shader_parameter("tint",tint)
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	for i in (560 if high else 196):
		var angle := rng.randf_range(-1.77,1.77)
		var center := Vector3(sin(angle),0,-cos(angle))*rng.randf_range(8.9,18.)
		center.y = rng.randf()
		var pair := Color(rng.randf(),rng.randf(),0.)
		for corner in [Vector2(-1,0),Vector2(1,0),Vector2(0,1)]:
			vertices.append(center)
			uv.append(corner)
			colors.append(pair)
	var buffers := []
	buffers.resize(Mesh.ARRAY_MAX)
	buffers[Mesh.ARRAY_VERTEX] = vertices
	buffers[Mesh.ARRAY_TEX_UV] = uv
	buffers[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,buffers)
	drift.mesh = mesh
	drift.custom_aabb = mesh.get_aabb().grow(9.)
	drift.material_override = particles
	drift.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(drift)

func configure(config: ConfigFile, initial := false) -> void:
	var opts := Conditions.options(config,id)
	audio.volume = opts.volume*.01
	if mode != opts.time:
		mode = opts.time
		_phase_goal = Conditions.phase(mode)
		_clock_in = 30.
	if weather_mode != opts.weather:
		weather_mode = opts.weather
		_weather_goal = {"clear":0.,"mist":.4,"storm":1.}.get(weather_mode,
			.87 if id in ["snow_cabin","tea_house"] else .24 if id in ["deep_sea","tree_house","crystal_cave"] else .08)
		_forecast_in = rng.randf_range(90.,165.)
	if initial:
		phase = _phase_goal
		weather = _weather_goal
		_apply()

func _apply() -> void:
	var dark := phase.w
	var sun := phase.y
	var native_night: bool = Conditions.SIGNATURE[id] == "night"
	var dusk := Vector3(1.1,.84,.71)
	var moon := Vector3(.27,.39,.64)
	if native_night:
		moon = Vector3(1.,1.,1.)
		dusk = Vector3(1.37,1.09,.96)
	sky = Vector3(1.07,.95,.91)*phase.x + Vector3.ONE*sun + dusk*phase.z + moon*dark
	if native_night: sky += Vector3(.36,.51,.63)*sun
	if id == "desert_tent": sky += Vector3(.61,.28,-.47)*sun
	if id in ["deep_sea","crystal_cave","starship"]:
		sky = sky.lerp(Vector3(.68,.78,.93),.43)
	sky *= 1.-shade*.67
	var mist := Vector3(.71,.78,.84)
	if id in ["desert_tent","sun_temple"]: mist = Vector3(.88,.59,.34)
	if id in ["starship","deep_sea","crystal_cave"]: mist = Vector3(.09,.39,.51)
	var veil := minf(weather*1.43,.66)
	sky *= 1. - .19*weather
	fill = Vector3(1.04,.97,.95)*phase.x + Vector3.ONE*sun + Vector3(1.05,.91,.79)*phase.z + Vector3(.74,.77,.91)*dark
	fill *= 1.-weather*.083-shade*.22
	exterior.set_shader_parameter("sky_gain",sky)
	exterior.set_shader_parameter("night",dark)
	var palette := phase
	var native: Vector4 = Conditions.PHASES[Conditions.SIGNATURE[id]]
	palette -= native*phase.dot(native)
	if id in ["deep_sea","starship","crystal_cave"]: palette = Vector4.ZERO
	exterior.set_shader_parameter("palette",palette)
	exterior.set_shader_parameter("haze",mist*sky)
	exterior.set_shader_parameter("veil",veil)
	particles.set_shader_parameter("weather",weather)
	drift.visible = not _movie and weather > .42
	for mat in surfaces:
		if mat.resource_name == "landscape_motion":
			mat.set_shader_parameter("sky_gain",sky)
			mat.set_shader_parameter("weather",weather)
		if mat.shader == preload("../motion/bounce.gdshader"): mat.set_shader_parameter("fill",fill)
	light(last_light)

func light(rgb: Vector3) -> void:
	last_light = rgb
	keepsakes.light(rgb*fill)
	encounter.light(rgb*sky)
	particles.set_shader_parameter("room_light",rgb*sky)

func _action(key: String, at: Vector3) -> void:
	audio.action(key,at+keepsakes.position)
	if key in ["tap","log","coal","crystal","feed"]:
		response_time = {"tap":1.8,"log":16.,"coal":12.,"crystal":2.6,"feed":10.}[key]
		response_age = 0.

func _response(amount: float) -> void:
	for mat in surfaces: mat.set_shader_parameter("response",amount)

func _passage(value: Vector4) -> void:
	exterior.set_shader_parameter("passage",value)
	for mat in surfaces: mat.set_shader_parameter("passage",value)

func quiet() -> void:
	audio.quiet()
	if seconds >= 0.:
		seconds = -1.
		next_visit = rng.randf_range(23.,57.)
		encounter.visible = false
		_passage(Vector4.ZERO)
	response_age = -1.
	_response(0.)

func film(active: bool) -> void:
	_movie = active
	exterior.set_shader_parameter("fine",_fine and not active)
	if active: quiet()
	keepsakes.visible = not active
	drift.visible = not active and weather > .42

func tick(delta: float, clock: float, activity: float, audible: bool) -> bool:
	# Limit CPU colour uploads to transitions. Automatic daylight reads the
	# device clock twice per minute, never in the draw loop.
	_clock_in -= delta
	_forecast_in -= delta
	if mode == "auto" and _clock_in <= 0.:
		_phase_goal = Conditions.phase(mode)
		_clock_in = 30.
	if weather_mode == "auto" and _forecast_in <= 0. and not _movie:
		_forecast_in = rng.randf_range(122.,240.)
		_weather_goal = rng.randf_range(.52,1.) if weather < .42 else rng.randf_range(0.,.38)
	var changed := false
	_update_in -= delta
	if phase != _phase_goal or weather != _weather_goal or shade != float(keepsakes.switched):
		phase = phase.lerp(_phase_goal,1.-exp(-delta*2.4))
		if phase.distance_squared_to(_phase_goal) < .000001: phase = _phase_goal
		weather = move_toward(weather,_weather_goal,delta*(.033 if weather_mode=="auto" else .69))
		shade = move_toward(shade,float(keepsakes.switched),delta*1.65)
		if _update_in <= 0. or (phase == _phase_goal and weather == _weather_goal and shade == float(keepsakes.switched)):
			_update_in = .067
			_apply()
			changed = true
	exterior.set_shader_parameter("scene_time",clock)
	exterior.set_shader_parameter("activity",activity)
	if _movie: return changed
	if drift.visible: particles.set_shader_parameter("scene_time",clock)
	keepsakes.tick(delta)
	if response_age >= 0.:
		response_age += delta
		_response(smoothstep(0.,.23,response_age)*(1.-smoothstep(.47,1.,response_age/response_time)))
		if response_age >= response_time: response_age = -1.
	next_visit -= delta
	if seconds < 0. and next_visit <= 0.:
		seconds = 0.
		encounter.visible = true
		audio.event()
	if seconds >= 0.:
		seconds += delta
		if seconds >= encounter.duration:
			encounter.visible = false
			seconds = -1.
			next_visit = rng.randf_range(94.,212.)
			_passage(Vector4.ZERO)
		else:
			encounter.sample(seconds)
			var p := encounter.focus
			_passage(Vector4(p.x,p.y,p.z,encounter.strength))
	audio.tick(delta,audible,weather,phase.w,encounter.focus,encounter.strength if seconds>=0. else 0.)
	return changed

extends Node3D
## Local, per-visit state. The workshop owns the clock, ray routing and film.
const Conditions = preload("conditions.gd")
const Ocean = preload("deep_sea/ocean.gd")
var ocean: Ocean
var keepsakes := preload("../keepsakes/keepsakes.gd").new()
var encounter := preload("../encounters/encounter.gd").new()
var surprise := preload("../encounters/surprise.gd").new()
var _visits := 0
var _last_extra := 0
var _hinted := false
var _rain_memory := 0.
var audio := preload("../ambience/room_audio.gd").new()
var drift := MeshInstance3D.new()
var particles := ShaderMaterial.new()
var exterior: ShaderMaterial
var surfaces: Array[ShaderMaterial]
var receivers: Array[ShaderMaterial] = []
const Sampler = preload("res://scripts/environments/cinema_film_light.gd")
var sampler: Sampler
var screen_enabled := true
var _sample_age := 0.
var _spill := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
var _screen_pose := Transform3D.IDENTITY
var _screen_size := Vector2.ZERO
var _session := -1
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
	if id=="deep_sea":
		ocean = Ocean.new()
		add_child(ocean)
		ocean.setup(exterior,surfaces,encounter.get_child(0))
		exterior.set_shader_parameter("fine",high)
	add_child(surprise)
	surprise.setup(id,high)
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
	screen_enabled = opts.screen_light
	if not screen_enabled: _reset_screen()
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
	var day := Vector3(.40,.25,.11)*phase.x+Vector3(.32,.266,.18)*sun+Vector3(.53,.25,.083)*phase.z
	day *= (1.-weather*.76)*(1.-shade*.82)
	if id in ["deep_sea","starship","crystal_cave"]: day = Vector3(.023,.09,.157)
	var tint := (sky-Vector3.ONE)*.24+day*.19
	if id=="snow_cabin": tint += Vector3(-.057,.032,.12)*weather
	for mat in receivers:
		mat.set_shader_parameter("fill",fill)
		mat.set_shader_parameter("window_tint",tint)
		if mat.resource_name != "indirect":
			mat.set_shader_parameter("daylight",day)
			mat.set_shader_parameter("solar_angle",.18+.41*(phase.x-phase.z))
	light(last_light)

func light(rgb: Vector3) -> void:
	last_light = rgb
	keepsakes.light(rgb*fill)
	encounter.light(rgb*sky)
	surprise.lighting = rgb*sky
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

# These rooms never allocate a readback viewport. They can use the compositor
# surface or an asynchronous sample already available on the render bridge.
func update_screen(delta: float, video: Node, watching: bool, pose: Transform3D, size: Vector2, modern_gpu := false) -> void:
	var fast := modern_gpu and _fine
	if not _movie or not watching or not screen_enabled or video==null or video._binding==null or video.media.last_pair.is_empty() or (not video._binding.layer and not fast):
		if sampler and sampler.enabled: _reset_screen()
		return
	var session := int(video.media.last_pair.get("session_id",-1))
	if not sampler:
		sampler = Sampler.new()
		sampler.layer_only_interval_ms = 210 if _fine else 330
		add_child(sampler)
	elif sampler.enabled and session != _session: _reset_screen()
	sampler.fast_layer = fast
	if not video._binding.layer and not sampler.fast_eye_active(video):
		if sampler.enabled: _reset_screen()
		return
	_session = session
	sampler.set_enabled(true)
	_sample_age += delta
	if not fast and _sample_age<.05: return
	var dt := _sample_age
	_sample_age = 0.
	var changed := sampler.update(dt,video,true,1.)
	if fast and not changed and pose.is_equal_approx(_screen_pose) and size.is_equal_approx(_screen_size): return
	screen_light(sampler.colors,dt,pose,size)

func screen_light(colors: Array, dt: float, pose := Transform3D(Basis.IDENTITY,Vector3(0,1.75,-4.725)), size := Vector2(4.5,2.55)) -> void:
	if not _movie or not screen_enabled: return
	var moved := not pose.is_equal_approx(_screen_pose) or not size.is_equal_approx(_screen_size)
	var changed := moved
	# Fast samples already blend between frames and follow a cut instantly.
	# Keep the extra easing only for the sparse, low-cost path.
	var alpha := 1. if sampler and sampler.fast_layer else 1.-exp(-maxf(dt,0.)*3.35)
	var power := .29*clampf(size.x*size.y/11.475,.1,1.25)
	for i in 3:
		var c: Color = colors[i]
		var rgb := Vector3(c.r,c.g,c.b)
		var target := power*rgb/(.84+maxf(rgb.x,maxf(rgb.y,rgb.z)))
		var next := _spill[i].lerp(target,alpha)
		if _spill[i].distance_squared_to(next)>.00000016:
			_spill[i] = next
			changed = true
	if not changed: return
	_screen_pose = pose
	_screen_size = size
	for mat in receivers:
		if moved:
			mat.set_shader_parameter("panel_origin",pose.origin)
			mat.set_shader_parameter("panel_axis",pose.basis.x.normalized()/maxf(size.x*.5,.4))
		mat.set_shader_parameter("spill",_spill)

func _reset_screen() -> void:
	if sampler: sampler.set_enabled(false)
	_sample_age = 0.
	_session = -1
	_spill = Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
	for mat in receivers: mat.set_shader_parameter("spill",_spill)

func _choose_visit() -> int:
	if _visits==0: return 0
	var dusk := phase.w+phase.z
	if id=="scholar_studio" and _rain_memory>0. and weather<.43 and phase.w<.5 and _last_extra!=2:
		_rain_memory = 0.
		return 2
	if rng.randf()>.42: return 0
	var which := (3-_last_extra) if _last_extra else rng.randi_range(1,2)
	if id=="scholar_studio" and which==2: which = 1
	if id=="snow_cabin" and which==2 and phase.y>.68: which = 1
	if id=="tree_house" and which==2 and dusk<.36: which = 1
	if id=="desert_tent" and which==2 and (weather>.57 or dusk<.36): which = 1
	return which if which!=_last_extra else 0

func start_visit(which: int) -> void:
	if _movie or seconds>=0.: return
	var key := "" if which==0 else str(surprise.EVENTS[id][which-1])
	surprise.start(key,encounter)
	if which: _last_extra = which
	elif _visits>0 and rng.randf()<.42: _last_extra = 0
	_visits += 1
	seconds = 0.
	audio.event(key)

func _windows(value: Vector2) -> void:
	for mat in surfaces:
		if mat.resource_name=="landscape_motion": mat.set_shader_parameter("offices",value)

func _finish_visit() -> void:
	if surprise.key=="windows": _windows(Vector2.ZERO)
	if surprise.key in ["shafts","resonance"]:
		for mat in receivers: mat.set_shader_parameter("miracle",0.)
	seconds = -1.
	_hinted = false
	encounter.visible = false
	surprise.visible = false
	_passage(Vector4.ZERO)

func quiet() -> void:
	_reset_screen()
	audio.quiet()
	if seconds >= 0. or _hinted:
		_finish_visit()
		next_visit = rng.randf_range(23.,57.)
	response_age = -1.
	_response(0.)

func film(active: bool) -> void:
	if ocean: ocean.visible = false
	_movie = active
	if not active: _reset_screen()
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
	if ocean and (_movie or encounter.visible):
		ocean.light(clock,activity)
		if _movie:
			ocean.patrol(clock)
			ocean.visible = true
	if _movie: return changed
	if drift.visible: particles.set_shader_parameter("scene_time",clock)
	keepsakes.tick(delta)
	if response_age >= 0.:
		response_age += delta
		_response(smoothstep(0.,.23,response_age)*(1.-smoothstep(.47,1.,response_age/response_time)))
		if response_age >= response_time: response_age = -1.
	if id=="scholar_studio":
		_rain_memory = 222. if weather>.56 else maxf(0.,_rain_memory-delta)
	if seconds < 0.:
		next_visit -= delta
		if next_visit<=0.: start_visit(_choose_visit())
		elif next_visit<1.42 and not _hinted:
			_hinted = true
			if audible: audio.hint(phase.w)
	if seconds >= 0.:
		seconds += delta
		if seconds >= surprise.duration:
			_finish_visit()
			next_visit = rng.randf_range(94.,212.)
		else:
			surprise.sample(seconds,encounter,keepsakes)
			var p := surprise.focus
			_passage(Vector4(p.x,p.y,p.z,surprise.strength))
			if surprise.key=="windows": _windows(Vector2(seconds/surprise.duration,surprise.strength))
			if surprise.key in ["shafts","resonance"]:
				for mat in receivers: mat.set_shader_parameter("miracle",surprise.strength)
	audio.tick(delta,audible,weather,phase.w,surprise.focus,surprise.strength if seconds>=0. else 0.)
	return changed

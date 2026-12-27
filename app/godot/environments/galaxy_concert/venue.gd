extends Node3D
## Heavy, optional entry point. Load on a worker only when the user opens the concert.
## No per-seat scripts, extra viewports, dynamic shadow passes or post-processing.
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const Cosmos := preload("res://environments/galaxy_concert/cosmos/cosmos.gd")
const Neighbours := preload("res://environments/galaxy_concert/people/people.gd")
const Pit := preload("res://environments/galaxy_concert/mid/mid.gd")
const Faces := preload("res://scripts/environments/galaxy_concert/screens.gd")
const Assets := preload("res://environments/galaxy_concert/assets.gd")
const STOCK := preload("res://environments/galaxy_concert/venue.gdshader")
const PANELS := preload("res://environments/galaxy_concert/panel.gdshader")
const AIR := preload("res://environments/galaxy_concert/air.gdshader")
const WAVE := preload("res://environments/galaxy_concert/wave.gdshader")
const FAR := preload("res://environments/galaxy_concert/bodies.gdshader")
const SLEEVE := preload("res://environments/galaxy_concert/sleeve.gdshader")
const Desk := preload("res://environments/galaxy_concert/console.gd")
const HouseAudio := preload("res://environments/galaxy_concert/house_audio.gd")
const ShowFX := preload("res://environments/galaxy_concert/show_fx.gd")
const HOUSE := Color("ffab66")
# Nobody knows the tempo of the film. Let the guests drift further apart under it.
const IN_TIME := 1.9
const OVER_FILM := 4.
# The closest rows hold the largest lit areas next to the main screen. Bring their
# sticks towards the level of the far blocks, further down while a film plays.
const NEAR_STICK := .90
const NEAR_STICK_FILM := .76

var desk: Desk
var sound: HouseAudio
var show_fx: ShowFX
var stage: Node3D
var bowl: Node3D
var cosmos: Cosmos
var people: Neighbours
var middle: Pit
var screens: Faces
var clock := 0.
var _surfaces := {}
var _cue: Array[ShaderMaterial] = []
var _timed: Array[ShaderMaterial] = []
var _spill := HOUSE
var _zones := Basis.IDENTITY
var _last_zones := Basis.IDENTITY
var _last_base := Vector3(-1.,0.,0.)
var _playing := false
var _last_fan := Color.TRANSPARENT
var _last_spill := Vector3(-1.,0.,0.)
var _last_drive := -1.
var _last_chase := -2.
var _last_follow := -1.
var _last_stroke := -2.
var _watching := 0. # Eases from the idle show to a playing film.
var _last_watching := -1.
var _soft := false
var _low := false

func setup(low_end := false, assets: Assets = null) -> void:
	# Standalone art reviews construct the venue directly. The player always
	# finishes its single threaded request before constructing any nodes.
	if not assets: assets = load(Assets.PATH)
	_low = low_end
	people = Neighbours.new(assets.ensemble, assets.costumes)
	people.name = "FrontRow"
	add_child(people)
	preload("res://environments/galaxy_concert/forecourt.gd").add_to(people)
	middle = Pit.new(assets.rows, assets.bodies, assets.arms)
	middle.name = "Pit"
	add_child(middle)
	stage = assets.stage.instantiate()
	bowl = assets.garden.instantiate()
	_build_materials(assets)
	light(HOUSE)
	for part in [stage, bowl]:
		for block: MeshInstance3D in part.get_children():
			var mesh := block.mesh as ArrayMesh
			for k in mesh.get_surface_count():
				var key := mesh.surface_get_name(k)
				if key == "Poster" and block.name == &"WingPosters": key = "Returns"
				block.set_surface_override_material(k,_surfaces[key])
			if block.name == &"Spots": block.visible = not low_end
		add_child(part)
	show_fx = ShowFX.new()
	show_fx.name = "ShowFX"
	add_child(show_fx)
	show_fx.setup(low_end)
	sound = HouseAudio.new(assets.stands, assets.cues)
	sound.name = "HouseAudio"
	add_child(sound)
	show_fx.started.connect(sound.play_cue)
	desk = Desk.new()
	add_child(desk)
	cosmos = Cosmos.new()
	cosmos.name = "Skyline"
	cosmos.setup(low_end, assets.galaxy, assets.firmament)
	add_child(cosmos)
	screens = Faces.new()
	screens.name = "SideScreens"
	screens.showing_changed.connect(_on_screens)
	add_child(screens)
	advance(0.,0.,0.,Color("42f5e3"),-1.,0.)

func _material(key: String, shader: Shader, kind := -1, timed := true, animate := true) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if kind >= 0: mat.set_shader_parameter("kind",kind)
	if timed: _timed.append(mat)
	if animate: _cue.append(mat)
	_surfaces[key]=mat
	return mat

func _build_materials(assets: Assets) -> void:
	_material("Steel",STOCK,0,false)
	_material("Lamp",STOCK,1)
	_material("Black",STOCK,2,false,false)
	_material("Floor",STOCK,3,false)
	_material("Rail",preload("res://environments/galaxy_concert/rail.gdshader"),-1,false)
	_material("Contact",preload("res://environments/galaxy_concert/contact.gdshader"),-1,false,false)
	var grandstand := _material("Stand",PANELS,-1,false)
	grandstand.set_shader_parameter("picture",assets.stand)
	grandstand.set_shader_parameter("stand",true)
	grandstand.render_priority = 2
	for key in ["Poster","Returns"]:
		var face := _material(key,PANELS,-1,true,false)
		face.set_shader_parameter("picture",assets.eclipse)
		face.render_priority = -2
	_material("Glow",AIR,0)
	_material("Beam",AIR,1)
	_material("Haze",AIR,2)
	_material("Performers",preload("res://environments/galaxy_concert/performers.gdshader"),-1,false,false)
	_material("Lights",WAVE)
	_material("Sleeve",SLEEVE)
	_material("Bodies",FAR,-1,false,false).set_shader_parameter("bodies",assets.bodies)

func _on_screens(showing: bool) -> void:
	stage.get_node("WingPosters").visible = not showing

func _show_performers() -> void:
	stage.get_node("MainPoster").visible = not _playing
	stage.get_node("Performers").visible = not _playing

func restore_after_warmup() -> void:
	# A material can be drawn for a single frame behind the veil while the
	# movie starts or stops. Use the latest presentation, not that old frame.
	_show_performers()
	_on_screens(screens.showing)
	screens.restore_visibility()

func film(video: Node3D, main_busy: bool) -> void:
	if _playing != main_busy:
		_playing = main_busy
		_show_performers()
		_surfaces.Returns.set_shader_parameter("wings_idle",main_busy)
		if not main_busy: light(HOUSE)
	if video:
		screens.sync(video,global_transform * Layout.wing(-1),global_transform * Layout.wing(1),Layout.WING_SIZE)
	elif screens.is_processing():
		screens.clear()

func light(srgb: Color, zones: Variant = null) -> void:
	_spill = srgb if _playing else HOUSE
	if _playing and zones is Basis:
		_zones = zones
	else:
		var fill := Vector3(_spill.r,_spill.g,_spill.b)
		_zones = Basis(fill,fill,fill)

func set_soft(enabled: bool) -> void:
	_soft = enabled

func advance(delta: float, wave: float, follow: float, fan: Color, chase: float, response: float) -> void:
	clock += delta
	if not _playing: _surfaces.Performers.set_shader_parameter("clock",clock)
	var drive := (.43 if _soft else .72) if _playing else (.63 if _soft else 1.1)
	var tint := Vector3(fan.r,fan.g,fan.b)
	var base := Vector3(_spill.r,_spill.g,_spill.b)
	# Flames and sparks add to the light already falling on the venue. The house
	# colour and the film samples stay untouched for the frame after the cue.
	show_fx.advance(delta,fan)
	var middle_glow := show_fx.glow(1)
	var side_glow := show_fx.glow(4)
	var fill := base+(middle_glow+side_glow)*.5
	var zones := Basis(_zones.x+side_glow,_zones.y+middle_glow,_zones.z+side_glow)
	for mat in _timed:
		mat.set_shader_parameter("clock",clock)
	if fan != _last_fan:
		_last_fan = fan
		for mat in _cue: mat.set_shader_parameter("fan",tint)
		_surfaces.Bodies.set_shader_parameter("fan",tint)
	if zones != _last_zones:
		_last_zones = zones
		for mat: ShaderMaterial in [_surfaces.Steel,_surfaces.Floor,_surfaces.Haze,_surfaces.Lamp,_surfaces.Glow]:
			mat.set_shader_parameter("film_zones",zones)
	if fill != _last_spill:
		_last_spill = fill
		for mat in _cue:
			if mat.shader != WAVE: mat.set_shader_parameter("spill",fill)
		_surfaces.Bodies.set_shader_parameter("spill",fill)
	if base != _last_base:
		# Stands in for the wing screens, which no stage effect may tint.
		_last_base = base
		_surfaces.Returns.set_shader_parameter("spill",base)
	if drive != _last_drive:
		_last_drive = drive
		for mat in _timed:
			if mat.shader == AIR or mat.shader == STOCK: mat.set_shader_parameter("drive",drive)
	if _last_chase != chase:
		_last_chase = chase
		for mat in _cue: mat.set_shader_parameter("chase",chase)
	if _last_follow != follow:
		_last_follow = follow
		for mat in _cue:
			if mat.shader != PANELS: mat.set_shader_parameter("follow",follow)
	if _last_stroke != wave:
		_last_stroke = wave
		_surfaces.Lights.set_shader_parameter("wave",wave)
		_surfaces.Sleeve.set_shader_parameter("wave",wave)
	# Ease between the two over a couple of seconds, so no arm jumps when a film starts.
	_watching = move_toward(_watching,1. if _playing else 0.,maxf(0.,delta)*.5)
	if _last_watching != _watching:
		_last_watching = _watching
		var loose := lerpf(IN_TIME,OVER_FILM,_watching)
		for mat: ShaderMaterial in [_surfaces.Lights,_surfaces.Sleeve,people.material,people.glow,middle.material,middle.glow]:
			mat.set_shader_parameter("loose",loose)
	var stick := lerpf(NEAR_STICK,NEAR_STICK_FILM,_watching)
	var near_light := 1. + .48*(1.-smoothstep(0.,.2,absf(chase-.02)))
	var lit := Color(fill.x,fill.y,fill.z)
	people.step(clock,wave,follow,fan*stick*near_light,lit)
	var mid_light := 1. + .56*(1.-smoothstep(0.,.17,absf(chase-.126)))
	middle.step(clock,wave,follow,fan*stick*mid_light,lit)
	cosmos.advance(delta,response,fan)
	desk.advance(delta,show_fx)

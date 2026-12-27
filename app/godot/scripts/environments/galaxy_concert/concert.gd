extends "res://scripts/environments/cinema_environment.gd"
## Only this small controller is prepared by LateStart. The stadium, actors, sky, display
## faces and their textures are held from a concert selection until it is left.
const Assets := preload("res://environments/galaxy_concert/assets.gd")
const VENUE := Assets.PATH
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const Lead := preload("res://scripts/environments/galaxy_concert/cheer.gd")
const Sticks := preload("res://scripts/environments/galaxy_concert/baton.gd")
const ID := "galaxy_concert"
const DEFAULT_COLOR := Color("37ecfa")

var low_end := false
var lead := Lead.new()
var sticks: Sticks
var fan := DEFAULT_COLOR
var lights := true
var wave_enabled := false
var volume := 25.
var sound_available := false
var film_playing := false
var _cancel := false
var _waiting_for_meshes := false
var _warming := false
var _load_start := 0
var _film := false
var debug_single := false
var debug_beat := false
var console_presses := {}
var console_hover := {}
var debug_cues := false
var _cue_time := 0.
var _cue_count := 0
var _spill := Color.BLACK
var _zones := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)

func _init() -> void:
	hall_id = ID
	saved_seat = "floor"

func _begin_loading() -> void:
	_load_start = Time.get_ticks_usec()
	error = ""
	_cancel = false
	_waiting_for_meshes = false
	loading = true
	# Read this bundle in order on the hall's own worker. In Godot 4.7.2,
	# a threaded task which first resolves venue.gd and its nested shaders
	# can retain RefCounted objects after the bundle itself is released.
	_thread = Thread.new()
	var result := _thread.start(_read_assets)
	if result != OK:
		_thread = null
		_fail(error_string(result))
		return
	set_process(true)

static func _read_assets() -> Resource:
	return ResourceLoader.load(VENUE, "Resource")

func _finish_loading() -> void:
	if _thread.is_alive(): return
	# Give the renderer a frame to drain the loader's mesh commands.
	if not _waiting_for_meshes and not _cancel:
		_waiting_for_meshes = true
		return
	var assets := _thread.wait_to_finish() as Assets
	_thread = null
	loading = false
	if _cancel and not selected:
		set_process(false)
		return
	if not assets or not assets.complete():
		_fail("Concert environment unavailable")
		return
	var loaded := Time.get_ticks_usec()
	_manifest = {"id":ID, "default_seat":"floor",
		"screen":{"position":[Layout.MAIN.x,Layout.MAIN.y,Layout.MAIN.z],"width":Layout.SIZE.x,"height":Layout.SIZE.y,"yaw":0.},
		"seats":[{"id":"floor","eye_position":[Layout.EYE.x,Layout.EYE.y,Layout.EYE.z],"yaw":0.}]}
	_movement = _prepare_movement(_manifest)
	_model = assets.factory.new()
	_model.name = "GalaxyConcert"
	_model.visible = false
	_model.setup(low_end,assets)
	sticks = Sticks.new()
	sticks.name = "LightSticks"
	_model.add_child(sticks)
	add_child(_model)
	# Use the same first-entry veil and driver cache as the other auditoriums.
	# The whole rig is still hidden until the pending selection is committed.
	ShaderWarmup.cover(_model,ID)
	_warming = ShaderWarmup.covering(_model)
	if OS.is_debug_build():
		DiagnosticLog.record("concert_load", {"read_ms":snappedf((loaded-_load_start)*.001,.1),
			"setup_ms":snappedf((Time.get_ticks_usec()-loaded)*.001,.1),"warm":_warming})
	is_ready = true
	_update_active()
	changed.emit()

func _fail(message: String) -> void:
	loading = false
	is_ready = false
	error = message
	_update_active()
	set_process(false)
	changed.emit()

func prepare() -> void:
	_cancel = false
	super.prepare()

func select(enabled: bool) -> void:
	if enabled: _cancel = false
	super.select(enabled)
	if not enabled and not selected: cancel_prepare()

func cancel_prepare() -> void:
	if selected: return
	_cancel = true
	_warming = false
	if _model:
		_model.film(null,false)
		cancel_console()
		debug_cues = false
		_release_hall()
		sticks = null
	debug_single = false
	debug_beat = false
	_film = false
	set_process(loading)

func _update_active() -> void:
	super._update_active()
	if not active and _model:
		_model.sound.silence()
		sound_available = false
		cancel_console()
		_model.show_fx.clear()
		debug_cues = false
		_model.film(null,false)
		_film = false
	set_process(loading or active)

func set_interaction(value: String) -> bool:
	# The stadium has one carefully sighted position. Never walk into the crowd.
	return value=="watch" and active

func _process(delta: float) -> void:
	if loading: _finish_loading()
	if not active: return
	if _warming and not ShaderWarmup.covering(_model):
		_warming = false
		_model.restore_after_warmup()
		_model.show_fx.clear()
	super._process(delta)
	var audible := sound_available and not tracking_paused and not _warming and _position_applied
	_model.sound.mix_scene(delta,volume if audible else 0.,film_playing,lead.rounds)
	var tint := fan if lights else Color.BLACK
	if debug_cues and OS.is_debug_build():
		_cue_time -= delta
		if _cue_time <= 0.:
			_cue_time += 6.
			for i in 4:
				if _model.show_fx.fire(i): _cue_count += 1
	_model.advance(delta,lead.wave,lead.follow,tint,lead.chase,lead.response)

func suspend() -> void:
	super.suspend()
	lead.reset()
	if sticks: sticks.clear()

# A press belongs to one hand and one key. Preserve the captured release
# even if the ray slips off the key, but never start a cue in that case.
func console_hit(ray: Variant) -> Dictionary:
	if not active or not _model or not _position_applied or _warming or tracking_paused or ray == null: return {}
	return _model.desk.hit(ray[0],ray[1])

func aim_console(hand: String, hit: Dictionary) -> void:
	var key: int = hit.get("index",-1)
	if key < 0: console_hover.erase(hand)
	else: console_hover[hand] = key
	if console_presses.has(hand) and console_presses[hand] != key: console_presses[hand] = -1
	if _model:
		_model.desk.set_hover(console_hover.get("right_hand",console_hover.get("left_hand",console_hover.get("desktop",-1))))

func cancel_console(hand := "") -> void:
	if hand.is_empty():
		console_hover.clear()
		console_presses.clear()
		if _model: _model.desk.set_hover(-1)
	else:
		console_presses.erase(hand)
		aim_console(hand,{})

func press_console(hand: String, hit: Dictionary) -> bool:
	if console_presses.has(hand): return true
	if hit.is_empty(): return false
	console_presses[hand] = hit.index
	aim_console(hand,hit)
	return true

func release_console(hand: String, hit: Dictionary) -> bool:
	var key: int = console_presses.get(hand,-1)
	console_presses.erase(hand)
	return key >= 0 and key == hit.get("index",-1) and _model.show_fx.fire(key)

func set_debug_cues(enable: bool) -> void:
	if not OS.is_debug_build() or not active: return
	debug_cues = enable
	_cue_time = 0.
	if not enable: _model.show_fx.clear()

func configure_cheering(color: String, follow_hand: bool, lit: bool) -> void:
	preview_color(color)
	lights = lit
	wave_enabled = follow_hand
	if not lights: suspend()

func preview_volume(value: float) -> void:
	volume = clampf(value,0.,100.) if is_finite(value) else 25.
	if _model and volume == 0.: _model.sound.silence()

func preview_color(value: String) -> void:
	fan = Color.from_string(value,DEFAULT_COLOR)
	fan.a = 1.

func follow_active() -> bool:
	# A diagnostic gesture is temporary and leaves the user's switch alone.
	return wave_enabled or (debug_beat and OS.is_debug_build())

func cheer(delta: float, left: Variant, right: Variant, blocked: bool) -> void:
	if not active or not sticks: return
	_model.set_soft(blocked)
	# The viewer holds a stick like everybody else whenever the arena is lit.
	# Leading only decides whether the crowd takes its strokes from that hand.
	var held := lights and not tracking_paused and not blocked and _position_applied
	if not held:
		sticks.clear()
		# Letting go drops the stroke at once, while the arms ease out of it
		# and a light wave already on its way finishes its round.
		lead.advance(delta)
		return
	sticks.color(fan)
	var eye := _camera.global_position
	var across := Sticks.horizontal(_camera.global_basis.x)
	if OS.is_debug_build() and debug_beat:
		# Synthetic *grip* input for unattended frame-cost tests. Drive the production
		# leader detector, cooldown, stick meshes and light sequence with a real pose.
		var t := fposmod(float(_model.clock),10.)
		var x := sin(t*TAU)
		var seat := Basis(across,Vector3.UP,across.cross(Vector3.UP))
		right = Transform3D(seat*Basis(Vector3.BACK,-.42*x),eye+seat*Vector3(.32+x*.126,-.17,-.48)) if t<7. else null
	var a := sticks.place(0,left,eye,across)
	var b := sticks.place(1,right,eye,across)
	if follow_active(): lead.advance(delta,a,b)
	else: lead.advance(delta)

func _apply_film_light() -> void:
	var mean: Color = (film_light[0]+film_light[1]*2.+film_light[2])*.25
	_spill = (mean*screen_light).linear_to_srgb()
	_spill.a = 1.
	# Reuse the cinema sampler. The three illuminated regions follow the actual
	# left, centre and right of the film, including crops and mirror mode.
	for i in 3:
		var sample: Color = (film_light[i]*screen_light).linear_to_srgb()
		_zones[i] = Vector3(sample.r,sample.g,sample.b)
	if _film and _model: _model.light(_spill,_zones)

func sync_movie(video: Node3D, occupied: bool) -> void:
	if not active: return
	_model.film(null if debug_single else video,occupied)
	if _film != occupied:
		_film = occupied
		if _film: _model.light(_spill,_zones)

func cosmos() -> Node3D:
	return _model.cosmos if _model else null

func _exit_tree() -> void:
	# CinemaEnvironment joins a started worker on exit, including cancellation.
	super._exit_tree()
	loading = false

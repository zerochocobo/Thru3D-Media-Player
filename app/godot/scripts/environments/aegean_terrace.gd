extends "res://scripts/environments/cinema_environment.gd"
## New Year's Eve on a terrace in Oia. One seat; the picture first hangs over the bay, clear of the church and
## the town, and from there goes wherever the viewer carries it.
## Only this small host is prepared by LateStart: the terrace itself is held from its selection until it is left.
const Assets := preload("res://environments/aegean_terrace/assets.gd")
const Sounds := preload("res://scripts/environments/aegean_terrace_sounds.gd")
const ID := "aegean_terrace"
const EYE := Vector3(0, 1.2, 0)
## The picture at 100%. At its usual size it is 37° wide and ends beside the domes. Of any size, it first
## stands on a line just above the gate and the lanterns, so that neither covers a part of it.
const SCREEN := Vector3(0, 2.984, -9.5)
const SIZE := Vector2(9.9, 5.56875)
const USUAL_SIZE := .65
## A bright film returns this much of its own light to the walls.
const FILM_GLOW := 1.

var low_end := false
var _cancel := false
var _waiting_for_meshes := false
var _warming := false
var _dark := false
var _load_start := 0
var _picture_at := Transform3D.IDENTITY
var _picture_size := Vector2.ZERO
var _picture_roll := 0.
var _sounds: Node3D
## "auto" lets the evening go while a film plays; "dusk" and "night" hold it.
var time_mode := "auto": set = set_time_mode
## The picture, and nothing else, lying on the pool.
var pool_reflection := true: set = set_pool_reflection
## 0 to 100, as in the settings, and whether anything else has the ears just now.
var volume := 0.
var sound_available := false

func _init() -> void:
	hall_id = ID
	saved_seat = "terrace"

func _begin_loading() -> void:
	_load_start = Time.get_ticks_usec()
	error = ""
	_cancel = false
	_waiting_for_meshes = false
	loading = true
	# On the scene's own worker, as the concert's: a nested script resolved by a threaded request
	# can stay behind after the bundle is released (Godot 4.7.2).
	_thread = Thread.new()
	var result := _thread.start(_read_assets)
	if result != OK:
		_thread = null
		_fail(error_string(result))
		return
	set_process(true)

func set_time_mode(value: String) -> void:
	time_mode = value
	_tell_evening()

func set_pool_reflection(value: bool) -> void:
	pool_reflection = value
	if _model: _model.mirror(value)

## Held at dusk the terrace stays as it is found, film or no film.
func _tell_evening() -> void:
	if not _model: return
	_model.darken = time_mode == "night" or (time_mode == "auto" and _dark)
	_model.hushed = _dark and time_mode != "dusk"
	_model.at_once = time_mode != "auto"

static func _read_assets() -> Resource:
	return ResourceLoader.load(Assets.PATH, "Resource")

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
		_fail("Background unavailable")
		return
	var loaded := Time.get_ticks_usec()
	_manifest = {"id": ID, "default_seat": "terrace",
		"screen": {"position": [SCREEN.x, SCREEN.y, SCREEN.z], "width": SIZE.x, "height": SIZE.y, "yaw": 0., "faces": EYE},
		"seats": [{"id": "terrace", "eye_position": [EYE.x, EYE.y, EYE.z], "yaw": 0.}]}
	_movement = _prepare_movement(_manifest)
	_model = assets.factory.new()
	_model.name = "AegeanTerrace"
	_model.visible = false
	_model.setup(low_end, assets)
	_picture_size = Vector2.ZERO
	_model.mirror(pool_reflection)
	_tell_evening()
	if time_mode == "night": _model.settle()
	add_child(_model)
	_sounds = Sounds.new(assets.sounds)
	_model.add_child(_sounds)
	ShaderWarmup.cover(_model, ID)
	_warming = ShaderWarmup.covering(_model)
	if OS.is_debug_build():
		DiagnosticLog.record("terrace_load", {"read_ms": snappedf((loaded - _load_start) * .001, .1),
			"setup_ms": snappedf((Time.get_ticks_usec() - loaded) * .001, .1), "warm": _warming})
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
	if _model: _release_hall()
	set_process(loading)

func _update_active() -> void:
	super._update_active()
	set_process(loading or active)

## One seat, with a parapet and a drop around it.
func set_interaction(value: String) -> bool:
	return value == "watch" and active

func _process(delta: float) -> void:
	if loading: _finish_loading()
	if not active: return
	if _warming and not ShaderWarmup.covering(_model): _warming = false
	super._process(delta)
	_tell_evening()
	_model.advance(delta)
	_sounds.mix(delta, volume * .01 if sound_available else 0.)

## The halls' lamp switch has nothing to do here: see time_mode.
func set_lighting(_mode: String, playing: bool) -> void:
	_dark = playing

func set_viewing_brightness(_value: String, _preview := false) -> void:
	pass

func _apply_film_light() -> void:
	if not _model: return
	_model.light(film_light[0], film_light[1], film_light[2], screen_light * FILM_GLOW)

func sync_movie(_video: Node3D, occupied: bool) -> void:
	if not active: return
	if _model.film(occupied) and occupied: _apply_film_light()

## The film as it stands in the scene, for what mirrors it and is lit by it.
func place_picture(pose: Transform3D, size: Vector2, roll := 0.) -> void:
	if not active or (pose == _picture_at and size == _picture_size and roll == _picture_roll): return
	_picture_at = pose
	_picture_size = size
	_picture_roll = roll
	# The pool shows the picture as bright as it is, however little of its light reaches the walls.
	_model.picture(pose.origin, Basis(pose.basis) * Basis(Vector3.FORWARD, deg_to_rad(roll)), size, clampf(USUAL_SIZE * USUAL_SIZE / maxf(film_share(), .01), .5, 8.))

## Whether the film's colours are wanted at all: on the walls or on the water.
func wants_film() -> bool:
	return screen_light > 0. or pool_reflection

## How much of the light baked for a picture filling SCREEN the one on show gives: by the room it takes
## in the view, and fading as it goes round to the side and behind, where no light was baked for it.
func film_share() -> float:
	var away := _picture_at.origin - EYE
	var out := Vector2(away.x, away.z).length()
	var near := absf(SCREEN.z) / maxf(away.length(), 3.)
	var ahead := smoothstep(-.2, .9, -away.z / maxf(out, .01))
	return clampf(_picture_size.x * _picture_size.y / (SIZE.x * SIZE.y) * near * near * lerpf(.12, 1., ahead), 0., 1.)

func _exit_tree() -> void:
	# CinemaEnvironment joins a started worker on exit, including cancellation.
	super._exit_tree()
	loading = false

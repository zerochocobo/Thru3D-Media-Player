extends Node3D
## Use local overrides so a dimmed cabin cannot tint the player, the attic, or another room.
const SECTION := "christmas_cabin"
# Bump for new shader variants shipped under the same player version.
const WARM_KEY := "christmas_cabin:v1"
const LIFT_MAX := .60
const CAROL := "res://environments/christmas_cabin/carol.ogg"
const STYLES := {"classic": Color.WHITE, "warm": Color(1.12, .88, .69), "cool": Color(.78, .93, 1.18)}
const PLAY_LEVELS := [1., .5, .25, .1]

var lift := 0.
var lift_goal := 0.
var style := "classic"
var dim := .25
var music_volume := 45.
var _fraction := 1.
var _level := -1.
var _materials := {}
var _track: AudioStreamPlayer
var _fade: Tween
var _music_gain := 0.

static func options(config: ConfigFile) -> Dictionary:
	var tone := str(config.get_value(SECTION, "style", "classic"))
	var level: Variant = config.get_value(SECTION, "play_dim", .25)
	return {"style": tone if STYLES.has(tone) else "classic",
		"play_dim": level if level in PLAY_LEVELS else .25,
		"seat_lift": _number(config, "seat_lift", 0., LIFT_MAX),
		"volume": _number(config, "volume", 45., 100.)}

static func _number(config: ConfigFile, key: String, fallback: float, upper: float) -> float:
	var v: Variant = config.get_value(SECTION, key, fallback)
	return clampf(float(v), 0., upper) if (v is int or v is float) and is_finite(float(v)) else fallback

func configure(config: ConfigFile, initial := false) -> void:
	var values := options(config)
	lift_goal = values.seat_lift
	if initial:
		lift = lift_goal
	style = values.style
	dim = values.play_dim
	music_volume = values.volume
	_level = -1.

func _ready() -> void:
	for node: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		for i in node.mesh.get_surface_count():
			var base := node.get_active_material(i)
			if base:
				node.set_surface_override_material(i, room_material(base))

func room_material(base: Material) -> Material:
	if not _materials.has(base):
		var local := base.duplicate() as Material
		_materials[base] = local
		if _level >= 0.:
			_light(base, local)
	return _materials[base]

func _light(base: Material, local: Material) -> void:
	var tint: Color = STYLES[style] * _level
	tint.a = 1.
	if local is BaseMaterial3D:
		local.albedo_color = base.albedo_color * tint
	elif local is ShaderMaterial:
		local.set_shader_parameter("room_tint", Vector3(tint.r, tint.g, tint.b))

func tick(delta: float, brightness: float, watching: bool) -> void:
	if lift != lift_goal:
		var old := lift
		lift = lift_goal if absf(lift - lift_goal) < .002 else lerpf(old, lift_goal, 1. - exp(-delta * 7.))
		position.y += old - lift
	_fraction = move_toward(_fraction, dim if watching else 1., delta * .85)
	var next := brightness * _fraction
	if is_equal_approx(_level, next):
		return
	_level = next
	for base in _materials:
		_light(base, _materials[base])

# Preserve the user's playlist. Give any other audio source priority and keep our
# place in the carol while the movie is open, including pauses and seeks.
func sync_music(can_play: bool, focused: bool) -> void:
	# Closing the player can signal an audio change after the cabin has left the tree.
	if not is_inside_tree(): return
	var gain := music_volume * .01 if can_play and focused and visible else 0.
	if not focused or not visible:
		if _track and not _track.stream_paused:
			if _fade: _fade.kill()
			_track.stream_paused = true
			_track.volume_linear = 0.
		_music_gain = 0.
		return
	if is_equal_approx(gain, _music_gain):
		return
	_music_gain = gain
	if not _track:
		if not ResourceLoader.exists(CAROL): return
		_track = AudioStreamPlayer.new()
		_track.name = "Carol"
		_track.stream = load(CAROL)
		_track.volume_linear = 0.
		add_child(_track)
		_track.play()
	if _fade: _fade.kill()
	_track.stream_paused = false
	_fade = create_tween()
	_fade.tween_property(_track, "volume_linear", gain, .85 if gain > 0. else .18)
	if gain <= 0.:
		_fade.tween_callback(func(): _track.stream_paused = true)

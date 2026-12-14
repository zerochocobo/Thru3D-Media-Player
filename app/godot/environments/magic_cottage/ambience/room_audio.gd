extends Node3D
## Mono room-local emitters, as in spell_audio.gd. The camera/listener supplies
## the ears, including when the whole room has been recentered in XR.
const PATH := "res://environments/magic_cottage/ambience/%s.ogg"
const SEAT := Vector3(0, 1.15, 1.82)
const HEARTH := Vector3(-4.36, .89, -2.62)
# Keep aligned with keepsakes.gd. Seat lift only changes the Y coordinate.
const TRAY := Transform3D(Basis(Vector3.UP, 1.09), Vector3(-.585, .705, 1.515))
const STRINGS := [-5, -3, 0, 2, 3, 7, 9]
const CRYSTALS := [-4, 0, 3]

# Two uncorrelated continuous sources, occasional details and close-up gestures.
const ROOMS := {
	"scholar_studio": [["river", Vector3(3,.1,-5)], ["garden", Vector3(-5,2,1)],
		["swallow","drip"], ["ink","feed"]],
	"snow_cabin": [["coals", HEARTH], ["alpine", Vector3(4,3,-4)],
		["spark","groan"], ["log","coffee"]],
	"tea_house": [["rain", Vector3(3,3,-3)], ["garden", Vector3(-4,1,-5)],
		["drip","swallow"], ["tea","chime"]],
	"tree_house": [["leaves", Vector3(-4,5,1)], ["reeds", Vector3(5,3,-4)],
		["twig","swallow","groan"], ["bird"]],
	"crystal_cave": [["grotto", Vector3(-2,.2,-8)], ["deep", Vector3(5,1,1)],
		["drip","bubbles"], ["crystal"]],
	"deep_sea": [["deep", Vector3(-3,3,-5)], ["vent", Vector3(4,2,4)],
		["bubbles","groan"], ["tap"]],
	"desert_tent": [["sand", Vector3(4,1,-4)], ["silk", Vector3(-3,2,3)],
		["cloth","spark"], ["lantern","coal"]],
	"sun_temple": [["river", Vector3(-2,0,-7)], ["reeds", Vector3(5,1,1)],
		["swallow","cloth"], ["harp"]],
	"captains_cabin": [["wake", Vector3(3,0,-5)], ["halyard", Vector3(-4,4,1)],
		["groan","cloth"], ["wheel"]],
	"starship": [["drive", Vector3(3,0,-5)], ["vent", Vector3(-4,3,4)],
		["relay","groan"], ["chart","shade"]],
	"city_loft": [["traffic", Vector3(3,-2,-6)], ["vent", Vector3(-3,3,4)],
		["relay","cloth"], ["record"]],
}

enum { MAIN, SECOND, PASS, DETAIL, HAND, HAND_2, HAND_3, DISC }
var volume := .60
var _id := ""
var _voices: Array[AudioStreamPlayer3D] = []
var _clips := {}
var _rng := RandomNumberGenerator.new()
var _enabled := false
var _master := 0.
var _event_pending := false
var _detail_in := 0.
var _hand := HAND
var _log_voice := -1
var _log_start := Vector3.ZERO
var _log_time := 0.
var _spinning := false
var _record_gain := 0.
var _record_time := 0.
var _rain := false
const TAKES := ["coffee","tea","tap","log","wheel","coal"]
const IMPACT := {"tea_house":"tile","scholar_studio":"tile","city_loft":"pane","tree_house":"canvas","captains_cabin":"canvas"}
var _take := {}
var _detail_gain := .29
var _visit_gain := 1.


func setup(id: String) -> void:
	quiet()
	for source in _voices:
		source.free()
	_voices.clear()
	_clips.clear()
	_id = id
	_take.clear()
	_hand = HAND
	# The third overlapping note is needed by instruments only. Reuse it
	# for weather where the window opens on a rainy landscape.
	_rain = id in ["scholar_studio","tree_house","city_loft","captains_cabin"]
	_spinning = false
	_record_time = 0.
	if not ROOMS.has(_id): return
	_detail_in = _rng.randf_range(9., 19.)
	var profile: Array = ROOMS[_id]
	for i in (DISC + 1 if _id == "city_loft" else DISC):
		var player := AudioStreamPlayer3D.new()
		player.volume_db = -80.
		player.max_polyphony = 1
		player.attenuation_filter_cutoff_hz = 8600.
		player.attenuation_filter_db = -4.
		player.panning_strength = .73 if i <= SECOND else .96
		if i == PASS:
			# Distances of distant scenery are artistic. Preserve direction and
			# follow the event's own amplitude envelope even far past the window.
			player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		add_child(player)
		_voices.append(player)
		if i <= SECOND:
			var layer: Array = profile[i]
			player.stream = _stream(layer[0], true)
			_place(player, layer[1])
		elif i == PASS:
			player.stream = _stream("event_" + _id)
		elif i == DISC:
			player.stream = _stream("record", true)
		elif _rain and i == HAND_3:
			player.stream = _stream("rain",true)
			_place(player,Vector3(-1.42,3.,-5.8))
	for key: String in profile[2]:
		_stream(key)
	for key: String in profile[3]:
		_stream(key)
		if key in TAKES:
			_stream(key+"_1")
			_stream(key+"_2")
	if IMPACT.has(id): _stream(IMPACT[id])


func _stream(key: String, loop := false) -> AudioStreamOggVorbis:
	if not _clips.has(key):
		var clip := load(PATH % key) as AudioStreamOggVorbis
		# Keep the imported resource immutable while sharing the packets.
		if clip.loop != loop:
			clip = clip.duplicate() as AudioStreamOggVorbis
			clip.loop = loop
		_clips[key] = clip
	return _clips[key]


func _place(player: AudioStreamPlayer3D, at: Vector3) -> void:
	player.position = at
	player.unit_size = maxf(.64, SEAT.distance_to(at))


func _gain(player: AudioStreamPlayer3D, amount: float) -> void:
	var db := linear_to_db(maxf(_master * amount, .0001))
	if absf(player.volume_db - db) < .04: return
	player.volume_db = db
	# Leaning right into a source must still respect the user's volume.
	player.max_db = db + 2.


func quiet() -> void:
	if _voices.size() > DISC and _voices[DISC].playing:
		_record_time = _voices[DISC].get_playback_position() if _spinning else 0.
	for player in _voices:
		player.stop()
	_enabled = false
	_event_pending = false
	_log_voice = -1
	_record_gain = 0.
	_master = 0.


func hint(night: float) -> void:
	if not _enabled or _spinning or _voices[DETAIL].playing: return
	_detail(night,0.,.115)
	_detail_in = maxf(_detail_in,7.)

func event(alternate := "") -> void:
	# Trigger on the next tick, once we have the first position. Never play
	# an old event on returning from a film.
	_event_pending = not _voices.is_empty()
	if not _event_pending: return
	var key := "event_"+_id
	_visit_gain = 1.
	if alternate not in ["","calf","fawn","cone"]:
		# A flyby, stag or whale call would be incongruous under a light effect.
		var pool: Array = ROOMS[_id][2]
		key = str(pool[0] if alternate in ["robin","boat","manta","spout","moths","station","fireworks"] else pool[-1])
		if alternate in ["shafts","galaxy","rainbow","aurora","sunrise","halo","windows","flies"]:
			_event_pending = false
			return
		if alternate=="robin": key = "swallow"
		if alternate=="petal": key = "drip"
		if alternate=="resonance": key = "crystal"
		_visit_gain = .42
	_voices[PASS].stream = _clips[key]


func action(key: String, at: Vector3) -> void:
	if _voices.is_empty(): return
	if key == "stop_record":
		_spinning = false
		_record_time = 0.
		return
	if key not in ROOMS[_id][3]: return
	if key == "record":
		_place(_voices[DISC], at)
		_spinning = true
		return
	if not _enabled: return
	# One brush and one feeding dish. Restarting the demonstration must
	# not leave a second set of strokes playing on another voice.
	if key == "ink": _hand = HAND
	elif key == "feed": _hand = HAND_2
	# Three short overlapping releases allow a finger to sweep the lyre.
	var player := _voices[_hand]
	if _log_voice == _hand: _log_voice = -1
	player.stop()
	var take := int(_take.get(key,0))
	player.stream = _clips[key if take==0 else key+"_"+str(take)]
	if key in TAKES: _take[key] = (take+_rng.randi_range(1,2))%3
	_place(player, at)
	var pitch := _rng.randf_range(.965, 1.035)
	if key == "log":
		_log_start = at
		_log_voice = _hand
		_log_time = 0.
		pitch = 1.
	elif key == "harp" or key == "crystal":
		var x := (TRAY.affine_inverse() * at).x
		var semitones: int = STRINGS[clampi(roundi(x/.031)+3, 0, 6)] if key == "harp" else CRYSTALS[clampi(roundi(x/.138)+1, 0, 2)]
		pitch = pow(2., semitones / 12.)
	elif key == "chime" or key == "chart" or key == "ink":
		pitch = 1.
	player.pitch_scale = pitch
	_gain(player, .65)
	player.play()
	_hand = HAND if _hand == (HAND_2 if _rain else HAND_3) else _hand + 1
	_detail_in = maxf(_detail_in, 6.)


func _detail(night: float, weather: float, amount := .29) -> void:
	var key: String = ROOMS[_id][2][_rng.randi() % ROOMS[_id][2].size()]
	_detail_gain = amount
	if weather>.55 and IMPACT.has(_id):
		key = IMPACT[_id]
	if key == "swallow" and night > .58: return
	var player := _voices[DETAIL]
	var at := Vector3(_rng.randf_range(-5.,5.), _rng.randf_range(.6,4.), _rng.randf_range(-6.,-3.))
	match key:
		"spark": at = HEARTH if _id == "snow_cabin" else Vector3(-3,.4,.3)
		"relay": at = Vector3(-3,1.,3.)
		"swallow": at.y = 4.
		"cloth": at.z = 3.
		"drip": at.y = .13
		"groan": at.y = 3.7
		"tile","canvas": at = Vector3(at.x,3.3,-2.17)
		"pane": at = Vector3(4.65,1.99,-3.6)
	player.stream = _clips[key]
	_place(player, at)
	player.pitch_scale = _rng.randf_range(.84, 1.16)
	_gain(player, _detail_gain)
	player.play()


func _record(delta: float) -> void:
	var player := _voices[DISC]
	_record_gain = move_toward(_record_gain, 1. if _spinning else 0., delta * (2.7 if _spinning else 6.))
	if _record_gain <= 0.:
		if player.playing: player.stop()
		return
	_gain(player, _record_gain * .86)
	if not player.playing: player.play(_record_time)


func tick(delta: float, enabled: bool, weather: float, night: float, focus: Vector3, strength: float) -> void:
	if _voices.is_empty(): return
	_enabled = enabled and volume > .0001
	if not _enabled:
		_event_pending = false
		if _master == 0.: return
	_master = move_toward(_master, clampf(volume,0.,1.) if _enabled else 0., delta * (1.5 if _enabled else 8.))
	if _master == 0.:
		quiet()
		return
	var passage := _voices[PASS]
	if _voices.size() > DISC: _record(delta)
	var bed := (1. - .54 * _record_gain) * (1. - .21 * strength)
	var main := .39 + .18 * weather - .06 * night
	var side := .28 + .11 * weather + .11 * night
	if _id == "tea_house":
		main = .72 * weather * (1. - strength * .94)
	elif _id == "snow_cabin":
		main = .45 + .09 * night
		side = .24 + .32 * weather
	elif _id == "city_loft":
		main *= 1. - .24 * night
	_gain(_voices[MAIN], bed * main)
	_gain(_voices[SECOND], bed * side)
	for i in 2:
		var player := _voices[i]
		if not player.playing: player.play(_rng.randf() * player.stream.get_length())
	if _event_pending or passage.playing:
		passage.position = focus
		_gain(passage, _visit_gain * (.39 + .31 * strength) * (1. - .51 * _record_gain))
		if _event_pending:
			passage.play()
			_event_pending = false
	if _log_voice >= 0:
		_log_time += delta
		var f := smoothstep(0., .84, _log_time)
		_place(_voices[_log_voice], _log_start.lerp(HEARTH, f) + Vector3.UP * (2.45*f*(1.-f)))
		if f >= 1.: _log_voice = -1
	if _rain:
		var rain := _voices[HAND_3]
		if weather <= .42:
			if rain.playing: rain.stop()
		else:
			_gain(rain,.43*bed*smoothstep(.42,.94,weather))
			if not rain.playing: rain.play(_rng.randf()*rain.stream.get_length())
	for i in range(HAND, HAND_3 if _rain else HAND_3 + 1):
		if _voices[i].playing: _gain(_voices[i], .65)
	if _voices[DETAIL].playing: _gain(_voices[DETAIL], _detail_gain)
	if not _enabled: return
	_detail_in -= delta
	if _detail_in <= 0.:
		_detail_in = _rng.randf_range(17., 39.)
		if not passage.playing and not _spinning and strength < .04:
			_detail(night,weather)

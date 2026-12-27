extends Node3D
## One diffuse stereo bed. A single reaction covers both a wave and the
## laser finale. The three physical cues have their own timed sound tails.
## Those come from the stage and arrive as late as sound takes to cross the pit.
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const FILM_GAIN := .35
const STAGE := Vector3(0.,1.,4.)
const SOUND_SPEED := 343.
# Near silence at the head of each recording. It is part of the travel time.
const LEAD := [.05,.17,.16]
const OVATION := 3
# Straight ahead, the panner gives each ear 1/sqrt(2). Keep the level of the bed.
const CENTRE_GAIN := 1.41421
var bed: AudioStreamPlayer
var effects: Array[Node] = []
var _due := PackedFloat64Array([-1.,-1.,-1.])
var level := 0.
var _last_wave := 0
var _enabled := false

func _init(crowd: AudioStreamOggVorbis, cues: Array[AudioStreamOggVorbis]) -> void:
	crowd.loop = true
	bed = _track(crowd,"Stands")
	for clip in cues:
		var label := clip.resource_path.get_file().get_basename()
		effects.append(_track(clip,label) if effects.size() == OVATION else _stage_track(clip,label))

func _track(clip: AudioStream, label: String) -> AudioStreamPlayer:
	var track := AudioStreamPlayer.new()
	track.name = label
	track.stream = clip
	track.volume_linear = 0.
	add_child(track)
	return track

func _stage_track(clip: AudioStream, label: String) -> AudioStreamPlayer3D:
	var track := AudioStreamPlayer3D.new()
	track.name = label
	track.stream = clip
	track.position = STAGE
	track.volume_linear = 0.
	# Only the direction is wanted. The slider sets the level, and the built-in
	# distance filter would also dull the sound as the slider goes down.
	track.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	track.attenuation_filter_db = 0.
	track.max_db = linear_to_db(CENTRE_GAIN)
	track.panning_strength = 1.3
	add_child(track)
	return track

func silence() -> void:
	if not _enabled: return
	_enabled = false
	level = 0.
	bed.stop()
	_due.fill(-1.)
	for effect in effects: effect.stop()

func mix_scene(delta: float, volume: float, film: bool, waves: int) -> void:
	var applaud := waves > _last_wave
	_last_wave = waves
	if volume <= 0.:
		silence()
		return
	var target := volume * .01 * (FILM_GAIN if film else 1.)
	var changed := not _enabled or not is_equal_approx(level,target)
	_enabled = true
	if changed:
		# A short attack on ducking and a gentler return on pause.
		var rate := 16. if level > target else 4.5
		level = lerpf(level,target,1.-exp(-rate*delta))
		if absf(level-target) < .0001: level = target
		bed.volume_linear = level
		for i in effects.size(): effects[i].volume_linear = level*(1. if i == OVATION else CENTRE_GAIN)
	if not bed.playing: bed.play()
	for i in _due.size():
		if _due[i] < 0.: continue
		_due[i] -= maxf(0.,delta)
		if _due[i] <= 0.:
			_due[i] = -1.
			_start(i)
	if applaud: play_cue(OVATION)

func play_cue(index: int) -> void:
	if not _enabled or index < 0 or index >= effects.size(): return
	var wait: float = 0. if index == OVATION else STAGE.distance_to(Layout.EYE)/SOUND_SPEED-LEAD[index]
	if wait <= 0.: _start(index)
	elif _due[index] < 0.: _due[index] = wait

func _start(index: int) -> void:
	if not effects[index].playing: effects[index].play()

extends Node3D
## What the evening sounds like from the terrace: the sea far below, all round, and people playing
## somewhere beyond the church. Both rest while something else is to be heard, and go on from there.
## Baked by tools/aegean_terrace/sounds.py.
const BEYOND := Vector3(34., -3., -28.)
const RISE := 2.5
const FALL := .6
var level := 0.
var _begun := false
var _sea: AudioStreamPlayer
var _music: AudioStreamPlayer3D

func _init(clips: Dictionary[StringName, AudioStream]) -> void:
	name = "Sounds"
	_sea = AudioStreamPlayer.new()
	_sea.name = "Sea"
	_sea.stream = clips[&"sea"]
	add_child(_sea)
	_music = AudioStreamPlayer3D.new()
	_music.name = "Music"
	_music.stream = clips[&"music"]
	_music.position = BEYOND
	# Only the direction is wanted; the recording is already as far away as it should be.
	_music.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	_music.attenuation_filter_db = 0.
	_music.panning_strength = .8
	_music.max_db = 3.
	add_child(_music)

func mix(delta: float, wanted: float) -> void:
	var next := move_toward(level, wanted, delta / (RISE if wanted > level else FALL))
	if next == level: return
	level = next
	for track: Node in [_sea, _music]:
		track.volume_linear = level
		# They loop: once begun they are only held, for a held track does not count as playing.
		if not _begun: track.play()
		track.stream_paused = level <= 0.
	_begun = true

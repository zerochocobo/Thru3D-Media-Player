extends "res://scripts/reverse_playback.gd"
## Playing backwards on this PC. The film's stream opens the file once more for it (app/pcvr/native/pcvr_reverse.h) and
## publishes those pictures, each with its own time, while the film's own player stands still.

## What the shared script asks of the headset's plugin.
class Film extends RefCounted:
	var video: Node

	func _init(owner: Node) -> void:
		video = owner

	func stream() -> Object:
		if not is_instance_valid(video) or not video._has_desktop_video(): return null
		var found: Object = video._desktop_player.stream
		return found if found.has_method("reverse") else null

	func mpv_reverse(_session: int, command: int, value: int, playing: bool) -> bool:
		var found := stream()
		return found != null and found.reverse(command, value, playing)

	func mpv_reverse_state(_session: int) -> PackedInt32Array:
		var found := stream()
		return found.reverse_state() if found != null else PackedInt32Array()

func _effects() -> bool:
	return super() or video.read_aloud.session > 0

func start(while_held := false) -> bool:
	if not super(while_held): return false
	video.pc_backwards()
	return true

## The film as it stood when it was left is what the player reports; what is on show is here.
func correct() -> void:
	if not active: return
	_show()
	video.media.state = "playing" if playing else "paused"
	amend(video.media.playback)

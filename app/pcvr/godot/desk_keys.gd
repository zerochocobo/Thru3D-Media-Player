extends "res://scripts/external_input.gd"
## This PC's own keyboard and mouse. Gamepads stay out: streaming software can present the headset's
## controllers as one, and every press would arrive twice.
const DEVICE := -30
## Windows names the media key itself, so it does not come around through Android.
const NAMED := {"android:85": "key:%d" % KEY_MEDIAPLAY}

func _init() -> void:
	devices[DEVICE] = {"keyboard": true, "gamepad": false, "mouse": true}

func sources(slot: String) -> Array:
	return super(slot).map(func(source): return NAMED.get(source, source)).filter(func(source):
		return source.get_slice(":", 0) in ["key", "mouse", "wheel"])

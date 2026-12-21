extends "res://scripts/modern_ui/player.gd"
## Use the normal bar, limiting actions to what the flat decoder can perform.
signal command(action: String, position: int)
const RETURN := 990743
var data := {}

func _ready() -> void:
	super()
	set_process(false)
	state_provider = func(): return data.duplicate()

func sync(value: Dictionary) -> void:
	var redraw: bool = data.is_empty() or value.playing != data.playing or value.muted != data.muted \
		or value.failed != data.failed or value.duration_ms != data.duration_ms
	data = value
	data.merge({"has_video": true, "audio_available": true, "volume": 0 if data.muted else 100,
		"error": "decode" if data.failed else "", "playback_state": "playing" if data.playing else "paused"})
	if redraw:
		if data.failed: visible = true
		refresh()
	elif visible:
		_state = data.duplicate()
		_refresh_progress()

func _place_device_status(_centre: Vector2) -> void:
	pass

func _draw_bar_shortcuts(_show_bookmarks: bool) -> void:
	_button(RETURN, I18n.t("Back to theater"), Vector2(-0.31, 0.215), Vector2(0.204, 0.078), true, "", true)
	_fit_caption(_buttons.back(), 19)

func _finish_surface_layout() -> void:
	for item in _buttons:
		if item.target not in [RETURN, 102, 109, SEEK] or (data.failed and item.target != RETURN):
			item.node.visible = item.target == ERROR_OPEN
			item.enabled = false
	super._finish_surface_layout()

func select_control(target: int, x: float) -> void:
	match target:
		RETURN: command.emit("return", 0)
		102: command.emit("play", 0)
		109: command.emit("mute", 0)
		SEEK:
			var fraction := clampf(x / BAR_SEEK + 0.5, 0, 1)
			command.emit("seek", int(fraction * float(data.duration_ms)))

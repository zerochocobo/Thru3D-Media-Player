extends Timer
## The hands are part of the VHS prop batch. Tick only while the room is
## presented, even if playback or the seated tracking loop has stopped.
var clock_provider: Callable = Time.get_time_dict_from_system
var _props: ShaderMaterial

func _init(props: ShaderMaterial) -> void:
	name = "WallClock"
	_props = props
	one_shot = true
	ignore_time_scale = true
	timeout.connect(sync)

func _ready() -> void:
	get_parent().visibility_changed.connect(sync)
	sync()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_UNPAUSED] and is_node_ready():
		sync()

func sync() -> void:
	if not get_parent().is_visible_in_tree():
		stop()
		return
	# Aim at the next whole second, without accumulating missed ticks or
	# deriving local time from UTC (the headset may change time zones).
	var delay := 1.0 - fposmod(Time.get_unix_time_from_system(), 1.0)
	var now: Dictionary = clock_provider.call()
	var minutes := float(now.minute) + float(now.second) / 60.0
	_props.set_shader_parameter("hour_hand", _axis((int(now.hour) % 12 + minutes / 60.0) / 12.0))
	_props.set_shader_parameter("minute_hand", _axis(minutes / 60.0))
	_props.set_shader_parameter("second_hand", _axis(float(now.second) / 60.0))
	start(maxf(delay, .01))

static func _axis(turn: float) -> Vector2:
	return Vector2(sin(turn * TAU), cos(turn * TAU))

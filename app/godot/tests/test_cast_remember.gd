extends SceneTree
## Cast reception left on is on again after a restart; left off, or never touched, it stays off.
const Receiver := preload("res://tests/test_cast_receiver.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Session := preload("res://scripts/cast_session.gd")
const PATH := "user://test_cast_remember.cfg"
var checks := 0
var failures: Array[String] = []

class Bridge extends Receiver.Bridge:
	var switched: Array = []
	var accepts := true
	var network := true
	func dlna_receiver_enable(value: bool) -> bool:
		switched.append(value); enabled = value and accepts
		return accepts or not value
	func dlna_receiver_poll() -> String:
		var result: Dictionary = JSON.parse_string(super.dlna_receiver_poll())
		result.running = enabled and network
		result.error = "" if network else "DLNA receiver unavailable"
		return JSON.stringify(result)

class Owner extends Receiver.Owner:
	var settings := ConfigFile.new()
	var settings_path := PATH
	var focused := true
	func _input_focused() -> bool: return focused

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

## A fresh application on the settings the last one left behind.
func start(bridge: Bridge) -> Array:
	var video := Video.new(); root.add_child(video); video.platform = bridge; video.set_process(false)
	video.history_enabled = false
	var owner := Owner.new(); owner.video = video; owner.player_menu = owner.video_menu
	owner.settings.load(PATH)
	var session := Session.new(); session.bind(owner, bridge)
	return [session, owner]

func stop(app: Array) -> void:
	app[0].close()
	app[1].video.queue_free(); app[1].dispose()

func tick(session: RefCounted, due: bool = true) -> void:
	if due and session._restore_at > 0: session._restore_at = 1
	session._next_poll = 0; session.tick()

func saved() -> Variant:
	var file := ConfigFile.new(); file.load(PATH)
	return file.get_value("casting", "receive", "unset")

func run() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	var bridge := Bridge.new()
	var app := start(bridge)
	tick(app[0])
	check(bridge.switched.is_empty() and not app[0].enabled and str(saved()) == "unset", "A new installation receives nothing until it is asked to")
	app[0].command("toggle")
	check(app[0].enabled and saved() == true, "Turning it on is remembered")
	stop(app)
	check(saved() == true and bridge.switched.back() == false, "Closing the app stops receiving without forgetting the choice")

	bridge = Bridge.new(); app = start(bridge)
	tick(app[0], false)
	check(bridge.switched.is_empty(), "The first moments of a start are left alone")
	app[1].focused = false; tick(app[0])
	check(bridge.switched.is_empty(), "Nothing opens before the app is in front")
	app[1].focused = true; tick(app[0])
	check(bridge.switched == [true] and app[0].enabled and app[0].snapshot().enabled, "The next start receives again by itself")
	tick(app[0]); tick(app[0])
	check(bridge.switched == [true] and app[0]._restore_left == 0, "Once is enough")
	bridge.send(1); tick(app[0])
	check(app[0].token == 1, "A sender reaches it like after a press")
	app[0].finish(); app[0].command("toggle")
	check(not app[0].enabled and saved() == false, "Turning it off is remembered")
	stop(app)

	bridge = Bridge.new(); app = start(bridge); tick(app[0])
	check(bridge.switched.is_empty() and not app[0].enabled, "Left off, it stays off")
	app[0].command("toggle"); stop(app)

	# No Wi-Fi yet: the receiver reports it and is started again until the network is there.
	bridge = Bridge.new(); bridge.network = false; app = start(bridge)
	tick(app[0])
	check(bridge.switched == [true] and app[0]._restore_at > Time.get_ticks_msec() + 5000, "Without a network it waits before trying again")
	tick(app[0], false)
	check(bridge.switched == [true], "It does not try on every frame")
	bridge.network = true; tick(app[0]); tick(app[0])
	check(bridge.switched == [true, true] and app[0].enabled and app[0]._restore_at == 0 and app[0]._restore_left == 0, "It comes up with the network and stops trying")
	stop(app)

	bridge = Bridge.new(); bridge.network = false; app = start(bridge)
	for step in 30: tick(app[0])
	check(bridge.switched.size() == Session.RESTORE_TRIES, "It gives up in the end: %d tries" % bridge.switched.size())
	stop(app)

	# A mirror that already runs is never restarted under the viewer.
	bridge = Bridge.new(); bridge.network = false; app = start(bridge); tick(app[0])
	var mirror := Receiver.MirrorState.new(); mirror.status = {"active": 4}; app[1].airplay_session = mirror
	for step in 3: tick(app[0])
	check(bridge.switched == [true], "An open mirror is left alone")
	app[1].airplay_session = null; mirror.free(); stop(app)

	bridge = Bridge.new(); bridge.accepts = false; app = start(bridge); tick(app[0])
	check(not app[0].enabled and saved() == true, "A start that fails does not erase the choice")
	app[0].command("toggle")
	check(app[0]._restore_at == 0 and app[0]._restore_left == 0, "A press takes over from the automatic start")
	stop(app)

	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	await process_frame; await process_frame
	for failure in failures: push_error(failure)
	print("Remembered cast reception: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

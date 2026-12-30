extends SceneTree
## launch.gd on QIYU, which gets no logo: the player is ready before the engine's first frame. That frame
## starts the XR session, after which Godot refuses layer providers (no web pages) and the head pose the
## player places itself from is seconds old.
const Launch := preload("res://scripts/launch.gd")
const LogoLayer := preload("res://scripts/logo_layer.gd")
var failures: Array[String] = []
var checks := 0

## The engine polls every interface at the start of a frame, before nodes and deferred calls.
class Session extends XRInterfaceExtension:
	var started := false
	func _is_initialized() -> bool: return true
	func _get_capabilities() -> int: return 0
	func _process() -> void: started = true

class Straight extends Launch:
	var session: Session
	var seen := {}
	func _shows_in_headset() -> bool: return false
	func _ready() -> void:
		child_entered_tree.connect(_player_came)
		super()
	func _player_came(player: Node) -> void:
		seen = {"player": player.scene_file_path, "started": session.started}

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("FAIL: " + label)

func _initialize() -> void:
	var session := Session.new()
	XRServer.add_interface(session)
	var launch := Straight.new()
	launch.session = session
	root.add_child(launch)
	_run.call_deferred(launch, session)

func _run(launch: Straight, session: Session) -> void:
	var seen := launch.seen.duplicate()
	check(session.started, "the first frame has started the session by now")
	check(seen.get("player", "") == Launch.PLAYER, "the player came straight away")
	check(seen.get("started", true) == false, "before the session started")
	var player: Node = launch.get_child(0) if launch.get_child_count() == 1 else null
	check(player != null and player.is_node_ready(), "the player is ready")
	check(not launch._loading, "nothing is loaded a second time")
	var logo: Node = player.find_child("StartupLogo", true, false) if player else null
	check(not LogoLayer.wanted and logo != null and logo.layers == 1 and player.find_child("LogoLayer", true, false) == null, "the logo is drawn in the eye buffers, as before")
	for frame in 5: await process_frame
	check(is_instance_valid(launch) and launch.is_inside_tree() and launch.get_child_count() == 1, "the launch node stays around its one player")
	check(is_instance_valid(player) and player.video != null and player.video.get_parent() == player, "the player runs with its video")
	print("LAUNCH_STRAIGHT ", checks, " checks, ", failures.size(), " failures")
	XRServer.remove_interface(session)
	for node in root.get_children(): node.queue_free()
	await process_frame
	await process_frame
	quit(1 if failures else 0)

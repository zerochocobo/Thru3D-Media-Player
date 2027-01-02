extends Node3D
## The first scene: puts the logo and a progress bar in front of the viewer, then loads the player.
## Compiling the player's scripts takes about ten seconds on a headset. As the first scene the player
## left the headset black meanwhile; Meta (VRC.Quest.Performance.3) wants a head-tracked picture or a
## loading sign within 4 seconds of launch and PICO (PXRC-Performance-R3004) one within 5.
## Every script preloaded here delays that first picture: keep the list short.
const MainLogo := preload("res://scripts/main_logo.gd")
const LogoLayer := preload("res://scripts/logo_layer.gd")
const LaunchProgress := preload("res://scripts/launch_progress.gd")
const I18n := preload("res://scripts/i18n.gd")
const Display := preload("res://scripts/xr_display.gd")
const Quality := preload("res://scripts/display_quality.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const LayerProviders := preload("res://scripts/layer_providers.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")

const PLAYER := "res://scenes/main.tscn"
const SETTINGS_PATH := "user://player_settings.cfg"
const DISTANCE := 1.8
## The logo stays put in the room and comes back in front once the viewer has turned away from it.
const FOLLOW_DEGREES := 35.0
const FOLLOW_SECONDS := 0.4

## Seconds the viewer has already looked at the logo; the player's own startup logo takes them off.
static var presented := 0.0

var display := Display.new()
var camera: XRCamera3D
var board: Node3D
var progress: LaunchProgress
var _placed := false
var _following := false
var _loading := false
var _frames := 0

func _ready() -> void:
	if not _shows_in_headset():
		_enter_now()
		return
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	add_child(world)
	# Black like the room around the system launch picture that this scene takes over from.
	display.set_scenery(null, 0.0, null, Color.BLACK)
	var origin := XROrigin3D.new()
	add_child(origin)
	camera = XRCamera3D.new()
	origin.add_child(camera)
	board = Node3D.new()
	board.position = Vector3(0, 1.6, -DISTANCE)
	add_child(board)
	var logo := MainLogo.new()
	board.add_child(logo)
	var settings := ConfigFile.new()
	settings.load(SETTINGS_PATH)
	I18n.use(str(settings.get_value("ui", "language", "auto")))
	LaunchProgress.restart()
	LaunchProgress.enter(LaunchProgress.PROGRAM)
	progress = LaunchProgress.new()
	board.add_child(progress)
	if not _is_preview():
		var low_end := Quality.gpu_tier(RenderingServer.get_video_adapter_name()) == Quality.GpuTier.ADRENO_BELOW_700
		# The eye buffers are built once: the player must find the size and MSAA it asks for.
		Quality.prepare_eyes(display, settings, low_end)
		LayerProviders.register(OpenXRAPIExtension.new())
		display.performance_demand = true
		if not display.configure(get_viewport(), world.environment, XRServer.find_interface("OpenXR"), false):
			_enter.call_deferred(null)
			return
		LogoLayer.wanted = true
		LogoLayer.over(logo, origin, MainLogo.TEXTURE)
		progress.sharpen(origin)
	else:
		camera.position.y = 1.6
		display.configure(get_viewport(), world.environment, null, true)
	_loading = ResourceLoader.load_threaded_request(PLAYER) == OK
	if not _loading: _enter.call_deferred(null)

func _process(delta: float) -> void:
	if progress:
		LaunchProgress.advance(delta)
		_frames += 1
		# The first picture does not wait for the system font.
		if _frames > 2: progress.refresh()
	if not _loading: return
	if display.preview or (display.session_state == "session_focussed" and _head_tracked()):
		if presented == 0.0: DiagnosticLog.record("launch_presented", {"ms": Time.get_ticks_msec()})
		presented += minf(delta, 0.1)
	if not display.preview and _head_tracked(): _follow(delta)
	var status := ResourceLoader.load_threaded_get_status(PLAYER)
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS: return
	_loading = false
	DiagnosticLog.record("launch_loaded", {"ms": Time.get_ticks_msec(), "ok": status == ResourceLoader.THREAD_LOAD_LOADED})
	_enter(ResourceLoader.load_threaded_get(PLAYER) if status == ResourceLoader.THREAD_LOAD_LOADED else null)

## Before the engine's first frame, which starts the XR session and reads the head: the player registers its
## layers, picks its play area and places itself from that pose. Left to that frame, it came seconds after
## the session had started and QIYU had no web pages. The root takes no children while its first scene is
## made ready, so the player stays inside this node.
func _enter_now() -> void:
	add_child(load(PLAYER).instantiate())

## Without a loaded scene the player is loaded in one go, as before this scene existed.
func _enter(player: PackedScene) -> void:
	LaunchProgress.enter(LaunchProgress.BUILD)
	if player == null: player = load(PLAYER)
	_hand_over.call_deferred(player.instantiate())

## In one go, without a frame in between: the player's own start takes about three seconds more, and the
## headset keeps the last picture meanwhile. change_scene_to_packed would leave it an empty one.
func _hand_over(player: Node) -> void:
	var tree := get_tree()
	tree.root.remove_child(self)
	tree.root.add_child(player)
	tree.current_scene = player
	queue_free()

func _is_preview() -> bool:
	return OS.get_name() != "Android"

## QIYU settles its eye-buffer size, play area and SXR hand-over inside the player, before the first
## frame: its headsets go straight there.
func _shows_in_headset() -> bool:
	if _is_preview(): return true
	if OS.get_cmdline_user_args().has("--mpv-diagnostic-2d"): return false
	var platform := Engine.get_singleton("QuestPlayer") if Engine.has_singleton("QuestPlayer") else null
	if PlatformMethods.supports(platform, "video_layer_qiyu_passthrough") and bool(platform.video_layer_qiyu_passthrough()): return false
	var xr := XRServer.find_interface("OpenXR")
	return xr != null and xr.is_initialized() \
		and not QiyuController.vr700_runtime(str(xr.get_system_info().get("OpenXRSystemName", "")))

func _head_tracked() -> bool:
	var head := XRServer.get_tracker("head") as XRPositionalTracker
	if not head or not head.has_pose("default"): return false
	var pose := head.get_pose("default")
	return pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE

func _follow(delta: float) -> void:
	var target := board_transform(camera.global_transform)
	var turned := rad_to_deg(board.basis.z.angle_to(target.basis.z))
	if not _placed:
		_placed = true
		board.transform = target
	if turned > FOLLOW_DEGREES: _following = true
	if not _following: return
	board.transform = board.transform.interpolate_with(target, 1.0 - exp(-delta / FOLLOW_SECONDS * 3.0))
	if turned < 1.0: _following = false

## Upright, at eye height, facing the viewer; looking straight up or down keeps a usable heading.
static func board_transform(head: Transform3D) -> Transform3D:
	var forward := -head.basis.z
	if Vector2(forward.x, forward.z).length() < 0.2: forward = head.basis.y * signf(-forward.y)
	var yaw := Basis(Vector3.UP, atan2(-forward.x, -forward.z))
	return Transform3D(yaw, head.origin - yaw.z * DISTANCE)

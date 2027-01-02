extends Node3D
const FrameTimer := preload("res://scripts/frame_section_timer.gd")

const MediaUri := preload("res://scripts/media_uri.gd")
const WebBrowserBend := preload("res://scripts/web_browser_bend.gd")
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const ScreenPresets := preload("res://scripts/screen_presets.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")

const DisplayController := preload("res://scripts/xr_display.gd")
const PassthroughWindow := preload("res://scripts/passthrough_window.gd")
const Board := preload("res://scripts/calibration_board.gd")
const Favorites := preload("res://scripts/favorite_store.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const MediaLocation := preload("res://scripts/media_location.gd")
var favorites: RefCounted
var _migrating_favorites := false
const Log := preload("res://scripts/diagnostic_log.gd")
const VersionHistory := preload("res://scripts/version_history.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const ServerPlayback := preload("res://scripts/media_server_playback.gd")
const AlphaEdge := preload("res://scripts/alpha_edge.gd")
const StickControls := preload("res://scripts/player_stick_controls.gd")
const HandPointer := preload("res://scripts/hand_pointer.gd")
const PointerRay := preload("res://scripts/pointer_ray.gd")
const ControllerPresence := preload("res://scripts/controller_presence.gd")
const XrFloor := preload("res://scripts/xr_floor.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const YvrVrLayer := preload("res://scripts/yvr_vr_layer.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
const WebBrowserPage := preload("res://scripts/web_browser_page.gd")
const WebVr := preload("res://scripts/web_vr.gd")
var web_vr := WebVr.new()
const InputVisuals := preload("res://scripts/input_visuals.gd")
const ControllerDiagnostics := preload("res://scripts/controller_diagnostics.gd")
var controller_diagnostics := ControllerDiagnostics.new()
const HandGestureDiagnostics := preload("res://scripts/hand_gesture_diagnostics.gd")
var hand_gestures := HandGestureDiagnostics.new()
const HandTrial := preload("res://scripts/hand_trial.gd")
var hand_trial := HandTrial.new()
const GazePinch := preload("res://scripts/gaze_pinch.gd")
const RayMenuScript := preload("res://scripts/ray_menu.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
const EyeMoveHandle := preload("res://scripts/eye_move_handle.gd")
const CornerZoom := preload("res://scripts/modern_ui/corner_zoom.gd")
const ScenePropHands := preload("res://scripts/scene_import/scene_prop_hands.gd")
var gaze_pinch := GazePinch.new()
var _controller_raw_sticks := {}
var _controller_stick_blocks := {}
var _stick_diagnostic_routes := {}
var _controller_pre_stick_routes := {}
var _web_stick_waiting_for_center := {}
const ControllerFeedback := preload("res://scripts/controller_feedback.gd")
const WristWatch := preload("res://scripts/wrist_watch.gd")
const ViewingHandLock := preload("res://scripts/viewing_hand_lock.gd")
var hand_lock := ViewingHandLock.new(self)
## Hand-tracking wrist watch; the control bar's watch toggle (watch/enabled) turns it off.
var wrist_watch: Node3D
var _watch_owned := false
var _watch_probe_ms := 0
const Geometry := preload("res://scripts/video_geometry.gd")
const LibraryMenu := preload("res://scripts/library_menu.gd")
const ChineseInput := preload("res://scripts/chinese_input.gd")
const LibraryHost := preload("res://scripts/modern_ui/library.gd")
const PlayerHost := preload("res://scripts/modern_ui/player.gd")
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
var ui_prefs := LayoutPrefs.new()
var _failed_layout := {}
var _failed_layout_identity := ""
const StorageVolume := preload("res://scripts/storage_volume.gd")
const Quality := preload("res://scripts/display_quality.gd")
const ThumbnailCache := preload("res://scripts/thumbnail_cache.gd")
const SETTINGS_PATH := "user://player_settings.cfg"
const SCENE_SCREEN_PINNED := "Screen pinned · unpin it in scene settings"
const LIBRARY_DISTANCE_DEFAULT := 2.0
const LIBRARY_DISTANCE_PREVIEW := 1.4
var _library_distance_default := LIBRARY_DISTANCE_DEFAULT
const PhotoDisplay := preload("res://scripts/photo_display.gd")
const PhotoMenu := preload("res://scripts/puzzle/puzzle_photo_menu.gd")
const PhotoHost := preload("res://scripts/modern_ui/photo.gd")
var puzzle_game: Node3D
const PhotoHandGestures := preload("res://scripts/photo_hand_gestures.gd")
const PhotoPalmSwipe := preload("res://scripts/photo_palm_swipe.gd")
const ImageInfo := preload("res://scripts/image_info.gd")
const PlayerMenu := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const FpsOverlay := preload("res://scripts/fps_overlay.gd")
const PlaybackStatusOverlay := preload("res://scripts/playback_status_overlay.gd")
const SeekFeedback := preload("res://scripts/seek_feedback.gd")
const SeekStep := preload("res://scripts/seek_step.gd")
const CaptureView := preload("res://scripts/capture_view.gd")
const CaptureName := preload("res://scripts/capture_name.gd")
const SpeedHold := preload("res://scripts/speed_hold.gd")
const ReverseHold := preload("res://scripts/reverse_hold.gd")
const SkipRange := preload("res://scripts/skip_range.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const SceneSound := preload("res://scripts/scene_sound.gd")
const SoundStage := preload("res://scripts/sound_stage.gd")
const SoundEars := preload("res://scripts/sound_ears.gd")
const SoundEarsPage := preload("res://scripts/sound_ears_page.gd")
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const SeekOverlay := preload("res://scripts/seek_overlay.gd")
const Background := preload("res://scripts/app_background.gd")
const CinemaEnvironment := preload("res://scripts/environments/cinema_environment.gd")
const CinemaHalls := preload("res://scripts/environments/cinema_halls.gd")
const BeachVideo := preload("res://scripts/environments/private_beach_video.gd")
const BeachScreenEdit := preload("res://scripts/environments/private_beach_screen_edit.gd")
const BEACH_DAY_HOURS := 9.0
const BEACH_NIGHT_HOURS := 21.0
const BEACH_SWEEP_HOURS_PER_SECOND := 3.0
## The surf as recorded; the beach scales its sound from here (private_beach_environment.gd DEFAULT_SURF_VOLUME).
const BEACH_SURF_VOLUME := 60.0
const TimeOfDay := preload("res://scripts/environments/private_beach_time.gd")
const CinemaFilmLight := preload("res://scripts/environments/cinema_film_light.gd")
const PassthroughRelight := preload("res://scripts/passthrough_relight.gd")
var screen_style := preload("res://scripts/screen_style.gd").new()
const CinemaScreenBorder := preload("res://scripts/environments/cinema_screen_border.gd")
const CinemaPictureResize := preload("res://scripts/environments/cinema_picture_resize.gd")
const CinemaFeature := preload("res://scripts/environments/cinema_feature.gd")
## Picture size on the fixed cinema screen, as a fraction of the largest fit.
const CINEMA_PICTURE_MIN := 0.4
## Shrinking moves the picture centre down by this share of the freed height.
const CINEMA_PICTURE_DROP := 0.2
## Legacy cinema radii for settings migration. Continuous arcs retain the old minimum radius.
const CINEMA_CURVE_RADII := {0.35: 50.0, 0.7: 35.0, 1.0: 24.0}
## Automatic house lights wait this long after playback stops before rising.
const CINEMA_LIGHTS_UP_DELAY_MS := 1500
## -1 while playback is requested; otherwise when it stopped (0 = long ago).
var _cinema_lights_idle_since := 0
var cinema_environment: Node3D
var grand_cinema_environment: Node3D
var beach_environment: Node3D
var concert_environment: Node3D
var terrace_environment: Node3D
var _concert_light_saved := {}
var _beach_video := BeachVideo.new()
var _beach_ambient_saved := {}
var cinema_screen_border: MeshInstance3D
## Samples the picture so the baked screen light follows the film.
var cinema_film_light: Node
var _film_light_receiver: Node3D
var passthrough_relight: Node
var _cinema_screen_saved := {}
const FreeScreen := preload("res://scripts/environments/cinema_free_screen.gd")
const TerraceOptions := preload("res://scripts/environments/aegean_terrace_options.gd")
var _free_screen := FreeScreen.new()
const AtticSeat := preload("res://environments/magic_cottage/seat.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
var cottage: Node3D
const ChristmasCabin := preload("res://environments/christmas_cabin/cabin.gd")
var christmas_cabin: Node3D
var _cabin_gifts: RefCounted
var _cabin_winter_picture: Node3D
var _cabin_gift_presses := {}
var _cabin_gift_mouse := false
var _cabin_next_hover_ms := 0
var _cabin_gift_menu: Node3D
var _cabin_gift_uri := ""
var _cabin_presented := false
var _cabin_aligned := false
const SeatPlacement := preload("res://scripts/seat_placement.gd")
var _room_seat := SeatPlacement.new()
var _room_tilt_pending := false
var _seat_posture := "sit"
var _seat_forward_cm := 0
var _cottage_presented := false
const CABIN_SCREEN_SIZE := Vector2(5.18, 3.0)
const CABIN_DEFAULT_PICTURE := 0.85
var _cottage_screen := preload("res://environments/magic_cottage/film_screen.gd").new()
var _cottage_mouse := false
# The room's script, mesh and picking data load on a worker thread; the house appears once all are in memory.
const COTTAGE_SCRIPT := "res://environments/magic_cottage/workshop.gd"
const COTTAGE_RESOURCES := [COTTAGE_SCRIPT, "res://environments/magic_cottage/workshop.res", "res://environments/magic_cottage/spell_surfaces.res"]
var _cottage_resources: Array[Resource] = []
var _cottage_pending: Array = []
var _cinema_transport_saved := {}
var _cinema_desktop_look := false
var _cinema_last_mode := "watch"
var _cinema_was_active := false
var _switching_hall := false
var _cinema_move_hands := {}
var _scene_pinch := preload("res://scripts/scene_hand_motion.gd").new()
var _cinema_stick_direction := Vector2.ZERO
var _cinema_stick_waiting_for_neutral := true
var _cinema_stick_hand := "right_hand"
var _scene_move_hint_until := 0
var _scene_menu_overlays := {}
var _menus_over_scene := false
var _cinema_viewing_preview := false
var _cinema_gesture_hint := ""
var _cinema_gesture_hint_until := 0
var _space_lock_hint_until := 0
var _bookmark_hint := {}
var _space_lock_pulse_ms := -10000
const BackgroundAudio := preload("res://scripts/background_audio.gd")
var background_audio: Node
var _background_save_after := 0
var _background_app_paused := false
const MusicMenu := preload("res://scripts/music_menu.gd")
var music_menu: Node3D
var _music_return_photo := false
var _music_return_video := false
var _music_return_book := false
var _audio_import_pending := false
var _audio_import_playlist := ""
var _audio_file_dialog: FileDialog
var _subtitle_browse_secondary := false
var _subtitle_browse_session := 0
const ViewFollow := preload("res://scripts/view_follow.gd")
const ControllerBindings := preload("res://scripts/controller_bindings.gd")
var quick_media_move := preload("res://scripts/quick_media_move.gd").new()
const ExternalInput := preload("res://scripts/external_input.gd")
const MousePointer := preload("res://scripts/mouse_pointer.gd")
const InterfaceMove := preload("res://scripts/interface_move.gd")
const ScreenGrowth := preload("res://scripts/screen_growth.gd")
const PinchReach := preload("res://scripts/pinch_reach.gd")
const MenuComposition := preload("res://scripts/menu_composition.gd")
const PlaybackMenuDepth := preload("res://scripts/playback_menu_depth.gd")
const ScreenAdjustmentGrid := preload("res://scripts/screen_adjustment_grid.gd")
const MonoMenuCapture := preload("res://scripts/mono_menu_capture.gd")
var mono_menu_capture: Node
var _playback_menu_depth_applied := PlaybackMenuDepth.DEFAULT
const PhotoMagazineControls := preload("res://scripts/photo_magazine_controls.gd")
var photo_magazine_controls: Node3D
const ScreenEditLock := preload("res://scripts/screen_edit_lock.gd")
var screen_edit_lock := ScreenEditLock.new(self)
const ScreenRotationControl := preload("res://scripts/screen_rotation_control.gd")
var screen_rotation_control: Node3D
var _screen_rotation_mouse_position: Variant
var menu_composition: Node
var controller_bindings := ControllerBindings.new()
var external_input := ExternalInput.new()
## An external mouse aims for the right hand from the head; see mouse_pointer.gd.
var mouse_pointer := MousePointer.new()
const XRMouse := preload("res://scripts/xr_mouse.gd")
var xr_mouse := XRMouse.new()
var _mouse_tracker: XRPositionalTracker
var _captures_mouse := false
## True while an external key drives the controller routing: no tracked controller is required.
var _external_press := false
## Head pointer: with an external keyboard/gamepad in recent use and no controller ray, the view
## centre aims for the right hand. Controllers win at once; hand rays wait until the external
## input has been idle for HEAD_POINTER_IDLE_MS (hands rest on the keyboard or gamepad).
const HEAD_POINTER_HAND := "right_hand"
const HEAD_POINTER_IDLE_MS := 120000
var _external_used_ms := -HEAD_POINTER_IDLE_MS
var _head_rays := {}
## Settings > Controls > Gestures: a dot where the eyes point (ui/eye_dot). Off unless chosen.
var eye_dot := false
## External slot -> the hand its press went to, so the release reaches the same hand.
var _external_routes := {}
var interface_move := InterfaceMove.new()
## The held pinch's own travel while the eyes point: depth with one hand, size with two (pinch_reach.gd).
var pinch_reach := PinchReach.new()
## "" no two-hand pinch, "on" it scales the picture, "off" it is two ordinary pinches (on a menu, a book).
var _pinch_scaling := ""
## Hand travel to what it moves: a flat screen's metres, an immersive view's zoom, a panel's metres.
const REACH_SCREEN_GAIN := 8.0
const REACH_ZOOM_GAIN := 4.0
const REACH_PANEL_GAIN := 6.0
## Doubling the hands' span halves an immersive view's zoom-out by this much.
const SPREAD_ZOOM_GAIN := 1.5
## The dot under the open panel that the eyes pinch to move it (eye_move_handle.gd).
var eye_move_handle: Node3D
## The corners the modern main menu is pulled larger and smaller by (corner_zoom.gd).
var corner_zoom: Node3D
var _controller_consumed := {}
## Real controller presses routed as "hand/action", so the release ends them even if that hand has since become a gesture.
var _controller_presses := {}
const RVM_PROFILES := ["256x144", "384x216", "512x288", "256x256", "384x384", "512x512", "320x320"]
const ALPHA_FPS_DEFAULT := 30
## Newer chips (Quest 3, PICO 4 Ultra, PICO Space Pro), by the user 2026-12-12: frames between two masks mix them.
const ALPHA_FPS_MODERN := 40
## XR2 Gen1 class GPUs (Adreno 6xx) matting on the GPU: a PICO 4 Pro fell to 11-18 FPS with RVM 320 at 30 FPS.
## With the model on the CPU, their default (matte_backend.gd), the rate no longer costs frames: the usual 30.
const LOW_END_ALPHA_FPS := 15
## 60 since 2026-12-12 (user): on the mask layer frames between two masks show them mixed, so the picture
## need not stop at the model's pace. Above about 30 only a fast model keeps the mixing (LayerCopy holds 8 frames).
const ALPHA_FPS_LIMITS := Vector2i(10, 60)

var display := DisplayController.new()
var _pico_build := DisplayController.package_kind() == "pico"
var _quest_build := DisplayController.package_kind() == "quest"
var _yvr_openxr := PlatformMethods.yvr_openxr()
var display_quality := Quality.DEFAULT
## GPU name used for the quality tier; empty reads the active renderer (tests may preset it).
var gpu_adapter := ""
var low_end_gpu := false
## Recognised Adreno 7xx and newer. Unknown adapters stay on conservative defaults.
var modern_gpu := false
## The memory saver in effect (Quality.memory_saver), for sources opened from now on.
var memory_saver := false
var status_label: Label3D
## The capability report is built and written on the main thread (about 8-12 ms on Quest 3), so
## it follows state changes instead of a fixed clock; a steady cadence cost a late frame each time.
var report_timer: Timer
const REPORT_INTERVAL := 2.0
## Device tools poll the report: a debug command keeps the periodic report on this long.
const REPORT_TOOLING_MS := 600000
## Coalesces bursts of state changes into one report.
const REPORT_MIN_GAP_MS := 2000
var _report_tooling_until := -1
var _report_due_ms := -1
var _report_saved_ms := -REPORT_MIN_GAP_MS
var _reported_playback := []
var _passive_concert_report := false
var _queued_capability_refresh := false
var _report_encoder: PlaybackDiagnostics.RefreshEncoder
var platform_plugin: Object
var last_request := 0
var android_report: Dictionary = {}
var photo: Node3D
var photo_active := false
const BookFiles := preload("res://scripts/book_files.gd")
const BookWand := preload("res://scripts/book_wand.gd")
## How near and how far the stick may carry the tome while it is held, in metres from the eyes.
const BOOK_MOVE_LIMITS := Vector2(0.8, 9.0)
var book: Node3D
var _book_trigger := {}
var _book_stick_ready := true
var _book_reopening := false
var _book_probe := {}
## Debug only: the right controller's ray held on a spot of the book or the ring, so device screenshots
## show the real laser, wand and routing with the controllers lying on the desk.
var _book_debug_ray := {}
var _book_hand := "right_hand"
var video_menu: Node3D
var photo_menu: Node3D
var video: Node3D
var video_queue: Array[Dictionary] = []
var _camera_clips := [] # what the spatial camera handed over for review
const VideoQueuePages := preload("res://scripts/video_queue_pages.gd")
const PLAYBACK_MODES := PlayerMenu.PLAYBACK_MODES
const PLAYBACK_NAMES := PlayerMenu.PLAYBACK_NAMES
var playback_mode := "single"
var _video_shuffle_seen := {}
var _video_shuffle_history: Array[String] = []
var video_queue_pages := VideoQueuePages.new()
var video_directory: Node
var _video_directory_reorder := false
var _video_directory_location := {}
var _video_queue_wait := {}
var _pending_video_end := {}
var calibration_board: Node3D
var last_rvm_request := 0
var next_rvm_case := 0
var rvm_report: Dictionary = {}
var rvm_status := "RVM benchmark not run"
var right_controller: XRController3D
var left_controller: XRController3D
var hand_pointers := {}
var _pico_wrist_aim := false
var controller_presence := ControllerPresence.new()
var photo_hands := PhotoHandGestures.new()
var photo_swipe := PhotoPalmSwipe.new()
var memory_swipe := preload("res://scripts/memory_swipe.gd").new()
## A palm swept across in front of the book turns its page: the same trajectory test as the photo wall.
var book_swipe: RefCounted = preload("res://scripts/memory_swipe.gd").new().for_book()
var _gallery_save_after := 0
var _gallery_saved_state := ""
var _pip_image_target: WeakRef
var _pip_image_dialog: FileDialog
var _photo_open_hide_controls := false
var _comic_probe := preload("res://scripts/comic_reader_device_probe.gd").new()
var _photo_pointer_hand := ""
var _inspect_hand := ""
var _inspect_blocked := {}
var _inspect_desktop_ray: Variant
var hand_marks := {}
var input_visuals: Node3D
var controller_feedback: Node3D
var _flat_zoom_hand := ""
var xr_origin: XROrigin3D
var xr_camera: XRCamera3D
var fps_overlay: Label3D
var playback_status_overlay: Label3D
var interpolation_feedback := preload("res://scripts/interpolation_feedback.gd").new()
var upscale_notice := preload("res://scripts/interpolation_feedback.gd").StopNotice.new()
var _next_interpolation_sample := 0
var capture_overlay: Node3D
var capture_frame: Node3D
var disc_menu_bar: Node3D
var seek_overlay: Node3D
var immersive_adjustment_overlay: Node3D
var picture_center_guide: Node3D
var seek_feedback := SeekFeedback.new()
var speed_hold := SpeedHold.new()
var reverse_hold := ReverseHold.new()
var stick_controls := StickControls.new()
const ImmersiveAdjustments := preload("res://scripts/immersive_adjustments.gd")
var immersive_sticks := ImmersiveAdjustments.new()
var _immersive_adjusting := false
var _immersive_zoom_pending := false
var _immersive_stick_media := ""
var recent_menu: Node3D
var cast_session := preload("res://scripts/cast_session.gd").new()
var airplay_session: Node3D
var _external_video_uri := ""
var _external_video_poll_ms := 0
var player_menu: Node3D
var settings := ConfigFile.new()
var shader_warmup: Node
var settings_path := SETTINGS_PATH
var web_picture := {} # the browser's sharpness, denoise and colour
var directory_browse_memory := preload("res://scripts/directory_browse_memory.gd").new()
var _audio_save_after := 0
var background: Node
var scenery: Node
var atmosphere: Node
var scenery_menu: Node3D
## Viewer-imported scenes (experimental; null when the feature is off).
var scene_import: Node
## Decorating: the viewer's own models and pictures standing in a scene, and the node that holds them.
var scene_decor: Node
## While a co-watch room is open its scene is fixed for everyone in it (co_watch/scene_room.gd):
## no other background, attic style, seat height, beach time or decoration. The room's own
## changes go through while `room_scene_changing` is set.
var room_scene_locked := false
var room_scene_changing := false
## Co-watch (co_watch/co_watch.gd): Debug builds with the WebRTC library only; null otherwise.
var co_watch: Node
const ROOM_SCENE_SETTINGS: Array[String] = ["attic_style", "attic_lift", "beach_hours", "beach_time_mode", "cinema_lights", "background_yaw"]

func room_scene_allows() -> bool:
	return not room_scene_locked or room_scene_changing

## Refuses a scene change asked for outside the scene page (the model viewer, a shortcut) with a word on why.
func room_scene_denied() -> bool:
	if room_scene_allows(): return false
	screen_edit_lock.notify("Scene locked while in a room")
	return true

func set_room_scene_locked(on: bool) -> void:
	room_scene_locked = on
	if cottage: cottage.style_locked = on
	if on and scene_decor: scene_decor.set_decorating(false)
var scene_props: Node
## Bare hands taking props while decorating (scene_prop_hands.gd).
var prop_hands: RefCounted
## The model viewer (scripts/model_viewer/model_viewer.gd), its menu, and the background it shows models over.
var model_viewer: Node3D
var model_viewer_bar: Node3D
var model_background: Node
var view_follow := ViewFollow.new()
var temporary_passthrough := false
## Debug only: a stand-in ray for unattended checks of the drawing guide.
var _window_debug_aim := Vector3.ZERO
var _window_view: Node3D
## Window passthrough: the room only through a window drawn on the picture (passthrough_window.gd).
var passthrough_window := PassthroughWindow.new()
## ChromaKey's eyedropper (key_color_picker.gd).
var key_picker := preload("res://scripts/key_color_picker.gd").new()
var vr_passthrough_menu: Node3D
## What the media library can do without: built after the first menu on a headset (late_start.gd).
var _late := preload("res://scripts/late_start.gd").new()
var toolbox: Node3D
var pc_desktop: Node3D
var doodle: Node3D
var _blocked_drawing_from_scene := false
var _toolbox_previous_passthrough := false
var _vr_source_key := ""
var _vr_source_immersive := false
var _vr_release_guard := {}
var controlled_request := 0
var controlled_report: Dictionary = {}
var controlled_status := "Controlled decoder probe not run"

func _init() -> void:
	stick_controls.suspended.connect(seek_feedback.cancel_preview)

func _create_video_display() -> Node3D:
	return Video.new()

func _is_desktop_preview() -> bool:
	return OS.get_name() != "Android" or OS.get_cmdline_user_args().has("--mpv-diagnostic-2d")

## The PC builds everything at once, as desktop previews and tests do.
func _starts_in_stages() -> bool:
	return OS.get_name() == "Android" and not _is_desktop_preview()

func _create_library_menu() -> Node3D:
	return LibraryHost.new()

func _create_player_menu() -> Node3D:
	return PlayerHost.new()

func _eye_buffer_menus() -> bool:
	return QiyuController.runtime or QiyuController.vr700

func _co_watch_script() -> GDScript:
	return load("res://scripts/co_watch/co_watch.gd") as GDScript

func _enter_tree() -> void:
	set_meta(ViewFollow.SESSION, view_follow)

func _ready() -> void:
	frame_hitches.listen(get_tree())
	preload("res://scripts/session_usage.gd").start()
	_late.staged = _late.staged or _starts_in_stages()
	_note_step("begin")
	# Android frees the plugin before any _exit_tree runs; see app_teardown.gd.
	preload("res://scripts/app_teardown.gd").install(get_tree())
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	add_child(world)
	var origin := XROrigin3D.new()
	xr_origin = origin
	origin.name = "XROrigin3D"
	add_child(origin)
	var camera := XRCamera3D.new()
	xr_camera = camera
	camera.name = "XRCamera3D"
	origin.add_child(camera)
	_room_seat.configure(origin, camera)
	_room_seat.view_relocated.connect(_on_room_view_relocated)
	var desktop := _is_desktop_preview()
	if desktop:
		camera.position.y = 1.6
	for hand in ["left_hand", "right_hand"]:
		hand_pointers[hand] = HandPointer.new()
		var mark := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.006
		sphere.height = 0.012
		mark.mesh = sphere
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(0.15, 0.9, 1.0) if hand == "left_hand" else Color(1.0, 0.65, 0.15)
		# Same ordered slot as the hand models, so a cinema overlay menu cannot cut it out.
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
		material.render_priority = InputVisuals.MODEL_PRIORITY
		mark.material_override = material
		mark.visible = false
		origin.add_child(mark)
		hand_marks[hand] = mark
		var controller := XRController3D.new()
		controller.tracker = hand
		controller.pose = "aim"
		controller.button_pressed.connect(_on_controller_button.bind(hand))
		controller.button_released.connect(_on_controller_release.bind(hand))
		origin.add_child(controller)
		if hand == "right_hand":
			right_controller = controller
		else:
			left_controller = controller
	controller_feedback = ControllerFeedback.new()
	controller_feedback.woken.connect(func(hand, reason): Log.record("controller_wake", {"hand": hand, "reason": reason}))
	origin.add_child(controller_feedback)
	eye_move_handle = EyeMoveHandle.new()
	add_child(eye_move_handle)
	corner_zoom = CornerZoom.new()
	add_child(corner_zoom)
	var board := Board.new()
	calibration_board = board
	board.name = "CalibrationBoard"
	add_child(board)
	status_label = Label3D.new()
	status_label.position = Vector3(0, 2.45, -2)
	status_label.font_size = 22
	status_label.pixel_size = 0.003
	status_label.outline_size = 5
	add_child(status_label)
	display.status_changed.connect(_update_status)
	display.status_changed.connect(_on_input_session_changed)
	display.status_changed.connect(_queue_report)
	var load_result := settings.load(settings_path)
	# A co-watch visit cut short last time: the viewer's own scene settings come back first.
	if load_result == OK and FileAccess.file_exists("user://co_watch/visit.json"): load("res://scripts/co_watch/scene_room.gd").recover(settings, settings_path)
	if load_result in [OK, ERR_FILE_NOT_FOUND] and VersionHistory.record_launch(settings, str(ProjectSettings.get_setting("application/config/version", ""))):
		settings.save(settings_path)
	var posture := str(settings.get_value("appearance", "seat_posture", "sit"))
	if posture in SeatPlacement.POSTURES: _seat_posture = posture
	screen_style.restore(settings)
	ui_prefs.restore(settings)
	ui_prefs.apply_theme(settings)
	_configure_library_distance(desktop)
	if portrait_screen.migrate(settings): settings.save(settings_path)
	wrist_watch = WristWatch.new()
	wrist_watch.set_color(WristWatch.Palette.load_choice(settings))
	wrist_watch.name = "WristWatch"
	add_child(wrist_watch)
	_note_step("hands")
	background_audio = BackgroundAudio.new()
	background_audio.load_settings(settings)
	background_audio.focused = false
	if Engine.has_singleton("QuestPlayer"): background_audio.importer.platform = Engine.get_singleton("QuestPlayer")
	background_audio.preferences_changed.connect(_on_background_preferences_changed)
	background_audio.changed.connect(_on_background_audio_changed)
	add_child(background_audio)
	Privacy.restore(settings)
	favorites = Favorites.new()
	Privacy.vault = favorites
	directory_browse_memory.load_file("user://directory_browse.cfg")
	favorites.lock_level = str(settings.get_value("privacy", "lock_level", "relaxed"))
	if Engine.has_singleton("QuestPlayer"): favorites.platform = Engine.get_singleton("QuestPlayer")
	favorites.changed.connect(_on_favorites_changed)
	favorites.locking.connect(_save_protected_progress)
	favorites.lock_changed.connect(_on_favorites_lock_changed)
	controller_bindings.restore(settings.get_value("input", "controller_bindings", {}))
	external_input.restore(settings.get_value("input", "external_bindings", {}), not settings.get_value("input", "wheel_defaults", false))
	I18n.use(str(settings.get_value("ui", "language", "auto")))
	ChineseInput.configure(bool(settings.get_value("ui", ChineseInput.app_setting_key(), false)))
	ChineseInput.configure_browser(str(settings.get_value("ui", "web_keyboard", "builtin")))
	fps_overlay = FpsOverlay.new()
	fps_overlay.source = _fps_sample
	camera.add_child(fps_overlay)
	fps_overlay.set_shown(bool(settings.get_value("ui", "show_fps", false)))
	playback_status_overlay = PlaybackStatusOverlay.new()
	playback_status_overlay.source = _playback_status_sample
	camera.add_child(playback_status_overlay)
	capture_overlay = preload("res://scripts/capture_overlay.gd").new()
	capture_overlay.stop_requested.connect(func(): if video: video.captures.stop())
	capture_overlay.cancel_requested.connect(func(): if video: video.captures.cancel_save())
	camera.add_child(capture_overlay)
	capture_frame = preload("res://scripts/capture_frame.gd").new()
	camera.add_child(capture_frame)
	disc_menu_bar = preload("res://scripts/disc_menu_bar.gd").new()
	disc_menu_bar.action_requested.connect(_on_disc_menu_bar)
	add_child(disc_menu_bar)
	seek_overlay = SeekOverlay.new()
	seek_overlay.source = _seek_overlay_sample
	camera.add_child(seek_overlay)
	immersive_adjustment_overlay = preload("res://scripts/immersive_adjustment_overlay.gd").new()
	immersive_adjustment_overlay.source = _immersive_adjustment_sample
	camera.add_child(immersive_adjustment_overlay)
	picture_center_guide = preload("res://scripts/picture_center_guide.gd").new()
	picture_center_guide.source = _picture_center_sample
	picture_center_guide.aligned.connect(_on_picture_center_aligned)
	add_child(picture_center_guide)
	# Eye-buffer render scale: the background and shader-drawn media. Compositor layers (menus,
	# layer video and photos) keep their own resolution.
	display_quality = Quality.load_quality(settings)
	if gpu_adapter.is_empty(): gpu_adapter = RenderingServer.get_video_adapter_name()
	var gpu_tier := Quality.gpu_tier(gpu_adapter)
	low_end_gpu = gpu_tier == Quality.GpuTier.ADRENO_BELOW_700
	modern_gpu = gpu_tier == Quality.GpuTier.ADRENO_700_PLUS
	if not desktop and Engine.has_singleton("QuestPlayer"): QiyuController.register(Engine.get_singleton("QuestPlayer"))
	QiyuController.load_shadow_lift(settings)
	Quality.prepare_eyes(display, settings, low_end_gpu, QiyuController.runtime)
	display.dynamic_resolution = bool(settings.get_value("video", "dynamic_resolution", true))
	display.scene_foveation = bool(settings.get_value("video", "scene_foveation", true))
	_apply_memory_mode(null)
	display.performance_demand = not desktop # goes on at the launch scene's speed, see _getting_ready
	display.configure(get_viewport(), world.environment, XRServer.find_interface("OpenXR"), desktop)
	_note_step("xr")
	if not desktop and display.xr and display.xr.is_initialized():
		QiyuController.vr700 = QiyuController.vr700_runtime(str(display.xr.get_system_info().get("OpenXRSystemName", "")))
		if QiyuController.vr700:
			DiagnosticLog.record("qiyu_vr700", {"system": str(display.xr.get_system_info().get("OpenXRSystemName", ""))})
			# Eye-buffer copy publication and MPV acquire sync from JZW5614's Dream Pro fork
			# (https://github.com/JZW5614/Thru3D-Media-Player-for-dream-pro); only here, see mpv_source.cpp.
			if Engine.has_singleton("QuestPlayer") and PlatformMethods.supports(Engine.get_singleton("QuestPlayer"), "set_vr700_sync"):
				Engine.get_singleton("QuestPlayer").set_vr700_sync(true)
				preload("res://scripts/qiyu_sxr.gd").start(self, Engine.get_singleton("QuestPlayer"), display, settings, settings_path, display_quality, low_end_gpu)
	# QIYU's STAGE space disagrees with its own view poses once the user sets a floor height (head
	# -1.09 m, eyes +0.98 m; user log 2026-11-18). LOCAL ignores that setting; XrFloor then adds
	# the standing eye height exactly as on first boot, which the user reported correct.
	if QiyuController.runtime and display.xr: display.xr.set_play_area_mode(XRInterface.XR_PLAY_AREA_SITTING)
	display.attach_backdrop(camera)
	input_visuals = InputVisuals.new()
	input_visuals.name = "InputVisuals"
	input_visuals.presence = controller_presence
	origin.add_child(input_visuals)
	# Long-press of the controller's Meta button recenters the runtime's space; bring the screen
	# and menus in front of the new view, exactly as the in-app Recenter does.
	var openxr := XRServer.find_interface("OpenXR")
	if not desktop and openxr and openxr.has_signal("pose_recentered"):
		openxr.connect("pose_recentered", _on_system_recentered)
	_head_placed = desktop
	# Everyday playback uses the validated default model, including migrated settings.
	if str(settings.get_value("alpha", "model", "fast")) != "fast":
		settings.set_value("alpha", "model", "fast")
		settings.save(settings_path)
	# select_profile below warms the RVM model: say which one, how precise and where it runs first.
	if Engine.has_singleton("QuestPlayer"): _apply_model_settings(Engine.get_singleton("QuestPlayer"))
	video = _create_video_display()
	video.name = "VideoDisplay"
	if video.DepthStrength.migrate_video_scale(settings): settings.save(settings_path)
	video.preferred_depth_strength = video.DepthStrength.load_preference(settings, false)
	video.depth_strength = video.preferred_depth_strength
	video.DepthEyes.current = video.DepthEyes.load_value(settings)
	video.set_depth_position(video.DepthPosition.load_value(settings))
	video.set_depth_foreground(video.DepthForeground.load_value(settings))
	video.default_auto_depth = video.Auto3D.load_enabled(settings)
	video.depth_sweep = DepthSweep.load_enabled(settings)
	video.changed.connect(_on_video_changed)
	video.playback_completed.connect(_on_video_completed)
	playback_mode = str(settings.get_value("video", "playback_mode", "single"))
	if playback_mode not in PLAYBACK_MODES: playback_mode = "single"
	video.loop_enabled = playback_mode == "repeat_one"
	video_queue_pages.platform = video.platform
	video_queue_pages.completed.connect(_on_video_queue_page)
	video_queue_pages.failed.connect(_on_video_queue_failed)
	video.playback_failed.connect(_on_video_playback_failed)
	video.seek_presented.connect(_on_stick_seek_presented)
	video.audio_options_changed.connect(_on_audio_options_changed)
	_restore_audio_preferences()
	video.mode_lock_changed.connect(_on_mode_lock_changed.bind("video"))
	video.thumbnail_ready.connect(_on_video_thumbnail_ready)
	video.layout_match_changed.connect(_refresh_mode_match, CONNECT_DEFERRED)
	video.prefer_clone_voice = bool(settings.get_value("audio", "prefer_clone_voice", false))
	video.narration.load_settings(settings)
	subtitle_tasks = preload("res://scripts/subtitle_tasks.gd").new(video)
	subtitle_tasks.load_settings(settings)
	video.listening.held = subtitle_tasks.holds
	video.pip.load_settings(settings)
	video.pip.compositor.density = 20.0 if low_end_gpu else 26.0
	video.anime4k_low_end = low_end_gpu
	if modern_gpu and _quest_build: video.fisheye_density = video.FISHEYE_FINE_PIXELS_PER_DEGREE
	video.pip.image_requested.connect(_begin_pip_image)
	video.pip.zoom_changed.connect(_on_pip_zoom_changed)
	video.pip.window_opened.connect(func(window):
		if menu_composition: menu_composition.register_companion(window))
	video.pip.changed.connect(func():
		stick_controls.suspend()
		if video_menu and video_menu.visible: video_menu.refresh())
	video.narration.voice_choice_changed.connect(func(): video.narration.save(settings); settings.save(settings_path))
	video.history_enabled = Privacy.mode != Privacy.NONE
	_restore_seek_settings()
	_restore_playback_speed()
	_restore_skip_range()
	video.auto_passthrough_from_filename = bool(settings.get_value("alpha", "auto_from_filename", true))
	# The chosen Alpha model size, warmed now so Alpha starts without the first-use compile.
	video.select_profile(_alpha_profile())
	video.load_mode_lock(settings.get_value("video", "mode_lock", {}))
	video.load_last_mode_preferences(settings)
	video.last_mode_changed.connect(_on_last_video_mode_changed)
	video.reuse_last_mode_changed.connect(_on_reuse_last_video_mode_changed)
	_restore_subtitle_settings()
	video.alpha_copy_packed = memory_saver
	video.load_picture_preferences(settings)
	video.picture_reuse_changed.connect(_on_picture_reuse_changed)
	video.upscale_lock_changed.connect(_on_upscale_lock_changed)
	video.chroma_start_changed.connect(func(style: Dictionary) -> void:
		settings.set_value("video", "chroma_start", style)
		settings.save(settings_path))
	_restore_flat_video_settings()
	video.restore_screen_curve(settings, "screen")
	add_child(video)
	_note_step("video")
	# The video node receives its Android plugin in _ready().
	if PlatformMethods.supports(video.platform, "listening_model_directory"):
		video.listening.attach_model(video.platform.listening_model_directory())
	if PlatformMethods.supports(video.platform, "narration_model_directory"):
		video.narration.attach_models(video.platform.narration_model_directory())
		if book: book.narration.models = video.narration.models
	video.listening.load_settings(settings)
	_update_thumbnail_protection()
	video.sharpness = Quality.load_video_sharpness(settings)
	video.view_camera = camera
	vr_passthrough_menu = preload("res://scripts/vr_passthrough_menu.gd").new()
	vr_passthrough_menu.name = "VrPassthroughExit"
	add_child(vr_passthrough_menu)
	vr_passthrough_menu.exit_requested.connect(_leave_vr_passthrough)
	_late.add("toolbox", ["res://scripts/toolbox/tool_session.gd"], _make_toolbox)
	_late.add("pc", ["res://scripts/toolbox/pc_desktop.gd"], _make_pc_desktop)
	video.vr_passthrough.failed.connect(_vr_passthrough_failed)
	video.vr_passthrough.exit_ready.connect(_complete_vr_passthrough_exit)
	video.passthrough_window = passthrough_window
	_load_passthrough_windows()
	photo = PhotoDisplay.new()
	photo.wrap.pixels_per_degree = 20.0 if low_end_gpu else 27.0
	photo.comic.preferences.load_settings(settings)
	photo.comic.preferences.save(settings)
	photo.comic.enabled = photo.comic.preferences.enabled
	photo.comic.translation.load_settings(settings)
	photo.comic.translation.save(settings)
	photo.name = "PhotoDisplay"
	photo.depth_strength = photo.DepthStrength.load_preference(settings, true)
	photo.panorama_strength = photo.DepthStrength.load_panorama(settings)
	photo.depth_position = photo.DepthPosition.load_value(settings, true)
	photo.auto_depth = bool(settings.get_value("effects", "auto_3d", false))
	photo.depth_sweep = DepthSweep.load_enabled(settings)
	photo.load_mode_lock(settings.get_value("photo", "mode_lock", {}))
	photo.load_last_mode_preferences(settings)
	photo.last_mode_changed.connect(_on_last_photo_mode_changed)
	photo.reuse_last_mode_changed.connect(_on_reuse_last_photo_mode_changed)
	photo.catalog = video.recent_files
	photo.history_enabled = video.history_enabled
	photo.changed.connect(_on_photo_changed)
	photo.splat_created.connect(_open_photo_splat)
	photo.mode_lock_changed.connect(_on_mode_lock_changed.bind("photo"))
	photo.restore_view_settings(settings)
	_apply_photo_originals_limit()
	add_child(photo)
	_note_step("photo")
	_late.add("book", ["res://scripts/book_reader.gd"], _make_book)
	photo.sharpness = Quality.load_sharpness(settings, low_end_gpu)
	photo.portrait_splat.budget = 120000 if low_end_gpu else 300000
	photo.view_camera = camera
	photo.video_layer = video.video_layer # one compositor layer provider for both players
	if video.video_layer:
		video.video_layer.supersampling = Quality.load_supersampling(settings, low_end_gpu)
		video.video_layer.yvr_trial.configure(settings, settings_path, video.platform)
	LayerRoute.apply(LayerRoute.load_choice(settings, video.platform))
	display.set_foveation(int(settings.get_value("video", "foveation", 0)))
	ui_prefs.toolbar_changed.connect(_save_toolbar)
	recent_menu = _create_library_menu()
	_note_step("library")
	if Engine.has_singleton("QuestHybrid"):
		recent_menu.quest_hybrid = preload("res://scripts/quest_hybrid.gd").new(self, Engine.get_singleton("QuestHybrid"))
		add_child(recent_menu.quest_hybrid)
	recent_menu.ui_prefs = ui_prefs
	recent_menu.set_meta("menu_capture_own_scale", true)
	RayMenuScript.layout_prefs = ui_prefs
	recent_menu.bind_experience_guide(settings, settings_path, load_result == ERR_FILE_NOT_FOUND)
	recent_menu.unread_from = str(settings.get_value(VersionHistory.SECTION, "unread_from", ""))
	recent_menu.version_history_opened.connect(func():
		settings.set_value(VersionHistory.SECTION, "unread_from", "")
		settings.save(settings_path))
	recent_menu.browse_memory = directory_browse_memory
	recent_menu.restore_directory_position = bool(settings.get_value("library", "restore_position", true))
	recent_menu.controls_page.bindings = controller_bindings
	recent_menu.controls_page.external = external_input
	recent_menu.controls_page.hand_trial = hand_trial
	recent_menu.controls_page.gaze_pinch = gaze_pinch
	eye_dot = bool(settings.get_value("ui", "eye_dot", false))
	recent_menu.controls_page.eye_dot = eye_dot
	recent_menu.catalog = video.recent_files
	recent_menu.collections.store = favorites
	recent_menu.file_actions.load(settings.get_value("library", "orders", {}))
	recent_menu.load_view_mode(settings.get_value("library", "view_mode", "grid"))
	recent_menu.quick_access.opened = bool(settings.get_value("library", "quick_access", false))
	recent_menu.file_actions.set_enabled(bool(settings.get_value("library", "file_editing", false)))
	recent_menu.file_renamed.connect(_on_file_renamed)
	recent_menu.current_file_provider = func(): return _viewer().local_uri
	recent_menu.file_delete_preparing.connect(_prepare_file_delete)
	recent_menu.file_deleted.connect(_forget_deleted_file)
	quick_media_move.connect_player(self, recent_menu)
	recent_menu.settings_provider = _library_settings
	ThumbnailCache.whole = str(settings.get_value("library", "thumbnail_fit", "crop")) == "whole"
	recent_menu.thumbnail_prefetch.configure(bool(settings.get_value("library", "thumbnail_prefetch", true)),
		int(settings.get_value("library", "thumbnail_limit", LibraryMenu.ThumbnailPrefetch.DEFAULT_LIMIT)),
		bool(settings.get_value("library", "thumbnail_smb", true)), bool(settings.get_value("library", "thumbnail_dlna", true)),
		bool(settings.get_value("library", "thumbnail_frame_protection", true)),
		bool(settings.get_value("library", "thumbnail_cloud", true)))
	recent_menu.thumbnail_prefetch.may_run = _library_preview_can_run
	recent_menu.thumbnail_prefetch.covers_may_run = func() -> bool: return not _has_open_media()
	recent_menu.diagnostic_quick = quick_upload
	recent_menu.chosen.connect(_on_library_chosen)
	recent_menu.browser_opened.connect(_on_web_browser_opened)
	recent_menu.web_browser.effects_changed.connect(_update_background)
	recent_menu.web_browser.cinema_provider = _cinema_browser_screen
	recent_menu.web_browser.cinema_video_provider = _browser_keeps_cinema_video
	recent_menu.cast_requested.connect(cast_session.command)
	recent_menu.archives.opening.connect(func():
		if photo and photo.archive_mode: photo.close_image())
	recent_menu.archives.closing.connect(func():
		if photo and photo.archive_mode: photo.close_image())
	recent_menu.directory_order_changed.connect(_on_directory_order_changed)
	recent_menu.audio_import_selected.connect(_on_audio_import_selected)
	recent_menu.audio_import_cancelled.connect(_on_audio_import_cancelled)
	recent_menu.image_selected.connect(_on_pip_image_selected)
	video.pip.container_opened.connect(func(entry):
		if video.history_enabled and video.recent_files.opened_container(entry): video.recent_files.save())
	recent_menu.image_picker_cancelled.connect(_on_pip_image_cancelled)
	recent_menu.subtitle_selected.connect(_on_subtitle_selected)
	recent_menu.subtitle_picker_cancelled.connect(_on_subtitle_picker_cancelled)
	recent_menu.background_audio_provider = background_audio.snapshot
	recent_menu.music_requested.connect(func(): _show_music_management(false))
	recent_menu.online_panoramas_requested.connect(_show_online_panoramas)
	recent_menu.tool_requested.connect(_open_toolbox)
	recent_menu.translation_service_changed.connect(func(): preload("res://scripts/translation_service.gd").save(settings); settings.save(settings_path))
	recent_menu.recent_model_chosen.connect(func(row: Dictionary) -> void:
		_open_model_viewer(row, _model_folder_rows(), "library"))
	recent_menu.model_file_chosen.connect(func(uri: String, title: String, bytes: int) -> void:
		_late.need("models")
		if scenery: scenery.offer_model(uri, title, bytes))
	recent_menu.puzzle_requested.connect(_open_puzzle_hub)
	recent_menu.puzzle_progress_provider=func(): return puzzle_game!=null and puzzle_game.has_progress()
	recent_menu.puzzle_mode_provider=func(): return puzzle_game!=null and puzzle_game.is_mode_enabled()
	recent_menu.music_toggle_requested.connect(background_audio.toggle_pause)
	recent_menu.audio_preview_requested.connect(background_audio.preview_audio)
	recent_menu.directory_song_requested.connect(background_audio.play_directory_file)
	recent_menu.directory_playlist_requested.connect(_choose_directory_playlist)
	recent_menu.directory_retry_requested.connect(background_audio.retry_directory_import)
	background_audio.directory_import_finished.connect(recent_menu.directory_music.import_finished)
	recent_menu.audio_preview_stopped.connect(background_audio.stop_preview)
	recent_menu.audio_preview_scrubbed.connect(background_audio.scrub_preview)
	recent_menu.storage_eject_requested.connect(_on_storage_eject_requested)
	recent_menu.storage_removed.connect(_release_storage_readers)
	recent_menu.layout_requested.connect(_toggle_library_layout)
	recent_menu.setting_changed.connect(_on_setting_changed)
	recent_menu.setting_previewed.connect(_on_playback_adjustment)
	_connect_session_controls(recent_menu)
	add_child(recent_menu)
	if Engine.has_singleton("QuestPlayer"):
		var plugin := Engine.get_singleton("QuestPlayer")
		display.configure_headset(plugin)
		recent_menu.attach_platform(plugin)
		recent_menu.web_browser.netflix.configure(self, OS.has_feature("quest"))
		plugin.connect("mpv_debug_command", _on_display_debug_command)
		if plugin.has_signal("diagnostic_log"): plugin.connect("diagnostic_log", _on_diagnostic_log)
		# Deferred like every pause-sensitive plugin signal: see the capabilities_ready note below.
		if plugin.has_signal("external_input"): plugin.connect("external_input", _on_external_input, CONNECT_DEFERRED)
		Input.joy_connection_changed.connect(func(device: int, connected: bool) -> void:
			controller_diagnostics.joypad_connection(Time.get_ticks_msec(), device, connected, Input.get_joy_guid(device), Input.is_joy_known(device)))
		_apply_memory_mode(plugin)
		if PlatformMethods.supports(plugin, "set_mpv_alpha_fps"):
			plugin.set_mpv_alpha_fps(_alpha_fps())
		if PlatformMethods.supports(plugin, "set_mpv_alpha_mask_blend"):
			plugin.set_mpv_alpha_mask_blend(_alpha_mask_blend())
		if PlatformMethods.supports(plugin, "set_depth_render_mode"):
			plugin.set_depth_render_mode(_depth_render_mode())
		if PlatformMethods.supports(plugin, "set_depth_layer_platform"):
			plugin.set_depth_layer_platform(DisplayController.package_kind())
		if PlatformMethods.supports(plugin, "set_depth_edge_steady"):
			plugin.set_depth_edge_steady(DepthEdgeSteady.load_enabled(settings))
		if PlatformMethods.supports(plugin, "set_depth_edge_fade"):
			plugin.set_depth_edge_fade(DepthEdgeFade.load_enabled(settings))
		if PlatformMethods.supports(plugin, "set_depth_eyes"):
			plugin.set_depth_eyes(DepthEyes.mode())
		if PlatformMethods.supports(plugin, "set_depth_motion"):
			plugin.set_depth_motion(DepthMotion.mode(DepthMotion.load_value(settings)))
		if PlatformMethods.supports(plugin, "set_depth_full_size"):
			plugin.set_depth_full_size(DepthFullSize.load_enabled(settings, modern_gpu))
		if PlatformMethods.supports(plugin, "set_depth_text_protection"):
			plugin.set_depth_text_protection(false)
		video.set_alpha_edge(_alpha_edge_value("alpha_feather"), _alpha_edge_value("alpha_shrink"))
	video.depth_text_protection = false
	player_menu = _create_player_menu()
	player_menu.ui_prefs = ui_prefs
	video.danmaku.restore(settings)
	video.danmaku.menu = player_menu
	player_menu.danmaku_panel.player = video.danmaku
	recent_menu.danmaku_form.player = video.danmaku
	recent_menu.name_page.captures = video.captures
	player_menu.state_provider = _menu_state
	video.listening.auto_started.connect(player_menu.on_listening_auto_started)
	player_menu.point_pictures.platform = video.platform
	player_menu.press_held = _press_held
	player_menu.favorite_provider = _favorite_state
	player_menu.favorite_requested.connect(_toggle_favorite)
	player_menu.action_requested.connect(_on_menu_action)
	player_menu.cast_requested.connect(cast_session.command)
	player_menu.recent_requested.connect(_show_recent_menu)
	player_menu.seek_requested.connect(_on_menu_seek)
	player_menu.bookmark_requested.connect(_on_bookmark_request)
	player_menu.bookmark_loop_requested.connect(_on_bookmark_loop_request)
	player_menu.bookmark_mode_requested.connect(_on_bookmark_mode_requested)
	player_menu.setting_requested.connect(_on_player_setting)
	player_menu.volume_requested.connect(_on_menu_volume)
	player_menu.file_audio_requested.connect(_on_file_audio)
	player_menu.whisper_haptic.connect(_on_whisper_haptic)
	player_menu.adjustment_requested.connect(_on_playback_adjustment)
	player_menu.screen_lock_blocked.connect(func(hand: String): screen_edit_lock.deny(hand, "menu"))
	if player_menu.has_signal("space_lock_blocked"):
		player_menu.space_lock_blocked.connect(func(hand: String): if hand in ControllerBindings.HANDS: _scene_target_pulse(hand))
	player_menu.adjustment_committed.connect(_on_player_adjustment_committed)
	player_menu.subtitle_requested.connect(video.set_subtitle_track)
	player_menu.secondary_subtitle_requested.connect(video.dual_subtitles.select)
	player_menu.subtitle_files_requested.connect(video.request_subtitle_files)
	player_menu.subtitle_search_requested.connect(video.subtitle_search.request)
	player_menu.subtitle_file_requested.connect(func(filename): video.select_subtitle_file(filename, false, video.dual_subtitles.editing_secondary))
	player_menu.subtitle_browse_requested.connect(_begin_subtitle_browse)
	player_menu.depth_strength_requested.connect(_on_depth_strength.bind(false))
	player_menu.depth_strength_committed.connect(_save_depth_strength.bind(false))
	_connect_session_controls(player_menu)
	add_child(player_menu)
	video.captures.saved.connect(_on_capture_saved)
	video_menu = player_menu
	video_menu.quest_hybrid = recent_menu.quest_hybrid
	photo_menu = PhotoHost.new()
	photo_menu.ui_prefs = ui_prefs
	photo.animation.app_focused = func(): return _input_focused() and not _background_app_paused
	photo_menu.state_provider = _photo_menu_state
	photo_menu.press_held = _press_held
	photo_menu.favorite_provider = _favorite_state
	photo_menu.favorite_requested.connect(_toggle_favorite)
	photo_menu.queue_provider = func(): return photo.queue
	photo_menu.action_requested.connect(_on_photo_action)
	for menu in [video_menu, photo_menu]:
		if menu is PlayerMenu and recent_menu is LibraryMenu: menu.sample_guide_used.connect(recent_menu.sample_tried)
	photo_menu.online.platform = platform_plugin
	photo_menu.online_image_requested.connect(_open_online_panorama)
	photo_menu.adjustment_requested.connect(_on_photo_adjustment)
	photo_menu.setting_requested.connect(_on_photo_adjustment)
	photo_menu.adjustment_committed.connect(_save_photo_adjustments)
	photo_menu.depth_strength_requested.connect(_on_depth_strength.bind(true))
	photo_menu.depth_strength_committed.connect(_save_depth_strength.bind(true))
	photo_menu.recent_requested.connect(_show_recent_menu)
	_connect_session_controls(photo_menu)
	add_child(photo_menu)
	music_menu = MusicMenu.new(); music_menu.audio = background_audio
	music_menu.close_requested.connect(_close_music_menu)
	music_menu.favorite_provider = func(uri: String) -> Dictionary: return {"selected": favorites.contains(uri), "locked": favorites.locked}
	music_menu.favorite_requested.connect(_toggle_song_favorite)
	music_menu.import_requested.connect(_begin_audio_import)
	music_menu.destination_selected.connect(_import_directory_music)
	_connect_session_controls(music_menu); add_child(music_menu)
	if not _late.staged: _make_scenery()
	video_menu.expanded_library = recent_menu
	photo_menu.expanded_library = recent_menu
	menu_composition = MenuComposition.new()
	add_child(menu_composition)
	if OS.is_debug_build(): # capture-density experiments; applies at launch
		menu_composition.debug_pixel_scale = float(settings.get_value("debug", "menu_layer_scale", 0.0))
		menu_composition.debug_bands = bool(settings.get_value("debug", "menu_layer_bands", false))
	# QIYU's Monado composites any extra layer through a scratch image at its recommended 1440 view
	# size before distortion, and has no layer filter settings: quad menus are resampled twice. In
	# the eye buffer they ride the single-projection fast path at the raised QIYU render scale.
	# The VR700 runtime does the same: on the Dream Pro the control bar's quad layer cut playback
	# from 55 to 15 FPS (log ). Menus there in the eye buffer, and the mono playback menu
	# below without its equirect layer, keep the single projection layer: adapted from JZW5614's
	# Dream Pro community fork, https://github.com/JZW5614/Thru3D-Media-Player-for-dream-pro (d47eb9d5b).
	menu_composition.eye_buffer_only = _eye_buffer_menus()
	menu_composition.configure(origin, camera, display, ([recent_menu, video_menu, photo_menu, music_menu] + ([scenery_menu] if scenery_menu else [])), low_end_gpu)
	menu_composition.register_companion(vr_passthrough_menu)
	menu_composition.register_companion(corner_zoom)
	if book: _register_book()
	if toolbox: menu_composition.register_menu(toolbox)
	if pc_desktop: _register_pc_desktop()
	menu_composition.register_companion(ChineseInput.ensure(origin))
	ChineseInput.popup.visibility_changed.connect(_on_keyboard_visibility_changed)
	# Menus drawn into the eye buffer (QIYU's sharp menus, or no quad layers) met the scenery's depth
	# and the web page's tile: seats hid them and the page covered the keyboard (QIYU user,
	# 2026-11-18). Composition layers always draw above both; keep these above too.
	_menus_over_scene = not desktop and not menu_composition.enabled
	if _menus_over_scene:
		WebBrowserPage.over_scene = true
		ChineseInput.ensure(origin).lifted = true
		for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, ChineseInput.ensure(origin)]:
			if menu: menu.set_scene_overlay(true)
	ChineseInput.head_provider = _head_pose
	ChineseInput.on_open = _on_chinese_keyboard_opened
	recent_menu.web_browser.web_vr = bool(settings.get_value("web", "webxr", false))
	WebVr.prepare(recent_menu.web_browser.web_vr)
	recent_menu.web_browser.configure_quality(low_end_gpu, str(settings.get_value("web", "clarity", recent_menu.web_browser.vendor_clarity(QiyuController.runtime, QiyuController.vr700))))
	recent_menu.web_browser.picture_quality = bool(settings.get_value("web", "picture_quality", false))
	recent_menu.web_browser.pause_on_handoff = bool(settings.get_value("web", "pause_on_handoff", false))
	recent_menu.web_browser.cinema_screen_default = bool(settings.get_value("web", "cinema_screen", false))
	recent_menu.web_browser.keep_background = _alpha_keep_background()
	recent_menu.web_browser.depth_backend = _depth_backend()
	recent_menu.web_browser.depth_model = DepthModel.load_value(settings)
	recent_menu.web_browser.depth_motion = DepthMotion.load_value(settings)
	recent_menu.web_browser.curve = WebBrowserBend.normalize_degrees(settings.get_value("web", "curve_degrees", 0.0))
	# The browser keeps its own look where the player's old shared defaults were saved; videos no longer read it.
	web_picture = Video.PictureMemory.new().load_defaults(settings)
	recent_menu.web_browser.picture_provider = func() -> Variant: return web_picture
	if QiyuController.runtime or QiyuController.vr700:
		DiagnosticLog.record("qiyu_display", {"vr700": QiyuController.vr700, "menu_eye_buffer": menu_composition.eye_buffer_only,
			"menu_layers": menu_composition.enabled, "menu_fallback": menu_composition.fallback_reason,
			"menus_over_scene": _menus_over_scene,
			"page_color": QiyuController.page_decode, "web_clarity": recent_menu.web_browser.clarity,
			"display_quality": display_quality, "render_scale": display.render_scale})
	recent_menu.web_browser.window_created = func(window):
		# Browser windows deliberately live outside the player's subtree.
		view_follow.register_window(window)
		menu_composition.register_companion(window)
		if _menus_over_scene: window.set_scene_overlay(true)
		_connect_session_controls(window.effect_controls)
	menu_composition.register_companion(disc_menu_bar)
	photo_magazine_controls = PhotoMagazineControls.new(); add_child(photo_magazine_controls)
	photo_magazine_controls.setup(self)
	menu_composition.register_companion(photo_magazine_controls)
	screen_rotation_control = ScreenRotationControl.new(); add_child(screen_rotation_control)
	screen_rotation_control.head_pointers = _head_rays
	menu_composition.register_companion(screen_rotation_control)
	screen_edit_lock.setup()
	hand_lock.setup()
	_note_step("menus")
	mono_menu_capture = MonoMenuCapture.new(); add_child(mono_menu_capture)
	mono_menu_capture.configure(camera, menu_composition, _mono_playback_menu, low_end_gpu, false, QiyuController.vr700)
	background = Background.new()
	if not settings.has_section_key("appearance", "background"):
		# Only a new profile adopts the terrace default. Older profiles keep their original cinema.
		settings.set_value("appearance", "background", Background.normalize_choice("aegean_terrace") if load_result == ERR_FILE_NOT_FOUND else "cinema")
		settings.save(settings_path)
	background.choice = Background.normalize_choice(str(settings.get_value("appearance", "background", "cinema")))
	background.custom_path = str(settings.get_value("appearance", "custom_path", ""))
	background.custom_title = str(settings.get_value("appearance", "custom_title", ""))
	background.custom_orientation = int(settings.get_value("appearance", "custom_orientation", 1))
	background.yaw = fposmod(float(settings.get_value("appearance", "background_yaw", 0.0)), 360.0)
	background.brightness = clampf(float(settings.get_value("appearance", "background_brightness", 1.0)), 0.5, 1.25)
	background.changed.connect(_on_background_changed)
	background.custom_saved.connect(_on_custom_background_saved)
	# Before any scene exists: each one is covered as it arrives, until its shaders are compiled.
	shader_warmup = ShaderWarmup.new()
	shader_warmup.name = "ShaderWarmup"
	add_child(shader_warmup)
	shader_warmup.setup(xr_camera, settings, settings_path)
	if video.has_method("shader_samples"): shader_warmup.playback_samples = video.shader_samples
	if CinemaFeature.enabled():
		cinema_environment = CinemaEnvironment.new()
		grand_cinema_environment = cinema_environment
		add_child(cinema_environment)
		cinema_environment.seat_posture = _seat_posture
		cinema_environment.hall_id = CinemaHalls.restore(settings)
		cinema_environment.saved_seat = CinemaHalls.seat(settings, cinema_environment.hall_id)
		cinema_environment.wall_art = CinemaHalls.art(settings)
		cinema_environment.set_screen_light(_cinema_screen_light())
		cinema_environment.configure(xr_origin, xr_camera)
		cinema_environment.view_relocated.connect(_on_cinema_view_relocated)
		cinema_environment.changed.connect(_on_cinema_environment_changed)
		cinema_environment.seat_hovered.connect(_on_cinema_seat_hovered)
	if CinemaFeature.enabled():
		_late.add("concert", ["res://scripts/environments/galaxy_concert/concert.gd"], _make_concert, background.choice == "galaxy_concert")
	if CinemaFeature.enabled() and ResourceLoader.exists(Background.TERRACE):
		_late.add("terrace", ["res://scripts/environments/aegean_terrace.gd"], _make_terrace, background.choice == "aegean_terrace")
	if CinemaFeature.enabled() and Background.private_beach_available():
		_late.add("beach", ["res://scripts/environments/private_beach_interaction.gd"], _make_beach, background.choice == "private_beach")
	add_child(background)
	# Only the model viewer has an independent background.
	model_background = Background.new()
	model_background.directory = "user://model_backgrounds"
	model_background.choice = str(settings.get_value("model_background", "background", "wireframe"))
	if model_background.choice in ["cinema", "private_beach", "galaxy_concert", "aegean_terrace", "magic_cottage", "christmas_cabin"]: model_background.choice = "wireframe"
	model_background.custom_path = str(settings.get_value("model_background", "custom_path", ""))
	model_background.custom_title = str(settings.get_value("model_background", "custom_title", ""))
	model_background.custom_orientation = int(settings.get_value("model_background", "custom_orientation", 1))
	model_background.yaw = fposmod(float(settings.get_value("model_background", "background_yaw", 0.0)), 360.0)
	model_background.brightness = clampf(float(settings.get_value("model_background", "background_brightness", 1.0)), 0.5, 1.25)
	model_background.changed.connect(_on_background_changed)
	add_child(model_background)
	atmosphere = preload("res://scripts/atmosphere/atmosphere_controller.gd").new(); atmosphere.setup(self); add_child(atmosphere)
	# A scene of the viewer's own is what they see behind the library: it comes first, not last.
	var own_scene: bool = background.choice == "dark" and not str(settings.get_value("scene_import", "active", "")).is_empty()
	_late.add("scenery", ["res://scripts/scenery_menu.gd", "res://scripts/scenery_controller.gd"], _start_scenery.bind(load_result == ERR_FILE_NOT_FOUND), own_scene or background.choice == "custom")
	_late.add("scenes", ["res://scripts/scene_import/scene_import_controller.gd", "res://scripts/scene_import/scene_decor.gd"], _make_scenes, own_scene)
	_late.add("models", ["res://scripts/model_viewer/model_viewer.gd"], _make_model_viewer)
	_late.add("doodle", ["res://scripts/toolbox/doodle_session.gd"], _make_doodle)
	_late.add("co_watch", ["res://scripts/co_watch/co_watch.gd"], _make_co_watch)
	if Engine.has_singleton("QuestPlayer"):
		platform_plugin = Engine.get_singleton("QuestPlayer")
		if PlatformMethods.supports(platform_plugin, "crash_trail"): DiagnosticLog.trail_sink = platform_plugin
		DiagnosticLog.trail("ui.layout", ui_prefs.layout)
		preload("res://scripts/translation_service.gd").load_settings(settings, platform_plugin, _on_translation_key_rejected)
		hand_trial.start(platform_plugin, OS.has_feature("pico"))
		gaze_pinch.lands = _gaze_lands
		gaze_pinch.start(platform_plugin, OS.has_feature("pico"), not bool(settings.get_value("ui", "eye_pointing", true)))
		# Check the device even if the gaze extension was not requested on this run.
		var space_pro: bool = PlatformMethods.supports(platform_plugin, "is_space_pro") and platform_plugin.is_space_pro()
		controller_presence.space_pro = _pico_build and space_pro
		_pico_wrist_aim = _pico_build and not display.on_wrong_package() and not space_pro
		# Godot creates trackers at action-set setup, even before a mouse is connected.
		_mouse_tracker = XRServer.get_tracker(XRMouse.TRACKER) as XRPositionalTracker
		if OS.has_feature("pico"): Log.record("xr_mouse", {"phase": "start", "tracker": _mouse_tracker != null})
		# Without that tracker PICO gives an immersive window no mouse events unless it captures the pointer.
		_captures_mouse = _pico_build and _mouse_tracker == null and not display.on_wrong_package() and PlatformMethods.supports(platform_plugin, "capture_mouse")
		_sync_mouse_capture()
		# The eye switch sits on the Gestures tab, and a headset that points with the eyes is used with
		# bare hands: Controls opens there rather than on the controller tab.
		if gaze_pinch.offered(): recent_menu.controls_page.mode = 1
		HandPointer.runtime_value_pinch = gaze_pinch.runtime_value_pinch(OS.has_feature("pico"))
		_sync_native_privacy()
		_sync_server_report_interval()
		if PlatformMethods.supports(platform_plugin, "set_ui_language"):
			platform_plugin.set_ui_language(I18n.choice)
		# Plugin signals run on Godot's GL thread through GLSurfaceView's event queue, which drains
		# before the EGL context is current again after a pause. A menu refresh there creates mesh
		# buffers that silently stay 0 and the next draw reads vertices from address 0 (Quest 2
		# resume crash with a menu open). Deferred handlers run in the main loop with the context.
		platform_plugin.connect("capabilities_ready", _on_capabilities_ready, CONNECT_DEFERRED)
		platform_plugin.connect("android_lifecycle", _on_android_lifecycle, CONNECT_DEFERRED)
		platform_plugin.connect("rvm_benchmark_result", _on_rvm_result)
		for kind in ["state", "frame", "error"]:
			platform_plugin.connect("controlled_" + kind, _on_controlled_event.bind(kind))
		request_capabilities()
	else:
		Log.record("android_plugin_unavailable", {"desktop_preview": desktop})
	report_timer = Timer.new()
	report_timer.wait_time = REPORT_INTERVAL
	report_timer.timeout.connect(_on_report_timer)
	cast_session.bind(self, video.platform)
	if video.PlatformMethods.supports(video.platform, "external_playback_offer"):
		video.platform.external_playback_offer(bool(settings.get_value("library", "external_videos", true)))
	_sync_airplay_password()
	airplay_session = preload("res://scripts/airplay_window.gd").new()
	add_child(airplay_session)
	airplay_session.bind(self, video.platform)
	_note_step("rooms")
	add_child(report_timer)
	report_timer.start()
	_update_status()
	if not OS.get_cmdline_user_args().has("--mpv-diagnostic-2d"):
		_late.add("puzzle", ["res://scripts/puzzle/puzzle_host.gd"], _make_puzzle)
		var startup_logo := preload("res://scripts/startup_logo.gd").new(preload("res://scripts/launch.gd").presented)
		startup_logo.ready_to_present = func(): return display.preview or (_input_focused() and _head_tracked())
		startup_logo.interrupted = func(): return _active_menu() != null or _has_open_media() or (puzzle_game != null and puzzle_game.active)
		startup_logo.preparing = func() -> bool:
			var waiting := _startup_scene_pending()
			if waiting: shader_warmup.behind_logo = true
			return waiting
		startup_logo.compiled = func() -> float: return shader_warmup.progress()
		startup_logo.opening = func():
			shader_warmup.behind_logo = false
			_show_recent_menu()
		startup_logo.tree_exited.connect(func():
			if is_instance_valid(shader_warmup): shader_warmup.behind_logo = false)
		startup_logo.finished.connect(func():
			if _active_menu() == null and not _has_open_media() and not (puzzle_game and puzzle_game.active): _show_recent_menu())
		camera.add_child(startup_logo)
		startup_logo.preparing.call() # black from the first frame on, like the launch scene
	Log.record("ui_ready", {"library_visible": recent_menu.visible, "player_visible": player_menu.visible,
		"diagnostics_visible": status_label.visible, "calibration_visible": calibration_board.visible,
		"menu_selection": "controller_ray_trigger_or_hand_pinch"})
	Log.record("app_started", {"version": ProjectSettings.get_setting("application/config/version"), "os": OS.get_name(), "steps": _start_steps})
	if OS.is_debug_build() and OS.get_name() == "Android":
		if FileAccess.file_exists("user://test_toolbox_camera"):
			add_child(preload("res://scripts/toolbox/tool_probe.gd").new())
		if FileAccess.file_exists("user://test_doodle"):
			add_child(preload("res://scripts/toolbox/doodle_probe.gd").new())

## The room this launch opens in is still being read, placed or compiled. What cannot be read has an
## error and is not waited for.
func _startup_scene_pending() -> bool:
	if shader_warmup.pending(): return true
	match background.choice:
		"magic_cottage": return _cottage_presented and (cottage == null or not cottage.visible)
		"christmas_cabin": return _cabin_presented and background.error.is_empty() and not _cabin_aligned
		"cinema", "private_beach", "galaxy_concert", "aegean_terrace":
			var room := environment_for_background(background.choice)
			return room != null and not room.is_ready and room.error.is_empty()
		"dark": return scene_import != null and not scene_import.pending_id.is_empty()
	return background.loading

## The room, the library or a late part is still being put together, and somebody waits for it. An idle menu
## lets the headset slow its processor down: Quest 3 read and built the beach that way (2027-01-02).
## Something that never arrives does not keep the speed up for good.
const GETTING_READY_MS := 60000
var _ready_since := -1
func _getting_ready(now_ms: int) -> bool:
	if not (_startup_scene_pending() or (_late.staged and _late.waiting()) or (scenery != null and scenery.global_background_pending())):
		_ready_since = -1
		return false
	if _ready_since < 0: _ready_since = now_ms
	return now_ms - _ready_since < GETTING_READY_MS

## When each part of the start was done, in ms since the launch. The headset takes three seconds for what the
## PC does in a quarter of one, so only its own log can say where they go (2027-01-02).
var _start_steps := {}
func _note_step(step: String) -> void:
	_start_steps[step] = Time.get_ticks_msec()

func _make_toolbox() -> void:
	toolbox = load("res://scripts/toolbox/tool_session.gd").new()
	toolbox.name = "Toolbox"
	add_child(toolbox)
	toolbox.completed.connect(_toolbox_completed)
	toolbox.confirmed.connect(_on_whisper_haptic)
	toolbox.restore_camera(settings.get_value("toolbox","camera",{}))
	toolbox.camera_settings_changed.connect(func(values: Dictionary):
		settings.set_value("toolbox","camera",values)
		settings.save(settings_path))
	if menu_composition: menu_composition.register_menu(toolbox)

func _make_pc_desktop() -> void:
	pc_desktop = load("res://scripts/toolbox/pc_desktop.gd").new()
	pc_desktop.name = "PcDesktop"
	pc_desktop.move_handle = eye_move_handle
	pc_desktop.hand_lock = hand_lock
	pc_desktop.passthrough_window = passthrough_window
	_connect_session_controls(pc_desktop)
	add_child(pc_desktop)
	pc_desktop.passthrough_changed.connect(_update_background)
	pc_desktop.gamepad_claimed.connect(func(): _apply_external(external_input.release_gamepad()))
	if menu_composition: _register_pc_desktop()

func _register_pc_desktop() -> void:
	menu_composition.register_menu(pc_desktop)
	menu_composition.register_companion(pc_desktop.screen.menu_shortcut)

func _make_book() -> void:
	# Reading mode owns its scene, input and controls; it only borrows history and settings.
	book = load("res://scripts/book_reader.gd").new()
	book.name = "BookReader"
	add_child(book)
	book.catalog = video.recent_files
	book.restore_settings(settings)
	book.save_settings = func() -> void: settings.save(settings_path)
	book.head_provider = _head_pose
	book.closed.connect(_on_book_closed)
	book.felt.connect(_on_book_felt)
	book.scene_wand_chosen.connect(func(style: String): _on_setting_changed("attic_wand", style))
	book.library_requested.connect(_show_recent_menu)
	book.bar.scene_requested.connect(_open_scenery)
	book.floor_provider = _book_floor
	book.picture_wanted.connect(_begin_book_picture)
	if video: book.narration.models = video.narration.models
	book.narration.personal_voices = func() -> Array: return video.narration.voice_manager_snapshot().get("narration_personal_voices", []) if video else []
	if recent_menu: book.bar.quest_hybrid = recent_menu.quest_hybrid
	book.bar.audio_state = background_audio.snapshot
	book.bar.music_toggle = background_audio.toggle_pause
	book.bar.music_requested.connect(_show_book_music)
	book.bar.favorite_state = _favorite_state
	book.bar.favorite_requested.connect(_toggle_favorite)
	if menu_composition: _register_book()

func _register_book() -> void:
	if not display.preview: book.layers.configure(xr_origin, display, low_end_gpu)
	# The reading ring is a menu like the others: drawn in the eye buffer it was resampled and soft.
	menu_composition.register_menu(book.bar)

func _make_scenery() -> void:
	scenery_menu = load("res://scripts/scenery_menu.gd").new()
	_connect_session_controls(scenery_menu); add_child(scenery_menu)
	scenery_menu.visibility_changed.connect(func(): if scenery_menu.visible and pc_desktop: pc_desktop.suspend_for_scene())
	scenery = load("res://scripts/scenery_controller.gd").new(); add_child(scenery)

func _start_scenery(first_run: bool) -> void:
	if not scenery: _make_scenery()
	scenery.setup(self, scenery_menu, first_run)
	if _late.staged:
		menu_composition.register_menu(scenery_menu)
		if _menus_over_scene: scenery_menu.set_scene_overlay(true)
		_refresh_session_controls()

func _make_scenes() -> void:
	_late.need("scenery")
	var scene_import_script := load("res://scripts/scene_import/scene_import_controller.gd") as GDScript
	if scene_import_script:
		scene_import = scene_import_script.new()
		add_child(scene_import)
		scene_import.view_relocated.connect(_on_room_view_relocated)
		scene_import.sound.changed.connect(func() -> void: _place_sound(_sound_choice))
		scene_import.setup(self)
		scenery.watch_scene_library(scene_import.library)
		scenery_menu.scene_import = scene_import
		scene_decor = load("res://scripts/scene_import/scene_decor.gd").new()
		add_child(scene_decor)
		scene_decor.setup(self)
		scene_props = scene_decor.props
		prop_hands = ScenePropHands.new(scene_props)
		scenery_menu.scene_decor = scene_decor

func _make_model_viewer() -> void:
	_late.need("scenes")
	if scene_decor: _setup_model_viewer()

func _make_doodle() -> void:
	doodle = load("res://scripts/toolbox/doodle_session.gd").new()
	doodle.name = "Doodle"
	add_child(doodle)
	doodle.setup(self)
	if menu_composition: menu_composition.register_menu(doodle.panel)

func _make_co_watch() -> void:
	_late.need("scenes")
	var co_watch_script := _co_watch_script()
	if co_watch_script and co_watch_script.offered():
		co_watch = co_watch_script.new()
		co_watch.name = "CoWatch"
		add_child(co_watch)
		co_watch.setup(self)

func _make_concert() -> void:
	concert_environment = load("res://scripts/environments/galaxy_concert/concert.gd").new()
	concert_environment.name = "ConcertEnvironment"
	add_child(concert_environment)
	concert_environment.low_end = low_end_gpu
	concert_environment.seat_posture = _seat_posture
	concert_environment.configure(xr_origin, xr_camera)
	concert_environment.view_relocated.connect(_on_cinema_view_relocated)
	concert_environment.changed.connect(_on_cinema_environment_changed)
	concert_environment.tracking_paused = not _input_focused()
	_apply_cheering()

func _concert_active() -> bool:
	return concert_environment != null and concert_environment.active

func _make_terrace() -> void:
	terrace_environment = load("res://scripts/environments/aegean_terrace.gd").new()
	terrace_environment.name = "TerraceEnvironment"
	add_child(terrace_environment)
	terrace_environment.low_end = low_end_gpu
	terrace_environment.seat_posture = _seat_posture
	terrace_environment.set_screen_light(_cinema_screen_light())
	_apply_terrace_settings()
	terrace_environment.configure(xr_origin, xr_camera)
	terrace_environment.view_relocated.connect(_on_cinema_view_relocated)
	terrace_environment.changed.connect(_on_cinema_environment_changed)
	terrace_environment.tracking_paused = not _input_focused()

func _apply_terrace_settings() -> void:
	if not terrace_environment: return
	var chosen := _terrace_options()
	terrace_environment.time_mode = chosen.time
	terrace_environment.pool_reflection = chosen.pool
	terrace_environment.volume = chosen.volume

## Read by the scene menu whether or not the terrace has been prepared.
func _terrace_options() -> Dictionary:
	return TerraceOptions.read(settings)

func _terrace_active() -> bool:
	return terrace_environment != null and terrace_environment.active

## Scenes with a single seat before a screen that is neither moved nor bent.
func _one_seat_scene() -> bool:
	return _concert_active() or _terrace_active()

func _apply_cheering() -> void:
	if concert_environment:
		concert_environment.preview_volume(_concert_volume())
		concert_environment.configure_cheering(str(settings.get_value("galaxy_concert","color","#37ecfa")),
			settings.get_value("galaxy_concert","wave",false) == true,
			settings.get_value("galaxy_concert","lights",true) == true)

## Like the wristwatch, only consume tracked poses. The controller's aim can be
## stabilised by the runtime and cannot reliably represent a tip moving on an arc.
func _concert_grip(hand: String) -> Variant:
	if concert_environment and concert_environment.console_hover.has(hand): return null
	if hand_lock.blocked(hand) or _watch_owned or _ray_reveal.has(hand): return null
	var tracker := _hand_tracker(hand)
	if HandPointer.is_optical(tracker):
		# The three tracked positions already define the palm plane. A runtime
		# can still locate the wrist when it has to infer wrist orientation.
		var space := _watch_space()
		var world_scale := XRServer.world_scale
		if not space.is_finite() or not is_finite(world_scale) or world_scale <= 0.: return null
		var base := XRHandTracker.HAND_JOINT_WRIST
		var index := XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL
		var pinky := XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL
		var flags := HandPointer.POSITION_FLAGS
		if tracker.get_hand_joint_flags(base) & flags != flags or tracker.get_hand_joint_flags(index) & flags != flags \
				or tracker.get_hand_joint_flags(pinky) & flags != flags: return null
		var wrist := space * (tracker.get_hand_joint_transform(base).origin * world_scale)
		var a := space * (tracker.get_hand_joint_transform(index).origin * world_scale)
		var b := space * (tracker.get_hand_joint_transform(pinky).origin * world_scale)
		if not wrist.is_finite() or not a.is_finite() or not b.is_finite() or a.distance_squared_to(b)<.0003: return null
		var y := (a-b).normalized()
		var palm := (a+b)*.5
		var x := y.cross(wrist-palm)
		if x.length_squared()<.00001: return null
		x = x.normalized()
		return Transform3D(Basis(x,y,x.cross(y)),palm)
	if not _controller_allowed(hand): return null
	var actions := _hand_action_tracker(hand)
	if not actions or not actions.has_pose("grip"): return null
	var grip := actions.get_pose("grip")
	if not grip.has_tracking_data or grip.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	# OpenXR grip -Z runs from little finger to thumb on either controller.
	# The baton and optical hand poses use +Y along that same axis.
	var pose: Transform3D = xr_origin.global_transform * grip.get_adjusted_transform()
	return Transform3D(Basis(pose.basis.x, -pose.basis.z, pose.basis.y), pose.origin)

# This is a fixed object on the mixing rail. It shares the normal scene
# pointer and has no dependence on grip tracking or the cheer preference.
func _concert_key(hand: String, ray: Variant) -> Dictionary:
	if ray == null or not _concert_active(): return {}
	var hit: Dictionary = concert_environment.console_hit(ray)
	if hit.is_empty(): return {}
	if hand != "desktop" and (hand_lock.blocked(hand) or _chord_held(hand)): return {}
	if _cinema_input_blocked() or _watch_owned or (book and book.active) or (doodle and doodle.active) \
		or _props_live() or _aiming_at_picture() or not screen_edit_lock.capture.is_empty() \
		or (not display.preview and not _head_tracked()): return {}
	if pc_desktop and pc_desktop.active and (not pc_desktop.leaves_scene() or pc_desktop.takes_ray(hand, ray, hit.distance)): return {}
	if recent_menu is LibraryMenu and recent_menu.web_browser.active(): return {}
	if video and (video.disc.menu_session or video.pip.capturing() or video.pip.selecting>0 \
		or not video.pip.hit(ray[0],ray[1]).is_empty()): return {}
	if is_instance_valid(airplay_session) and (airplay_session.pip.capturing() \
		or not airplay_session.pip.hit(ray[0],ray[1]).is_empty()): return {}
	return hit

func _concert_press(hand: String) -> bool:
	return _concert_active() and concert_environment.press_console(hand,_concert_key(hand,_ray(hand)))

func _concert_release(hand: String) -> bool:
	if not concert_environment or not concert_environment.console_presses.has(hand): return false
	if concert_environment.release_console(hand,_concert_key(hand,_ray(hand))): _scene_target_pulse(hand)
	_controller_consumed.erase(hand+"/trigger_click")
	_vr_release_guard.erase(hand)
	return true

func _concert_desktop_input(event: InputEvent) -> bool:
	if not display.preview or not _concert_active() or not xr_camera or not event is InputEventMouse: return false
	var ray := [xr_camera.project_ray_origin(event.position),xr_camera.project_ray_normal(event.position)]
	var hit := _concert_key("desktop",ray)
	concert_environment.aim_console("desktop",hit)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed: return concert_environment.press_console("desktop",hit)
		if concert_environment.console_presses.has("desktop"):
			concert_environment.release_console("desktop",hit)
			return true
	return event is InputEventMouseMotion and concert_environment.console_presses.has("desktop")

func _update_concert_hands(delta: float) -> void:
	if not _concert_active(): return
	# Book turns, disc menus and tools can own input even with the transport
	# hidden. A window that has already been placed still permits cheering.
	var streaming: bool = pc_desktop != null and pc_desktop.active
	var blocked: bool = _cinema_input_blocked() or (streaming and not pc_desktop.leaves_scene()) \
		or (doodle != null and doodle.active) or _props_live() or (not display.preview and not _head_tracked()) or not screen_edit_lock.capture.is_empty() \
		or (book and book.active) or _aiming_at_picture() \
		or (video and (video.disc.menu_session or video.pip.capturing() or video.pip.selecting > 0)) \
		or (is_instance_valid(airplay_session) and airplay_session.pip.capturing())
	if blocked or not concert_environment.lights:
		concert_environment.cheer(delta,null,null,blocked)
	else:
		var grips := []
		for hand in ["left_hand", "right_hand"]:
			grips.append(null if streaming and pc_desktop.aims(hand, delta) else _concert_grip(hand))
		concert_environment.cheer(delta,grips[0],grips[1],false)

## Tells a one-seat scene whether its screen is in use, and shows the concert the film for its side screens.
func _sync_scene_film() -> void:
	if not _one_seat_scene(): return
	var host := concert_environment if _concert_active() else terrace_environment
	if pc_desktop and pc_desktop.active:
		# PC streaming uses its own cinema surface. Suppress the idle image behind its
		# letterboxing, and never offer the previous film's frame to the side towers.
		var projected: bool = pc_desktop.screen and pc_desktop.screen.visible and not pc_desktop.screen.cinema.is_empty()
		host.sync_movie(null,projected)
		return
	var fixed: bool = video != null and not photo_active and not portrait_screen.active and video.geometry == Geometry.Geometry.FLAT
	# A page on the screen holds it whatever film came before: a closed VR film keeps its projection.
	var occupied: bool = (video != null and video.browser_screen_owned) or (fixed and (_has_open_media() or video.has_active_presentation()))
	var mirror: bool = occupied and not video.browser_screen_owned and not video.parked \
		and not video.alpha_requested and not video.packed_file and not video._cinema_alpha_overlay
	host.sync_movie(video if mirror else null,occupied)
	if fixed and host == terrace_environment: host.place_picture(video.global_transform * video.flat_pose, video._flat.size, video.screen_rotation, video.layer_trim(0), video.active_mirror())

func _make_beach() -> void:
	beach_environment = load("res://scripts/environments/private_beach_interaction.gd").new()
	add_child(beach_environment)
	beach_environment.beach.screen_hidden = settings.get_value(FreeScreen.BEACH, "free_screen", false) == true
	beach_environment.beach.screen_visibility_committed.connect(_save_free_screen_mode.bind(FreeScreen.BEACH))
	var saved_beach_screen: Variant = settings.get_value("private_beach", "screen", {})
	if saved_beach_screen is Dictionary: beach_environment.saved_screen=saved_beach_screen.duplicate(true)
	else: beach_environment.screen_restore_failed=true
	var saved_beach_view: Variant = settings.get_value("private_beach", "view", {})
	if saved_beach_view is Dictionary: beach_environment.saved_view=saved_beach_view.duplicate(true)
	else: beach_environment.view_restore_failed=true
	beach_environment.seat_posture = _seat_posture
	beach_environment.configure(xr_origin, xr_camera)
	beach_environment.set_hours(_beach_target_hours())
	beach_environment.beach.surf_volume = _beach_volume()
	beach_environment.set_screen_light(float(settings.get_value("private_beach", "screen_light", 1.0)))
	beach_environment.set_low_end(low_end_gpu)
	beach_environment.beach.handheld_pulse.connect(_beach_handheld_pulse)
	beach_environment.hours_committed.connect(func(hours: float) -> void: _on_setting_changed("beach_hours", hours))
	beach_environment.view_relocated.connect(_on_cinema_view_relocated)
	beach_environment.changed.connect(_on_cinema_environment_changed)
	beach_environment.screen_committed.connect(_save_beach_screen)
	beach_environment.view_committed.connect(_save_beach_view)
	beach_environment.tracking_paused = not _input_focused()

func _make_puzzle() -> void:
	puzzle_game = load("res://scripts/puzzle/puzzle_host.gd").new(); puzzle_game.app = self; add_child(puzzle_game)

func _open_puzzle_hub() -> void:
	_late.need("puzzle")
	if puzzle_game: puzzle_game.open_hub()

func _open_scenery(source: Node3D = null) -> void:
	_late.need("scenes")
	if scenery: scenery.open(source)

## Desktop preview: dragging with the mouse moves the picture, the wheel zooms immersive views.
## Evidence for external keyboards/gamepads only; desktop builds use the keyboard as a dev tool.
## External keyboards and gamepads stand in for the standard controllers on the headset.
## Desktop builds keep the keyboard as a development tool.
func _stands_in(event: InputEvent) -> bool:
	return OS.get_name() == "Android" and (event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion)

func _input(event: InputEvent) -> void:
	# On the headset the Android probe drives the mouse cursor (_on_external_mouse). Godot's own
	# mouse events carry flat window positions, which the desktop preview handlers would misread.
	if OS.get_name() == "Android" and event is InputEventMouse and event.device != InputEvent.DEVICE_ID_EMULATION:
		get_viewport().set_input_as_handled(); return
	if not _stands_in(event): return
	# Android owns the forwarded gamepad. Never map duplicate engine events to VR buttons.
	if pc_desktop and pc_desktop.consumes_gamepad(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and _keyboard_replay(event):
		controller_diagnostics.replayed_key(event)
		_menu_worked = true
		get_viewport().set_input_as_handled(); return
	controller_diagnostics.godot_input(Time.get_ticks_msec(), event)
	if recent_menu and recent_menu.controls_page.capturing():
		var source := external_input.capture_source(event)
		if not source.is_empty(): recent_menu.controls_page.capture(source)
		get_viewport().set_input_as_handled(); return
	if event is InputEventKey and event.pressed and (ChineseInput.active() or _text_editor_focused()): _menu_worked = true
	# Typing into the in-app keyboard keeps every key.
	if event is InputEventKey and ChineseInput.active(): return
	# Android's system IME reaches a focused Godot editor as key events: each edit is replayed as
	# backspaces plus the new text. Mapping Backspace to B dropped the backspaces, so every letter
	# appended the whole word again. A release still reaches a slot pressed before editing began.
	if event is InputEventKey and event.pressed and _text_editor_focused(): return
	var changes := external_input.feed(event)
	if not changes.is_empty() or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5): _external_used_ms = Time.get_ticks_msec()
	_apply_external(changes)
	if not changes.is_empty() or event is InputEventJoypadMotion: get_viewport().set_input_as_handled()

func _on_external_input(payload: String) -> void:
	var data: Variant = JSON.parse_string(payload)
	if not data is Dictionary: return
	controller_diagnostics.external(Time.get_ticks_msec(), data)
	if data.get("kind") == "device" and data.get("layer") == "android":
		var had_mouse := external_input.connected("mouse")
		var changed := external_input.note_device(data)
		if pc_desktop and data.get("event") == "removed":
			pc_desktop.mouse_disconnected(int(data.get("device",-1)))
		if had_mouse and not external_input.connected("mouse"):
			var held := xr_mouse.buttons != 0
			xr_mouse.reset()
			if mouse_pointer.owning or held:
				mouse_pointer.reset(); _release_external()
		if changed and recent_menu and recent_menu.controls_page.active() and recent_menu.controls_page.mode == recent_menu.ControlsPage.MAPPING:
			recent_menu.refresh()
		return
	if data.get("layer") == "android" and data.get("kind") in ["mouse", "mouse_motion", "mouse_scroll"]:
		if data.get("pc_touchpad",false):
			if pc_desktop and pc_desktop.active and pc_desktop.state == "live": pc_desktop.external_mouse(data)
			return
		if _mouse_tracker:
			# A sampled hover with no buttons is evidence, not a click source.
			if data.kind == "mouse" and data.get("action") == "move" and not data.get("buttons", 0): return
			if not xr_mouse.accepts(data.kind, false): return
		_on_external_mouse(data); return
	# Keys Godot cannot name (media play/pause, PICO head control 1001) only arrive from Android.
	if data.get("kind") != "key" or data.get("layer") != "android" or not data.has("keycode"): return
	var code := int(data.keycode)
	if not ExternalInput.ANDROID_KEYS.has(code): return
	var pressed: bool = data.get("action") == "down"
	if recent_menu and recent_menu.controls_page.capturing():
		if pressed: recent_menu.controls_page.capture("android:%d" % code)
		return
	_external_used_ms = Time.get_ticks_msec()
	_apply_external(external_input.feed_android(code, pressed))

## Mouse moves turn the cursor; its buttons are external sources like keys ("mouse:<bit>").
func _on_external_mouse(data: Dictionary) -> void:
	if not _input_focused(): return
	if pc_desktop and pc_desktop.active and pc_desktop.state == "live":
		var device := int(data.get("device",-1))
		if device == XRMouse.DEVICE or external_input.devices.get(device,{}).get("mouse",false):
			pc_desktop.external_mouse(data)
		return
	var head: Variant = _head_pose()
	if data.kind == "mouse_motion":
		mouse_pointer.move(float(data.get("dx", 0.0)), float(data.get("dy", 0.0)), head)
		return
	var pressed: Array = []
	var changes: Array[Dictionary]
	if data.kind == "mouse_scroll":
		changes = external_input.feed_wheel(float(data.get("vertical", 0.0)), float(data.get("horizontal", 0.0)), Time.get_ticks_msec(), pressed)
	else:
		changes = external_input.feed_mouse(int(data.get("device", -1)), int(data.get("buttons", 0)), pressed)
		if not pressed.is_empty(): mouse_pointer.press(head)
	# Waiting for a binding: a mouse button binds, except the left one on a dialog button,
	# which still clicks it (otherwise Cancel could only be reached with a controller).
	if not pressed.is_empty() and recent_menu and recent_menu.controls_page.capturing() and not _mouse_on_button(pressed):
		for source in pressed: external_input.forget(source)
		recent_menu.controls_page.capture(pressed[0])
		return
	if data.kind == "mouse_scroll" and mouse_pointer.owning:
		var vertical := float(data.get("vertical", 0.0))
		if is_finite(vertical) and vertical != 0.0:
			var source := "wheel:up" if vertical > 0.0 else "wheel:down"
			var slot: String = external_input.held.get(source, "")
			if not external_input.overrides.has(slot) and _mouse_drag_depth(clampf(vertical, -3.0, 3.0) * 0.1):
				external_input.forget(source)
			elif not external_input.overrides.has(slot) and photo_active and photo.gallery.wrapping() and not _active_menu():
				external_input.forget(source); photo.wrap.wheel(-clampf(vertical, -3.0, 3.0))
	_apply_external(changes)

## A mouse drag consumes the default wheel notch immediately, without leaving a
## stick held after release. Explicit wheel bindings take priority.
func _mouse_drag_depth(metres: float) -> bool:
	var capture := interface_move.capture
	if capture.get("mouse_grip", false) or capture.get("eye_source") == "mouse":
		if capture.targets.all(func(target): return target.kind == "immersive"): return false
		if interface_move.push(metres): _apply_move_distance()
		return true
	var window := _dot_window()
	if window and window.drag.hand == MousePointer.HAND:
		window.title_move.push(metres)
		return true
	var small := _pip_dot_move()
	if small and small.movement.capture.get("external", false) and small.movement.capture.hand == MousePointer.HAND:
		small.movement.push(metres)
		return true
	return false

func _mouse_on_button(pressed: Array) -> bool:
	if pressed != ["mouse:1"]: return false
	var ray: Variant = _ray(MousePointer.HAND)
	return ray != null and bool(recent_menu.ray_hit(ray[0], ray[1]).get("enabled", false))

func _apply_external(changes: Array[Dictionary]) -> void:
	for change in changes:
		var slot: String = change.slot
		var input := slot.get_slice("/", 1)
		# Directions feed _stick(); a second source on a held slot neither presses nor releases it.
		if input in ExternalInput.DIRECTIONS: continue
		if change.pressed and external_input.held.values().count(slot) > 1: continue
		if not change.pressed and external_input.slot_held(slot): continue
		var hand := slot.get_slice("/", 0)
		# Either trigger clicks where the head pointer aims; the release follows its press.
		if change.pressed:
			if input == "trigger_click" and _head_pointer_active(): hand = HEAD_POINTER_HAND
			if input == "trigger_click" and mouse_pointer.owning: hand = MousePointer.HAND
			_external_routes[slot] = hand
		else: hand = _external_routes.get(slot, hand); _external_routes.erase(slot)
		_external_press = true
		if change.pressed: _on_controller_button(input, hand)
		else: _on_controller_release(input, hand)
		_external_press = false

## A key that only repeats what the system keyboard's own field already holds (system_text_input.gd).
func _keyboard_replay(event: InputEventKey) -> bool:
	if not event.pressed and not external_input.held.is_empty(): return false # it may release a held button
	var field := get_viewport().gui_get_focus_owner()
	return field != null and field.has_method("takes") and field.takes(event)

func _text_editor_focused() -> bool:
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return owner is LineEdit or owner is TextEdit

## Releases every controller input an external key still holds (pause, rebinding).
func _release_external() -> void:
	# A forced reset (pause or rebinding) is not a deliberate return to centre.
	if seek_feedback.external and seek_feedback.phase == "preview": stick_controls.suspend()
	var releases: Array[Dictionary] = []
	for slot in external_input.held.values():
		if not releases.any(func(change): return change.slot == slot): releases.append({"slot": slot, "pressed": false})
	external_input.release_all()
	_apply_external(releases)

func _unhandled_input(event: InputEvent) -> void:
	if _vr_passthrough_active(): return
	if _concert_desktop_input(event): return
	if _cabin_gift_desktop_input(event) or _cottage_desktop_input(event) or _cinema_desktop_input(event): return
	if _screen_rotation_mouse_input(event): return
	if puzzle_game and puzzle_game.active:
		puzzle_game.desktop(event); get_viewport().set_input_as_handled(); return
	if photo_active and photo.inspect:
		if event is InputEventMouseMotion:
			_inspect_desktop_ray = [photo.view_camera.project_ray_origin(event.position), photo.view_camera.project_ray_normal(event.position)]
			_update_photo_inspect()
		elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_close_photo_inspect()
		return
	if _active_menu() or not video or _viewer().local_uri.is_empty():
		return
	if photo_active and photo.gallery.wrapping() and event is InputEventMouse:
		_wrap_desktop_input(event); return
	if photo_active and photo.gallery.mode != 0 and event is InputEventMouse:
		var origin: Vector3 = photo.view_camera.project_ray_origin(event.position)
		var direction: Vector3 = photo.view_camera.project_ray_normal(event.position)
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				if photo.gallery.press_pointer("desktop", origin, direction): return
			elif photo.gallery.release_pointer("desktop", origin, direction): return
		elif event is InputEventMouseMotion:
			photo.gallery.update_pointer("desktop", origin, direction)
			if photo.gallery.has_capture(): return
		elif event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and photo.gallery.overview():
			photo.zoom_picture(0.08 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -0.08); return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_turn_picture(-event.relative.x * MOUSE_TURN, -event.relative.y * MOUSE_TURN)
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var forward := 1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
		if photo_active:
			_toggle_photo_inspect()
			if display.preview:
				_inspect_desktop_ray = [photo.view_camera.project_ray_origin(event.position), photo.view_camera.project_ray_normal(event.position)]
			_update_photo_inspect()
		elif _viewer().geometry != Geometry.Geometry.FLAT:
			_viewer().zoom_view(0.05 * forward)
			_show_immersive_adjustment("view_zoom")
			video.commit_stereo_view()
		else:
			_push_screen_by_hand(0.1 * forward)
			_save_screen()

func _unhandled_key_input(event: InputEvent) -> void:
	# Desktop development shortcuts (Tab, T, R...): an external keyboard on the headset must not
	# reach them; it drives the standard controllers through _input instead.
	if OS.get_name() == "Android": return
	if _vr_passthrough_active(): return
	if _cinema_interaction_owns() and not _active_menu() and event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			_cinema_return_to_playback(); get_viewport().set_input_as_handled(); return
		if event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_LEFT, KEY_RIGHT]:
			get_viewport().set_input_as_handled(); return
	if puzzle_game and puzzle_game.active:
		puzzle_game.desktop(event); get_viewport().set_input_as_handled(); return
	if event is InputEventKey and event.pressed and not event.echo:
		if photo_active and photo.inspect and event.keycode in [KEY_ESCAPE, KEY_SPACE]:
			_close_photo_inspect()
			return
		if event.keycode == KEY_TAB:
			_toggle_player_menu()
			return
		var menu := _active_menu()
		if menu:
			if OS.get_name() == "Android":
				return
			if event.keycode == KEY_ESCAPE:
				if menu == music_menu or menu == scenery_menu: _navigate_back()
				else: menu.dismiss()
			elif menu == recent_menu:
				match event.keycode:
					KEY_UP: recent_menu.move_focus(-1)
					KEY_DOWN: recent_menu.move_focus(1)
					KEY_ENTER: recent_menu.activate_desktop()
			return
		if photo_active:
			match event.keycode:
				KEY_LEFT, KEY_RIGHT:
					var next: bool = event.keycode == KEY_RIGHT
					if not photo.inspect or _shortcut_allowed("photo_next" if next else "photo_previous"):
						photo.navigate(photo.side_direction(1 if next else -1))
				KEY_SPACE: _toggle_photo_inspect()
				KEY_R: _reset_picture()
				KEY_P: photo.cycle_projection()
				KEY_S: photo.toggle_stereo()
				KEY_E: photo.toggle_eye_order()
				KEY_O: _show_recent_menu()
			return
		match event.keycode:
			KEY_T:
				_toggle_display()
			KEY_R:
				_recenter()
			KEY_D:
				request_capabilities()
			KEY_O:
				_show_recent_menu()
			KEY_SPACE:
				video.toggle_play()
			KEY_S:
				video.toggle_stereo()
			KEY_P:
				video.cycle_projection()
			KEY_LEFT:
				video.seek_relative(-10000)
			KEY_RIGHT:
				video.seek_relative(10000)
			KEY_L:
				_cycle_playback_mode()
			KEY_M:
				video.toggle_mute()
			KEY_U:
				video.change_volume(10.0)
			KEY_J:
				video.change_volume(-10.0)
			KEY_H:
				video.cycle_audio_track()
			KEY_C:
				video.cycle_subtitle_track()
			KEY_E:
				video.toggle_eye_order()
			KEY_V:
				video.play_calibration_clip()
			KEY_F8:
				_request_rvm_benchmark(false)
			KEY_F9:
				_request_rvm_benchmark(true)
			KEY_F6:
				_request_rvm_benchmark(next_rvm_case % 2 == 1, RVM_PROFILES[next_rvm_case >> 1])
			KEY_F7:
				_request_controlled_probe()

# Menus use ray + trigger. A list row clicks on release unless the ray dragged to scroll.
# Video triggers select controls or resize flat corners; grips move pictures. Photo/hand dragging is separate.
func _on_controller_release(action: String, hand: String = "") -> void:
	if web_vr.released(action, hand): return
	var context := _controller_input_context(hand) if ControllerDiagnostics.enabled() and action in ControllerDiagnostics.BUTTONS else {}
	var route := _route_controller_release(action, hand)
	controller_diagnostics.button(Time.get_ticks_msec(), hand, action, false, route, context)

func _route_controller_release(action: String, hand: String = "") -> String:
	if not _external_press and not _controller_presses.erase(hand + "/" + action) and controller_presence.blocks_hand_route(hand):
		return "blocked.hand_gesture"
	if action == "trigger_click": _book_trigger.erase(hand)
	if pc_desktop and pc_desktop.active:
		controller_bindings.release(hand, action)
		_controller_consumed.erase(hand + "/" + action)
		if action == "trigger_click" and _concert_release(hand): return "handled.concert_release"
		pc_desktop.release_action(hand, action)
		return "handled.pc_release"
	# Toolbox presses are marked consumed. Release the captured crop before
	# the generic consumed-release path swallows the trigger-up event.
	if toolbox and toolbox.visible and action == "trigger_click":
		controller_bindings.release(hand, action)
		_controller_consumed.erase(hand + "/" + action)
		_release_tool_pointer(hand)
		return "handled.toolbox_release"
	if hand_lock.blocked(hand):
		controller_bindings.cancel_hand(hand); return "blocked.hand_lock"
	if doodle and doodle.active:
		controller_bindings.release(hand, action)
		_controller_consumed.erase(hand + "/" + action)
		if action == "trigger_click": doodle.release(hand)
		elif action == "grip_click": doodle.release_grip(hand)
		return "handled.doodle_release"
	if action == "trigger_click" and _model_viewer_release(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "handled.model_viewer_release"
	if action == "trigger_click" and scene_decor and scene_decor.picture_editor.release(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "handled.picture_edit_release"
	if key_picker.drawing():
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action)
		if action == "trigger_click": key_picker.release(hand, null)
		return "routed.key_color_pick_release"
	if passthrough_window.drawing() and passthrough_window.draw_hand == hand and action == "trigger_click":
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action)
		_finish_window_draw(hand); return "handled.passthrough_window_draw"
	if passthrough_window.drawing():
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action)
		return "routed.passthrough_window_draw_release"
	if action == "grip_click" and scene_props and scene_props.release(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "handled.scene_prop_release"
	if action == "grip_click" and _grip_tap.has(hand): _end_grip_tap(hand)
	if action == "trigger_click" and _concert_release(hand):
		controller_bindings.release(hand,action); return "handled.concert_release"
	if action == "trigger_click" and _release_cabin_gift_press(hand):
		controller_bindings.release(hand, action); return "handled.cabin_gift_release"
	if action == "trigger_click" and _cottage_release(hand):
		controller_bindings.release(hand,action); return "handled.cottage_release"
	if action == "trigger_click" and _beach_prop_release(hand):
		controller_bindings.release(hand,action); return "handled.beach_prop_release"
	if action == "trigger_click" and _trigger_move_release(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "handled.trigger_move_release"
	if action in ["trigger_click", "grip_click"] and beach_environment and beach_environment.scene_held(hand) and beach_environment.scene_input_matches(action) and beach_environment.scene_release(hand):
		controller_bindings.release(hand,action); _controller_consumed.erase(hand+"/"+action); _vr_release_guard.erase(hand); stick_controls.suspend(); return "handled.beach_scene_release"
	if action == "trigger_click" and screen_edit_lock.release(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "handled.screen_edit_release"
	if action in ["trigger_click", "grip_click"] and screen_edit_lock.release_guard(hand):
		controller_bindings.release(hand, action); _controller_consumed.erase(hand + "/" + action); return "blocked.screen_edit_release_guard"
	if action == "grip_click":
		immersive_sticks.poll(hand, Vector2.ZERO, false)
		_finish_immersive_adjustment()
	if action == "ax_button" and hand == "right_hand" and _release_browser_a(hand):
		controller_bindings.release(hand, action)
		_controller_consumed.erase(hand + "/" + action)
		return "routed.browser_a_release"
	if puzzle_game and puzzle_game.active:
		puzzle_game.button(action, hand, true); return "routed.puzzle_release"
	controller_bindings.release(hand, action)
	if ChineseInput.active():
		_release_keyboard(hand, action)
		_controller_consumed.erase(hand + "/" + action)
		return "routed.keyboard_release"
	if action == "trigger_click" and _vr_release_guard.erase(hand):
		_controller_consumed.erase(hand + "/" + action)
		return "blocked.vr_release_guard"
	var consumed_key := hand + "/" + action
	var consumed: bool = _controller_consumed.has(consumed_key)
	_controller_consumed.erase(consumed_key)
	if is_instance_valid(airplay_session) and airplay_session.pip.release(hand, action): stick_controls.suspend(); return "handled.airplay_release"
	if video and video.get("pip") and video.pip.release(hand, action): stick_controls.suspend(); return "handled.pip_release"
	if not interface_move.capture.is_empty() and interface_move.capture.hand == hand and interface_move.capture.input == action:
		_finish_interface_move(); return "handled.interface_move_release"
	if not _grab.is_empty() and _grab.get("release_input", "trigger_click") == action and _grab.hand == hand:
		_on_pointer_release("trigger_click", hand); return "handled.picture_release"
	if consumed: return "routed.consumed_release"
	if not _controller_allowed(hand): return "blocked.not_focused" if not _input_focused() else "blocked.hand_tracking_owns_input"
	_on_pointer_release(action, hand)
	return "routed.pointer_release"

func _finish_interface_move() -> void:
	if interface_move.capture.is_empty(): return
	if interface_move.capture.has("zoom"):
		interface_move.cancel(); _keep_corner_zoom(); stick_controls.suspend(); return
	if picture_center_guide: picture_center_guide.release(str(interface_move.capture.hand))
	if interface_move.capture.moved:
		_menu_touched_ms = Time.get_ticks_msec()
		var head: Variant = _head_pose()
		for target in interface_move.capture.targets:
			if not is_instance_valid(target.node): continue
			if target.kind == "web_projection":
				target.node.save_layout()
				continue
			if head != null and target.kind in ["menu", "screen", "detail"]:
				var world: Transform3D = target.node.global_transform * target.node.flat_pose if target.kind == "screen" else target.node.global_transform
				var frame: Transform3D = InterfaceMove.menu_head(head, view_follow.enabled) if target.kind == "menu" else head
				interface_move.placements[target.key] = frame.affine_inverse() * world
				if target.kind != "detail": view_follow.capture(target.key, head, world)
				elif photo: photo.detail_placement = interface_move.placements[target.key]
			if target.kind == "gallery": target.node.remember_layout_pose()
			if target.kind == "book": book.keep_carried()
			if target.kind == "menu" and target.node == recent_menu and not is_zero_approx(float(interface_move.capture.get("depth", 0.0))):
				_remember_library_distance(head)
			if target.kind == "screen":
				target.node.set_screen_distance(_surface_distance(target.node))
				if photo_active and photo.gallery.focus >= 0: photo.gallery.remember_focus_pose(photo.global_transform * photo.flat_pose)
		if video and not _viewer().local_uri.is_empty() and interface_move.capture.targets.any(func(target): return target.kind in ["screen", "immersive", "gallery"]): _save_screen()
	interface_move.cancel(); stick_controls.suspend()

func _on_pointer_release(action: String, hand: String) -> void:
	# Most buttons act on the release.
	if action == "trigger_click" and _active_menu(): _menu_worked = true
	if doodle and doodle.active:
		if action == "trigger_click": doodle.release(hand)
		return
	if action == "trigger_click": _book_trigger.erase(hand)
	if hand_lock.blocked(hand) or (action == "trigger_click" and hand_lock.release(hand)): return
	if action == "trigger_click" and interface_move.capture.get("eye_source", "") == "mouse" and interface_move.capture.hand == hand:
		_finish_interface_move(); return
	if action == "trigger_click" and _model_viewer_release(hand): return
	if action == "trigger_click" and key_picker.release(hand, null): return
	if action == "trigger_click" and passthrough_window.drawing() and passthrough_window.draw_hand == hand:
		_finish_window_draw(hand); return
	if action == "trigger_click" and _concert_release(hand): return
	if action == "trigger_click" and (_release_cabin_gift_press(hand) or _cottage_release(hand) or _beach_prop_release(hand)): return
	if action == "trigger_click" and beach_environment and beach_environment.scene_held(hand) and beach_environment.scene_input_matches(action) and beach_environment.scene_release(hand):
		_vr_release_guard.erase(hand); stick_controls.suspend(); return
	if action == "trigger_click" and (screen_edit_lock.release(hand) or screen_edit_lock.release_guard(hand)): return
	if ChineseInput.active():
		_release_keyboard(hand, action)
		return
	if action == "trigger_click" and _vr_release_guard.erase(hand):
		_controller_consumed.erase(hand + "/" + action)
		return
	if _vr_passthrough_active():
		_inspect_blocked.erase(hand); return
	if action == "trigger_click" and _grab.has("rotate") and _grab.hand == hand:
		_finish_screen_rotation(_ray(hand) == null); return
	if is_instance_valid(airplay_session) and airplay_session.pip.release(hand, action): stick_controls.suspend(); return
	if video and video.get("pip") and video.pip.release(hand, action): stick_controls.suspend(); return
	if action == "trigger_click" and _inspect_blocked.has(hand):
		_inspect_blocked.erase(hand)
		return
	if action == "trigger_click" and _ray(hand) == null:
		_cancel_pointer(hand)
		return
	if action == "trigger_click" and not _video_control_tap.is_empty() and _video_control_tap.get("hand", "") == hand:
		var tap := _video_control_tap
		_video_control_tap = {}
		if photo_active == tap.get("photo", false) and _viewer() and _viewer().local_uri == tap.uri:
			if tap.has("dismiss"):
				if _active_menu() == tap.dismiss:
					if tap.dismiss == music_menu: _close_music_menu()
					else: tap.dismiss.dismiss()
			elif _has_open_media() and not _active_menu(): _show_player_menu()
		return
	if action == "trigger_click" and photo_active and photo.wrap.capture.get("hand", "") == hand:
		_release_wrap(hand); return
	if action == "trigger_click" and photo_active and photo.gallery.capture.get("hand", "") == hand:
		var ray: Variant = _ray(hand)
		photo.gallery.release_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO, ray != null)
		stick_controls.suspend()
		return
	if action == "trigger_click" and not _grab.is_empty() and _grab.hand == hand:
		if picture_center_guide: picture_center_guide.release(hand)
		var grab := _grab
		_grab = {}
		_viewer().set_corner_hover(-1)
		if grab.moved and not grab.get("lock_blocked", false) and not grab.has("inspect") and _viewer().geometry == Geometry.Geometry.FLAT:
			if grab.get("resize", {}).has("scene_picture"): settings.save(settings_path)
			else: _save_screen()
		if grab.get("resize_only", false):
			stick_controls.suspend(); return
		if not grab.moved:
			if player_menu.visible:
				player_menu.dismiss()
			elif not grab.get("hid_menu", false) and not (grab.has("origin") and _tap_photo_side([grab.origin, grab.start_direction], hand)):
				_show_player_menu()
		return
	var menu := _active_menu()
	if action != "trigger_click" or not menu or not menu.has_method("release_pointer"):
		return
	var ray: Variant = _ray(hand)
	menu.release_pointer(hand, ray[0] if ray != null else Vector3.ZERO,
		ray[1] if ray != null else Vector3.ZERO, ray != null)

func _prop_curls(inputs: Dictionary) -> Dictionary:
	var curls := {}
	for hand in inputs:
		if not hand_lock.blocked(hand): curls[hand] = ScenePropHands.curl(_hand_tracker(hand))
	return curls

func _prop_on_menu(hand: String) -> bool:
	var menu := _active_menu()
	var ray: Variant = _ray(hand)
	return menu != null and ray != null and menu.has_method("ray_hit") and not menu.ray_hit(ray[0], ray[1]).is_empty()

## A bare hand for scene_props.gd: its wrist pose and the point between its pinching fingers;
## null when that hand holds a controller or is not seen.
func _prop_hand_pose(hand: String) -> Variant:
	var tracker := _hand_tracker(hand)
	if hand_lock.blocked(hand) or not xr_origin or not _input_focused() or not HandPointer.is_optical(tracker): return null
	return HandPointer.grip_pose(tracker, xr_origin.global_transform * XRServer.get_reference_frame(), XRServer.world_scale)

func _prop_touch(hand: String, infer_tips: bool = false) -> Variant:
	var tracker := _hand_tracker(hand)
	if hand_lock.blocked(hand) or not xr_origin or not _input_focused() or not HandPointer.is_optical(tracker): return null
	return HandPointer.pinch_position(tracker, xr_origin.global_transform * XRServer.get_reference_frame(), XRServer.world_scale, infer_tips)

## Props are live for the hands: decorating, or the model viewer open.
func _props_live() -> bool:
	return (scene_decor != null and scene_decor.decorating) or (model_viewer != null and model_viewer.active)

func _setup_model_viewer() -> void:
	model_viewer = load("res://scripts/model_viewer/model_viewer.gd").new()
	model_viewer.name = "ModelViewer"
	add_child(model_viewer)
	model_viewer.setup(self, scene_decor.library, scene_decor)
	model_viewer.head_provider = _head_pose
	model_viewer.floor_provider = _model_viewer_floor
	model_viewer.ray_provider = _ray
	model_viewer.opening.connect(_on_model_viewer_opening)
	model_viewer.closed.connect(_on_model_viewer_closed)
	model_viewer.model_shown.connect(_on_model_shown)
	model_viewer.gaussian_accepted.connect(_on_gaussian_accepted)
	model_viewer_bar = model_viewer.bar
	_connect_session_controls(model_viewer_bar)
	if menu_composition: menu_composition.register_menu(model_viewer_bar)
	if _menus_over_scene: model_viewer_bar.set_scene_overlay(true)

## The floor the viewer stands its models on. Over the room (passthrough) it is the real floor, so a
## model stands on it; anywhere else it is where someone of the height set for scenes would stand,
## so the 1.70 m outline beside a model compares with you as you set yourself, sitting or standing,
## whatever the headset thinks the floor is. The eyes are measured when the viewer opens and at each
## recenter, not as the head moves; the height is read every time, so a change to it shows at once.
var _model_viewer_eye_y: Variant = null

func _model_viewer_floor() -> Variant:
	var real: Variant = _book_floor()
	if _model_viewer_sees_room() or scene_import == null: return real
	if _model_viewer_eye_y == null:
		var head: Variant = _head_pose()
		if not head is Transform3D: return real
		_model_viewer_eye_y = (head as Transform3D).origin.y
		Log.record("model_viewer", {"stage": "floor", "eye": snappedf(float(scene_import.eye_height("stand")), 0.01),
			"tracked_eye": snappedf(float(_model_viewer_eye_y) - float(real), 0.01) if real is float else null})
	return float(_model_viewer_eye_y) - float(scene_import.eye_height("stand"))

func _model_viewer_sees_room() -> bool:
	return temporary_passthrough or passthrough_window.on() or (model_background != null and model_background.choice == "passthrough")

## The line-drawn floor shows while the viewer's background is its line-drawn space and the room
## is not showing through.
func model_viewer_floor_shown() -> bool:
	return model_viewer != null and model_viewer.active and model_background != null and model_background.choice == "wireframe" \
		and not temporary_passthrough and not passthrough_window.on()

## Opens the model viewer on `row` ({uri, title, bytes} from the file browser, or {id} from My
## items); `list` is what its previous and next buttons walk, `from` where closing it returns.
## Whatever was playing closes, as it does for a picture; the 3D scenes are put away.
func _open_model_viewer(row: Dictionary, list: Array, from: String) -> void:
	_late.need("models")
	if model_viewer == null or _vr_passthrough_active(): return
	if scenery_menu and scenery_menu.visible: scenery_menu.dismiss()
	if music_menu and music_menu.visible: _close_music_menu()
	if recent_menu:
		# Returning from the viewer continues the same model list, including the scope of Clear.
		var filtered: bool = from == "library" and recent_menu is LibraryMenu and recent_menu.media_filter == LibraryMenu.MODEL_FILTER
		recent_menu.dismiss()
		if filtered: recent_menu.media_filter = LibraryMenu.MODEL_FILTER
	if player_menu: player_menu.dismiss()
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel()
	if book and book.active: _close_book_quietly()
	if photo_active:
		photo.close_image(); photo_active = false; player_menu = video_menu
	if video and not video.local_uri.is_empty(): video.close_video()
	if scene_decor:
		scene_decor.set_decorating(false)
		scene_decor.let_go()
	prop_hands.cancel()
	model_viewer.open(row, list, from)
	_place_menu(model_viewer_bar, true)
	model_viewer_bar.refresh()
	Log.record("model_viewer", {"stage": "open", "from": from, "listed": list.size()})

func _on_model_viewer_opening() -> void:
	scene_props = model_viewer.props
	prop_hands.props = scene_props
	_model_viewer_eye_y = null
	# Hiding the cinema restores the XR origin. Generated models read the head and
	# cache the floor synchronously inside open(), before it returns to the caller.
	_update_background()

func _open_photo_splat(model: Dictionary) -> void:
	_late.need("models")
	if not photo_active or not model_viewer or model_viewer.active or _vr_passthrough_active(): return
	var title := str(photo.display_name).get_file().get_basename()
	if title.is_empty(): title = I18n.t("Gaussian splat")
	_open_model_viewer({"generated": model, "title": title + ".splat"}, [], "photo")

func _on_gaussian_accepted(prop_id: String) -> void:
	# Restore the actual environment and the hands before asking it to place anything.
	model_viewer.origin = "gaussian"
	model_viewer.close()
	if prop_id.is_empty():
		scenery.open()
		if scenery_menu.visible: scenery_menu.show_added_scene(false)
	elif not scene_decor.put(prop_id):
		scenery.open()
		if scenery_menu.visible: scenery_menu.show_decor()

func _on_model_viewer_closed(from: String) -> void:
	prop_hands.cancel()
	if scene_decor:
		scene_props = scene_decor.props
		prop_hands.props = scene_props
	_update_background()
	Log.record("model_viewer", {"stage": "close", "to": from})
	if from == "gaussian": return
	if from == "decor" and scenery:
		scenery.open()
		if scenery_menu.visible: scenery_menu.show_decor()
	else: _show_full_library()

## The viewer's shelf and Recent share one camera shot. The history copy follows
## the normal thumbnail policy and survives eviction of the viewer's private copy.
func _on_model_shown(row: Dictionary, item: Dictionary) -> void:
	var id := str(item.id)
	var model: Dictionary = scene_decor.library.items[id]
	var uri := ""
	if video.history_enabled:
		var previous: Dictionary = video.recent_files.lookup(str(row.get("uri", "")))
		uri = video.recent_files.opened_model(row, id, model)
		if not uri.is_empty():
			if video.recent_files.save(): _update_thumbnail_protection()
			if previous.has("model_id") and previous.model_id != id: ThumbnailCache.forget(uri)
	var ready_picture := Callable()
	if not uri.is_empty() and not ThumbnailCache.has(uri):
		var generation := ThumbnailCache.generation
		ready_picture = func(image: Image) -> void:
			if not video.history_enabled or not Privacy.record_allowed(uri) or generation != ThumbnailCache.generation: return
			if video.recent_files.lookup(uri).get("model_id") == id: ThumbnailCache.store(uri, image)
	if item.kind == "model" or model.get("kept", false) or ready_picture.is_valid():
		scene_decor.photograph(item, ready_picture)

## The rows of the folder on show in the file browser that the viewer can open, for its previous
## and next buttons and its shelf.
func _model_folder_rows() -> Array:
	var found: Array = []
	if not recent_menu or not recent_menu.get("rows") is Array: return found
	var rows: Array = recent_menu._recent_all_rows if recent_menu.section == LibraryMenu.Section.RECENT else recent_menu.rows
	for row in rows:
		var title := str(row.get("title", ""))
		var uri := str(row.get("uri", ""))
		if row.get("kind") != "scene" or uri.is_empty(): continue
		if not row.has("model_id") and not preload("res://scripts/scene_import/scene_props_library.gd").viewable(title, uri): continue
		var entry := {"uri": uri, "title": title, "bytes": int(row.get("size", -1)), "location": MediaLocation.capture(recent_menu, row)}
		if row.has("model_id"): entry.model_id = row.model_id
		found.append(entry)
	return found

## My items' models, newest first, for a model opened from the decorating page.
func _model_item_rows() -> Array:
	return scene_decor.library.rows().filter(func(row: Dictionary) -> bool: return str(row.kind) in ["model", "gaussian"]) 		.map(func(row: Dictionary) -> Dictionary: return {"id": str(row.id), "title": str(row.title)})

## A press while the viewer is open. Empty when the press is not the viewer's (a menu takes it).
func _model_viewer_button(action: String, hand: String, first: bool, bare: bool = false) -> String:
	if model_viewer == null or not model_viewer.active: return ""
	var menu := _active_menu()
	if menu and menu != model_viewer_bar: return ""
	var ray: Variant = _ray(hand)
	var on_bar: bool = menu == model_viewer_bar and ray != null and not model_viewer_bar.grab_hit(ray[0], ray[1]).is_empty()
	match action:
		"trigger_click":
			if not first: return "ignored.duplicate_press"
			if model_viewer.joints.editing and (model_viewer.editing_drag() or model_viewer.props.holding()): return "blocked.model_viewer_drag"
			if on_bar: return ""
			if model_viewer.press_space(hand, bare): return "routed.model_viewer_space"
			return ""
		"grip_click":
			if model_viewer.joints.editing:
				if model_viewer.editing_drag() or model_viewer_bar.has_pointer_capture(): return "blocked.model_viewer_drag"
				if model_viewer.props.holding() or not on_bar:
					if first and model_viewer.props.press(hand): return "handled.model_viewer_grip"
					return "blocked.model_viewer_grip_miss"
		"ax_button":
			if first and model_viewer.props.holding(): model_viewer.props.switch_sticks()
			return "routed.model_viewer_sticks"
		"by_button":
			if first:
				if _menu_captured(menu):
					for side in ControllerBindings.HANDS: menu.cancel_pointer(side)
				else: model_viewer.back()
			return "routed.model_viewer_back"
	return ""

## The end of a press in empty space: a tap shows or hides the menu; a swing has turned the model.
func _model_viewer_release(hand: String) -> bool:
	if model_viewer == null or not (model_viewer.spinning(hand) or model_viewer.editing_drag(hand)): return false
	# Both hands turn and resize the model; calling the menu up stays with the hand set for it.
	if model_viewer.release_space(hand) and (model_viewer_bar.visible or _picture_pinch_allowed(hand)):
		model_viewer.toggle_menu()
		if model_viewer_bar.visible: _place_menu(model_viewer_bar)
	return true

## Only a free controller ray edits a picture. Menus, the wrist watch and
## picture-in-picture keep their own input. Bare hands keep their grab gesture.
func _picture_editing_available() -> bool:
	return _input_focused() and not _watch_owned and not _active_menu() and not _aiming_at_picture() \
		and interface_move.capture.is_empty() and not photo_active and not (book and book.active)

func _picture_editor_ray(hand: String) -> Variant:
	if _hand_ray(hand) or mouse_pointer.owning: return null
	var ray: Variant = _device_ray(hand)
	if ray == null: return null
	for manager in _pip_managers():
		if manager.active() and (manager.blocked() or not manager.hit(ray[0], ray[1]).is_empty()): return null
	return ray

## A grip while decorating takes the thing under this hand, unless the hand points at a menu.
## A second grip joins the hand already holding wherever it points.
func _decor_grip(hand: String) -> bool:
	if scene_props == null or not _props_live(): return false
	if scene_decor and scene_decor.picture_editor.capturing(): return true
	var menu := _active_menu()
	var ray: Variant = _ray(hand)
	if not scene_props.holding() and menu and ray != null and menu.has_method("ray_hit") and not menu.ray_hit(ray[0], ray[1]).is_empty(): return false
	return scene_props.press(hand)

func _on_controller_button(action: String, hand: String = "") -> void:
	if web_vr.shown: web_vr.press(action, hand); return
	if not _external_press and hand != "":
		controller_presence.touch(hand)
		if controller_presence.blocks_hand_route(hand):
			controller_diagnostics.button(Time.get_ticks_msec(), hand, action, true, "blocked.hand_gesture",
				_controller_input_context(hand) if ControllerDiagnostics.enabled() and action in ControllerDiagnostics.BUTTONS else {})
			return
		if controller_presence.controllers_only() and _input_focused():
			_sync_controller_takeover()
	# A real controller click hands aiming back to the controllers at once.
	if not _external_press and action in ControllerBindings.BUTTONS and _controller_allowed(hand):
		_external_used_ms = -HEAD_POINTER_IDLE_MS
		if not xr_mouse.buttons: mouse_pointer.release()
	var context := _controller_input_context(hand) if ControllerDiagnostics.enabled() and action in ControllerDiagnostics.BUTTONS else {}
	var route := _route_controller_button(action, hand)
	if not _external_press and route != "blocked.hand_tracking_owns_input": _controller_presses[hand + "/" + action] = true
	controller_diagnostics.button(Time.get_ticks_msec(), hand, action, true, route, context)

func _route_controller_button(action: String, hand: String = "") -> String:
	if hand_lock.blocked(hand): return "blocked.hand_lock"
	if hand not in ControllerBindings.HANDS: return "ignored.invalid_hand"
	if not _controller_allowed(hand): return "blocked.not_focused" if not _input_focused() else "blocked.hand_tracking_owns_input"
	if pc_desktop and pc_desktop.active:
		if action == "trigger_click" and _concert_press(hand): return "handled.concert_key"
		pc_desktop.press_action(hand, action)
		return "routed.pc"
	if (toolbox and toolbox.visible) or (doodle and doodle.active):
		if action == "menu_button" or (action in ControllerBindings.BUTTONS and controller_bindings.press(hand, action)):
			_on_pointer_button(action, hand)
		_controller_consumed[hand + "/" + action] = true
		return "routed.toolbox"
	if ChineseInput.active():
		# A press on the page is not consumed: its click ends on the page even if the keyboard closes first.
		var on_page: bool = action == "trigger_click" and _hand_menu(hand) != ChineseInput.popup
		if action == "menu_button" or (action in ControllerBindings.BUTTONS and controller_bindings.press(hand, action)):
			_on_pointer_button(action, hand)
		if on_page: return "routed.keyboard_page"
		_controller_consumed[hand + "/" + action] = true
		return "routed.keyboard"
	if _vr_passthrough_active():
		if action == "trigger_click" and controller_bindings.press(hand, action): _on_pointer_button(action, hand)
		_controller_consumed[hand + "/" + action] = true
		return "routed.temporary_passthrough"
	if key_picker.drawing(): return _route_key_pick(action, hand)
	if passthrough_window.drawing(): return _route_window_draw(action, hand)
	if _watch_owned and hand == "right_hand" and action != "menu_button":
		_controller_consumed[hand + "/" + action] = true; return "blocked.wrist_watch"
	if puzzle_game and puzzle_game.active:
		puzzle_game.button(action, hand); return "routed.puzzle"
	if action == "menu_button":
		if controller_feedback: controller_feedback.wake(hand)
		interface_move.cancel()
		_on_pointer_button(action, hand); return "routed.system_menu"
	# Capacitive touches are boolean OpenXR events too; only actual clicks wake.
	if action not in ControllerBindings.BUTTONS: return "ignored.touch_or_unknown"
	if controller_bindings.blocked[hand].has(action): return "blocked.wait_button_release"
	var first_press := controller_bindings.press(hand, action)
	# A mouse click is a pointing gesture. In particular, the move handle lies outside
	# the panel, where a physical video trigger would dismiss the menu on press.
	if first_press and action == "trigger_click" and _external_press:
		if hand == MousePointer.HAND and mouse_pointer.owning and external_input.held.has("mouse:1"):
			_on_pointer_button(action, hand)
			return "routed.mouse_pointer"
		if _head_aims(hand) and _eye_handle_press(hand): return "handled.head_move"
	if first_press and not controller_bindings.down[hand].has("grip_click") and _capture_frame_press(action):
		_controller_consumed[hand + "/" + action] = true; return "handled.capture_frame"
	# The corners too are outside the panel. A chord already begun on this hand keeps its trigger.
	if first_press and action == "trigger_click" and controller_bindings.down[hand].size() == 1 and _corner_zoom_press(hand): return "handled.corner_zoom"
	# A plain grip on a hidden panel reveals this hand's ray on release; any other key
	# pressed with it (a chord) keeps playback input invisible as before.
	if action == "grip_click":
		if first_press and controller_bindings.down[hand].size() == 1 and _ray_reveal_allowed(): _grip_tap[hand] = _ray_reveal.has(hand)
		elif first_press: _grip_tap.erase(hand)
	elif controller_bindings.down[hand].has("grip_click"):
		_grip_tap.erase(hand); _ray_reveal.erase(hand)
	# A browser chord owns A and B before their ordinary page-click and Back routes.
	if _controller_context() == "web" and _chord_held(hand):
		_controller_consumed[hand + "/" + action] = true
		if not first_press: return "ignored.duplicate_press"
		if action in ControllerBindings.MODIFIERS:
			var browser: RefCounted = recent_menu.web_browser
			if _video_control_tap.get("hand", "") == hand: _video_control_tap.clear()
			if browser.owns_pointer(hand, "trigger_click"):
				browser.cancel()
				_controller_consumed[hand + "/trigger_click"] = true
			if interface_move.capture.get("hand", "") == hand: _finish_interface_move()
			stick_controls.suspend()
			return "routed.chord_modifier"
		return _web_shortcut(controller_bindings.resolve(hand, action, "web"), hand)
	if book and book.active:
		var book_route := _book_button(action, hand, first_press)
		if not book_route.is_empty():
			_controller_consumed[hand + "/" + action] = true; return book_route
	if action == "primary_click" and controller_bindings.down[hand].has("grip_click") \
		and not controller_bindings.down[hand].has("trigger_click") and _immersive_adjustment_context():
		if first_press:
			video.reset_immersive_adjustments(controller_bindings.grip_stereo_axis)
			immersive_sticks.clear_feedback()
			immersive_sticks.suspend(); stick_controls.suspend()
			if not interface_move.capture.is_empty(): interface_move.capture["vr_adjusting"] = true
		_controller_consumed[hand + "/" + action] = true
		return "handled.immersive_reset"
	if model_viewer and model_viewer.active:
		var viewer_route := _model_viewer_button(action, hand, first_press)
		if not viewer_route.is_empty():
			_controller_consumed[hand + "/" + action] = true; return viewer_route
	if first_press and scene_decor and scene_decor.decorating and not _chord_held(hand) \
			and scene_decor.picture_editor.press(hand, action):
		_controller_consumed[hand + "/" + action] = true
		return "handled.picture_edit"
	# A or X changes what the stick does to the thing in hand; the picture over it changes with it.
	if action == "ax_button" and first_press and not _active_menu() and scene_decor and scene_decor.switch_sticks():
		_controller_consumed[hand + "/" + action] = true
		if playback_status_overlay: playback_status_overlay.refresh()
		return "handled.decor_sticks"
	if action == "ax_button" and hand == "right_hand" and _beach_easter_egg_press(hand, first_press):
		_controller_consumed[hand + "/" + action] = true; return "handled.beach_easter_egg"
	if action == "ax_button" and hand == "right_hand" and _cinema_interaction_owns() and not _chord_held(hand):
		return "blocked.cinema_movement"
	# Hold the trigger to take a prop, including while walking. Empty-space
	# presses still retrieve the menu; the corresponding release drops the prop.
	if action == "by_button" and first_press and _cancel_cabin_gift():
		_controller_consumed[hand + "/" + action] = true; return "handled.cabin_gift_cancel"
	if action == "trigger_click" and first_press and _concert_press(hand):
		_controller_consumed[hand+"/"+action] = true; return "handled.concert_key"
	if action == "trigger_click" and first_press and _cabin_press_gift(hand):
		_controller_consumed[hand + "/" + action] = true; return "handled.cabin_gift"
	if action == "trigger_click" and first_press and _cottage_press(hand):
		_controller_consumed[hand + "/" + action] = true; return "handled.cottage"
	if action == "trigger_click" and first_press and _beach_prop_press(hand):
		_controller_consumed[hand + "/" + action] = true; return "handled.beach_prop"
	if action == "trigger_click" and first_press and screen_edit_lock.press(hand): return "routed.screen_edit_lock"
	if action == "trigger_click" and first_press and _beach_scene_press(hand):
		_controller_consumed[hand + "/" + action] = true; return "handled.beach_scene"
	# Free movement uses an otherwise unclaimed trigger to retrieve controls.
	# With this hand's grip held for a configured combination, the trigger is its second key.
	if action == "trigger_click" and first_press and _cinema_interaction_owns() and not _cinema_input_blocked() and not _chord_held(hand):
		if _trigger_move_press(hand):
			_controller_consumed[hand + "/" + action] = true; return "handled.trigger_move"
		# It may also be the second key of a default combination: then the controls wait for its release.
		if not controller_bindings.down[hand].has("grip_click") or not (_stock_combination(hand, SpeedHold.ACTION) or _stock_combination(hand, ReverseHold.REVERSE)):
			_move_host().suspend(); _show_player_menu()
			_controller_consumed[hand + "/" + action] = true; return "handled.cinema_menu"
	if action == "grip_click" and first_press and _decor_grip(hand):
		_grip_tap.erase(hand)
		_controller_consumed[hand + "/" + action] = true; return "handled.scene_prop_grab"
	if action == "grip_click" and first_press and _beach_screen_grab(hand):
		_grip_tap.erase(hand)
		_controller_consumed[hand + "/" + action] = true; return "handled.beach_screen_grab"
	# B stops a recording, unless it completes the viewer's own screenshot combination.
	if first_press and action == "by_button" and hand == "right_hand" and video and not video.captures.recording.is_empty() \
		and controller_bindings.resolve(hand, action, _controller_context()) != "capture_screenshot":
		video.captures.stop()
		_controller_consumed[hand + "/" + action] = true
		return "handled.stop_recording"
	# B ends decorating before anything else it would step back from.
	if action == "by_button" and first_press and not _active_menu() and scene_decor and scene_decor.back():
		_controller_consumed[hand + "/" + action] = true
		return "handled.decor_back"
	if action == "by_button" and first_press and _cinema_interaction_owns() and not _active_menu() and not _chord_held(hand):
		_cinema_return_to_playback()
		_controller_consumed[hand + "/" + action] = true
		return "handled.cinema_watch"
	# B in the attic closes an open book first, then ends a wand ability early.
	if action == "by_button" and first_press and not _active_menu() and not photo_active and cottage and cottage.visible and cottage.back():
		_controller_consumed[hand + "/" + action] = true
		return "handled.cottage_back"
	if first_press and controller_feedback and _input_feedback_visible(): controller_feedback.wake(hand)
	if action in ControllerBindings.MODIFIERS and not first_press: return "ignored.duplicate_press"
	if action == "by_button" and not first_press: return "ignored.duplicate_press"
	var consumed_key := hand + "/" + action
	# B on a disc menu goes back to the disc's top menu unless an app panel is open.
	if action == "by_button" and first_press and video and not photo_active and video.disc.menu_session and not _active_menu() \
		and video.disc_menu.top_menu(video.platform):
		_controller_consumed[consumed_key] = true; return "handled.disc_top_menu"
	# The trigger is also a chord modifier; a disc menu button under the ray takes it first.
	if action == "trigger_click" and first_press and (_disc_menu_bar_press(hand) or _disc_menu_press(hand)): return "handled.disc_menu"
	if action == "trigger_click" and first_press and _try_screen_rotation(hand): return "handled.screen_rotation"
	if not photo_active and video and video.get("pip") and video.pip.capturing():
		_pip_pointer_press(action, hand)
		_controller_consumed[consumed_key] = true; return "routed.pip_capture"
	# Either modifier order can take over this hand's picture movement, even after
	# natural motion committed it. Real UI/other-hand captures keep their ownership.
	if action in ControllerBindings.MODIFIERS and controller_bindings.is_modifier(hand, action, _controller_context()) \
		and ControllerBindings.MODIFIERS.all(func(mod): return controller_bindings.down[hand].has(mod)):
		if _video_control_tap.get("hand", "") == hand: _video_control_tap.clear()
		if (interface_move.capture.is_empty() or interface_move.capture.hand == hand) \
			and _shortcut_allowed("follow_photo" if photo_active else "follow_video", true, hand):
			_finish_interface_move()
			if not _grab.is_empty():
				if _grab.moved and not _grab.has("inspect") and _viewer().geometry == Geometry.Geometry.FLAT: _save_screen()
				_grab.clear(); _viewer().set_corner_hover(-1)
			stick_controls.suspend()
		_controller_consumed[consumed_key] = true; return "routed.chord_modifier"
	if interface_move.capture.has("web_projection") or (not interface_move.capture.is_empty() and interface_move.capture.moved):
		_controller_consumed[consumed_key] = true; return "blocked.interface_move"
	var id := controller_bindings.resolve(hand, action, _controller_context())
	if id in ControllerBindings.FILE_CHORDS:
		_controller_consumed[consumed_key] = true
		if not first_press: return "ignored.duplicate_press"
		if not _is_chord(id, hand, action) or not _shortcut_allowed(id, true, hand): return "blocked.file_shortcut"
		if interface_move.pending(): interface_move.cancel()
		quick_media_move.shortcut(id)
		return "routed.shortcut:" + id
	if not first_press and id in ["recenter_head", "turn_180_video", "turn_180_photo", "previous_video", "next_video", "photo_previous", "photo_next",
			"mirror_video", "mirror_immersive", "mirror_photo", "photo_rotate_left", "photo_rotate_right", "capture_screenshot", "set_preview", "auto_preview", "frame_back", "frame_forward", "add_bookmark", SpeedHold.ACTION, ReverseHold.REVERSE]: return "ignored.duplicate_press"
	if photo_active and photo.inspect and (action == "trigger_click" or not _shortcut_allowed(id)):
		_on_pointer_button(action, hand); return "routed.photo_inspect"
	var menu := _active_menu()
	if action == "ax_button" and hand == "right_hand" and first_press and _press_browser_a(menu, hand): return "routed.browser_a"
	# A closer AirPlay surface owns its hit before a menu behind it. Movie PiP
	# keeps its existing menu arbitration below.
	if action == "trigger_click" and is_instance_valid(airplay_session) and airplay_session.press(hand, action):
		stick_controls.suspend(); _controller_consumed[consumed_key] = true; return "handled.airplay"
	# A real UI hit/capture keeps trigger selection, regardless of user shortcut mappings.
	if action == "trigger_click" and menu:
		var ray: Variant = _ray(hand)
		var chord_modifier: bool = controller_bindings.down[hand].has("grip_click") and controller_bindings.is_modifier(hand, action, _controller_context()) and _shortcut_allowed("play")
		if _menu_captured(menu) or (not chord_modifier and ray != null and not menu.ray_hit(ray[0], ray[1]).is_empty()):
			interface_move.cancel()
			if photo_active: _on_pointer_button(action, hand)
			else:
				_video_trigger_diagnostic_route = "routed.menu_trigger"
				_on_video_trigger(hand)
				return _video_trigger_diagnostic_route
			return "routed.menu_trigger"
		if photo_active and menu != player_menu and ray != null and menu.grab_hit(ray[0], ray[1]).is_empty() \
			and controller_bindings.is_modifier(hand, "grip_click", _controller_context()):
			_video_control_tap = {"hand": hand, "uri": photo.local_uri, "dismiss": menu, "photo": true}
			return "routed.deferred_menu_dismiss"
	if _pip_pointer_press(action, hand):
		_controller_consumed[consumed_key] = true; return "handled.pip"
	if interface_move.pending() and not id.begins_with("move_") and not _is_chord(id, hand, action):
		_controller_consumed[consumed_key] = true; return "blocked.pending_move"
	if action == "trigger_click" and _try_corner_resize(hand): return "handled.corner_resize"
	if id.begins_with("move_") and _shortcut_allowed(id):
		# A mapped mouse button supplies a logical grip, but never a tracked grip pose.
		var mouse_grip := _external_press and hand == MousePointer.HAND and mouse_pointer.owning \
			and str(external_input.held.find_key(hand + "/" + action)).begins_with("mouse:")
		var move_route := _begin_interface_move(hand, action, {}, mouse_grip)
		if mouse_grip and move_route.begins_with("handled.") and not interface_move.capture.is_empty():
			interface_move.capture["mouse_grip"] = true
		_controller_consumed[consumed_key] = true
		return move_route
	if controller_bindings.is_modifier(hand, action, _controller_context()):
		_controller_consumed[consumed_key] = true; return "routed.chord_modifier"
	if not photo_active and action == "trigger_click":
		_video_trigger_diagnostic_route = "routed.video_trigger"
		_on_video_trigger(hand)
		return _video_trigger_diagnostic_route
	if not id.is_empty() and _shortcut_allowed(id, _is_chord(id, hand, action)):
		if interface_move.pending(): interface_move.cancel()
		if id.begins_with("drag_"):
			_on_pointer_button("trigger_click", hand)
			if not _grab.is_empty(): _grab["release_input"] = action
		else:
			_controller_consumed[consumed_key] = true
			_execute_shortcut(id, hand, 1.0, 0.18)
		return "routed.shortcut:" + id
	if action == "by_button":
		_controller_consumed[consumed_key] = true
		# Full or partial chords must not fall through to ordinary Back.
		if controller_bindings.modifier_held(hand, _controller_context()): return "blocked.chord_modifier"
		_on_pointer_button(action, hand)
		return "routed.back"
	if menu and action == "trigger_click": _on_pointer_button(action, hand)
	else: _controller_consumed[consumed_key] = true
	if not id.is_empty():
		var refused := _shortcut_block_reason(id, _is_chord(id, hand, action))
		if refused == "reverse_unavailable" and video and not photo_active: video.reverse.refuse()
		return "blocked." + refused
	return "ignored.modifier_or_unbound"

func _press_browser_a(menu: Node3D, hand: String) -> bool:
	if not recent_menu or not recent_menu.web_browser.active(): return false
	var browser: RefCounted = recent_menu.web_browser
	if menu != browser.input_host() or not _grab.is_empty() or not _video_control_tap.is_empty(): return false
	var ray: Variant = _ray(hand)
	if ray == null: return false
	if capture_overlay and capture_overlay.visible and not capture_overlay.pointer_hit(ray[0], ray[1]).is_empty(): return false
	if is_instance_valid(airplay_session) and airplay_session.pip.active() and airplay_session.input_enabled() and not airplay_session._menu_blocks(menu, ray): return false
	if not browser.press(hand, ray[0], ray[1], true, "ax_button"): return false
	interface_move.cancel()
	_menu_touched_ms = Time.get_ticks_msec()
	stick_controls.suspend()
	return true

func _release_browser_a(hand: String) -> bool:
	if not recent_menu: return false
	var browser: RefCounted = recent_menu.web_browser
	if not browser.owns_pointer(hand, "ax_button"): return false
	var ray: Variant = _ray(hand) if _controller_allowed(hand) and browser.active() and _hand_menu(hand) == browser.input_host() else null
	return browser.release(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO,
		ray != null, "ax_button")

## A fixed controller UI action, independent of saved playback bindings and picture grabs.
var _video_control_tap := {}
var _video_trigger_diagnostic_route := ""
func _on_video_trigger(hand: String) -> void:
	_video_trigger_diagnostic_route = _route_video_trigger(hand)

func _route_video_trigger(hand: String) -> String:
	if screen_edit_lock.press(hand): return "routed.screen_edit_lock"
	if _capture_pointer_press(hand): return "handled.capture_overlay"
	if _disc_menu_press(hand): return "handled.disc_menu"
	if _try_screen_rotation(hand): return "handled.screen_rotation"
	if not _video_control_tap.is_empty() or not _grab.is_empty():
		_controller_consumed[hand + "/trigger_click"] = true
		return "blocked.picture_capture_or_pending_tap"
	var ray: Variant = _ray(hand)
	if ray == null: return "blocked.no_ray"
	var menu := _active_menu()
	if menu:
		var captured := _menu_captured(menu)
		if _update_menu_pointer(hand, true) or captured: return "routed.menu_pointer"
		# This press only dismisses the controls; it never becomes a picture drag.
		if menu.ray_hit(ray[0], ray[1]).is_empty() and (menu == player_menu or menu.grab_hit(ray[0], ray[1]).is_empty()):
			if _recall_missing_login(menu):
				_controller_consumed[hand + "/trigger_click"] = true
				return "routed.login_recall"
			if controller_bindings.is_modifier(hand, "grip_click", _controller_context()):
				_video_control_tap = {"hand": hand, "uri": video.local_uri, "dismiss": menu}
				return "routed.deferred_menu_dismiss"
			if menu == music_menu: _close_music_menu()
			else: menu.dismiss()
			_controller_consumed[hand + "/trigger_click"] = true
		return "routed.menu_dismiss"
	if not _has_open_media():
		_show_recent_menu()
		_controller_consumed[hand + "/trigger_click"] = true
	else:
		_video_control_tap = {"hand": hand, "uri": video.local_uri}
	return "routed.deferred_controls" if not _video_control_tap.is_empty() else "handled.open_library"

func _binding_page() -> bool:
	return recent_menu is LibraryMenu and recent_menu.controls_page.active()

func _controller_context() -> String:
	if recent_menu is LibraryMenu and recent_menu.web_browser.active() and _active_menu() == recent_menu.web_browser.input_host(): return "web"
	if photo_active: return "photo"
	return "video_immersive" if video and video.geometry != Geometry.Geometry.FLAT else "video_flat"

func _menu_captured(menu: Node3D) -> bool:
	if menu == null: return false
	if menu.has_method("has_pointer_capture"): return menu.has_pointer_capture()
	if menu is LibraryMenu: return not menu._drag.is_empty() or not menu.choices.capture.is_empty() or not menu.account_panel.web_hand.is_empty()
	return false

func _shortcut_allowed(id: String, chord: bool = false, chord_hand: String = "") -> bool:
	return _shortcut_block_reason(id, chord, chord_hand).is_empty()

## The same predicate drives playback and diagnostics, so a blocked shortcut cannot be
## reported as an executed action or acquire a different set of diagnostic-only rules.
func _shortcut_block_reason(id: String, chord: bool = false, chord_hand: String = "") -> String:
	if _vr_passthrough_active(): return "temporary_passthrough"
	if not photo_active and video and video.get("pip") and video.pip.blocked(): return "pip"
	if wrist_watch and (not wrist_watch.logic.scrub.is_empty() or not wrist_watch.logic.pressed.is_empty()): return "wrist_watch"
	# Walking owns the plain keys. A grip + trigger combination is the viewer's own and still runs,
	# and the grip still takes hold of the screen it points at, as it does with the controls shown.
	if _cinema_interaction_owns() and not _active_menu() and not chord and not id.begins_with("move_"): return "cinema_movement"
	if not _input_focused(): return "not_focused"
	if not _inspect_blocked.is_empty(): return "inspect_release_guard"
	if photo_active:
		if photo.gallery.has_capture() or not photo_hands.owners.is_empty(): return "photo_capture"
		if photo.inspect and id not in ["photo_close", "move_photo"]:
			if id not in ["photo_next", "photo_previous"] or not photo.can_turn_with_inspect() or not interface_move.capture.is_empty():
				return "photo_capture"
	var menu := _active_menu()
	if menu and menu.get_meta("ui_page", "") == "toolbar_editor": return "toolbar_editor"
	if _menu_captured(menu): return "menu_capture"
	if menu and id in ControllerBindings.FILE_CHORDS: return "menu_owns_playback"
	if not _grab.is_empty() and (not chord or _grab.hand != chord_hand or _grab.has("inspect") or _grab.has("rotate")): return "picture_capture"
	if id == "photo_close": return "" if photo_active and photo.gallery.mode in [2, 3] and photo.gallery.focus >= 0 and not photo.gallery.returning and (menu == null or menu == photo_menu) else "photo_close_unavailable"
	if id.begins_with("move_"): return "binding_editor" if _binding_page() and (not recent_menu.choices.opened.is_empty() or not recent_menu.controls_page.pending.is_empty()) else ""
	if menu:
		var still_seek := id in ["back10", "forward10", "back20", "forward20"] and _stills_playback_priority(menu)
		if not still_seek and (menu != player_menu or photo_active or not player_menu.allows_playback_sticks()): return "menu_owns_playback"
		if id.begins_with("drag_"): return "menu_owns_drag"
		if not chord and id in ["library_video", "library_photo", "reset_video", "reset_photo", "projection_video", "projection_photo", "inspect"]: return "menu_reserves_button"
	return _shortcut_unavailable(id)

## What the media on show says about a shortcut, whether a key or a button of the bar asks for it.
func _shortcut_unavailable(id: String) -> String:
	if id == "play": return "" if video != null and video.cast_allows("play") and not video.local_uri.is_empty() and video.media.accepts(video.media.session_id) else "no_active_video"
	if id == "add_bookmark": return "" if _bookmark_shortcut_allowed() else "bookmark_unavailable"
	if id == SpeedHold.ACTION: return "" if not photo_active and SpeedHold.available(video) else "speed_unavailable"
	if id == ReverseHold.REVERSE: return "" if not photo_active and (reverse_hold.active() or ReverseHold.offered(video)) else "reverse_unavailable"
	if id == "reverse": return "" if not photo_active and video != null and video.reverse.available() else "reverse_unavailable"
	if id in ["turn_180_video", "turn_180_photo"]:
		return "" if _has_open_media() and _viewer().geometry == Geometry.Geometry.EQUIRECT_360 else "requires_360_media"
	if id in ["rotate_left", "rotate_right"]: return "" if _quarter_turn_allowed() else "screen_rotation_unavailable"
	if id in ["photo_rotate_left", "photo_rotate_right"]: return "" if photo_active and photo.can_rotate_image() else "screen_rotation_unavailable"
	if id in ["mirror_video", "mirror_immersive", "mirror_photo"]: return "" if _mirror_shortcut_allowed(id) else "mirror_unavailable"
	if id in ["stereo_size_up", "stereo_size_down"]:
		return "" if _stereo_size_available() else "stereo_size_unavailable"
	if id == "space_lock_toggle": return "" if _space_lock_toggle_allowed() else "requires_immersive_video"
	if id == "recenter_head": return "" if _can_recenter_immersive() else "requires_immersive_video"
	if id == "capture_screenshot": return "" if _screenshot_shortcut_allowed() else "screenshot_unavailable"
	if id == "set_preview": return "" if not photo_active and video != null and video.preview_needs().is_empty() and video.preview_ready() else "preview_unavailable"
	if id == "auto_preview": return "" if not photo_active and video != null and ThumbnailCache.Chosen.has(video.local_uri) else "preview_unavailable"
	if id in ["frame_back", "frame_forward"]: return "" if video != null and not photo_active and video.frame_step.available() else "frame_step_unavailable"
	if id in ["previous_video", "next_video"]:
		if video and video.cast_token > 0: return "" if _has_open_media() and video.cast_allows(id) else "cast_navigation_unavailable"
		return "" if _has_open_media() and not _adjacent_video(-1 if id == "previous_video" else 1).is_empty() else "no_adjacent_video"
	return ""

func _execute_shortcut(id: String, hand: String = "right_hand", amount: float = 1.0, delta: float = 1.0 / 72.0) -> void:
	if _vr_passthrough_active(): return
	match id:
		"play": video.toggle_play()
		"add_bookmark":
			if _bookmark_shortcut_allowed(): _on_bookmark_request("add", "", video.bookmark_scope())
			return
		SpeedHold.ACTION:
			# A pushed stick comes back here every frame; only its first arrival starts anything.
			if not _hold_speed(hand): return
		ReverseHold.REVERSE:
			if not _hold_reverse(hand): return
		"reverse": video.reverse.toggle()
		"library_video", "library_photo": _show_recent_menu()
		"reset_video", "reset_photo": _reset_picture()
		"recenter_head":
			if _can_recenter_immersive(): _recenter_immersive(true)
		"projection_video", "projection_photo": _viewer().cycle_projection()
		"inspect": _toggle_photo_inspect(hand)
		"back20", "forward20", "back10", "forward10":
			video.seek_relative(SeekStep.milliseconds(settings) * (-1 if id.begins_with("back") else 1))
		"volume_up", "flat_volume_up": video.change_volume(10)
		"volume_down", "flat_volume_down": video.change_volume(-10)
		"file_volume_up": video.change_file_volume(5)
		"file_volume_down": video.change_file_volume(-5)
		"stereo_size_up", "stereo_size_down":
			# Mapped sticks also enter here, once per discrete step.
			if _stereo_size_available():
				video.set_stereo_size(video.stereo_size + (1 if id == "stereo_size_up" else -1))
				video.commit_stereo_view()
				_show_immersive_adjustment("stereo_size")
		"zoom_in", "zoom_out", "flat_zoom_in", "flat_zoom_out":
			_zoom_video((1 if id.ends_with("_in") else -1) * absf(amount) * ZOOM_SPEED * delta, hand)
		"photo_next", "photo_previous": photo.navigate(1 if id == "photo_next" else -1)
		"previous_video", "next_video":
			if _has_open_media(): _navigate_video(-1 if id == "previous_video" else 1)
		"turn_180_video", "turn_180_photo":
			if _has_open_media() and _viewer().geometry == Geometry.Geometry.EQUIRECT_360: _viewer().turn_view(PI, 0.0)
		"photo_close":
			if photo.inspect: _close_photo_inspect(false)
			if photo.portrait_requested: photo.set_portrait(false)
			photo.gallery.return_focus(); stick_controls.suspend()
		"photo_zoom_in", "photo_zoom_out":
			if photo.geometry != Geometry.Geometry.FLAT and not photo.gallery.overview(): _toggle_photo_inspect(hand)
			else: _zoom_photo((1 if id == "photo_zoom_in" else -1) * absf(amount) * ZOOM_SPEED * delta, hand)
		"subtitles":
			_show_player_menu(); player_menu._activate(110)
		"narration_toggle": _on_player_setting("narration_toggle", true)
		"passthrough_video", "passthrough_photo": _on_session_control("temporary_passthrough")
		"follow_video", "follow_photo": _on_session_control("follow")
		"grade_next", "grade_previous":
			var presets: Array = video.color_grade.PRESETS
			var index: int = presets.find(video.color_grade.preset)
			video.preview_picture("grade_preset", presets[posmod(index + (1 if id == "grade_next" else -1), presets.size())]); video.commit_picture()
		"temperature_up", "temperature_down":
			video.preview_picture("temperature", video.color_grade.values().temperature + (100 if id == "temperature_down" else -100)); video.commit_picture()
		"mute": video.toggle_mute()
		"audio_next": video.cycle_audio_track(1)
		"subtitle_next": video.cycle_subtitle_track(1)
		"eyes": video.toggle_eye_order()
		"alpha": _on_menu_action("alpha")
		"capture_screenshot":
			if _screenshot_shortcut_allowed(): video.captures.screenshot()
		"set_preview", "auto_preview":
			if _shortcut_unavailable(id).is_empty(): _change_preview(id == "auto_preview")
		"frame_back", "frame_forward":
			if not photo_active: video.step_frame(-1 if id == "frame_back" else 1)
		"photo_rotate_left", "photo_rotate_right":
			if photo_active and not photo.inspect: photo.rotate_quarter_turn(id == "photo_rotate_right")
		"rotate_left", "rotate_right":
			# Sticks execute without asking first, so the conditions are checked here as well.
			if _quarter_turn_allowed() and not screen_edit_lock.deny(hand, "rotate"):
				video.set_screen_rotation(roundf(video.screen_rotation / 90.0) * 90.0 + (90.0 if id == "rotate_right" else -90.0))
				video.stage_file_rotation()
				_save_playback_adjustments()
		"mirror_video", "mirror_immersive", "mirror_photo":
			if _mirror_shortcut_allowed(id):
				var viewer := _viewer()
				var axes: Vector2i = viewer.active_mirror()
				viewer.set_picture_mirror(Vector2i(1 - axes.x, axes.y))
		"space_lock_toggle":
			if _space_lock_toggle_allowed():
				_on_player_setting("space_lock", not video.space_lock.enabled)
				_space_lock_hint_until = Time.get_ticks_msec() + 1500
	if player_menu and player_menu.visible and not photo_active:
		_menu_touched_ms = Time.get_ticks_msec(); player_menu.refresh_values()

func _hold_speed(hand: String) -> bool:
	var now := Time.get_ticks_msec()
	if speed_hold.active():
		speed_hold.refresh(hand, now)
		return false
	if photo_active: return false
	var held := SpeedHold.held_inputs(controller_bindings.bindings(SpeedHold.ACTION), hand, controller_bindings.down[hand])
	return speed_hold.begin(video, hand, held, SpeedHold.load_rate(settings), now)

func _hold_reverse(hand: String) -> bool:
	var now := Time.get_ticks_msec()
	if reverse_hold.active():
		reverse_hold.refresh(hand, now)
		return false
	if photo_active: return false
	var held := SpeedHold.held_inputs(controller_bindings.bindings(ReverseHold.REVERSE), hand, controller_bindings.down[hand])
	if reverse_hold.begin_backwards(video, hand, held, now): return true
	if video: video.reverse.refuse()
	return false

## The combinations the player comes with start only when their stick is pushed (up: faster, down: backwards), so
## until then this hand's grip and trigger do what they always did. A picture the grip was moving stays where it is.
func _process_stock_combination(left: Vector2, right: Vector2) -> bool:
	for hand in ControllerBindings.HANDS:
		var both: bool = ControllerBindings.MODIFIERS.all(func(mod): return controller_bindings.down[hand].has(mod))
		var stick := left if hand == "left_hand" else right
		var faster := speed_hold.pushed(hand, stick, both and _stock_combination(hand, SpeedHold.ACTION))
		var back := reverse_hold.pushed(hand, Vector2(stick.x, -stick.y), both and _stock_combination(hand, ReverseHold.REVERSE))
		if reverse_hold.asked(hand, Vector2(stick.x, -stick.y), both and _stock_keys(hand, ReverseHold.REVERSE)) and not back \
			and _shortcut_block_reason(ReverseHold.REVERSE, true, hand) == "reverse_unavailable": video.reverse.refuse()
		if not faster and not back: continue
		var hold: RefCounted = speed_hold if faster else reverse_hold
		if hold.active(): hold.refresh(hand, Time.get_ticks_msec())
		elif not (_hold_speed(hand) if faster else _hold_reverse(hand)): continue
		else:
			_finish_interface_move()
			if _video_control_tap.get("hand", "") == hand:
				_video_control_tap.clear(); _controller_consumed[hand + "/trigger_click"] = true
		# Whatever the sticks do next, they come back to the centre first.
		stick_controls.suspend(); immersive_sticks.suspend()
		if _cinema_interaction_owns():
			_suspend_cinema_move_stick(); _move_host().suspend()
		_stick_diagnostic_routes[hand] = "routed.shortcut:" + (SpeedHold.ACTION if faster else ReverseHold.REVERSE)
		return true
	return false

## This hand still has the default combination of [id] and the film can take it now.
func _stock_combination(hand: String, id: String = SpeedHold.ACTION) -> bool:
	return _stock_keys(hand, id) and _shortcut_allowed(id, true, hand)

func _stock_keys(hand: String, id: String) -> bool:
	return not _debug_sticks.has(hand) and _grab.is_empty() and _controller_context() != "web" and not photo_active \
		and controller_bindings.bindings(id).any(func(value): return value.hand == hand and controller_bindings.is_stock(id, value))

func _tick_speed_hold() -> void:
	if not speed_hold.active(): return
	if photo_active or not _input_focused(): speed_hold.finish(video)
	else: speed_hold.tick(video, controller_bindings.down[speed_hold.hand], Time.get_ticks_msec())
	if not speed_hold.active() and player_menu and player_menu.visible and not photo_active: player_menu.refresh_values()

func _tick_reverse_hold() -> void:
	if not reverse_hold.active(): return
	if photo_active or not _input_focused(): reverse_hold.finish(video)
	else: reverse_hold.tick(video, controller_bindings.down[reverse_hold.hand], Time.get_ticks_msec())
	if not reverse_hold.active() and player_menu and player_menu.visible and not photo_active: player_menu.refresh_values()

func _bookmark_shortcut_allowed() -> bool:
	return not photo_active and video != null and video.cast_token <= 0 and player_menu != null and player_menu._seek_hand.is_empty() \
		and seek_feedback.phase not in ["preview", "waiting"] and not video.bookmark_snapshot().is_empty()

## A button of the modern bar runs the controller shortcut of its name, under the same conditions.
func _bar_shortcut(id: String) -> void:
	if not _has_open_media() or photo_active != (controller_bindings.definition(id).get("scope", "") == "photo"): return
	if id == "reset_video" and not _can_reset_picture(): return
	if _shortcut_unavailable(id).is_empty(): _execute_shortcut(id, "")

## A hall keeps a flat film on its own screen: _reset_picture leaves that one alone.
func _can_reset_picture() -> bool:
	return _free_picture_active() or _cabin_picture_active() or _cottage_picture_active() \
		or not _cinema_video_locked() or video.geometry != Geometry.Geometry.FLAT

## The picture on show becomes the film's preview in the library, or the automatic one comes back.
func _change_preview(back: bool) -> void:
	var message: String = video.restore_preview() if back else await video.choose_preview()
	if message.is_empty(): return
	var caption := I18n.t(message)
	if player_menu == video_menu and player_menu.visible: player_menu.show_favorite_feedback(caption)
	else: _bookmark_hint = {"caption": caption, "scope": video.bookmark_scope(), "until": Time.get_ticks_msec() + 1500}

## The camera button's own conditions.
func _screenshot_shortcut_allowed() -> bool:
	return not photo_active and video != null and video.captures.ready() and not video.captures.busy("screenshot")

func _mirror_shortcut_allowed(id: String) -> bool:
	if id == "mirror_photo": return photo_active and photo != null and photo.can_mirror()
	if photo_active or video == null or video.local_uri.is_empty() or video.disc.menu_session: return false
	return (id == "mirror_immersive") == (video.geometry != Geometry.Geometry.FLAT)

## A key has nothing else to show the switch, so the status line names the new state briefly.
func _stereo_size_available() -> bool:
	return not photo_active and video != null and not video.local_uri.is_empty() and video.media.accepts(video.media.session_id) \
		and video.supports_stereo_size() and not video.space_locked_view()

func _space_lock_toggle_allowed() -> bool:
	return not photo_active and video != null and not video.local_uri.is_empty() and video.geometry != Geometry.Geometry.FLAT

## Controller combinations remain limited to freely placed pictures.
func _quarter_turn_allowed() -> bool:
	if photo_active or video == null or video.geometry != Geometry.Geometry.FLAT or video.local_uri.is_empty(): return false
	return not video.cinema.active(video) and (not _cinema_video_locked() or _free_picture_turns()) and video.cast_allows("screen_rotation")

## Grip and trigger both down on a hand that has a combination configured.
func _chord_held(hand: String) -> bool:
	if not ControllerBindings.MODIFIERS.all(func(mod): return controller_bindings.down[hand].has(mod)): return false
	return controller_bindings.is_modifier(hand, "grip_click", _controller_context())

func _web_shortcut(id: String, hand: String) -> String:
	if id not in ControllerBindings.WEB_CHORDS: return "ignored.unbound"
	if _external_press or not ControllerBindings.MODIFIERS.all(func(mod): return _controller_presses.has(hand + "/" + mod)):
		return "blocked.controller_only"
	var browser: RefCounted = recent_menu.web_browser
	var window: Node3D = browser.windows.get(browser.focused_window)
	if not window or not _input_focused() or _vr_passthrough_active() or not interface_move.capture.is_empty() or not window.page_shortcuts_available():
		return "blocked.web_shortcut_unavailable"
	if id == "web_orientation":
		if not window.can_switch_orientation(): return "blocked.web_orientation_unavailable"
		window.switch_orientation()
	else:
		window.turn_page(1 if id == "web_rotate_right" else -1)
	return "routed.shortcut:" + id

func _axis_binding(hand: String, input: String) -> Dictionary:
	var id := ""
	if _debug_sticks.has(hand):
		# A probed stick is a bare deflection: buttons the hand tracker reports (a resting
		# headset sees phantom pinches) must not turn it into a chord such as next video.
		var held: Dictionary = controller_bindings.down[hand]
		controller_bindings.down[hand] = {}
		id = controller_bindings.resolve(hand, input, _controller_context())
		controller_bindings.down[hand] = held
	else: id = controller_bindings.resolve(hand, input, _controller_context())
	# An unrelated custom binding also routes the default photo stick through this resolver.
	if id in ["photo_next", "photo_previous"] and _reverse_photo_stick():
		id = "photo_previous" if id == "photo_next" else "photo_next"
	if id.is_empty():
		_stick_diagnostic_routes[hand] = "blocked.chord_modifier" if controller_bindings.modifier_held(hand, _controller_context()) else "ignored.unbound"
		return {}
	if interface_move.pending() and not _is_chord(id, hand, input):
		_stick_diagnostic_routes[hand] = "blocked.pending_move"
		return {}
	return {"operation": "shortcut", "id": id, "hand": hand, "input": input, "continuous": controller_bindings.definition(id).continuous}

func _is_chord(id: String, hand: String, input: String) -> bool:
	return controller_bindings.bindings(id).any(func(binding): return binding.hand == hand and binding.input == input and not binding.modifiers.is_empty() and binding.modifiers.all(func(mod): return controller_bindings.down[hand].has(mod)))

func _move_pose(hand: String) -> Variant:
	if hand_lock.blocked(hand): return null
	if hand == "right_hand" and not _book_debug_ray.is_empty() and OS.is_debug_build():
		var probe: Variant = _book_debug_ray_now()
		return InterfaceMove.ray_pose(probe[0], probe[1]) if probe != null else null
	var controller: XRController3D = left_controller if hand == "left_hand" else right_controller
	return controller.global_transform if controller and controller.get_is_active() and controller.get_has_tracking_data() and _controller_allowed(hand) else null

## `handle`: the eyes pinched the dot under `handle.menu` at `handle.point` (its space); the move
## follows this hand's ray instead of a controller's pose.
func _begin_interface_move(hand: String, input: String, handle: Dictionary = {}, mouse_grip: bool = false) -> String:
	if not screen_edit_lock.capture.is_empty(): return "blocked.screen_edit_capture"
	var photo_dot: bool = not handle.is_empty() and handle.menu == photo_magazine_controls
	if photo_dot and not photo_magazine_controls.can_move_by_dot(): return "ignored.no_move_target"
	var pose: Variant = _ray_move_pose(hand) if mouse_grip or not handle.is_empty() else _move_pose(hand)
	var head: Variant = _head_pose()
	if pose == null or head == null: return "blocked.no_move_or_head_pose"
	_video_control_tap = {} # Starting a grip cannot leave a deferred trigger tap behind.
	if photo_active and photo.inspect:
		var detail: MeshInstance3D = photo._detail
		if detail and detail.visible and interface_move.begin(hand, input, pose, [{"node": detail, "kind": "detail",
				"pose": detail.global_transform, "key": "magnifier", "upright_facing": true, "face_center": Vector3.ZERO}], detail.global_position, head):
			stick_controls.suspend()
		return "handled.magnifier_move" if not interface_move.capture.is_empty() else "blocked.magnifier_move"
	var targets: Array = []
	var menu := _active_menu()
	var ray: Variant = _ray(hand)
	var hit: Dictionary = menu.grab_hit(ray[0], ray[1]) if menu and ray != null else {}
	if photo_dot:
		# The attached row follows the picture. Its dot is outside the image hit area.
		if menu != null and menu != photo_magazine_controls: return "ignored.no_move_target"
		menu = null
	elif not handle.is_empty():
		if menu != handle.menu: return "ignored.no_move_target"
		hit = {"point": handle.point}
	if recent_menu and recent_menu.web_browser.active():
		# A grip on the far page is a size adjustment, never a move of the near bar.
		if hit.is_empty() and input == "grip_click" and not mouse_grip and menu and ray != null:
			var page: Dictionary = menu.ray_hit(ray[0], ray[1])
			var window: Node3D = recent_menu.web_browser.windows.get(page.get("window", -1))
			if window and window.on_screen() and page.target in [window.WEB, window.PROJECTION_RESIZE] and not window.has_pointer_capture():
				var target := {"kind": "web_projection", "node": window, "pose": window.page_frame().pose}
				if not interface_move.begin(hand, input, pose, [target], menu.to_global(page.point), head): return "blocked.browser_move"
				interface_move.capture.web_projection = window
				interface_move.capture.depth_limits = Vector2.ZERO
				window.grip_capture = interface_move.capture
				stick_controls.suspend()
				return "handled.browser_projection"
		if hit.is_empty(): return "ignored.no_browser_grab_hit"
		var host: Node3D = recent_menu.web_browser.windows.get(int(hit.get("window", 1)))
		var world_point: Vector3 = menu.to_global(hit.point)
		recent_menu.web_browser.focus_window(host.window_id)
		if interface_move.begin(hand, input, pose, [host.move_target(_menu_key(host))], world_point, head):
			host.grip_capture = interface_move.capture
			stick_controls.suspend()
		return "handled.browser_move" if not interface_move.capture.is_empty() else "blocked.browser_move"
	if photo_active and photo.gallery.wrapping() and hit.is_empty():
		if menu != null and menu != photo_menu: return "ignored.no_move_target"
		var held := func() -> bool: return controller_bindings.down[hand].has(input) and _ray(hand) != null
		if ray == null or not photo.wrap.press(hand, ray[0], ray[1], "turn", held): return "ignored.no_move_target"
		stick_controls.suspend()
		return "handled.comic_turn"
	var surface := _viewer()
	var media_anchor: Variant = photo_magazine_controls.to_global(handle.point) if photo_dot else _media_move_anchor(surface, ray)
	# Only the auditorium movie is fixed. Alpha cutouts retain the existing flat/VR gestures.
	var free_picture := _free_picture_active()
	var fixed_cinema := (_cinema_scene_active() and not free_picture and not photo_active and not _person_passthrough()) or _cabin_picture_active()
	var pinned := surface == video and _scene_screen_pinned()
	if screen_edit_lock.locked() and hit.is_empty() and media_anchor != null:
		screen_edit_lock.deny(hand, "move"); return "blocked.screen_locked"
	if _cabin_picture_active() and hit.is_empty() and media_anchor != null and not video.browser_screen_owned:
		var distance := _cabin_screen_distance()
		var limits := _cabin_distance_range()
		var target := {"node": video, "kind": "cabin_screen", "pose": video.panel.global_transform}
		if interface_move.begin(hand, input, pose, [target], media_anchor, head):
			interface_move.capture["cabin_distance"] = distance
			interface_move.capture.depth_limits = Vector2(limits.x, limits.y) - Vector2.ONE * distance
			stick_controls.suspend()
			return "handled.interface_move"
		return "blocked.interface_move_begin"
	if fixed_cinema or pinned:
		if hit.is_empty() and media_anchor != null:
			_show_cinema_gesture_hint(SCENE_SCREEN_PINNED if pinned and not fixed_cinema else "Screen fixed · switch background to move")
		media_anchor = null
	# Movement range changes the linked targets, never turns a miss into a grab.
	if hit.is_empty() and media_anchor == null: return "blocked.fixed_cinema_screen" if fixed_cinema or pinned else "ignored.no_move_target"
	var scope: String = controller_bindings.move_scope
	var move_media := scope != "panel" or menu == null
	if menu and (scope != "panel" or not hit.is_empty()):
		targets.append({"node": menu, "kind": "menu", "pose": menu.global_transform, "key": _menu_key(menu)})
	else: move_media = true
	if screen_edit_lock.locked(): move_media = false
	if fixed_cinema: move_media = false
	if scope == "all":
		for other in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
			if other == recent_menu and _library_is_attached(): continue
			if other and other != menu:
				if not other.visible: _place_menu(other)
				targets.append({"node": other, "kind": "menu", "pose": other.global_transform, "key": _menu_key(other)})
	if move_media and surface and not surface.local_uri.is_empty() and not (photo_active and photo.gallery.wrapping()):
		if photo_active and photo.gallery.overview():
			targets.append({"node": photo.gallery, "kind": "gallery", "pose": photo.gallery.anchor, "key": "gallery"})
		else:
			if surface == video and portrait_screen.active: video.manual_portrait_pose()
			targets.append({"node": surface, "kind": "screen" if surface.geometry == Geometry.Geometry.FLAT else "immersive", "pose": surface.global_transform * surface.flat_pose, "key": _surface_key(surface)})
	if targets.is_empty(): return "ignored.no_move_target"
	targets = targets.filter(func(target): return target.kind != "menu" or not target.node.space_locked())
	if targets.is_empty(): return "blocked.space_locked"
	for target in targets:
		if target.kind == "screen":
			target["distance_limits"] = photo.PHOTO_DISTANCE_LIMITS if photo_active else video.DISTANCE_LIMITS
			target["cinema"] = target.node == video and video.cinema.active(video)
			if free_picture:
				target.cinema = not _free_screen.orbit
				target["scene_orbit" if _free_screen.orbit else "scene_plane"] = true
				target.distance_limits = _free_screen.range_at(_eye())
			# Floating photos and videos share the same yaw/pitch constraint.
			# Shortest-arc transport banks a raised screen during sideways grabs.
			if not target.cinema: target["upright_facing"] = true
		elif target.kind == "gallery": target["distance_limits"] = photo.gallery.DISTANCE_LIMITS
	var anchor: Vector3 = menu.to_global(hit.point) if not hit.is_empty() else media_anchor
	if interface_move.begin(hand, input, pose, targets, anchor, head, view_follow.enabled):
		stick_controls.suspend()
		if not handle.is_empty(): interface_move.capture["eye_handle"] = true
		if photo_dot: interface_move.capture["photo_dot"] = true
		if surface: interface_move.capture["picture_center_identity"] = _picture_center_identity(surface)
		# Linked movement may bring a screen along with a menu. Only grabbing the
		# picture itself with a controller can start a wrist turn.
		if not mouse_grip and input == "grip_click" and hit.is_empty() and media_anchor != null and move_media and _wrist_turn_allowed(surface):
			interface_move.capture["wrist_start"] = surface.wrist_tilt
		if picture_center_guide: picture_center_guide.clear()
	return "handled.interface_move" if not interface_move.capture.is_empty() else "blocked.interface_move_begin"

func _wrist_turn_allowed(surface: Node3D) -> bool:
	if not settings.get_value("ui", "grip_rotation", false) or screen_edit_lock.locked(): return false
	if not surface or not surface.panel.visible or not surface.allows_wrist_tilt(): return false
	if photo_active:
		return photo.can_rotate_image() and not photo.inspect and not photo.magazine.active() and not photo.slideshow.locked()
	return (not _cinema_video_locked() or _free_picture_turns()) and not _scene_screen_pinned() and not video.pip.blocked() and video.cast_allows("screen_rotation")

func _update_wrist_turn() -> void:
	var capture := interface_move.capture
	var surface := _viewer()
	if not _wrist_turn_allowed(surface) or capture.picture_center_identity != _picture_center_identity(surface) \
			or controller_bindings.down[capture.hand].has("trigger_click"):
		capture.erase("wrist_start")
		return
	var turn := interface_move.wrist_turn()
	if not is_finite(turn):
		# The up reference has become parallel to the ray. Never flip by 180°
		# across that pole. Ordinary movement continues until the next grip.
		capture.erase("wrist_start")
		return
	# Ignore resting noise only until the first turn. Once started, honour even
	# sub-degree corrections and a return through zero, independently of the move threshold.
	if not capture.has("turning") and absf(turn) < 0.1: return
	capture["turning"] = true
	surface.set_wrist_tilt(float(capture.wrist_start) + turn)

func _picture_center_identity(surface: Node3D) -> String:
	var session: int = photo.index if photo_active else video.media.session_id
	return "%s:%s:%s:%s" % [surface.get_instance_id(), surface.local_uri, session, surface.geometry]

## Both references are passive; capture ownership stays with the existing movement code.
func _picture_center_sample() -> Dictionary:
	if interface_move.capture.is_empty() and _grab.is_empty() and (not picture_center_guide or picture_center_guide.identity.is_empty()): return {}
	if not _input_focused() or _watch_owned or (puzzle_game and puzzle_game.active): return {}
	var head: Variant = _head_pose()
	if not head is Transform3D: return {}
	var surface := _viewer()
	if not surface or surface.local_uri.is_empty() or not surface.panel or not surface.panel.visible: return {}
	# Direction alignment is useful for immersive content, not movable flat screens.
	if surface.geometry == Geometry.Geometry.FLAT: return {}
	if photo_active and (photo.inspect or photo.gallery.overview()): return {}
	if not photo_active and video.pip.blocked(): return {}
	var menu := _active_menu()
	if menu and (_menu_captured(menu) or (menu != player_menu and menu != photo_menu)): return {}
	if not photo_active and menu and menu == player_menu and not player_menu.allows_playback_sticks(): return {}
	var hand := ""
	var identity := _picture_center_identity(surface)
	if not interface_move.capture.is_empty():
		if not interface_move.capture.targets.any(func(target): return target.node == surface and target.kind == "immersive"): return {}
		if interface_move.capture.get("picture_center_identity", "") != identity: return {}
		hand = str(interface_move.capture.hand)
		if _move_pose(hand) == null: return {}
	elif not _grab.is_empty():
		if _grab.has("resize") or _grab.has("inspect") or _grab.get("tap_only", false): return {}
		if _grab.get("picture_center_identity", "") != identity: return {}
		hand = str(_grab.hand)
		if _ray(hand) == null: return {}
	return {"head": head, "centre": surface.picture_center_world(), "held": not hand.is_empty(), "hand": hand,
		"identity": identity, "show_markers": photo_active or bool(settings.get_value("ui", "immersive_adjustment_gauges", true))}

func _on_picture_center_aligned(hand: String) -> void:
	if not _input_focused() or hand not in ["left_hand", "right_hand"]: return
	var sample := _picture_center_sample()
	if not sample.get("held", false) or sample.get("hand", "") != hand: return
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D and _controller_allowed(hand) and controller.get_is_active() and controller.get_has_tracking_data():
		controller.trigger_haptic_pulse("haptic", 0.0, picture_center_guide.HAPTIC_AMPLITUDE, picture_center_guide.HAPTIC_DURATION, 0.0)

func _media_move_anchor(surface: Node3D, ray: Variant) -> Variant:
	if surface == null or surface.local_uri.is_empty() or ray == null: return null
	if not ray[0].is_finite() or not ray[1].is_finite() or ray[1].length_squared() < 0.00001: return null
	if photo_active and photo.gallery.wrapping(): return photo.wrap.ray_point(ray[0], ray[1])
	if photo_active and photo.gallery.overview():
		var hit: Dictionary = photo.gallery.ray_hit(ray[0], ray[1])
		return hit.get("point")
	if not surface.panel.visible: return null
	if surface.geometry == Geometry.Geometry.FLAT:
		return surface.screen_hit(ray[0], ray[1])
	# A 360 picture fills every direction; VR180 still has an empty rear half.
	var origin: Vector3 = surface.panel.to_local(ray[0])
	var direction: Vector3 = (surface.panel.global_basis.inverse() * ray[1]).normalized()
	var b := origin.dot(direction)
	var discriminant: float = b * b - origin.length_squared() + surface.SPHERE_RADIUS * surface.SPHERE_RADIUS
	if discriminant < 0 or direction.length_squared() < 0.5: return null
	var distance := -b + sqrt(discriminant)
	if distance <= 0: return null
	var point := origin + direction * distance
	if surface.geometry == Geometry.Geometry.HALF_EQUIRECT and point.z > 0: return null
	if surface.geometry == Geometry.Geometry.FISHEYE and acos(clampf(-point.normalized().z, -1, 1)) > deg_to_rad(surface.fisheye_fov) * 0.5: return null
	return surface.panel.to_global(point)

## A move the eyes started follows the hand's ray: from the eyes, turning with the pinching hand.
func _ray_move_pose(hand: String) -> Variant:
	var ray: Variant = _ray(hand)
	return InterfaceMove.ray_pose(ray[0], ray[1]) if ray != null else null

## A pointer with no grip to move a panel by: a bare hand (aimed by the eyes, its own ray or the
## head) and the mouse. A controller has its grip and gets no dot.
func _gripless(hand: String) -> bool:
	if hand == MousePointer.HAND and mouse_pointer.owning: return true
	return _hand_ray(hand) or gaze_pinch.drives(hand) or _head_aims(hand)

## Android head key, keyboard or gamepad with no physical controller aiming.
func _head_aims(hand: String) -> bool:
	return hand == HEAD_POINTER_HAND and not mouse_pointer.owning and _head_pointer_active() and (_hand_ray(hand) or _device_ray(hand) == null)

## The browser window being moved by its dot, or null.
func _dot_window() -> Node3D:
	if recent_menu == null or not recent_menu.web_browser.opened: return null
	for window in recent_menu.web_browser.windows.values():
		if window.drag.get("dot", false): return window
	return null

## The small windows' managers: the picture-in-picture's and the AirPlay mirror's.
func _pip_managers() -> Array:
	var managers := []
	if video and video.get("pip") and not photo_active: managers.append(video.pip)
	if is_instance_valid(airplay_session): managers.append(airplay_session.pip)
	return managers

## The manager whose window is being moved by its dot, or null.
func _pip_dot_move() -> RefCounted:
	for manager in _pip_managers():
		if manager.movement.capture.get("dot", false): return manager
	return null

func _pip_owner(window: Node3D) -> RefCounted:
	for manager in _pip_managers():
		if manager.windows.values().has(window): return manager
	return null

## The small window whose bar is showing (the one looked at last): its dot is under that bar.
func _pip_dot_window() -> Node3D:
	var best: Node3D = null
	for manager in _pip_managers():
		for window in manager.windows.values():
			if window.move_dot_point() != null and (best == null or window.last_hover > best.last_hover): best = window
	return best

func _dot_held_by(hand: String) -> bool:
	if interface_move.capture.get("eye_handle", false) and interface_move.capture.hand == hand: return true
	var small := _pip_dot_move()
	if small and small.movement.capture.hand == hand: return true
	var window := _dot_window()
	return window != null and window.drag.hand == hand

## Whether a dot may show at all: a pointer with no grip is free to take it.
func _eye_handle_offered() -> bool:
	if not _input_focused() or _aiming_at_picture() or _watch_owned: return false
	# Hands locked out of the page cannot take the dot: none is shown.
	var free: bool = hand_pointers.keys().any(func(hand: String) -> bool: return _gripless(hand) and not hand_lock.blocked(hand))
	if not free and not (gaze_pinch.owns_hands() and not hand_lock.effective()): return false
	if _vr_passthrough_active() or (puzzle_game and puzzle_game.active): return false
	return not (photo_active and photo.inspect)

## The menu the eyes may move by the dot under it: the open one, when a grip could move it too.
func _eye_handle_menu() -> Node3D:
	if not _eye_handle_offered(): return null
	if ChineseInput.active(): return ChineseInput.popup
	# A small window with its bar showing: the dot is under that bar, and goes when the bar does.
	var small := _pip_dot_window()
	if small: return small
	# A browser window has its own dot, there with its toolbar hidden.
	if recent_menu and recent_menu.web_browser.active():
		var window: Variant = recent_menu.web_browser.windows.get(recent_menu.web_browser.focused_window)
		return window if is_instance_valid(window) and window.move_dot_point() != null else null
	var menu := _active_menu()
	# The attached row only claims menu input on a button. The dot also works with the row folded.
	if photo_active and photo_magazine_controls and photo_magazine_controls.move_dot_point() != null: return photo_magazine_controls
	# An open book is no panel: a grip takes the pages themselves. Its dot is under them, and makes way for the ring.
	if menu == null and book and book.active: return book if book.move_dot_point() != null else null
	if menu == null or not menu.visible or not menu.has_method("grab_hit") or not menu.has_method("space_locked") or menu.space_locked(): return null
	# A bar that a grip cannot take hold of (the book's) has no handle either.
	var backdrop: Variant = menu.get("_backdrop")
	if not is_instance_valid(backdrop) or not (backdrop is Node3D) or not backdrop.is_visible_in_tree(): return null
	var front: Vector3 = backdrop.global_position + backdrop.global_basis.z.normalized() * 0.3
	return menu if not menu.grab_hit(front, -backdrop.global_basis.z).is_empty() else null

func _update_eye_move_handle() -> void:
	if eye_move_handle == null: return
	if ChineseInput.active():
		# The keyboard owns its own placement, even over a browser or a streaming window.
		var keyboard := ChineseInput.popup
		var move: Dictionary = keyboard.title_move.capture
		if move.get("input") == "dot":
			var hand: String = move.hand
			if not _input_focused() or not _gripless(hand) or hand_lock.blocked(hand):
				keyboard.cancel_pointer(hand)
			else:
				move["depth_only"] = pinch_reach.axis(hand) == "depth"
				if move.depth_only: keyboard.title_move.push(pinch_reach.pushed(hand) * REACH_PANEL_GAIN)
		for hand in ControllerBindings.HANDS: _update_menu_pointer(hand)
		_place_eye_move_handle(_eye_handle_menu(), keyboard.title_move.capture.get("input") == "dot")
		return
	var moving: bool = interface_move.capture.get("eye_handle", false)
	if interface_move.capture.get("photo_dot", false):
		photo_magazine_controls.sync()
		if not photo_magazine_controls.eligible():
			_finish_interface_move(); moving = false
	if moving and book and eye_move_handle.menu == book and not book.movable():
		_finish_interface_move(); moving = false
	if moving and interface_move.capture.get("eye_source", "hand") == "hand":
		var hand: String = interface_move.capture.hand
		# Bare-hand input is not dispatched during a move: the pinch opening ends it here.
		if not hand_pointers.has(hand) or not hand_pointers[hand].down or hand_pointers[hand].ray == null:
			_finish_interface_move(); moving = false
	# A browser window moves itself (its title bar's drag); the hand's depth is handed to it here.
	var window := _dot_window()
	if window:
		moving = true
		if pinch_reach.axis(str(window.drag.hand)) == "depth":
			window.drag["depth"] = true
			window.title_move.push(pinch_reach.pushed(str(window.drag.hand)) * REACH_PANEL_GAIN)
	# A small window moves by its own manager (video_pip.gd); the pinch's end and the hand's depth
	# are handed to it here.
	var small := _pip_dot_move()
	if small:
		var hand: String = small.movement.capture.hand
		if not small.movement.capture.get("external", false) and (not hand_pointers.has(hand) or not hand_pointers[hand].down or hand_pointers[hand].ray == null):
			small.movement.cancel()
		else:
			moving = true
			var deep: bool = pinch_reach.axis(hand) == "depth"
			small.movement.capture["depth_only"] = deep
			if deep: small.movement.push(pinch_reach.pushed(hand) * REACH_PANEL_GAIN)
	var offered := _eye_handle_offered()
	for manager in _pip_managers():
		for item in manager.windows.values(): item.move_dot = offered
	var menu: Node3D = eye_move_handle.menu if moving else _eye_handle_menu()
	_place_eye_move_handle(menu, moving)

func _place_eye_move_handle(menu: Node3D, moving: bool) -> void:
	var rays := {}
	if menu and not moving:
		for hand in hand_pointers:
			if _gripless(hand) and not hand_lock.blocked(hand):
				var ray: Variant = _ray(hand)
				if ray != null and not _on_menu_button(menu, ray): rays[hand] = ray
	eye_move_handle.place(menu, rays, xr_camera.global_position if xr_camera else Vector3.ZERO, moving)

## For gaze_pinch.press_ray: would a pinch along this ray take a control of the open menu (snapped
## as the eyes' ray is, ray_menu.gd), or the dot under it.
func _gaze_lands(hand: String, ray: Array) -> bool:
	if eye_move_handle and eye_move_handle.visible and eye_move_handle.degrees_from(ray) <= EyeMoveHandle.HOVER_DEGREES: return true
	var framed := _corner_zoom_menu()
	if framed != null and corner_zoom.corner_at(framed, ray) >= 0: return true
	var menu := _active_menu()
	if menu == null or not menu.has_method("ray_hit"): return false
	var had: bool = RayMenuScript.eye_rays.has(hand)
	var before: Variant = RayMenuScript.eye_rays.get(hand)
	RayMenuScript.eye_rays[hand] = ray
	var on := _on_menu_button(menu, ray)
	if had: RayMenuScript.eye_rays[hand] = before
	else: RayMenuScript.eye_rays.erase(hand)
	return on

## A control under the eyes comes first; the dot takes what no control does (a bare panel or a
## hover region under the bar does not keep the dot from the eyes).
func _on_menu_button(menu: Node3D, ray: Array) -> bool:
	if not menu.has_method("ray_hit"): return false # the book: nothing on it but its pages
	var hit: Dictionary = menu.ray_hit(ray[0], ray[1])
	return not hit.is_empty() and hit.get("enabled", true) and int(hit.get("target", -1)) != menu.NONE

## Both hands pinched and held with the eyes pointing: their span is the playing picture's size
## (a flat screen grows, an immersive view comes nearer). True while the two pinches are this and
## nothing else, to the frame both have let go.
func _pinch_scale(inputs: Dictionary) -> bool:
	if not pinch_reach.scaling():
		var ending := _pinch_scaling == "on"
		_pinch_scaling = ""
		if ending:
			Log.record("pinch_scale", {"phase": "end", "flat": video.geometry == Geometry.Geometry.FLAT,
				"value": snappedf(video.screen_scale if video.geometry == Geometry.Geometry.FLAT else video.view_zoom, 0.01)})
		return ending
	if _pinch_scaling == "":
		_pinch_scaling = "on" if _pinch_scale_allowed(inputs) else "off"
		if _pinch_scaling == "on":
			# The first hand's drag ends here; neither pinch becomes a tap or a click.
			for hand in PinchReach.HANDS: _cancel_pointer(hand)
			_grab = {}; stick_controls.suspend()
			Log.record("pinch_scale", {"phase": "begin", "flat": video.geometry == Geometry.Geometry.FLAT, "span_cm": int(round(float(pinch_reach.dual.span) * 100.0))})
	if _pinch_scaling != "on": return false
	var step := pinch_reach.spread()
	if not is_equal_approx(step, 1.0) and step > 0.0:
		if video.geometry == Geometry.Geometry.FLAT: _zoom_video(log(step), "right_hand")
		else: _zoom_video(-log(step) * SPREAD_ZOOM_GAIN, "right_hand")
	return true

func _pinch_scale_allowed(inputs: Dictionary) -> bool:
	if _cinema_interaction_owns() and not _active_menu(): return false
	if photo_active or not video or video.local_uri.is_empty() or not _input_focused() or recent_menu.visible: return false
	if _aiming_at_picture() or _watch_owned or (puzzle_game and puzzle_game.active) or (book and book.active) or (model_viewer and model_viewer.active): return false
	if scene_props and (scene_props.active or scene_props.holding()): return false
	if not _grab.is_empty() and (_grab.has("rotate") or _grab.has("resize") or _grab.has("inspect") or _grab.get("tap_only", false)): return false
	var menu := _active_menu()
	if menu:
		if _menu_captured(menu): return false
		# A pinch that lands on a panel is that panel's.
		for hand in inputs:
			var ray: Variant = _ray(hand)
			if ray != null and menu.has_method("pointer_hit") and not menu.pointer_hit(ray[0], ray[1]).is_empty(): return false
	return true

## The modern main menu when it stands by itself with nothing over it: its corners change its size.
func _corner_zoom_menu() -> Node3D:
	if corner_zoom == null or not ui_prefs.modern() or not recent_menu is LibraryMenu or recent_menu.compact: return null
	if _active_menu() != recent_menu or _library_is_attached() or not recent_menu.is_visible_in_tree() or recent_menu.space_locked(): return null
	if not _input_focused() or _watch_owned or _aiming_at_picture() or _vr_passthrough_active(): return null
	if ChineseInput.active() or recent_menu.web_browser.active() or _menu_captured(recent_menu): return null
	return recent_menu

func _corner_zoom_press(hand: String) -> bool:
	if not interface_move.capture.is_empty() or hand_lock.blocked(hand): return false
	var menu := _corner_zoom_menu()
	var ray: Variant = _ray(hand)
	var head: Variant = _head_pose()
	if menu == null or ray == null or head == null: return false
	var corner: int = corner_zoom.corner_at(menu, ray)
	if corner < 0 or _on_menu_button(menu, ray): return false
	var target := {"node": menu, "kind": "menu", "pose": menu.global_transform, "key": _menu_key(menu)}
	if not corner_zoom.hold(menu, corner, ray, ui_prefs.library_zoom, LayoutPrefs.ZOOM_LIMITS): return false
	if not interface_move.begin(hand, "trigger_click", InterfaceMove.ray_pose(ray[0], ray[1]), [target], menu.to_global(CornerZoom.point(menu, corner)), head):
		corner_zoom.release(); return false
	interface_move.capture["zoom"] = ui_prefs.library_zoom
	# Taken at once: no other key or stick acts on the menu until it is let go.
	interface_move.capture.moved = true
	interface_move.capture["eye_source"] = ("mouse" if mouse_pointer.owning else "head") if _external_press else ("hand" if _gripless(hand) else "controller")
	stick_controls.suspend()
	_on_whisper_haptic(hand)
	return true

func _pull_corner_zoom() -> void:
	var capture := interface_move.capture
	var hand := str(capture.hand)
	var ray: Variant = _ray(hand)
	if ray == null or _corner_zoom_menu() == null: _finish_interface_move(); return
	var size: float = corner_zoom.pull(ray)
	if not is_finite(size): return
	if not is_equal_approx(size, ui_prefs.library_zoom):
		if size == 1.0 or size in [LayoutPrefs.ZOOM_LIMITS.x, LayoutPrefs.ZOOM_LIMITS.y]: _on_whisper_haptic(hand)
		_rescale_ui_host(recent_menu, recent_menu.panel_centre(), size / ui_prefs.library_zoom)
		ui_prefs.library_zoom = size
	capture.anchor = recent_menu.to_global(CornerZoom.point(recent_menu, corner_zoom.held))
	_menu_touched_ms = Time.get_ticks_msec(); stick_controls.suspend()

## Let go, or taken away by a gesture, a lost ray or a closed menu: the size it had stays.
func _keep_corner_zoom() -> void:
	if corner_zoom == null or corner_zoom.held < 0: return
	corner_zoom.release()
	if is_equal_approx(LayoutPrefs.zoom_of(settings.get_value("ui", LayoutPrefs.ZOOM_KEY, 1.0)), ui_prefs.library_zoom): return
	settings.set_value("ui", LayoutPrefs.ZOOM_KEY, ui_prefs.library_zoom)
	settings.save(settings_path)
	Log.record("menu_zoom", {"size": snappedf(ui_prefs.library_zoom, 0.01), "distance": snappedf(_library_distance(), 0.01)})
	if recent_menu.is_visible_in_tree(): recent_menu.refresh()

func _update_corner_zoom(delta: float) -> void:
	if corner_zoom == null: return
	if interface_move.capture.get("zoom") != null and interface_move.capture.eye_source == "hand":
		var hand: String = interface_move.capture.hand
		# As the dot's: a bare hand's opening is not dispatched while it holds something.
		if not hand_pointers.has(hand) or not hand_pointers[hand].down or hand_pointers[hand].ray == null: _finish_interface_move()
	if not interface_move.capture.has("zoom"): _keep_corner_zoom()
	var menu := _corner_zoom_menu()
	var rays := {}
	if menu != null and interface_move.capture.is_empty():
		for hand in ControllerBindings.HANDS:
			var ray: Variant = null if hand_lock.blocked(hand) else _ray(hand)
			if ray != null: rays[hand] = ray
	corner_zoom.place(menu, rays, _on_menu_button, delta)

## A pinch with the eyes on the dot under the panel takes hold of the panel.
func _eye_handle_press(hand: String) -> bool:
	if _corner_zoom_press(hand): return true
	if eye_move_handle == null or not eye_move_handle.visible or eye_move_handle.held or not interface_move.capture.is_empty(): return false
	if not _gripless(hand) or hand_lock.blocked(hand): return false
	# The ray of the press itself (where the eyes were as the fingers closed), not last frame's hover.
	var ray: Variant = _ray(hand)
	var on: bool = eye_move_handle.hovered(hand) or (ray != null and eye_move_handle.degrees_from(ray) <= EyeMoveHandle.HOVER_DEGREES)
	if not on or (ray != null and _on_menu_button(eye_move_handle.menu, ray)): return false
	var small := _pip_owner(eye_move_handle.menu)
	if small:
		var pose: Variant = _ray_move_pose(hand)
		var head: Variant = _head_pose()
		var held: bool = pose != null and head != null and small.begin_dot_move(eye_move_handle.menu, hand, pose, head, eye_move_handle.local)
		if held:
			small.movement.capture["external"] = _external_press
			stick_controls.suspend()
		Log.record("eye_move_handle", {"hand": hand, "route": "handled.small_window" if held else "ignored.small_window", "menu": "pip"})
		return held
	if eye_move_handle.menu.has_method("begin_dot_move"):
		var taken: bool = ray != null and eye_move_handle.menu.begin_dot_move(hand, ray[0], ray[1], eye_move_handle.menu.to_global(eye_move_handle.local))
		var keyboard: bool = eye_move_handle.menu == ChineseInput.popup
		var route := ("handled." if taken else "ignored.") + ("keyboard" if keyboard else "browser_window")
		Log.record("eye_move_handle", {"hand": hand, "route": route, "menu": "keyboard" if keyboard else "browser"})
		return taken
	var on_book: bool = book != null and eye_move_handle.menu == book
	var route := _begin_book_dot_move(hand) if on_book else _begin_interface_move(hand, "trigger_click", {"menu": eye_move_handle.menu, "point": eye_move_handle.local})
	var taken: bool = route in ["handled.interface_move", "handled.book_move"]
	if taken:
		interface_move.capture["eye_source"] = ("mouse" if mouse_pointer.owning else "head") if _external_press else "hand"
	Log.record("eye_move_handle", {"hand": hand, "route": route, "menu": "book" if on_book else str(_menu_key(eye_move_handle.menu)),
		"degrees": snappedf(eye_move_handle.degrees_from(ray), 0.1) if ray != null else -1.0})
	return taken

func _apply_move_distance() -> void:
	_update_interface_move()
	var capture := interface_move.capture
	if capture.has("cabin_distance"):
		_set_cabin_screen_distance(capture.cabin_distance + capture.depth)
	for target in capture.get("targets", []):
		if target.kind == "screen" and is_instance_valid(target.node): target.node.set_screen_distance(_surface_distance(target.node))
	if not capture.is_empty() and _active_menu(): _update_menu_pointer(capture.hand)

func _update_interface_move() -> void:
	if interface_move.capture.is_empty(): return
	var mouse_grip: bool = interface_move.capture.get("mouse_grip", false)
	if mouse_grip and not mouse_pointer.owning:
		interface_move.cancel(); stick_controls.suspend(); return
	if interface_move.capture.has("zoom"): _pull_corner_zoom(); return
	var pose: Variant = _ray_move_pose(interface_move.capture.hand) if mouse_grip or interface_move.capture.get("eye_handle", false) else _move_pose(interface_move.capture.hand)
	var head: Variant = _head_pose()
	if pose == null or head == null or not _input_focused(): interface_move.cancel(); stick_controls.suspend(); return
	if interface_move.capture.has("web_projection"):
		var window: Node3D = interface_move.capture.web_projection
		if not is_instance_valid(window) or not window.visible or not window.on_screen():
			interface_move.cancel()
			stick_controls.suspend()
		return
	if interface_move.capture.has("cabin_distance"):
		if not _cabin_picture_active() or screen_edit_lock.locked():
			interface_move.cancel()
			stick_controls.suspend()
		return
	if interface_move.capture.get("vr_adjusting", false): return
	# The dot under a panel, held with the hand going toward or away from the head: the panel goes
	# further or nearer and stays where it is across the view.
	if interface_move.capture.get("eye_handle", false) and pinch_reach.axis(str(interface_move.capture.hand)) == "depth":
		pose = interface_move.capture.last_pose
		interface_move.push(pinch_reach.pushed(str(interface_move.capture.hand)) * REACH_PANEL_GAIN)
	if interface_move.update(pose, head, view_follow):
		if _free_picture_active() and interface_move.capture.targets.any(func(target): return target.has("scene_plane") or target.has("scene_orbit")):
			_change_free_picture((video.global_transform * video.flat_pose).origin, _free_screen.factor)
		_grow_gripped_screen()
		stick_controls.suspend(); _menu_touched_ms = Time.get_ticks_msec()
		if photo_active and photo.inspect:
			photo.detail_placement = interface_move.placements.get("magnifier")
			photo._update_inspect()
	if interface_move.capture.has("wrist_start"): _update_wrist_turn()
	# A committed plain-grip drag shows where it holds the picture, panel or not.
	if interface_move.capture.get("moved", false) and _grip_tap.has(str(interface_move.capture.hand)): _reveal_ray(str(interface_move.capture.hand))

## Hands whose ray a plain grip revealed with no panel open; each fades on its own idle deadline.
var _ray_reveal := {}
## Grips pressed alone with no panel, and whether that hand's ray was already shown; another key or
## stick action on that hand drops the entry.
var _grip_tap := {}

## Watching a flat video or picture with no panel: the only state where a grip-revealed ray applies. Immersive
## pictures surround the viewer, so a grip needs no aim there and a controller only spoils the view.
func _ray_reveal_allowed() -> bool:
	var surface: Node3D = photo if photo_active else video
	if surface == null or surface.local_uri.is_empty() or _active_menu() != null: return false
	if surface.geometry != Geometry.Geometry.FLAT or (photo_active and not _photo_watched()): return false
	if not _input_focused() or _vr_passthrough_active() or _watch_owned or _cinema_interaction_owns(): return false
	return not (puzzle_game and puzzle_game.active) and not (book and book.active)

## One picture on its own is watched like a film: nothing is drawn over it until its controls are up (user,
## 2027-01-02). Pages, the wall and the other layouts, and sides that turn when tapped are pointed at all the time.
func _photo_watched() -> bool:
	if not photo_active or photo == null or photo.inspect or photo.gallery.mode != photo.gallery.Layout.SINGLE: return false
	if photo.geometry != Geometry.Geometry.FLAT: return true
	return not (photo.tap_turns and photo.queue.size() > 1) and not photo.reading() \
		and not (puzzle_game and puzzle_game.active) and not (doodle and doodle.active) and not (model_viewer and model_viewer.active)

func _reveal_ray(hand: String) -> void:
	if hand not in ControllerBindings.HANDS or not _ray_reveal_allowed() or _head_rays.get(hand, false): return
	_ray_reveal[hand] = true
	if controller_feedback: controller_feedback.wake(hand)

## A plain grip shows this hand's ray. In the concert the ray takes the light stick's place, so the
## next plain grip puts the ray away and the stick is back; a drag keeps the ray it was aimed with.
func _end_grip_tap(hand: String) -> void:
	var shown: bool = _grip_tap[hand]
	_grip_tap.erase(hand)
	if shown and _concert_active() and concert_environment.lights and not interface_move.capture.get("moved", false): _ray_reveal.erase(hand)
	else: _reveal_ray(hand)

func _press_keyboard(hand: String, action: String) -> void:
	if action == "trigger_click":
		if not _eye_handle_press(hand): _update_menu_pointer(hand, true)
	elif action == "grip_click":
		var ray: Variant = _ray(hand)
		if ray != null: ChineseInput.popup.begin_grip(hand, ray[0], ray[1])
	elif action == "ax_button" and hand == "right_hand": _press_browser_a(_hand_menu(hand), hand)
	elif action in ["by_button", "menu_button"]: ChineseInput.popup.navigate_back()
	stick_controls.suspend()

func _release_keyboard(hand: String, action: String) -> void:
	ChineseInput.popup.release_action(hand, action)
	# The press may be the page's, made before the keyboard opened or beside it.
	var page := _hand_menu(hand)
	if action != "trigger_click" or page == ChineseInput.popup: return
	var ray: Variant = _ray(hand)
	page.release_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO, ray != null)

func _on_pointer_button(action: String, hand: String, pinch: Dictionary = {}) -> void:
	if pc_desktop and pc_desktop.active:
		pc_desktop.press_action(hand, action)
		return
	if doodle and doodle.active:
		if action in ["by_button", "menu_button"]: _navigate_back()
		elif action == "trigger_click": doodle.press(hand)
		elif action == "grip_click" and not _external_press: doodle.grip(hand)
		elif action == "ax_button" and not _external_press: doodle.shortcut(hand)
		elif action == "primary_click" and not _external_press: doodle.toggle_palette(hand)
		return
	if toolbox and toolbox.visible:
		if action in ["by_button","menu_button"]: toolbox.request_close()
		elif action == "trigger_click":
			if not _update_menu_pointer(hand,true): toolbox.action(hand)
		elif action == "ax_button": toolbox.action(hand)
		return
	if action == "trigger_click" and hand_trial.active() and not hand_trial.confirmed and hand_pointers.has(hand) and _device_ray(hand) != null:
		hand_trial.confirm(hand_pointers[hand].source, hand_pointers[hand].provider)
	if not _external_press and action == "trigger_click" and gaze_pinch.enabled() and not gaze_pinch.confirmed and _device_ray(hand) != null:
		gaze_pinch.confirm(hand_pointers[hand].source if hand_pointers.has(hand) else "controller",
			hand_pointers[hand].provider if hand_pointers.has(hand) else "", gaze_pinch.drives(hand))
	if hand_lock.press(action, hand): return
	if ChineseInput.active():
		_press_keyboard(hand, action)
		return
	# The mouse has no grip either: its button on the dot under a panel moves the panel.
	if action == "trigger_click" and hand == MousePointer.HAND and mouse_pointer.owning and _eye_handle_press(hand): return
	if _vr_passthrough_active():
		if action == "trigger_click":
			_update_menu_pointer(hand, true)
			_controller_consumed[hand + "/" + action] = true
			_vr_release_guard[hand] = true
		return
	if key_picker.drawing(): _pointer_key_pick(action, hand); return
	if passthrough_window.drawing(): _pointer_window_draw(action, hand); return
	if action == "by_button" and _cancel_cabin_gift(): return
	if action == "trigger_click" and _picture_pinch_allowed(hand) and _concert_press(hand): return
	if action == "trigger_click" and _picture_pinch_allowed(hand) and (_cabin_press_gift(hand) or _cottage_press(hand) or _beach_prop_press(hand)): return
	if _capture_frame_press(action): return
	if action == "trigger_click" and _capture_pointer_press(hand): return
	if action == "trigger_click" and screen_edit_lock.press(hand): return
	if action == "trigger_click" and _picture_pinch_allowed(hand) and _beach_scene_press(hand): return
	if action == "trigger_click" and _try_screen_rotation(hand): return
	# The controller route presses a disc menu before this; a pinch has to ask here.
	if action == "trigger_click" and (_hand_ray(hand) or (hand == MousePointer.HAND and mouse_pointer.owning)) and (_disc_menu_bar_press(hand) or _disc_menu_press(hand)): return
	if _pip_pointer_press(action, hand): return
	if action == "by_button" and hand == "right_hand" and video and video.captures.stop(): return
	if action == "trigger_click" and _cinema_interaction_owns() and not _cinema_input_blocked():
		if not _picture_pinch_allowed(hand): return
		if pinch.get("source") == "hand":
			_begin_scene_pinch(hand, pinch)
			return
		_move_host().suspend(); _show_player_menu(); _controller_consumed[hand + "/" + action] = true; return
	if action == "by_button" and _cinema_interaction_owns() and not _active_menu():
		_cinema_request_interaction("watch"); return
	if action == "by_button" and not _active_menu() and not photo_active and cottage and cottage.visible and cottage.back(): return
	if puzzle_game and puzzle_game.active:
		puzzle_game.button(action, hand); return
	# Menu selection remains available to either hand; only picture gestures are gated.
	if action == "trigger_click" and not _picture_pinch_allowed(hand) and not _active_menu() and not (model_viewer and model_viewer.active): return
	if not interface_move.capture.is_empty():
		if action == "menu_button": interface_move.cancel()
		elif interface_move.capture.moved: return
	if _inspect_blocked.has(hand): return
	if hand in ["left_hand", "right_hand"]: _photo_pointer_hand = hand
	if photo_active and photo.inspect:
		if action in ["trigger_click", "by_button", "menu_button"]:
			if action == "trigger_click": _inspect_blocked[hand] = true
			_close_photo_inspect()
		elif action == "ax_button":
			_close_photo_inspect(false)
			_show_recent_menu()
		return
	# A pinch reaches the book the way the controller's trigger does: on the page it takes the leaf,
	# anywhere else it calls the ring. Controller presses the book took never get this far.
	if book and book.active and action == "trigger_click" and not _book_button(action, hand, true).is_empty(): return
	if book and book.active and action == "menu_button" and _active_menu() in [null, book.bar]:
		if book.bar.visible: book.bar.dismiss()
		else: book.bar.open()
		return
	if model_viewer and model_viewer.active and action in ["trigger_click", "ax_button", "by_button"] and not _model_viewer_button(action, hand, true, _hand_ray(hand)).is_empty(): return
	if action == "menu_button":
		_toggle_player_menu()
		return
	if action == "by_button":
		_navigate_back()
		return
	var menu := _active_menu()
	# ax_button is A on the right controller and X on the left. Only A controls video transport.
	if not photo_active and action == "ax_button" and hand == "right_hand":
		if not video or video.local_uri.is_empty() or not video.media.accepts(video.media.session_id): return
		if not _grab.is_empty() or (menu and (menu != player_menu or not player_menu.allows_playback_sticks())): return
		video.toggle_play()
		if menu:
			_menu_touched_ms = Time.get_ticks_msec()
			player_menu.refresh_values()
		return
	if menu:
		match action:
			"trigger_click":
				# Shared photo/hand pointer gestures may drag; physical video controllers
				# use _on_video_trigger instead and never enter this picture-grab path.
				if not _update_menu_pointer(hand, true):
					var ray: Variant = _ray(hand)
					# A slider owned by the other hand rejects this press; it is not a screen drag.
					if photo_active and photo.wrap.adjusting and menu == photo_menu:
						# The window's edges are adjusted with their panel open; beside them nothing closes it.
						if ray != null and menu.ray_hit(ray[0], ray[1]).is_empty(): photo.wrap.press(hand, ray[0], ray[1])
					elif menu == player_menu:
						if ray != null and menu.ray_hit(ray[0], ray[1]).is_empty() and not _recall_missing_login(menu): _begin_grab(hand)
					elif ray != null and menu.grab_hit(ray[0], ray[1]).is_empty():
						if _recall_missing_login(menu): return
						if menu == music_menu: _close_music_menu()
						else: menu.dismiss()
		return
	if photo_active:
		match action:
			"trigger_click":
				if photo.local_uri.is_empty(): _show_recent_menu()
				elif not _grab.is_empty(): return
				else:
					var ray: Variant = _ray(hand)
					if photo.gallery.wrapping():
						if not photo.wrap.has_capture() and (ray == null or not photo.wrap.press(hand, ray[0], ray[1])): _begin_grab(hand)
					elif ray != null and photo.gallery.press_pointer(hand, ray[0], ray[1]): stick_controls.suspend()
					else: _begin_grab(hand)
			"ax_button": _show_recent_menu()
			"primary_click":
				if hand == "left_hand": photo.cycle_projection()
				else: _reset_picture()
		return
	match action:
		"trigger_click":
			# A closed movie can keep its URI. Match the controller route.
			if not _has_open_media():
				_show_recent_menu()
			else:
				_begin_grab(hand)
		"ax_button":
			if hand == "left_hand": _show_recent_menu()
		"primary_click":
			if hand == "left_hand":
				video.cycle_projection()
			else:
				_reset_picture()

## Menus shown at launch are placed before the headset reports a pose (the camera is still at
## the floor origin): once the head is first tracked, recenter and place everything again.
var _head_placed := false

func _head_tracked() -> bool:
	var head := XRServer.get_tracker("head") as XRPositionalTracker
	if not head or not head.has_pose("default"):
		return false
	var pose := head.get_pose("default")
	return pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE

func _on_system_recentered() -> void:
	if doodle and doodle.active: doodle.suspend()
	Log.record("system_recentered")
	if controller_feedback: controller_feedback.rebase()
	web_vr.recenter()
	_recenter()

var subtitle_tasks: RefCounted

func _process(delta: float) -> void:
	var _ft_all := FrameTimer.start()
	_process_main(delta)
	# After every path the frame can take: a release those paths swallow still ends the hold.
	if speed_hold.active(): _tick_speed_hold()
	if reverse_hold.active(): _tick_reverse_hold()
	if _late.staged and _late.waiting() and (_active_menu() != null or _has_open_media()): _late.tick()
	if video and player_menu: video.skip_range.editing = player_menu.visible and player_menu.setting_skip_range()
	FrameTimer.stop("main.process_total", _ft_all)

## Headset off or a system menu: the scene neither follows that pose nor takes it for a jump.
func _display_refresh() -> float:
	return display.xr.display_refresh_rate if display.xr is OpenXRInterface and display.xr.is_initialized() else 0.0

func _sync_scene_tracking_pause() -> void:
	var paused := not _input_focused()
	for host in [grand_cinema_environment, beach_environment, concert_environment, terrace_environment]:
		if host: host.tracking_paused = paused

func _process_main(delta: float) -> void:
	_sync_scene_tracking_pause()
	_turn_sound()
	if WebVr.running and web_vr.tick(xr_camera, recent_menu != null and recent_menu.web_browser.active(), _input_focused(), _display_refresh()):
		# A website has the headset: the player draws nothing, hears no controller, and its room is silent.
		_sync_background_audio()
		if beach_environment: beach_environment.set_surf(false)
		if cottage: cottage.ambient_enabled = false
		if concert_environment: concert_environment.sound_available = false
		if terrace_environment: terrace_environment.sound_available = false
		display.request_performance_demand(true, Time.get_ticks_msec())
		return
	if _concert_active():
		concert_environment.sound_available = not _background_app_paused and _ambient_audio_free(true)
		concert_environment.film_playing = _film_playing()
	if terrace_environment: terrace_environment.sound_available = _terrace_active() and not _background_app_paused and _ambient_audio_free()
	_apply_external(external_input.expire_wheels(Time.get_ticks_msec()))
	hand_lock.sync_context()
	# The PC and AirPlay paths submit their layers before normal playback UI.
	# Use the same pose for submission and hit testing, even with all menus hidden.
	if view_follow.enabled: _update_floating_windows(_head_pose())
	preload("res://scripts/session_usage.gd").suspend("xr", not _input_focused())
	if toolbox and toolbox.visible:
		if _concert_active(): concert_environment.cheer(delta,null,null,true)
		_tick_toolbox(delta)
		return
	# These rooms finish loading and align to the viewer after a scene change.
	if cottage: _tick_cottage(delta)
	elif not _cottage_pending.is_empty(): _sync_cottage(_cottage_pending[0], _cottage_pending[1])
	if _cabin_presented and not _cabin_aligned: _enter_christmas_cabin()
	if _room_tilt_pending: _sync_room_tilt()
	if pc_desktop and pc_desktop.active:
		# The stream owns audio even with a menu or keyboard over it. This branch
		# returns before the normal scene and background music updates below.
		_sync_background_audio()
		if beach_environment: beach_environment.set_surf(false)
		adjustment_grid.hide()
		_tick_window_passthrough()
		_end_key_pick(false, false) # the stream takes over the view
		if _active_menu():
			if view_follow.enabled: _update_view_follow(false)
			_refresh_session_controls()
		_update_hand_input(delta)
		pc_desktop.tick(delta)
		_update_concert_hands(delta)
		_sync_scene_film()
		if pc_desktop.active:
			pc_desktop.screen.apply_style(screen_style.pc,pc_desktop.state in ["live","controls","quit_stream","settings","keyboard","scene"])
			_update_passthrough_relight(delta)
		stick_controls.suspend()
		immersive_sticks.suspend()
		_update_controller_feedback(delta)
		_sync_display_policy()
		return
	if _cabin_presented and christmas_cabin:
		christmas_cabin.tick(delta, background.brightness, _cabin_picture_active() and _film_dark())
		if _cabin_gifts and not (doodle and doodle.active): _tick_cabin_gifts()
	if doodle and doodle.active:
		if _concert_active(): concert_environment.cheer(delta,null,null,true)
		_tick_doodle(delta)
		return
	_tick_photo_autoplay(delta)
	if subtitle_tasks: subtitle_tasks.tick()
	preload("res://scripts/translation_service.gd").flush()
	if video.listening.poll_download():
		if not video.listening.downloading():
			video.listening.save(settings, false)
			settings.save(settings_path)
		video.changed.emit()
		if recent_menu and recent_menu.visible and recent_menu.speech_page() and not recent_menu.has_pointer_capture():
			recent_menu.refresh()
	if video.narration.models: _tick_narration_models()
	_guard_alpha_rate(delta)
	cast_session.tick()
	if is_instance_valid(airplay_session): airplay_session.tick()
	_poll_external_video()
	_tick_window_passthrough()
	_tick_key_pick()
	if _vr_passthrough_active():
		adjustment_grid.hide()
		_sync_vr_passthrough_menu()
		_update_wrist_watch(delta)
		_update_hand_input(delta)
		stick_controls.suspend(); immersive_sticks.suspend()
		_update_controller_feedback(delta)
		display.set_video_layer(video.video_layer_shown)
		_sync_display_policy()
		_sync_screen_styles()
		return
	if video:
		if video.video_layer:
			video.video_layer.reserved_layers = 2 + (menu_composition.layer_reservation() if menu_composition else 5)
			if mono_menu_capture: video.video_layer.reserved_layers += mono_menu_capture.layer_reservation()
			if airplay_session: video.video_layer.reserved_layers += airplay_session.layer_reservation()
			if book: video.video_layer.reserved_layers += book.layers.layer_reservation()
			video.video_layer.sync_cadence(video.video_layer_shown and not photo_active)
		video.captures.tick()
		if capture_overlay:
			capture_overlay.sync(video.captures.status())
			if capture_frame.visible: capture_frame.sync(video.local_uri, not photo_active and _active_menu() == null and video.captures.can_frame())
			if capture_overlay.visible:
				for hand in ["left_hand", "right_hand"]:
					var capture_ray: Variant = _ray(hand) if _input_focused() else null
					_update_side_menu(capture_overlay, hand, capture_ray)
	video_queue_pages.poll()
	if not _pending_video_end.is_empty():
		_advance_completed_video(_pending_video_end.uri, _pending_video_end.session, _pending_video_end.sequence)
	_sync_background_audio()
	if _background_save_after > 0 and Time.get_ticks_msec() >= _background_save_after: _save_background_preferences()
	if favorites: favorites.tick(Time.get_ticks_msec())
	_update_seek_feedback(delta)
	if _audio_save_after > 0 and Time.get_ticks_msec() >= _audio_save_after: _save_audio_preferences()
	_sync_media_layer()
	_sync_display_policy()
	_sync_cinema_screen()
	_update_cinema_film_light(delta)
	_update_concert_hands(delta)
	_update_beach_time(delta)
	_update_beach_handhelds()
	if beach_environment: beach_environment.set_surf(_beach_surf_audible())
	_update_view_follow(false)
	_refresh_session_controls()
	if _gallery_save_after > 0 and Time.get_ticks_msec() >= _gallery_save_after:
		_gallery_save_after = 0; _save_photo_adjustments()
	_update_wrist_watch(delta)
	_update_hand_input(delta)
	_disc_menu_hover()
	_sync_disc_menu_bar()
	if puzzle_game and puzzle_game.active:
		if photo and not photo.comic.blocked: photo.comic.stop(); photo.comic.blocked = true
		adjustment_grid.hide()
		puzzle_game.tick(delta); stick_controls.suspend(); display.set_video_layer(false); return
	if not _head_placed and _head_tracked():
		_head_placed = true
		XrFloor.detect(xr_camera.global_position.y - xr_origin.global_position.y)
		if XrFloor.floorless: Log.record("xr_floorless", {"head_height": snappedf(xr_camera.global_position.y - xr_origin.global_position.y, 0.01)})
		if not view_follow.enabled: _recenter(false)
	if video and (_viewer().local_uri != _screen_uri or (photo_active and photo.placement_pending)):
		_screen_uri = _viewer().local_uri
		if not _screen_uri.is_empty():
			if not photo_active or photo.placement_pending: _place_screen()
			if photo_active: photo.placement_pending = false
	_update_photo_inspect()
	_update_grab()
	screen_edit_lock.update()
	_update_screen_rotation_control()
	_update_interface_move()
	_sync_login_window()
	_update_eye_move_handle()
	_update_corner_zoom(delta)
	_update_pip_input()
	if book and book.active: _book_tick(delta)
	if photo and video:
		var comic_voice: String = photo.comic.preferences.selected_voice()
		photo.comic.tick(_comic_probe.rays(photo, [_ray("right_hand"), _ray("left_hand")]), photo_active and (_input_focused() or _comic_probe.active()) and not _active_menu() and _grab.is_empty() and photo_hands.owners.is_empty(), comic_voice, photo.comic.preferences.volume / 100.0, photo_active and _input_focused())
	if photo_active and photo.gallery.wrapping(): _sync_wrap()
	elif photo_active and not _active_menu() and not photo.inspect:
		for hand in ["left_hand", "right_hand"]:
			var ray: Variant = _ray(hand)
			photo.gallery.update_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO, ray != null)
	if photo:
		var targeted: bool = photo_active and not _active_menu() and not photo.inspect and (photo.gallery.hover.values().has(photo.index) or photo.gallery.focus >= 0)
		var held: bool = targeted and (not photo_hands.owners.is_empty() or not _grab.is_empty())
		photo.set_target_feedback(2 if held else (1 if targeted else 0))
	var right := _stick(right_controller)
	var left := _stick(left_controller)
	if display.preview and _cinema_interaction_owns() and not _active_menu():
		left = Vector2(float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)), float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
		right = Vector2(float(Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_LEFT)), 0)
	_update_corner_hover()
	_update_flat_grab_stick(left, right, delta)
	var _ft := FrameTimer.start()
	_process_sticks(left, right, delta)
	FrameTimer.stop("main.sticks_and_menu_pointers", _ft)
	# Sticks, drags and grips above may have pushed the attic's picture past its limits. Bring it
	# back before this frame is drawn: left for the next frame, it showed through the wall and blinked.
	if _cottage_screen.attached and _cottage_picture_active(): _sync_cottage_film()
	_sync_screen_styles()
	_update_passthrough_relight(delta)
	_ft = FrameTimer.start()
	_update_controller_feedback(delta)
	FrameTimer.stop("main.controller_feedback", _ft)

var adjustment_grid := ScreenAdjustmentGrid.new()
var _grid_stick_hand := ""
## A wanted rate must hold this long before it applies: a video revision briefly drops the layer and
## the state, and every switch costs the runtime a few frames.
const REFRESH_SETTLE_MS := 1500
var _refresh_wanted := 0.0
var _refresh_since := 0

## A PiP underlay still needs a transparent projection after the last menu closes,
## even when the main panorama has fallen back to the eye buffers.
func _sync_media_layer() -> void:
	if photo_active:
		display.set_video_layer(photo != null and photo.layer_shown)
	else:
		display.set_video_layer(video != null and (video.video_layer_shown or video.pip_layer_shown()))

func _refresh_cap(rates: Array) -> int:
	return Quality.load_refresh_cap(settings, low_end_gpu, rates, _pico_build)

## Refresh rate follows the playing video's frame rate; CPU/GPU levels stay high while playing.
func _sync_display_policy() -> void:
	var playing: bool = not _vr_passthrough_active() and video != null and not photo_active and not video.local_uri.is_empty() and video.media.state in ["playing", "paused"]
	# Playback keeps 0.12.5's sustained-high levels (network demux, decode, inference); menus, idle
	# and power-saving playback without inference drop to sustained-low.
	# Narration synthesis was tuned at sustained-high (2026-10-18), before power saving became the
	# default; it has no real-time margin to lose to lower clocks.
	var inference: bool = playing and (video.alpha_requested or video.depth_requested or video.narration.running())
	if pc_desktop and pc_desktop.active and pc_desktop.screen.depth: inference = true
	# A YVR spatial movie decodes both MV-HEVC views in software, even with effects off.
	var yvr_spatial: bool = _yvr_openxr and playing and video.is_spatial_video()
	var spatial_decode: bool = yvr_spatial and video.media.state == "playing"
	# Opening the browser only pauses the native video. Its 90/120 Hz video rate then made Gecko
	# and the menu miss 8–44 frames a second on Quest 3; a paused frame needs no extra refresh.
	var browsing: bool = recent_menu != null and recent_menu.web_browser.active()
	var match_video: bool = playing and not yvr_spatial and not browsing and not video.alpha_requested and not video.depth_requested
	var rates := display.available_refresh_rates() if match_video else []
	var cap: float = _refresh_cap(rates)
	var saving: bool = cap == Quality.POWER_SAVING_CAP
	# The cinema hall and the beach draw a whole world into the eye buffers every refresh. Quest
	# raises clocks on demand under sustained-low; PICO 4 Pro reported 14-17 fps idle there.
	display.request_performance_demand(spatial_decode or (playing and not saving) or inference or _cinema_scene_active()
		or (photo_active and photo != null and photo.depth_requested) or _getting_ready(Time.get_ticks_msec()), Time.get_ticks_msec())
	var rate := 0.0
	# A pure webpage has no visible HD menu slots once its lower controls fade.
	# Keep the page's alpha hole working independently of menu-layer visibility.
	display.set_browser_layer(browsing and recent_menu.web_browser.windows.values().any(func(window):
		return window.is_visible_in_tree() and is_instance_valid(window.surface) and window.surface.shown))
	# The PC screen is a sibling of its controls and outlives their composition layers.
	display.set_pc_layer(pc_desktop != null and pc_desktop.active and pc_desktop.screen.native_layer_shown())
	# GPU inference shares the GPU with every extra refresh: 8K VR180 Alpha ran 62 fps at 72 Hz,
	# 40 at 90 and 25 at 120 on Quest 3 (2026-10-21). Alpha and 2D->3D keep the menu rate.
	# YVR spatial playback keeps the menu rate (72 Hz where supported), even for 30 fps.
	if match_video:
		var fps := str(video.media.playback.get("details", {}).get("container_fps", ""))
		if fps.is_valid_float():
			# Eye-buffer video (shaped screens, packed masks) renders every refresh: at most 90 Hz.
			video.check_refresh_load(display.xr.display_refresh_rate if display.xr is OpenXRInterface and display.xr.is_initialized() else 0.0, _active_menu() != null)
			if not video.layer_capable() or video.fisheye_overloaded or video.refresh_overloaded: cap = minf(cap, 90.0)
			# The beach draws its whole world every refresh and measured 10 ms alone: 120 Hz halves the view.
			if _beach_active(): cap = minf(cap, 72.0 if low_end_gpu else 90.0)
			if _one_seat_scene(): cap = minf(cap, 72.)
			# Frame-sequential 3D shows one pair for two source frames: 48 a second is 24 pictures, at home on 72 Hz.
			if video.picture_interpolating():
				rate = display.interpolation_refresh_rate(rates, cap)
			else:
				rate = display.video_refresh_rate(float(fps) * (0.5 if video.frame_sequential else 1.0), rates, cap)
	var now := Time.get_ticks_msec()
	if not is_equal_approx(rate, _refresh_wanted):
		_refresh_wanted = rate; _refresh_since = now
	elif now - _refresh_since >= REFRESH_SETTLE_MS:
		display.set_refresh_preference(rate)
	display.check_refresh()
	# Quest: the translucent transport and its coverage mask are still part of the
	# projection, even with all controls on native HD layers. Protect the whole
	# visible bar from both a smaller render region and peripheral scene shading.
	var protect_bar := _quest_build and video_menu != null and video_menu.is_visible_in_tree()
	# The cinema hall renders in the eye buffers: lighten it while playback runs above 90 Hz.
	# The beach fills the whole view at every rate: 11.8 -> 9.0 ms from the centre lounger at night.
	display.set_scene_relief(not protect_bar and _cinema_scene_active() and (display.refresh_preference > 90.5 or _beach_active() or _one_seat_scene()))
	var refresh_now: float = display.xr.display_refresh_rate if display.xr is OpenXRInterface and display.xr.is_initialized() else 0.0
	var scenery := _active_background()
	display.set_scale_allowed(not protect_bar and not (playing and video != null and not video.video_layer_shown) and not (photo_active and photo != null and not photo.layer_shown)
		and not (pc_desktop != null and pc_desktop.active and pc_desktop.screen.eye_buffer_shown()) and not WebBrowserPage.on_screen(Time.get_ticks_msec()))
	display.set_scene_key("%d/%s/%s" % [scenery.get_instance_id(), scenery.choice, scenery.custom_path] if scenery else "")
	var open_menu := _active_menu()
	_note_menu_work(open_menu)
	display.note_frame(Time.get_ticks_usec(), refresh_now, display.session_state == "session_focussed" and not (shader_warmup and shader_warmup.busy()))
	_sample_playback_diagnostics(playing and video.media.state == "playing")
	for hitch in frame_hitches.tick(Time.get_ticks_usec(), display.session_state in ["session_focussed", "session_visible"]
			and not (shader_warmup and shader_warmup.busy()) and not _getting_ready(Time.get_ticks_msec()), _menu_repaints(), _hitch_page):
		Log.record(hitch[0], hitch[1])
	var slow: Dictionary = frame_budget.tick(get_viewport(), refresh_now,
		{"playing": playing, "passthrough": display.applied_passthrough, "menu_layers": display.menu_layers})
	if not slow.is_empty():
		slow.merge(_picture_copy_diagnostics())
		Log.record("frame_budget", slow)
	var unsteady: Dictionary = menu_steadiness.tick(get_process_delta_time(), null if open_menu == null else _head_pose(), open_menu, not interface_move.capture.is_empty(), view_follow.enabled)
	if not unsteady.is_empty():
		unsteady["menu"] = _controller_menu_label(open_menu)
		Log.record("menu_unsteady", unsteady)

## Opening, closing, pressing, dragging, scrolling and typing in a menu: the frames missed over it are
## the menu's own and must not lower the scene resolution (xr_display.gd note_menu_input). Hovering
## and an open menu left alone do not count.
var _menu_worked := false
var _worked_menu := 0
func _note_menu_work(menu: Node3D) -> void:
	var id := menu.get_instance_id() if menu else 0
	if _menu_worked or id != _worked_menu or _menu_captured(menu): display.note_menu_input(Time.get_ticks_usec())
	_menu_worked = false; _worked_menu = id

## Slow frames only: where the time goes (see frame_diagnostics.gd).
var frame_budget := preload("res://scripts/frame_diagnostics.gd").new()
## Single frames that took far too long, and what was done in them (see frame_hitches.gd).
var frame_hitches := preload("res://scripts/frame_hitches.gd").new()
func _hitch_page() -> Dictionary:
	var menu := _active_menu()
	var pressed: int = controller_diagnostics.recent.back().at_ms if not controller_diagnostics.recent.is_empty() else -1
	return {"menu": _controller_menu_label(menu), "menu_layers": display.menu_layers, "passthrough": display.applied_passthrough,
		"playing": video != null and video.media.state == "playing", "input_ago_ms": Time.get_ticks_msec() - pressed if pressed >= 0 else -1}

func _menu_repaints() -> int:
	return (menu_composition.repaints if is_instance_valid(menu_composition) else 0) + (mono_menu_capture.captures if is_instance_valid(mono_menu_capture) else 0)

## Whether the head pose jumped or the open menu moved (see menu_steadiness.gd).
var menu_steadiness := preload("res://scripts/menu_steadiness.gd").new()

## Once a second: playback windows for the exported log (see playback_diagnostics.gd).
const PlaybackDiagnostics := preload("res://scripts/playback_diagnostics.gd")
var playback_windows := PlaybackDiagnostics.new()
var _playback_window_sampled_ms := 0
func _sample_playback_diagnostics(playing: bool) -> void:
	var now := Time.get_ticks_msec()
	if now - _playback_window_sampled_ms < 1000: return
	_playback_window_sampled_ms = now
	var window: Dictionary = playback_windows.tick(now, _playback_diagnostic_sample() if playing else {})
	if not window.is_empty(): Log.record("playback_window", window)

func _playback_diagnostic_sample() -> Dictionary:
	var details: Dictionary = video.media.playback.get("details", {})
	var menu := _active_menu()
	var sample := {"frames": video.presented_frames(), "xr_frames": Engine.get_frames_drawn(),
		"eye": PlaybackDiagnostics.eye_sample(video.media.playback, video.media.last_pair) if not video.video_layer_shown else {},
		"decoder_drops": str(details.get("decoder_frame_drop_count", "")).to_int(),
		"vo_drops": str(details.get("vo_frame_drop_count", "")).to_int(),
		"vo_late": str(details.get("vo_delayed_frame_count", "")).to_int(),
		"avsync": str(details.get("avsync_seconds", "")), "cache": str(details.get("paused_for_cache", "")) in ["yes", "true"],
		"decoder": video.media.decoder, "framedrop": str(details.get("framedrop", "")),
		"container_fps": str(details.get("container_fps", "")), "seek_serial": video.server_playback.seek_serial,
		"path": "L" if video.video_layer_shown else "E:" + video.layer_block_reason(), "view": video.view_diagnostic(),
		"menu": "" if menu == null else "player" if menu == player_menu else "library" if recent_menu and recent_menu.visible else "other",
		"menu_layers": display.menu_layers, "menu_layer_repaints": _menu_repaints(),
		"menu_redraws": player_menu.redraws if player_menu is PlayerMenu else 0,
		"menu_redraw_us": player_menu.redraw_usec if player_menu is PlayerMenu else 0,
		"menu_values_us": player_menu.values_usec if player_menu is PlayerMenu else 0,
		"refresh": display.xr.display_refresh_rate if display.xr is OpenXRInterface and display.xr.is_initialized() else 0.0,
		"cap": _refresh_cap(display.available_refresh_rates()), "performance": display.performance_levels,
		"foveation": display.wanted_foveation(), "relief": display.scene_relief,
		"render_scale": display.render_scale, "render_fraction": display.render_fraction(),
		"inference": video.alpha_requested or video.depth_requested}.merged(_picture_copy_diagnostics()).merged(PlaybackDiagnostics.mask_sample(video.media.playback))
	# The decoded pair can be copied to a picture layer even when the decoder itself has no surface.
	if _yvr_openxr and video.is_spatial_video():
		sample["yvr_spatial"] = PlaybackDiagnostics.spatial_sample(video.media.playback, video.media.last_pair,
			video.spatial_layer_frames, video.spatial_layer_us)
	return sample

## The picture settings on show and the layer copy's size and cost: paused or playing ("media"), a
## copy redraws with the head and draws every new frame, so its GPU time tells a slow frame's cause.
func _picture_copy_diagnostics() -> Dictionary:
	if photo_active or not video: return {}
	var result := {"media": str(video.media.state), "picture": video.picture_diagnostic()}
	var copy: Variant = video.media.playback.get("layer_copy")
	if copy is Dictionary:
		result.merge({"copy_out": "%dx%d" % [int(copy.get("output_width", 0)), int(copy.get("output_height", 0))],
			"copy_gpu_ms": snappedf(float(copy.get("gpu_ms", 0.0)), 0.01), "copy_draw_ms": snappedf(float(copy.get("draw_ms", 0.0)), 0.01),
			"copy_window": snappedf(float(copy.get("window_degrees", 0.0)), 0.1), "copy_deep": bool(copy.get("deep", false)),
			"copy_drawn": int(copy.get("drawn", 0)), "copy_failed": int(copy.get("failed", 0))})
	return result

func _process_sticks(left: Vector2, right: Vector2, delta: float) -> void:
	_stick_diagnostic_routes.clear()
	_grid_stick_hand = ""
	var route := _route_sticks(left, right, delta)
	_update_adjustment_grid()
	var now := Time.get_ticks_msec()
	for hand in ControllerBindings.HANDS:
		var value := left if hand == "left_hand" else right
		var raw: Vector2 = _controller_raw_sticks.get(hand, value)
		var reason: String = _controller_stick_blocks.get(hand, _stick_diagnostic_routes.get(hand, route))
		if reason == "blocked.wait_for_center" and _controller_pre_stick_routes.has(hand): reason = _controller_pre_stick_routes[hand]
		var effective := Vector2.ZERO if reason in ["blocked.hand_lock", "blocked.not_focused", "blocked.hand_tracking_owns_input", "blocked.controller_inactive"] else value
		controller_diagnostics.stick(now, hand, raw, effective, reason, _controller_input_context)

func _route_sticks(left: Vector2, right: Vector2, delta: float) -> String:
	# Releasing grip or trigger before the stick centres must not scroll the page.
	if not _web_stick_waiting_for_center.is_empty():
		if left.length() <= 0.2: _web_stick_waiting_for_center.erase("left_hand")
		if right.length() <= 0.2: _web_stick_waiting_for_center.erase("right_hand")
		if _controller_context() != "web": _web_stick_waiting_for_center.clear()
	if hand_lock.blocked("left_hand"):
		left = Vector2.ZERO; _stick_diagnostic_routes["left_hand"] = "blocked.hand_lock"
	if hand_lock.blocked("right_hand"):
		right = Vector2.ZERO; _stick_diagnostic_routes["right_hand"] = "blocked.hand_lock"
	if is_instance_valid(airplay_session) and airplay_session.pip.capturing():
		airplay_session.adjust_distance(left, right, delta)
		stick_controls.suspend(); return "routed.airplay_distance"
	if _vr_passthrough_active(): return "blocked.temporary_passthrough"
	if _beach_active() and beach_environment.scene_stick(left, right, delta):
		stick_controls.suspend(); return "routed.beach_scene"
	return _process_stick_input(left, right, delta)

func _update_adjustment_grid() -> void:
	var surface := photo if photo_active else video
	if not surface or not _adjusting_screen(surface) or surface.local_uri.is_empty() or not _input_focused() or screen_edit_lock.locked():
		adjustment_grid.hide()
		return
	var gallery: bool = photo_active and photo.gallery.overview()
	var media := ScreenAdjustmentGrid.load_media(settings)
	if media == "off" or (photo_active and (media != "video_photo" or photo.inspect)) \
		or (not gallery and surface.geometry != Geometry.Geometry.FLAT):
		adjustment_grid.hide()
		return
	var in_model: bool = _in_model_scene()
	var head: Variant = _head_pose()
	if not head is Transform3D or (in_model and not settings.get_value("ui", "grid_in_3d_scenes", false)):
		adjustment_grid.hide()
		return
	var fixed_pose: Variant = video.cinema.guide_pose if not in_model and surface == video and video.cinema.active(video) else null
	# Keep the plane above the auditorium's seated floor and the lower postures in imported rooms.
	var drop := 1.0 if in_model else 1.25
	if scene_import and scene_import.movable(): drop = minf(drop, scene_import.eye_height() * 0.85)
	adjustment_grid.show_for(photo.gallery if gallery else surface.panel, head, fixed_pose, drop)

func _in_model_scene() -> bool:
	return _cinema_scene_active() or (cottage and cottage.visible) or (christmas_cabin and christmas_cabin.visible) or (scene_import and scene_import.movable())

func _adjusting_screen(surface: Node3D) -> bool:
	if (puzzle_game and puzzle_game.active) or (book and book.active) or _vr_passthrough_active() \
		or (is_instance_valid(airplay_session) and airplay_session.pip.capturing()): return false
	# A captured screen stays held while the thumbstick rests, changes axis or reaches its limit.
	var capture := interface_move.capture
	if not capture.is_empty():
		var target: Node3D = photo.gallery if photo_active and photo.gallery.overview() else surface
		return _move_pose(capture.hand) != null and capture.targets.any(func(item): return item.node == target and item.kind in ["screen", "cabin_screen", "gallery"])
	if not _grid_stick_hand.is_empty(): return _ray(_grid_stick_hand) != null
	if _grab.has("resize"): return _ray(_grab.hand) != null
	if _beach_active() and beach_environment.screen_editing(): return true
	if photo_active and photo and photo.gallery.wrapping(): return false # the comic's window shows its own edges
	if photo_active and photo:
		if _controller_pre_stick_routes.get(_grab.get("hand", "")) == "routed.flat_screen_distance" or photo_hands.mode == "dual" or photo.gallery.scaling_with_hands(): return true
	if player_menu is PlayerMenu and not player_menu._adjust_hand.is_empty() and player_menu == _active_menu():
		var row: Dictionary = player_menu._adjust_rows.get(player_menu._adjust_target, {})
		return row.get("key", "") in ["screen_distance", "cabin_screen_distance", "screen_scale", "cinema_picture_size", "portrait_distance", "portrait_scale", "gallery_distance", "gallery_scale"] and _ray(player_menu._adjust_hand) != null
	return false

func _stills_playback_priority(menu: Node3D) -> bool:
	# An open video session owns the sticks even while browsing a film's stills.
	# Pause/buffering must not silently turn a held seek gesture into picture navigation.
	if photo_active or not video or video.local_uri.is_empty() or not video.media.accepts(video.media.session_id): return false
	if not recent_menu is LibraryMenu or not recent_menu.media_picture_open() or _menu_captured(menu) or not recent_menu.server_browser.gallery.capture.is_empty(): return false
	return menu == recent_menu or (menu == player_menu and _library_is_attached())

func _process_stick_input(left: Vector2, right: Vector2, delta: float) -> String:
	if not screen_edit_lock.capture.is_empty(): stick_controls.suspend(); return "blocked.screen_edit_capture"
	if ChineseInput.active():
		stick_controls.suspend(); immersive_sticks.suspend()
		var page := _keyboard_page()
		if page:
			var amount := 0.0
			for stick in [["left_hand", left.y], ["right_hand", right.y]]:
				if absf(stick[1]) > absf(amount) and _hand_menu(stick[0]) == page: amount = stick[1]
			page.stick_scroll(amount, delta)
		return "routed.keyboard"
	if scene_props and scene_props.holding():
		scene_props.sticks(left, right, delta); stick_controls.suspend(); immersive_sticks.suspend(); return "routed.scene_prop"
	# Nothing held: with its menu closed, the sticks turn the model and bring it nearer or send it off.
	# With a menu open they are the menu's, and the menu's rays are kept up to date below.
	if model_viewer and model_viewer.active and not _active_menu():
		model_viewer.sticks(left, right, delta); stick_controls.suspend(); immersive_sticks.suspend(); return "routed.model_viewer"
	if _vr_passthrough_active(): return "blocked.temporary_passthrough"
	if _immersive_zoom_pending and ((left.length() < 0.3 and right.length() < 0.3) or not _immersive_adjustment_context()):
		_immersive_zoom_pending = false
		if video: video.commit_stereo_view()
	if cinema_environment and _cinema_input_blocked(): cinema_environment.suspend()
	if scene_import and _cinema_input_blocked(): scene_import.suspend()
	if not _cinema_interaction_owns() or _cinema_input_blocked(): _suspend_cinema_move_stick()
	if not _flat_zoom_hand.is_empty() and (photo_active or video.geometry != Geometry.Geometry.FLAT \
		or (left if _flat_zoom_hand == "left_hand" else right).length() < 0.3): _finish_flat_zoom()
	_update_seek_feedback(0.0)
	var menu := _active_menu()
	# While the tome is held, the gripping hand's stick moves it nearer or further, as for panels.
	if book and book.active and interface_move.capture.is_empty() and (menu == null or (menu == book.bar and not book.bar.listing())):
		# The sticks turn pages, but the ring still needs its rays: without them it showed no laser and
		# nothing on it could be aimed at.
		if menu: _update_menu_pointer("left_hand"); _update_menu_pointer("right_hand")
		return _book_sticks(left, right)
	# A stick pushed while a list scrolled or the book was carried must come back to centre before it
	# turns a page.
	if book and book.active: _book_stick_ready = false
	if menu:
		_update_menu_pointer("left_hand")
		_update_menu_pointer("right_hand")
	if _process_stock_combination(left, right):
		if menu: _update_controls_visibility(menu)
		return "routed.shortcut:" + (ReverseHold.REVERSE if reverse_hold.active() else SpeedHold.ACTION)
	if _process_immersive_sticks(left, right, delta):
		stick_controls.suspend()
		return "routed.immersive_adjustment"
	if not photo_active and video and video.get("pip") and video.pip.blocked():
		var capture: Dictionary = video.pip.movement.capture
		if not capture.is_empty() and _input_focused():
			var hand: String = capture.hand
			video.pip.adjust_distance(hand, left if hand == "left_hand" else right, delta, _move_pose(hand), _head_pose())
		stick_controls.suspend(); return "routed.pip_distance"
	if interface_move.capture.has("zoom"):
		stick_controls.suspend(); return "blocked.corner_zoom"
	if not interface_move.capture.is_empty() and _input_focused():
		var held := left if interface_move.capture.hand == "left_hand" else right
		var chord_pending: bool = interface_move.pending() and controller_bindings.down[interface_move.capture.hand].has("trigger_click")
		if not chord_pending and interface_move.adjust_distance(held, delta):
			_apply_move_distance()
		if not chord_pending and _resize_gripped_media(held, delta):
			stick_controls.suspend(); return "routed.flat_grip_size"
		if not chord_pending and _resize_gripped_browser(held, delta):
			stick_controls.suspend(); return "routed.browser_grip_size"
		if not chord_pending: stick_controls.suspend(); return "routed.interface_distance"
	if not interface_move.capture.is_empty() and interface_move.capture.moved:
		stick_controls.suspend(); return "blocked.interface_move"
	if _grab.has("resize") or _grab.has("rotate"):
		stick_controls.suspend(); return "blocked.resize_or_rotation"
	if photo_active and photo.gallery.has_capture():
		stick_controls.suspend(); return "blocked.photo_gallery_capture"
	if photo_active and photo.inspect and (not photo.can_turn_with_inspect() or _cinema_interaction_owns()):
		stick_controls.suspend()
		return "blocked.photo_inspect"
	if not _input_focused() and _debug_sticks.is_empty():
		stick_controls.suspend()
		return "blocked.not_focused"
	if photo_active and photo.geometry == Geometry.Geometry.FLAT and not photo_hands.owners.is_empty():
		stick_controls.suspend()
		return "blocked.photo_hand_capture"
	if menu and not _stills_playback_priority(menu) and (menu != player_menu or photo_active or not player_menu.allows_playback_sticks()):
		if _controller_context() == "web":
			var hands: Array = ControllerBindings.HANDS.filter(_chord_held)
			if not hands.is_empty():
				var web_actions := stick_controls.poll_mapped(left if "left_hand" in hands else Vector2.ZERO,
					right if "right_hand" in hands else Vector2.ZERO, _axis_binding)
				for action in web_actions:
					if _debug_sticks.has(action.hand) or external_input.stick(action.hand) != Vector2.ZERO: continue
					_web_stick_waiting_for_center[action.hand] = true
					_stick_diagnostic_routes[action.hand] = _web_shortcut(action.id, action.hand)
				return "routed.browser_chord"
			if _web_stick_waiting_for_center.has("left_hand"): left = Vector2.ZERO
			if _web_stick_waiting_for_center.has("right_hand"): right = Vector2.ZERO
		stick_controls.suspend()
		# Either stick scrolls a list, never selects or controls playback at the same time.
		if maxf(left.length(), right.length()) >= 0.3: _menu_worked = true
		if menu.has_method("stick_scroll_horizontal"):
			menu.stick_scroll_horizontal(left.x if absf(left.x) > absf(right.x) else right.x, delta)
		if menu.has_method("stick_scroll") and (menu != player_menu or not player_menu.has_pointer_capture()):
			menu.stick_scroll(left.y if absf(left.y) > absf(right.y) else right.y, delta)
		_update_controls_visibility(menu)
		return "blocked.menu_capture" if _menu_captured(menu) else "routed.menu_scroll"
	if _cinema_interaction_owns():
		# A hand holding grip + trigger gives its stick to the configured combination; walking waits.
		var chord_hands: Array = ControllerBindings.HANDS.filter(_chord_held)
		if not chord_hands.is_empty() and _input_focused():
			_suspend_cinema_move_stick(); _move_host().suspend()
			var combined := stick_controls.poll_mapped(left if "left_hand" in chord_hands else Vector2.ZERO, right if "right_hand" in chord_hands else Vector2.ZERO, _axis_binding)
			_apply_stick_actions(combined.filter(func(action): return action.operation == "shortcut" and _is_chord(action.id, action.hand, action.input)), delta)
			if menu: _update_controls_visibility(menu)
			return "routed.cinema_chord"
		var waiting := _cinema_stick_waiting_for_neutral
		if not _cinema_input_blocked(): _process_cinema_move_stick(left + _trigger_fly(), right, delta)
		stick_controls.suspend()
		if menu: _update_controls_visibility(menu)
		if _cinema_input_blocked(): return "blocked.cinema_input"
		return "blocked.cinema_wait_for_center" if waiting else "routed.cinema_movement"
	if photo_active and photo.gallery.wrapping() and not _chord_held("right_hand"): right = _slide_wrap(right)
	var actions := stick_controls.poll(left, right, video != null) if controller_bindings.overrides.is_empty() and not interface_move.pending() else stick_controls.poll_mapped(left, right, _axis_binding)
	for hand in ControllerBindings.HANDS:
		if not _stick_diagnostic_routes.has(hand):
			_stick_diagnostic_routes[hand] = stick_controls.diagnostic_routes.get(hand.trim_suffix("_hand"), "ignored.no_stick_action")
	if not _grab.is_empty():
		for hand in _stick_diagnostic_routes:
			if _stick_diagnostic_routes[hand].begins_with("routed.") and _stick_diagnostic_routes[hand] != "routed.zoom":
				_stick_diagnostic_routes[hand] = "blocked.picture_capture"
		# Holding the picture: only zoom; other stick shortcuts wait for the stick to recenter.
		actions = actions.filter(func(action): return action.operation == "zoom")
	_apply_stick_actions(actions, delta)
	if seek_feedback.phase == "preview":
		var hand := seek_feedback.owner
		var controller := left_controller if hand == "left_hand" else right_controller
		# A keyboard or gamepad borrows a hand's binding, even when an optical hand owns its ray.
		# Alpha, narration and live interpretation submit only on release, so the zero must come from
		# the same input that began the preview, independent of that hand's XR pose.
		var stick := left if hand == "left_hand" else right
		var valid := display.preview or _debug_sticks.has(hand)
		if seek_feedback.external:
			valid = _input_focused() and not hand_lock.blocked(hand)
			stick = external_input.stick(hand)
		elif not valid:
			valid = controller != null and controller.get_is_active() and controller.get_has_tracking_data() and _controller_allowed(hand)
		if not valid or (not seek_feedback.action_id.is_empty() and _axis_binding(hand, seek_feedback.input).get("id", "") != seek_feedback.action_id):
			stick_controls.suspend()
		else:
			seek_feedback.poll(stick, delta)
	_submit_stick_seek()
	if seek_feedback.phase == "preview" and _stick_diagnostic_routes.get(seek_feedback.owner, "") == "blocked.wait_for_center":
		_stick_diagnostic_routes[seek_feedback.owner] = "routed.seek_preview"
	if menu == player_menu and menu != null:
		if not actions.is_empty() or player_menu._state.get("seek_feedback", {}) != seek_feedback.snapshot():
			_menu_touched_ms = Time.get_ticks_msec()
			player_menu.refresh_values()
		_update_controls_visibility(menu)
	return "ignored.no_stick_action"

## Fixed VR grip controls take only media input. UI grabs, sliders, PiP and
## grip+trigger custom chords keep their existing ownership.
func _immersive_adjustment_context() -> bool:
	if photo_active or not video or not video.has_method("set_immersive_adjustment") or video.geometry == Geometry.Geometry.FLAT: return false
	if not _input_focused() or video.local_uri.is_empty() or not video.media.accepts(video.media.session_id): return false
	if _watch_owned or not _grab.is_empty() or (puzzle_game and puzzle_game.active) or video.pip.blocked(): return false
	var menu := _active_menu()
	if menu and (menu != player_menu or not player_menu.allows_playback_sticks() or _menu_captured(menu)): return false
	if not interface_move.capture.is_empty() and not interface_move.capture.targets.all(func(target): return target.node == video and target.kind == "immersive"): return false
	return true

func _finish_immersive_adjustment() -> void:
	if not _immersive_adjusting: return
	_immersive_adjusting = false
	if video: video.commit_stereo_view()

func _process_immersive_sticks(left: Vector2, right: Vector2, delta: float) -> bool:
	if not _immersive_adjustment_context():
		immersive_sticks.suspend(); _finish_immersive_adjustment(); return false
	var identity: String = video.local_uri + ":" + str(video.media.session_id)
	if identity != _immersive_stick_media:
		_immersive_stick_media = identity; immersive_sticks.suspend()
	var aligning := controller_bindings.alignment_hand()
	var stereo_axis := controller_bindings.grip_stereo_axis
	if aligning != immersive_sticks.alignment_hand or stereo_axis != immersive_sticks.stereo_axis:
		# A changed split waits for centred sticks, so a held push cannot jump to the other job.
		immersive_sticks.suspend(); immersive_sticks.clear_feedback()
		immersive_sticks.alignment_hand = aligning
		immersive_sticks.stereo_axis = stereo_axis
	var owned := false
	var adjusting := false
	for hand in ControllerBindings.HANDS:
		var down: Dictionary = controller_bindings.down[hand]
		var held := down.has("grip_click") and not down.has("trigger_click") and _controller_allowed(hand) \
			and (display.preview or _move_pose(hand) != null)
		owned = owned or held
		var action := immersive_sticks.poll(hand, left if hand == "left_hand" else right, held)
		if action.is_empty() or not is_finite(delta) or delta <= 0.0: continue
		_grip_tap.erase(hand) # Grip + stick adjusted the view; releasing it is not a tap.
		if not interface_move.capture.is_empty(): interface_move.capture["vr_adjusting"] = true
		var amount: float = float(action.amount) * minf(delta, 0.1)
		if action.key == stereo_axis:
			if not video.stereo_sbs or video.viewing_eye != 0 or (stereo_axis == "stereo_size" and not video.supports_stereo_size()):
				immersive_sticks.stereo_value = NAN
				continue
		if video.space_locked_view() and action.key != "stereo_horizontal":
			if action.key == "stereo_size": immersive_sticks.stereo_value = NAN
			# Suspended: the gauge below shows the lock instead of a moving value, and a push buzzes once.
			if Time.get_ticks_msec() - _space_lock_pulse_ms > 300: _scene_target_pulse(hand)
			_space_lock_pulse_ms = Time.get_ticks_msec()
		elif action.key == stereo_axis:
			var sizing := stereo_axis == "stereo_size"
			var span: Vector3 = video.StereoView.SIZE if sizing else video.StereoView.HORIZONTAL
			var speed := ImmersiveAdjustments.SIZE_SPEED if sizing else ImmersiveAdjustments.ALIGNMENT_SPEED
			if not is_finite(immersive_sticks.stereo_value): immersive_sticks.stereo_value = float(video.get(stereo_axis))
			immersive_sticks.stereo_value = clampf(immersive_sticks.stereo_value + amount * speed, span.x, span.y)
			if sizing:
				if roundi(immersive_sticks.stereo_value) != video.stereo_size: video.set_stereo_size(immersive_sticks.stereo_value)
			else: video.set_stereo_alignment(stereo_axis, immersive_sticks.stereo_value)
		else:
			video.set_immersive_adjustment(action.key, float(video.get(action.key)) + amount * (ZOOM_SPEED * ImmersiveAdjustments.zoom_rate(video.view_zoom) if action.key == "view_zoom" else ImmersiveAdjustments.MOVE_SPEED))
		adjusting = true
		_show_immersive_adjustment(action.key)
		if controller_feedback: controller_feedback.wake(hand)
	if adjusting:
		_immersive_adjusting = true; _menu_touched_ms = Time.get_ticks_msec()
	elif _immersive_adjusting: _finish_immersive_adjustment()
	return owned

func _show_immersive_adjustment(key: String) -> void:
	# A paused control always answers, even with value gauges turned off.
	var locked: bool = (key in ImmersiveAdjustments.KEYS or key == "stereo_size") and video.space_locked_view()
	if not locked and not bool(settings.get_value("ui", "immersive_adjustment_gauges", true)): return
	immersive_sticks.show_feedback(key, float(video.get(key)), video.local_uri + ":" + str(video.media.session_id), Time.get_ticks_msec(), locked)

func _immersive_adjustment_sample() -> Array[Dictionary]:
	if immersive_sticks.feedback.is_empty(): return []
	if not _immersive_adjustment_context():
		immersive_sticks.clear_feedback(); return []
	var samples := immersive_sticks.feedback_snapshot(video.local_uri + ":" + str(video.media.session_id))
	if bool(settings.get_value("ui", "immersive_adjustment_gauges", true)): return samples
	var locked: Array[Dictionary] = []
	for sample in samples:
		if sample.get("locked", false): locked.append(sample)
	return locked

## A hand or controller ray on a button of the bar is someone deciding. Sight, the head and the
## mouse are left out: they rest where the bar is without meaning to use it.
func _ray_rests_on(menu: Node3D) -> bool:
	if controller_feedback == null: return false
	for hand in menu._hover:
		if int(menu._hover[hand]) != menu.NONE and not bool(controller_feedback.beamless.get(hand, false)) \
			and controller_feedback.activity_age(hand) < CONTROLS_HOLD_SECONDS: return true
	return false

func _update_controls_visibility(menu: Node3D) -> void:
	if menu != player_menu or menu == null or not menu.visible: return
	if player_menu.has_expanded_library(): return
	var now := Time.get_ticks_msec()
	# A sample waits with its controls until the effect it invites to was tried.
	if menu.inviting():
		_menu_touched_ms = now
		return
	if (menu is PlayerHost or menu is PhotoHost) and menu.tools_open():
		_menu_touched_ms = now
		return
	# A ray resting on the seek bar is reading the still or chapter shown for that spot.
	if menu.has_pointer_capture() or not menu._seek_hover.is_empty() or (photo_active and menu._hover.values().any(func(target): return int(target) != menu.NONE)) \
		or (not photo_active and _ray_rests_on(menu)):
		_menu_touched_ms = now
		return
	# Keep popups, sliders and pending seeks visible; use media state, not the seek queue's state.
	if menu.section != 0 or menu._mode_open or not menu._adjustment.is_empty() or menu._volume_open or menu._depth_open: return
	if photo_active and photo_menu._layout_open: return
	if photo_active:
		if photo_menu.online.opened or photo_menu._gallery_open or photo.loading: return
		if not photo.portrait_warmup_caption().is_empty(): return
	else:
		if not menu.choices.opened.is_empty() or menu._audio_open or menu._subtitle_open or menu.bookmarks.opened or not video.requested_play or video.media.state != "playing" \
			or video.control.pending or video.control.in_flight > 0 or not seek_feedback.phase.is_empty() or not video.loading_caption().is_empty(): return
	if now - _menu_touched_ms > CONTROLS_HIDE_MS and not _debug_hold_controls: menu.dismiss()

## Debug device probes: a stick deflection held for a time, through the normal stick path.
var _debug_sticks := {}
func _debug_stick(hand: String) -> Variant:
	if not OS.is_debug_build() or not _debug_sticks.has(hand): return null
	if Time.get_ticks_msec() < int(_debug_sticks[hand][1]): return _debug_sticks[hand][0]
	# Then centered for a moment, as a released stick: a seek preview commits on release.
	if Time.get_ticks_msec() < int(_debug_sticks[hand][1]) + 500: return Vector2.ZERO
	_debug_sticks.erase(hand)
	return null

func _stick(controller: XRController3D) -> Vector2:
	var hand := str(controller.tracker) if controller else ""
	var injected: Variant = _debug_stick(hand) if controller else null
	if injected != null:
		_controller_raw_sticks[hand] = injected; _controller_stick_blocks.erase(hand)
		return injected
	var external := external_input.stick(hand)
	if external != Vector2.ZERO and _input_focused() and not hand_lock.blocked(hand):
		_controller_raw_sticks[hand] = external; _controller_stick_blocks.erase(hand)
		return external
	var raw := controller.get_vector2("primary") if controller else Vector2.ZERO
	if controller: _controller_raw_sticks[hand] = raw
	_controller_stick_blocks.erase(hand)
	if not controller or not controller.get_is_active():
		_controller_stick_blocks[hand] = "blocked.controller_inactive"
		return Vector2.ZERO
	if not _controller_allowed(hand):
		_controller_stick_blocks[hand] = "blocked.not_focused" if not _input_focused() else "blocked.hand_tracking_owns_input"
		return Vector2.ZERO
	return raw

## PICO suppresses both optical hands while any controller is in use.
func _hand_tracker(hand: String) -> XRHandTracker:
	if controller_presence.suppresses_gestures(hand): return null
	return XRServer.get_tracker("/user/hand_tracker/" + ("left" if hand == "left_hand" else "right")) as XRHandTracker

func _hand_action_tracker(hand: String) -> XRPositionalTracker:
	return XRServer.get_tracker(hand) as XRPositionalTracker

func _meta_aim_tracker(hand: String) -> XRPositionalTracker:
	return XRServer.get_tracker("/user/fbhandaim/" + ("left" if hand == "left_hand" else "right")) as XRPositionalTracker

func _input_focused() -> bool:
	return display.preview or display.session_state == "session_focussed"

func _controller_allowed(hand: String) -> bool:
	if not _input_focused(): return false
	if _external_press: return true
	if controller_presence.blocks_hand_route(hand) or controller_presence.absent(hand): return false
	if controller_presence.suppresses_gestures(hand): return true
	# Query current data too: XR input signals may arrive before our process callback.
	return not HandPointer.is_optical(_hand_tracker(hand)) and not HandPointer.is_hand_profile(_hand_action_tracker(hand)) \
		and not (hand_pointers.has(hand) and hand_pointers[hand].source == "hand")

func _controller_ray(hand: String) -> Variant:
	var controller := left_controller if hand == "left_hand" else right_controller
	if not controller or not controller.get_is_active() or not controller.get_has_tracking_data(): return null
	if controller_presence.absent(hand): return null
	var pose := controller.get_pose()
	if not pose or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	return [controller.global_position, -controller.global_basis.z]

## A change of input can arrive between the hand update and drawing the rays.
func _clear_hand_feedback() -> void:
	PointerRay.hand_starts.clear()
	for pointer in hand_pointers.values(): pointer.clear_beam_tip()
	for mark in hand_marks.values(): mark.hide()

## An XR button can take over between frames, including during a bare-hand menu press.
## Cancel that capture before delivering the button, so its eventual release belongs to the controller.
func _sync_controller_takeover() -> void:
	_clear_hand_feedback()
	for hand in hand_pointers:
		var pointer: RefCounted = hand_pointers[hand]
		if pointer.source == "controller": continue
		var ray: Variant = null if controller_presence.blocks_hand_route(hand) else _controller_ray(hand)
		var sample := {"source": "controller", "ray": ray} if ray != null else {}
		var event: Dictionary = pointer.update(sample, 0.0)
		if event.cancelled:
			gaze_pinch.observe(hand, sample, event, pointer, null)
			_cancel_pointer(hand)

# Only the isolated, unattended Gaussian benchmark sets this flag.
var _bench_ignore_hands := false

func _update_hand_input(delta: float) -> void:
	PointerRay.hand_starts.clear()
	var space_hand := gaze_pinch.space_pro and gaze_pinch.paused
	var other_pico := _pico_wrist_aim and (not gaze_pinch.enabled() or gaze_pinch.paused)
	var inputs := {}
	if input_visuals: controller_presence.note_models(input_visuals.model_ready(), delta)
	for hand in ["left_hand", "right_hand"]: controller_presence.update(hand, delta)
	if _mouse_tracker and xr_origin and _input_focused():
		var head: Variant = _head_pose()
		if head is Transform3D:
			xr_mouse.poll(_mouse_tracker, (xr_origin.global_transform * XRServer.get_reference_frame()).basis,
				head, mouse_pointer, _on_external_mouse, pc_desktop != null and pc_desktop.active and pc_desktop.state == "live")
	# Gaze and pinch: one ray from the eyes for both hands (gaze_pinch.gd); null leaves the hand rays.
	var gaze: Variant = null
	if gaze_pinch.active() and _input_focused() and xr_origin and _head_tracked():
		gaze = GazePinch.gaze_ray(XRServer.get_tracker(GazePinch.TRACKER) as XRPositionalTracker,
			xr_origin.global_transform * XRServer.get_reference_frame(), XRServer.world_scale)
	gaze = gaze_pinch.track(gaze, delta, _input_focused() and xr_origin != null and _head_tracked(),
		xr_camera.global_transform.basis if xr_camera else Basis.IDENTITY,
		RayMenuScript.eye_on_button_frame >= Engine.get_process_frames() - 1)
	gaze_pinch.ray = gaze
	# Once the eyes were seen no hand points by itself: no hand beams in this mode.
	var gaze_owns := gaze_pinch.owns_hands()
	var wave_enabled: bool = (photo_active and photo.gallery.mode in [2, 3] and photo.gallery.focus < 0 and not photo.portrait_requested and not _active_menu() and _input_focused()) 		or _book_waving()
	for hand in hand_pointers:
		var sample := {}
		var point: Variant = null
		var hand_pose: Variant = null
		var reference_position: Variant = null
		var palm := {}
		if not _bench_ignore_hands and _input_focused() and not controller_presence.blocks_hand_route(hand):
			var tracker := _hand_tracker(hand)
			if HandPointer.is_optical(tracker) and xr_camera and xr_origin and _head_tracked():
				var space := xr_origin.global_transform * XRServer.get_reference_frame()
				point = HandPointer.pinch_position(tracker, space, XRServer.world_scale)
				if _cinema_interaction_owns():
					reference_position = HandPointer.palm_position(tracker, space, XRServer.world_scale)
				if gaze != null or gaze_owns:
					sample = gaze_pinch.sample(hand, tracker, gaze, point, hand_pointers[hand].down, XRServer.world_scale, _hand_action_tracker(hand))
				elif gaze_pinch.paused:
					var joints := HandPointer.joint_sample(tracker, hand, xr_camera.global_transform, space, XRServer.world_scale, space_hand)
					var action := _hand_action_tracker(hand)
					sample = gaze_pinch.hand_sample(joints, action, hand_pointers[hand].runtime_trusted)
					if space_hand or other_pico:
						hand_pointers[hand].prefer_space_aim(sample, action, space, XRServer.world_scale, xr_camera.global_position, delta)
					if space_hand:
						sample["knuckle_only"] = not is_finite(joints.get("ratio", INF))
				else:
					sample = HandPointer.sample(tracker, hand, xr_camera.global_transform, space, XRServer.world_scale,
						_meta_aim_tracker(hand), _hand_action_tracker(hand), hand_pointers[hand].runtime_trusted)
				if (space_hand or other_pico) and sample.has("ray"):
					# Inferred tips may draw the beam, never drive a gesture or move the hit.
					sample["tip_midpoint"] = point if point != null else HandPointer.pinch_position(tracker, space, XRServer.world_scale, true)
					# A system click can use a smoothed joint ray. Native aim already includes wrist motion.
					if other_pico and (sample.get("provider") == "joints" or sample.get("smooth", false)):
						sample["wrist_yaw"] = HandPointer.wrist_yaw(tracker, space.basis, sample.ray[1])
				if wave_enabled:
					palm = HandPointer.sweep_sample(tracker, xr_camera.global_transform,
						xr_origin.global_transform * XRServer.get_reference_frame(), XRServer.world_scale,
						_meta_aim_tracker(hand), _hand_action_tracker(hand))
			elif HandPointer.is_hand_profile(_hand_action_tracker(hand)):
				# Action aim/select is independent of the optional hand-joint stream.
				# Runtimes may also expose controllers through a hand interaction profile.
				if gaze_owns:
					sample = gaze_pinch.sample(hand, null, gaze, null, hand_pointers[hand].down, XRServer.world_scale, _hand_action_tracker(hand))
				# Space Pro can still report an eye-based hand aim when the hand drops out of view.
				elif xr_origin and not (gaze_pinch.space_pro and gaze_pinch.paused):
					sample = HandPointer.runtime_sample(_hand_action_tracker(hand),
						xr_origin.global_transform * XRServer.get_reference_frame(), XRServer.world_scale, false)
			elif not HandPointer.is_optical(tracker):
				var ray: Variant = _controller_ray(hand)
				if ray != null: sample = {"source": "controller", "ray": ray}
			if puzzle_game and puzzle_game.active and xr_origin:
				reference_position=HandPointer.palm_position(tracker,xr_origin.global_transform*XRServer.get_reference_frame(),XRServer.world_scale)
				hand_pose=HandPointer.grip_pose(tracker,xr_origin.global_transform*XRServer.get_reference_frame(),XRServer.world_scale)
				if hand_pose==null and sample.get("source")=="hand": hand_pose=sample.get("pose")
		# Gripping a physical mouse can look like a pinch. Let the hand re-arm on
		# an open sample after the mouse rests, without cancelling a mouse drag.
		if _mouse_tracker and sample.get("source") == "hand" and xr_mouse.busy(): sample = {}
		var event: Dictionary = hand_pointers[hand].update(sample, delta)
		if event.pressed and sample.get("source") == "hand": mouse_pointer.release()
		gaze_pinch.observe(hand, sample, event, hand_pointers[hand], point)
		# Menus snap a gaze ray to a nearby button (ray_menu.gd SNAP_DEGREES); other rays aim exactly.
		if gaze_pinch.drives(hand) and not (hand == MousePointer.HAND and mouse_pointer.owning): RayMenuScript.eye_rays[hand] = hand_pointers[hand].ray
		else: RayMenuScript.eye_rays.erase(hand)
		hand_gestures.observe(Time.get_ticks_msec(), hand, sample, event, hand_pointers[hand], _hand_gesture_context)
		hand_trial.audit(hand, hand_pointers[hand].runtime_trusted)
		if event.cancelled and not (hand == MousePointer.HAND and mouse_pointer.owning) and not (_head_aims(hand) and _trigger_held(hand)): _cancel_pointer(hand)
		var pointer: RefCounted = hand_pointers[hand]
		var beam_tip: Variant = null
		if pointer.has_beam_tip():
			# As in _ray(), a mouse or head pointer takes over both hands except for the drawing pen.
			if other_pico and (mouse_pointer.owning or _head_pointer_active()) and not (doodle and doodle.active and not doodle.music_open):
				pointer.clear_beam_tip()
			elif space_hand or other_pico:
				beam_tip = pointer.beam_start()
				PointerRay.hand_starts[pointer.ray[0]] = beam_tip
		inputs[hand] = event.merged({"source": pointer.source, "tracked": pointer.ray != null,
			"sample_valid": sample.get("ray") != null and not sample.get("knuckle_only", false),
			"down": pointer.down, "position": point, "palm": palm, "pose": hand_pose,"reference_position":reference_position})
		if hand_marks.has(hand):
			var mark: MeshInstance3D = hand_marks[hand]
			# A gaze-aimed hand's ray starts at the eye: its mark only goes between pinching fingers.
			mark.visible = pointer.source == "hand" and pointer.ray != null and _input_feedback_visible() and not hand_lock.blocked(hand) \
				and not (gaze_pinch.drives(hand) and point == null) and (not other_pico or beam_tip != null)
			if mark.visible:
				if beam_tip != null: mark.global_position = beam_tip
				else: mark.global_position = point if point != null and pointer.provider == "joints" else pointer.ray[0]
				mark.scale = Vector3.ONE * XRServer.world_scale * (0.65 if pointer.down else 1.0)
	inputs = hand_lock.filter(inputs, delta)
	for hand in hand_marks:
		if hand_lock.blocked(hand): hand_marks[hand].visible = false
	for hand in inputs:
		if inputs[hand].get("menu", false) and hand == "left_hand" and controller_bindings.allows_picture_pinch(hand): _on_pointer_button("menu_button", hand)
	_dispatch_hand_input(inputs, delta)
	hand_gestures.dispatched(Time.get_ticks_msec(), inputs, _hand_gesture_context)
	# Nobody could point and select in the hand trial: back to the compatible launch.
	if hand_trial.tick(delta, _input_focused()): _finish_app(true)

## Where a pinch went, for hand_gesture_diagnostics.gd: labels and booleans, the hit only as an
## internal "_hit" to tell whether the release stayed on the pressed control.
func _hand_gesture_context(hand: String, ray: Variant) -> Dictionary:
	var menu := _active_menu()
	var context := {"menu": _controller_menu_label(menu), "menu_capture": _menu_captured(menu), "photo": photo_active,
		"hand_lock": hand_lock.blocked(hand), "wrist_watch": _watch_owned and hand == "right_hand",
		"picture_capture": not _grab.is_empty(), "interface_move": not interface_move.capture.is_empty()}
	if ray == null or menu == null or not menu.has_method("ray_hit"): return context
	var hit: Dictionary = menu.ray_hit(ray[0], ray[1])
	context["on_menu"] = not hit.is_empty()
	context["hit_enabled"] = not hit.is_empty() and bool(hit.get("enabled", true))
	if menu.has_method("pointer_hit"): context["on_panel"] = not hit.is_empty() or not menu.pointer_hit(ray[0], ray[1]).is_empty()
	context["_hit"] = [menu.get_instance_id(), hit.get("target")] if not hit.is_empty() else null
	return context

# --- wrist watch -----------------------------------------------------------------------------

## Watch offsets from the wrist joint: out of the back of the hand, and toward the elbow.
const WATCH_SKIN := 0.034
const WATCH_TOWARD_ELBOW := 0.03
const WATCH_GRIP_OFFSET := Vector3(0.035, 0, 0.075)   # left grip space: +X leaves the back of the hand

func _update_wrist_watch(delta: float) -> void:
	if not wrist_watch: return
	var enabled: bool = video != null and not photo_active and _has_open_media() and _input_focused() and xr_camera != null \
		and _head_tracked() and not (puzzle_game and puzzle_game.active) and interface_move.capture.is_empty() \
		and (_active_menu() == null or _active_menu() == player_menu) and not _menu_captured(_active_menu()) \
		and _watch_enabled() and hand_lock.watch_allowed()
	var frame := {"enabled": enabled}
	if enabled:
		frame.head = xr_camera.global_transform
		frame.wrist = _watch_wrist()
		frame.tip = _watch_tip()
		if wrist_watch.visible or frame.wrist != null: frame.media = _watch_media()
		if not frame.has("media"): frame.media = {}
		frame.media["hand_lock_available"] = hand_lock.context()
		frame.media["hand_locked"] = hand_lock.effective()
	var actions: Array[Dictionary] = wrist_watch.step(frame, delta)
	var owned: bool = wrist_watch.owns_tip()
	if owned and not _watch_owned: _cancel_pointer("right_hand")
	_watch_owned = owned
	for action in actions: _apply_watch_action(action)
	# Debug builds log the glance measurements once a second for device tuning; the watch exists
	# only in hand-tracking mode, so controller playback writes nothing.
	var now := Time.get_ticks_msec()
	if OS.is_debug_build() and video and not video.local_uri.is_empty() and _watch_hand_mode() and now - _watch_probe_ms >= 1000:
		_watch_probe_ms = now
		Log.record("wrist_watch_probe", {"enabled": enabled, "focused": _input_focused(), "head": _head_tracked(),
			"menu": str(_active_menu().name) if _active_menu() else "", "wrist": frame.get("wrist") != null, "tip": frame.get("tip") != null,
			"left_optical": HandPointer.is_optical(_hand_tracker("left_hand")), "phase": int(wrist_watch.logic.phase),
			"visible": wrist_watch.visible, "metrics": wrist_watch.logic.metrics})

## Remembered across sessions; the watch shows only in hand-tracking mode, never with controllers.
func _watch_enabled() -> bool:
	return bool(settings.get_value("watch", "enabled", true)) and _watch_hand_mode()

func _watch_hand_mode() -> bool:
	return wrist_watch != null and HandPointer.is_optical(_hand_tracker("left_hand"))

func _toggle_wrist_watch() -> void:
	settings.set_value("watch", "enabled", not bool(settings.get_value("watch", "enabled", true)))
	settings.save(settings_path)
	Log.record("setting_changed", {"key": "wrist_watch", "value": settings.get_value("watch", "enabled")})
	if is_instance_valid(player_menu): player_menu.refresh()

func _watch_space() -> Transform3D:
	return xr_origin.global_transform * XRServer.get_reference_frame()

func _watch_wrist() -> Variant:
	var tracker := _hand_tracker("left_hand")
	if HandPointer.is_optical(tracker):
		return _watch_wrist_from_joints(tracker)
	var action := _hand_action_tracker("left_hand")
	if not _controller_allowed("left_hand") or action == null or not action.has_pose("grip"): return null
	var grip := action.get_pose("grip")
	if not grip.has_tracking_data or grip.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	var world := xr_origin.global_transform * grip.get_adjusted_transform()
	var basis := world.basis.orthonormalized()
	# Watch space: +Y out of the face (grip +X), +Z toward the elbow (grip +Z).
	return Transform3D(Basis(basis.x.cross(basis.z), basis.x, basis.z), world * (WATCH_GRIP_OFFSET * XRServer.world_scale))

## Built from joint positions alone: runtimes disagree on joint axes (on Quest 3 the wrist +Y
## runs along the forearm), but the palm triangle always gives the back of the hand.
func _watch_wrist_from_joints(tracker: XRHandTracker) -> Variant:
	var points := {}
	for joint in [XRHandTracker.HAND_JOINT_WRIST, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL,
			XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL]:
		if tracker.get_hand_joint_flags(joint) & HandPointer.POSITION_FLAGS != HandPointer.POSITION_FLAGS: return null
		var point := tracker.get_hand_joint_transform(joint).origin
		if not point.is_finite(): return null
		points[joint] = _watch_space() * (point * XRServer.world_scale)
	var wrist: Vector3 = points[XRHandTracker.HAND_JOINT_WRIST]
	var index: Vector3 = points[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL]
	var pinky: Vector3 = points[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL]
	var middle: Vector3 = points[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL]
	# Left hand: (index - wrist) x (pinky - wrist) leaves the back of the hand.
	var back := (index - wrist).cross(pinky - wrist)
	var elbow := wrist - middle
	if back.length_squared() < 1e-8 or elbow.length_squared() < 1e-6: return null
	back = back.normalized()
	elbow = (elbow - back * elbow.dot(back)).normalized()
	var scale := XRServer.world_scale
	return Transform3D(Basis(back.cross(elbow), back, elbow), wrist + back * WATCH_SKIN * scale + elbow * WATCH_TOWARD_ELBOW * scale)

func _watch_tip() -> Variant:
	var tracker := _hand_tracker("right_hand")
	if HandPointer.is_optical(tracker):
		var joint := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
		if tracker.get_hand_joint_flags(joint) & HandPointer.POSITION_FLAGS != HandPointer.POSITION_FLAGS: return null
		var point := tracker.get_hand_joint_transform(joint).origin
		return _watch_space() * (point * XRServer.world_scale) if point.is_finite() else null
	var ray: Variant = _controller_ray("right_hand") if _controller_allowed("right_hand") else null
	return ray[0] if ray != null else null

func _watch_media() -> Dictionary:
	return {"has_video": video.media.accepts(video.media.session_id), "playing": video.requested_play,
		"position_ms": video.control.display_position_ms(), "duration_ms": video.control.duration_ms,
		"bookmarks": video.bookmarks_snapshot().get("bookmarks", [])}

func _apply_watch_action(action: Dictionary) -> void:
	if action.get("op", "") == "hand_lock":
		hand_lock.set_locked(bool(action.locked), "watch"); return
	if hand_lock.effective(): return
	if _vr_passthrough_active(): return
	var op := str(action.get("op", ""))
	match op:
		"play": video.toggle_play()
		"menu": _show_player_menu()
		"seek": video.seek_absolute(int(action.position_ms))
		"scrub_begin", "scrub_end", "tap": pass
		_: return
	Log.record("wrist_watch", action)
	if right_controller and not HandPointer.is_optical(_hand_tracker("right_hand")):
		right_controller.trigger_haptic_pulse("haptic", 0.0, 0.35 if op != "scrub_end" else 0.2, 0.03, 0.0)

func _is_photo_hand(hand: String) -> bool:
	return photo_active and photo != null and photo.geometry == Geometry.Geometry.FLAT \
		and hand_pointers.has(hand) and hand_pointers[hand].source == "hand"

func _picture_pinch_allowed(hand: String) -> bool:
	return not (hand_pointers.has(hand) and hand_pointers[hand].source == "hand") \
		or controller_bindings.allows_picture_pinch(hand)

## Where each hand's pinch closed on a flat photo, for the tap it may become.
var _photo_tap_rays := {}

## A tap on the left or right side of a page turns it. True for every such tap: the last page has
## nothing to turn to, and it does not open the controls instead.
func _tap_photo_side(ray: Variant, hand: String) -> bool:
	if ray == null or not photo_active or _active_menu(): return false
	var side: int = photo.tap_side(ray[0], ray[1])
	if side == 0: return false
	var direction: int = photo.side_direction(side)
	var accepted: bool = photo.navigate(direction)
	Log.record("photo_tap_turn", {"hand":hand, "side":side, "direction":direction, "accepted":accepted})
	return true

func _dispatch_hand_input(inputs: Dictionary, _delta: float = 1.0 / 72.0) -> void:
	if not _scene_pinch.hand.is_empty():
		var side := _scene_pinch.hand
		_update_scene_pinch(inputs.get(side, {}), _delta)
		# Neither the release nor a second pinch may click through a landing / menu tap.
		inputs = inputs.duplicate()
		inputs.erase(side)
		for other in inputs.keys():
			if inputs[other].get("pressed", false): inputs.erase(other)
	if ChineseInput.active():
		pinch_reach.update(inputs, _head_pose(), XRServer.world_scale, _gripless)
		for hand in inputs:
			if inputs[hand].get("cancelled", false):
				ChineseInput.popup.cancel_pointer(hand)
				if _keyboard_page(): _keyboard_page().cancel_pointer(hand)
			elif inputs[hand].get("released", false): _release_keyboard(hand, "trigger_click")
			elif inputs[hand].get("pressed", false): _on_pointer_button("trigger_click", hand)
			if not ChineseInput.active(): break
		return
	if pc_desktop and pc_desktop.active:
		# This branch returns before the ordinary menu's pinch-reach update.
		pinch_reach.update(inputs, _head_pose(), XRServer.world_scale, _gripless)
		for hand in inputs:
			if inputs[hand].get("cancelled",false):
				if concert_environment: concert_environment.cancel_console(hand)
				if hand == pc_desktop._pointer_hand: pc_desktop._release_all()
			elif inputs[hand].get("released",false):
				if not _concert_release(hand): pc_desktop.release_action(hand,"trigger_click")
			elif inputs[hand].get("pressed",false):
				if not (_picture_pinch_allowed(hand) and _concert_press(hand)): pc_desktop.press_action(hand,"trigger_click")
			if not pc_desktop.active: break
		return
	if doodle and doodle.active:
		for hand in inputs:
			if inputs[hand].get("cancelled", false): doodle.cancel(hand)
			elif inputs[hand].get("released", false): doodle.release(hand)
			elif inputs[hand].get("pressed", false): doodle.press(hand, true)
			if not doodle.active: break
		return
	if toolbox and toolbox.visible:
		# A pinch can end in the same frame that the other hand presses.
		for hand in inputs:
			if inputs[hand].get("cancelled",false) or inputs[hand].get("released",false):
				_release_tool_pointer(hand,inputs[hand].get("cancelled",false))
		for hand in inputs:
			if inputs[hand].get("pressed",false) and not inputs[hand].get("cancelled",false) and not inputs[hand].get("released",false):
				_on_pointer_button("trigger_click",hand)
				break
		return
	if puzzle_game and puzzle_game.active:
		puzzle_game.hand_inputs(inputs); return
	if _watch_owned and inputs.has("right_hand"):
		inputs = inputs.duplicate(); inputs.erase("right_hand")
	# Decorating: a bare hand's pinch or fist on a prop holds it, and nothing else sees that hand.
	if prop_hands and ((scene_props.active and not scene_props.controller_grips_only) or not prop_hands.owned.is_empty()):
		inputs = prop_hands.update(inputs, _prop_curls(inputs), _prop_on_menu, _delta)
	pinch_reach.update(inputs, _head_pose(), XRServer.world_scale, func(hand: String) -> bool: return gaze_pinch.drives(hand) or _dot_held_by(hand))
	if not interface_move.capture.is_empty(): return
	for hand in inputs:
		if inputs[hand].get("pressed", false) and _eye_handle_press(hand): return
	if _pinch_scale(inputs): return
	if book and book.active and _book_waves(inputs, _delta): return
	if photo_active:
		inputs = inputs.duplicate(true)
		var overview_enabled: bool = (photo.gallery.overview() or (photo.gallery.focus >= 0 and photo.geometry == 0 and photo.panel.visible)) and not photo.inspect and not _active_menu() and _input_focused() and photo_hands.owners.is_empty()
		var zoom: Dictionary = photo.gallery.hand_zoom(inputs, overview_enabled)
		for hand in zoom.consumed: inputs.erase(hand)
		if not zoom.consumed.is_empty(): stick_controls.suspend(); _grab = {}
		if zoom.finished: _save_photo_adjustments()
		var wave_enabled: bool = photo.gallery.cards_only() and overview_enabled and photo.gallery._swap_phase == 0
		var head := xr_camera.global_transform if xr_camera else Transform3D.IDENTITY
		var waves: Array = memory_swipe.update(inputs, wave_enabled, photo.gallery.has_capture() or inputs.values().any(func(input): return input.get("down", false)), head, XRServer.world_scale, _delta)
		for detail in memory_swipe.diagnostics: Log.record("memory_wave", detail)
		memory_swipe.diagnostics.clear()
		if not waves.is_empty():
			if photo.gallery.change_batch(int(waves[0].direction)): Log.record("photo_batch", {"input": "wave", "hand": waves[0].hand, "layout": photo.gallery.mode})
	if photo_active and photo.gallery.mode != 0 and not photo.inspect and not _active_menu() and _input_focused() and photo_hands.owners.is_empty():
		inputs = inputs.duplicate(true)
		for hand in inputs.keys():
			if inputs[hand].get("source") != "hand": continue
			var ray: Variant = _ray(hand)
			if photo.gallery.wrapping():
				if inputs[hand].get("pressed", false): photo_hands.cancel(); _on_pointer_button("trigger_click", hand)
				elif inputs[hand].get("cancelled", false) or not inputs[hand].get("tracked", true): photo.wrap.cancel(hand)
				if inputs[hand].get("released", false): _on_pointer_release("trigger_click", hand)
				inputs.erase(hand); continue
			var reserved: bool = photo.gallery.capture.get("hand", "") == hand
			var hit: Dictionary = photo.gallery.ray_hit(ray[0], ray[1]) if ray != null else {}
			if inputs[hand].get("pressed", false) and not hit.is_empty() and (photo.gallery.cards.has(int(hit.index)) or int(hit.index) == photo.gallery.focus):
				photo_hands.cancel(); _on_pointer_button("trigger_click", hand); reserved = true
			if reserved:
				if inputs[hand].get("released", false): _on_pointer_release("trigger_click", hand)
				inputs.erase(hand)
	var flat_photo: bool = photo_active and photo != null and photo.geometry == Geometry.Geometry.FLAT
	var inspecting: bool = photo_active and photo != null and photo.inspect
	var inspect_swipe: bool = inspecting and photo.can_turn_with_inspect()
	if inspecting:
		for hand in inputs:
			if inputs[hand].get("source") == "hand" and inputs[hand].get("pressed", false):
				# A tracked single pinch may become a page turn. Aim-only input
				# and a second pinch still close immediately without starting a zoom.
				var other := "left_hand" if hand == "right_hand" else "right_hand"
				if inspect_swipe and inputs[hand].get("position") is Vector3 and not inputs.get(other, {}).get("down", false):
					continue
				for side in inputs:
					if inputs[side].get("down", false) or inputs[side].get("pressed", false): _inspect_blocked[side] = true
				_close_photo_inspect()
				break
	var enabled: bool = flat_photo and (photo.panel.visible or photo.placeholder_visible()) and _input_focused() and not _active_menu() and _grab.is_empty() \
		and (not inspecting or inspect_swipe) and _inspect_blocked.is_empty()
	var pose := xr_camera.global_basis if xr_camera else Basis.IDENTITY
	# A tap lands where its pinch closed: the ray moves with the fingers, and the eyes leave, before it opens.
	for hand in inputs:
		if inputs[hand].get("pressed", false): _photo_tap_rays[hand] = _ray(hand) if flat_photo else null
	var result: Dictionary = photo_hands.update(inputs, enabled,
		photo.screen_scale if flat_photo else 1.0,
		pose, XRServer.world_scale, photo._serial if photo else -1, _delta)
	if flat_photo and not photo_hands.mode.is_empty(): photo.defer_swipe_work()
	for action in result.actions:
		match action.operation:
			"tap":
				if inspecting: _close_photo_inspect()
				elif controller_bindings.allows_picture_pinch(str(action.hand)) \
					and not _tap_photo_side(_photo_tap_rays.get(str(action.hand)), str(action.hand)): _show_player_menu()
			"navigate":
				# The gesture reports the side the page is pulled in from.
				var direction: int = photo.side_direction(int(action.direction))
				var accepted: bool = photo.navigate(direction)
				if action.has("hand"): Log.record("photo_pinch_navigation", {"hand":action.hand, "direction":direction, "accepted":accepted})
			"zoom":
				photo.finish_transition(); photo.set_hand_scale(float(action.value))
			"finish":
				_save_screen()
	if flat_photo and not result.actions.any(func(action): return action.operation == "navigate"):
		photo.preview_navigation(float(result.get("preview", 0.0)))
	for hand in inputs:
		if _inspect_blocked.has(hand):
			if inputs[hand].get("released", false) or inputs[hand].get("cancelled", false) or not inputs[hand].get("tracked", false) or not inputs[hand].get("down", false):
				_inspect_blocked.erase(hand)
			continue
		if hand in result.consumed: continue
		if inputs[hand].get("pressed", false) and _scene_pinch.hand.is_empty(): _on_pointer_button("trigger_click", hand, inputs[hand])
		if inputs[hand].get("released", false): _on_pointer_release("trigger_click", hand)

func _cancel_pointer(hand: String) -> void:
	if _scene_pinch.hand == hand: _scene_pinch.cancel()
	if doodle and doodle.active: doodle.cancel(hand)
	_book_trigger.erase(hand)
	if photo: photo.wrap.cancel(hand)
	if _cabin_gifts and _cabin_gifts.carrying_hand == hand: _cancel_cabin_gift()
	if concert_environment: concert_environment.cancel_console(hand)
	_release_cabin_gift_press(hand)
	if model_viewer: model_viewer.cancel_space(hand)
	if cottage: cottage.cancel(hand)
	_beach_prop_release(hand, true)
	screen_edit_lock.cancel(hand)
	if _grab.has("rotate") and _grab.hand == hand: _finish_screen_rotation(true)
	if is_instance_valid(airplay_session): airplay_session.pip.cancel_pointer(hand)
	if ChineseInput.active(): ChineseInput.popup.cancel_pointer(hand)
	_vr_release_guard.erase(hand)
	if video and video.get("pip"): video.pip.cancel_pointer(hand)
	if cinema_environment: cinema_environment.cancel_pointer(hand)
	if scene_import: scene_import.cancel_pointer(hand)
	controller_bindings.cancel_hand(hand)
	if _video_control_tap.get("hand", "") == hand: _video_control_tap = {}
	if not interface_move.capture.is_empty() and interface_move.capture.hand == hand: interface_move.cancel()
	if photo: photo.gallery.cancel_pointer(hand)
	_inspect_blocked.erase(hand)
	if not _grab.is_empty() and _grab.hand == hand:
		if _grab.moved and not _grab.has("inspect") and _viewer().geometry == Geometry.Geometry.FLAT:
			if _grab.get("resize", {}).has("scene_picture"): settings.save(settings_path)
			else: _save_screen()
		_grab = {}
		_viewer().set_corner_hover(-1)
	# Cancellation never becomes a tap, row selection, or fling.
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, model_viewer_bar, toolbox]:
		if is_instance_valid(menu) and menu.has_method("cancel_pointer"): menu.cancel_pointer(hand)

## The system panel and the system keyboard need the mouse back while they hold XR focus.
func _sync_mouse_capture() -> void:
	if _captures_mouse: platform_plugin.capture_mouse(_input_focused())

func _on_input_session_changed() -> void:
	_sync_mouse_capture()
	if not _input_focused(): hand_lock.cancel_candidates()
	immersive_sticks.suspend()
	immersive_sticks.clear_feedback()
	_finish_immersive_adjustment()
	if _immersive_zoom_pending:
		_immersive_zoom_pending = false
		if video: video.commit_stereo_view()
	if cinema_environment: cinema_environment.suspend()
	if scene_import: scene_import.suspend()
	if not _input_focused() and _cinema_desktop_look:
		_cinema_desktop_look = false; Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if puzzle_game and puzzle_game.active and not _input_focused():
		puzzle_game.show_panel(true)
	if favorites: favorites.focus_changed(_input_focused(), Time.get_ticks_msec())
	if _input_focused(): return
	_sync_login_window()
	_clear_hand_feedback()
	if _mouse_tracker:
		xr_mouse.reset()
		mouse_pointer.reset()
		_release_external()
	adjustment_grid.hide()
	if controller_feedback: controller_feedback.rebase()
	_finish_flat_zoom()
	_video_control_tap = {}
	controller_bindings.reset_inputs(); interface_move.cancel(); stick_controls.suspend()
	photo_hands.cancel()
	photo_swipe.cancel(); memory_swipe.cancel()
	for hand in hand_pointers:
		hand_pointers[hand].update({}, 0)
		_cancel_pointer(hand)

func _hand_input_report() -> Dictionary:
	var report := {}
	for hand in hand_pointers:
		var pointer: RefCounted = hand_pointers[hand]
		var action := _hand_action_tracker(hand)
		var joints := _hand_tracker(hand)
		report[hand] = {"source": pointer.source, "provider": pointer.provider, "tracked": pointer.ray != null, "pinching": pointer.down,
			"runtime_trusted": pointer.runtime_trusted,
			"profile": str(action.get_tracker_profile()) if action else "",
			"action_aim_tracked": _input_pose_tracked(action, "aim"), "action_grip_tracked": _input_pose_tracked(action, "grip"),
			"joint_tracking": joints != null and joints.has_tracking_data,
			"joint_source": int(joints.hand_tracking_source) if joints else -1}
	return report

## Fixed labels and action states only: no media paths, URLs, account data or ray hit content.
func _controller_input_context(hand: String) -> Dictionary:
	var tracker := _hand_action_tracker(hand)
	var controller := left_controller if hand == "left_hand" else right_controller
	var menu := _active_menu()
	var buttons := {}
	for input in ControllerDiagnostics.BUTTONS:
		buttons[input] = tracker.get_input(input) if tracker else null
	return {"profile": str(tracker.get_tracker_profile()) if tracker else "", "tracker_present": tracker != null,
		"controller_active": controller != null and controller.get_is_active(),
		"controller_tracked": controller != null and controller.get_has_tracking_data(),
		"focused": _input_focused(), "source": hand_pointers[hand].source if hand_pointers.has(hand) else "",
		"menu": _controller_menu_label(menu), "menu_capture": _menu_captured(menu),
		"cinema": cinema_environment.interaction if _cinema_scene_active() else "",
		"beach_screen_busy": _beach_active() and beach_environment.beach.screen_loading,
		"photo": photo_active, "hand_lock": hand_lock.effective(),
		"wrist_watch": _watch_owned, "screen_locked": screen_edit_lock.locked(),
		"interface_move": not interface_move.capture.is_empty(), "picture_capture": not _grab.is_empty(),
		"inspect_release_guard": not _inspect_blocked.is_empty(),
		"buttons": buttons, "modifiers": controller_bindings.down.get(hand, {}).keys(),
		"buttons_waiting_release": controller_bindings.blocked.get(hand, {}).keys()}

func _controller_menu_label(menu: Node3D) -> String:
	if menu == null: return ""
	if ChineseInput.active(): return "keyboard"
	if recent_menu and recent_menu.web_browser.active(): return "browser"
	if menu == recent_menu: return "library:%d:%d" % [recent_menu.section, recent_menu.tab]
	if menu == scenery_menu: return "scenery"
	if menu == player_menu: return "player:%d" % player_menu.section
	if menu == music_menu: return "music"
	if menu == vr_passthrough_menu: return "temporary_passthrough"
	return "other"

func _controller_input_report() -> Dictionary:
	var report := controller_diagnostics.snapshot()
	if ControllerDiagnostics.enabled():
		report["current"] = {}
		for hand in ControllerBindings.HANDS: report.current[hand] = _controller_input_context(hand)
		report["bindings"] = controller_bindings.snapshot()
	return report

static func _input_pose_tracked(tracker: XRPositionalTracker, pose_name: String) -> bool:
	if tracker == null or not tracker.has_pose(pose_name): return false
	var pose := tracker.get_pose(pose_name)
	return pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE

# --- dragging the picture -------------------------------------------------------------------

const GRAB_START := 0.035   # radians the ray turns before a trigger press becomes a drag
const MOUSE_TURN := 0.004   # radians per pixel in the desktop preview
const ZOOM_SPEED := 0.6     # sphere radii per second at full deflection
const PUSH_SPEED := 1.5     # metres per second the held flat screen moves at full deflection
const STICK_DEADZONE := 0.2
## Photo trigger / hand pinch outside menus: hand, start/last ray angles, moved; a press on a
## flat screen corner adds resize = {corner, start_length, start_scale}.
var _grab := {}

func _screen_rotation_allowed() -> bool:
	if not is_instance_valid(screen_rotation_control) or not _viewer() or not _input_focused(): return false
	if _viewer().geometry != Geometry.Geometry.FLAT: return false
	if _viewer().local_uri.is_empty() or not _viewer().panel.visible: return false
	if photo_active:
		if not photo or not photo.can_rotate_image() or photo.inspect: return false
	elif (_cinema_video_locked() and not _cabin_picture_active() and not _free_picture_turns()) or video.pip.blocked(): return false
	if not interface_move.capture.is_empty(): return false
	var menu := _active_menu()
	return (menu == null or menu == player_menu) and not _menu_captured(menu) and (photo_active or video.cast_allows("screen_rotation"))

## While a film plays with nothing showing, a trigger press brings up the controls wherever the hand
## points. A corner's own button takes it only beside the controls or from a ray a grip revealed;
## so it is over a picture on its own. The desktop pointer always shows where it aims.
func _corner_buttons_offered(hand: String = "") -> bool:
	if hand == "mouse" or _active_menu() != null or (photo_active and not _photo_watched()): return true
	if not _ray_reveal_allowed(): return false
	return not _ray_reveal.is_empty() if hand.is_empty() else _ray_reveal.has(hand)

func _screen_rotation_hit(ray: Variant, hand: String = "") -> bool:
	# Asked several times a frame for each hand: a ray away from the corners, nearly every one, is
	# settled before the menu and scene checks.
	if ray == null or not _viewer() or _viewer().corner_at(ray[0], ray[1]) < 0: return false
	if not _screen_rotation_allowed() or not _corner_buttons_offered(hand): return false
	var corner := ScreenRotationControl.lower_left_corner(_viewer())
	if not ScreenRotationControl.aimed_at(_viewer(), ray[0], ray[1], corner) or ScreenRotationControl.ray_angle(_viewer(), ray) == null: return false
	var distance: float = ray[0].distance_to(_viewer().panel.to_global(_viewer().screen_corner(corner)))
	var menu := _active_menu()
	if menu:
		var menu_hit: Dictionary = menu.pointer_hit(ray[0], ray[1])
		if not menu_hit.is_empty() and float(menu_hit.distance) <= distance: return false
	if not photo_active and not video.pip.hit(ray[0], ray[1]).is_empty(): return false
	return true

func _try_screen_rotation(hand: String) -> bool:
	if _grab.has("rotate"): return true
	if not _grab.is_empty() or not _screen_rotation_allowed(): return false
	var ray: Variant = _ray(hand)
	if not _screen_rotation_hit(ray, hand): return false
	if screen_edit_lock.deny(hand, "rotate"): return true
	_grab = screen_rotation_control.begin(_viewer(), hand, ray)
	if _grab.is_empty(): return false
	# Turned on its foot, the picture's centre rises under a hand that keeps still.
	if _free_picture_turns(): _grab.rotate.inverse = (video.global_transform * video.flat_pose).affine_inverse()
	_grab["photo"] = photo_active
	if photo_active: photo.begin_screen_rotation()
	_video_control_tap.clear(); stick_controls.suspend()
	_viewer().set_corner_hover(-1)
	_update_screen_rotation_control()
	return true

func _finish_screen_rotation(cancelled: bool = false) -> void:
	var grab := _grab
	_grab = {}
	var surface: Node3D = photo if grab.get("photo", false) else video
	if ScreenRotationControl.valid_capture(surface, grab):
		if not cancelled: ScreenRotationControl.drag(surface, grab, _ray(grab.hand))
		var rotated := ScreenRotationControl.finish(surface, grab, cancelled)
		if surface == photo: photo.finish_screen_rotation(rotated)
		elif rotated and _cabin_picture_active():
			_set_cabin_screen_rotation(video.screen_rotation)
			_save_background_preferences()
		elif rotated and (not _cinema_video_locked() or _free_picture_turns()):
			video.stage_file_rotation()
			_save_playback_adjustments()
	elif surface == photo and photo and grab.get("uri", "") == photo.local_uri and grab.get("session", -1) == photo.rotation_epoch():
		# A hidden panel or projection change may invalidate hit testing in the same photo.
		photo._cancel_rotation_preview()
	stick_controls.suspend()

func _update_screen_rotation_control() -> void:
	if not is_instance_valid(screen_rotation_control): return
	var hands := ControllerBindings.HANDS.duplicate()
	if _screen_rotation_mouse_position != null: hands.append("mouse")
	var targets := {}
	if _grab.is_empty():
		for hand in hands: targets[hand] = _screen_rotation_hit(_ray(hand), hand)
	var dragging := _grab.has("rotate")
	screen_rotation_control.sync(_viewer(), not screen_edit_lock.locked() and _screen_rotation_allowed() and (dragging or targets.values().has(true)), dragging, int(_grab.rotate.corner) if dragging else -1)
	if not screen_rotation_control.visible: return
	for hand in hands:
		var ray: Variant = _ray(hand)
		var targeted: bool = targets.get(hand, false)
		screen_rotation_control.update_pointer(hand, ray[0] if targeted else Vector3.ZERO, ray[1] if targeted else Vector3.ZERO, targeted)
		if _grab.has("rotate") and _grab.hand == hand and ray != null:
			var point: Variant = _viewer().screen_point(ray[0], ray[1])
			screen_rotation_control.update_move_pointer(hand, ray[0], _viewer().panel.to_global(point) if point != null else screen_rotation_control.global_position, true)

func _screen_rotation_mouse_input(event: InputEvent) -> bool:
	if not event is InputEventMouse or not _viewer() or not is_instance_valid(_viewer().view_camera): return false
	_screen_rotation_mouse_position = event.position
	screen_edit_lock.update()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and screen_edit_lock.press("mouse"): return true
		if not event.pressed and screen_edit_lock.release("mouse"): return true
	if not screen_edit_lock.capture.is_empty(): return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _try_screen_rotation("mouse"): return true
		elif _grab.has("rotate") and _grab.hand == "mouse":
			_finish_screen_rotation(); _update_screen_rotation_control(); return true
	if event is InputEventMouseMotion and _grab.has("rotate") and _grab.hand == "mouse":
		_update_grab(); _update_screen_rotation_control(); return true
	_update_screen_rotation_control()
	return false

func _update_flat_grab_stick(left: Vector2, right: Vector2, delta: float) -> void:
	_controller_pre_stick_routes.clear()
	if not _input_focused() or _active_menu() or not interface_move.capture.is_empty() or _grab.is_empty() or _grab.has("resize") or _grab.has("inspect") or _grab.has("rotate") or _viewer().geometry != Geometry.Geometry.FLAT:
		return
	var held := left if _grab.hand == "left_hand" else right
	if not held.is_finite() or not is_finite(delta) or delta <= 0: return
	if absf(held.x) > STICK_DEADZONE and absf(held.x) > absf(held.y):
		_resize_grabbed_picture(held.x, delta); return
	if absf(held.y) <= STICK_DEADZONE or absf(held.x) >= absf(held.y): return
	var amount := signf(held.y) * (absf(held.y) - STICK_DEADZONE) / (1.0 - STICK_DEADZONE) * delta
	_grab.moved = true
	_push_screen_by_hand(amount * PUSH_SPEED)
	_controller_pre_stick_routes[_grab.hand] = "routed.flat_screen_distance"
	stick_controls.suspend()

## Held by the trigger, left and right resize the picture as they do under the grip.
func _resize_grabbed_picture(across: float, delta: float) -> void:
	if _grab.get("tap_only", false): return
	var amount := signf(across) * (absf(across) - STICK_DEADZONE) / (1.0 - STICK_DEADZONE) * ZOOM_SPEED * InterfaceMove.far_size_gain(_held_distance()) * minf(delta, 0.1)
	_grab.moved = true
	if photo_active:
		if screen_edit_lock.deny(str(_grab.hand), "zoom"): return
		_zoom_photo(amount, _grab.hand)
	else: _zoom_video(amount, _grab.hand)
	_controller_pre_stick_routes[_grab.hand] = "routed.flat_grab_size"
	stick_controls.suspend()

func _eye() -> Vector3:
	if is_instance_valid(_viewer().view_camera) and _viewer().view_camera.is_inside_tree():
		return _viewer().view_camera.global_position
	return Vector3(0, 1.6, 0)

func _ray(hand: String) -> Variant:
	# A wrist palette belongs to the opposite pen. Neither the holding hand's
	# own ray nor a recently used head pointer can take the pen's place.
	if doodle and doodle.active and not doodle.music_open and hand in ControllerBindings.HANDS:
		_head_rays[hand] = false
		HeadDot.unseen[hand] = false
		return _device_ray(hand) if hand == doodle.pen else null
	# PICO still publishes a left aim pose while its hand profile is idle. Do not
	# turn that stale pose into a blue beam beside the mouse. A real press takes over.
	if mouse_pointer.owning and hand == "left_hand":
		_head_rays[hand] = false
		HeadDot.unseen[hand] = false
		return null
	if hand == MousePointer.HAND and mouse_pointer.owning and _input_focused() and not hand_lock.blocked(hand):
		var mouse: Variant = mouse_pointer.ray(_head_pose())
		if mouse != null:
			_head_rays[hand] = true
			HeadDot.unseen[hand] = false
			return mouse
	var ray: Variant = _device_ray(hand)
	var head := false
	if hand in ControllerBindings.HANDS and _head_pointer_active() and (ray == null or _hand_ray(hand)):
		# One resting dot. A left pinch uses that same head ray while held.
		ray = _head_ray() if hand == HEAD_POINTER_HAND or (_hand_ray(hand) and hand_pointers[hand].down) else null
		head = ray != null
	_head_rays[hand] = head or (ray != null and gaze_pinch.drives(hand))
	# The eyes' dot is the viewer's choice; a held pinch turns with the hand and keeps its dot.
	HeadDot.unseen[hand] = not eye_dot and not head and ray != null and gaze_pinch.drives(hand) and not gaze_pinch.pinching(hand)
	return ray

func pc_input_mode(hand: String = "") -> String:
	for side in ([hand] if not hand.is_empty() else ["right_hand","left_hand"]):
		if gaze_pinch.drives(side): return "eye"
		if _hand_ray(side): return "hand"
	return "controller"

func _hand_ray(hand: String) -> bool:
	return hand_pointers.has(hand) and hand_pointers[hand].source == "hand"

## A ray from the head (eyes, mouse, head pointing) ends where the viewer is looking, so over a film,
## a photo or a page its dot covers what they watch or read. It shows for menus, and for what is
## aimed at without one: a disc menu, the photo wall, a screen's own button, a passthrough window.
func _head_dot_hidden(hand: String) -> bool:
	if not _head_rays.get(hand, false) or _aiming_at_picture(): return false
	if is_instance_valid(screen_edit_lock.control) and screen_edit_lock.control.visible: return false
	if photo_active: return not (photo and photo.gallery.cards_only())
	return not (video and video.disc.menu_session)

## Tells a menu how this hand aims, which decides its beam, dot and tooltip behaviour.
func _aim_menu(menu: Node3D, hand: String) -> void:
	menu.head_pointers[hand] = _head_rays.get(hand, false)
	menu.eye_pointers[hand] = _eye_ray(hand)
	menu.eye_aims[hand] = gaze_pinch.ray if menu.eye_pointers[hand] else null

## A bar beside the active menu: a head's dot shows on it only, or it would hang at the bar's depth.
func _update_side_menu(menu: Node3D, hand: String, ray: Variant) -> void:
	_aim_menu(menu, hand)
	var tracked: bool = ray != null and (not _head_rays.get(hand, false) or not menu.pointer_hit(ray[0], ray[1]).is_empty())
	menu.update_pointer(hand, ray[0] if tracked else Vector3.ZERO, ray[1] if tracked else Vector3.ZERO, tracked)

## The eyes need no dot to find a menu, only to see what they picked on it; a mouse does.
func _eye_ray(hand: String) -> bool:
	return bool(_head_rays.get(hand, false)) and gaze_pinch.drives(hand) and not (hand == MousePointer.HAND and mouse_pointer.owning)

## Keep the eye layout through a blink or a hand leaving view. Explicit pointer
## takeovers, including a PICO controller while hand tracking is on, use the normal row.
func _photo_gaze_mode() -> bool:
	if not (gaze_pinch.owns_hands() or gaze_pinch.drives("left_hand") or gaze_pinch.drives("right_hand")): return false
	return not mouse_pointer.owning and not _head_pointer_active() and not controller_presence.controllers_only()

func _head_pointer_active() -> bool:
	if pc_desktop and pc_desktop.state == "live" and pc_desktop.gamepad_forwarding(): return false
	return not display.preview and _input_focused() and not hand_lock.blocked(HEAD_POINTER_HAND) \
		and Time.get_ticks_msec() - _external_used_ms < HEAD_POINTER_IDLE_MS

func _head_ray() -> Variant:
	var pose: Variant = _head_pose()
	if not pose is Transform3D: return null
	return [pose.origin, -pose.basis.z]

func _device_ray(hand: String) -> Variant:
	if hand_lock.blocked(hand): return null
	if not _input_focused(): return null
	if hand == "right_hand" and not _book_debug_ray.is_empty() and OS.is_debug_build(): return _book_debug_ray_now()
	if hand == "mouse":
		if _screen_rotation_mouse_position == null or not _viewer() or not is_instance_valid(_viewer().view_camera): return null
		return [_viewer().view_camera.project_ray_origin(_screen_rotation_mouse_position), _viewer().view_camera.project_ray_normal(_screen_rotation_mouse_position)]
	if controller_presence.controllers_only():
		return null if controller_presence.blocks_hand_route(hand) else _controller_ray(hand)
	if hand_pointers.has(hand) and hand_pointers[hand].source == "hand": return hand_pointers[hand].ray
	if HandPointer.is_optical(_hand_tracker(hand)) or HandPointer.is_hand_profile(_hand_action_tracker(hand)): return null
	return _controller_ray(hand)

## Activity uses raw tracking-space metres, independently of the head, XR origin,
## reference-frame adjustment and the world-space ray used to draw/hit media.
func _controller_activity(hand: String) -> Dictionary:
	if not _controller_allowed(hand): return {}
	var tracker := XRServer.get_tracker(hand) as XRPositionalTracker
	if not tracker or not tracker.has_pose("grip") or not tracker.has_pose("aim"): return {}
	var grip := tracker.get_pose("grip")
	var aim := tracker.get_pose("aim")
	if not grip.has_tracking_data or not aim.has_tracking_data \
		or grip.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_HIGH \
		or aim.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_HIGH: return {}
	if not grip.transform.is_finite() or not aim.transform.is_finite(): return {}
	return {"position": grip.transform.origin, "direction": -aim.transform.basis.z}

## "auto" hides the hand meshes over passthrough: the camera already shows the real hands, and
## its near-field reprojection makes a drawn hand look offset from them.
func _hand_models_visible() -> bool:
	match str(settings.get_value("ui", "hand_model", "auto")):
		"show": return true
		"hide": return false
	return not display.applied_passthrough

func _input_feedback_visible() -> bool:
	if _aiming_at_picture(): return true
	if is_instance_valid(screen_edit_lock.control) and screen_edit_lock.control.visible: return true
	if photo_active and not _photo_watched(): return true
	if _grab.has("rotate") or (is_instance_valid(screen_rotation_control) and screen_rotation_control._hover.values().has(ScreenRotationControl.ROTATE)): return true
	# Cinema seat/move mode is an explicit interactive scene, separate from watching;
	# so is a disc menu, whose buttons are pointed at on the screen.
	# Decorating is done with the hands: they and their rays show for as long as it lasts.
	if _props_live(): return true
	return _active_menu() != null or _cinema_interaction_owns() or (video != null and video.disc.menu_session)

func _update_controller_feedback(delta: float) -> void:
	if not controller_feedback: return
	var focused := _input_focused() and (_head_tracked() or display.preview)
	var menu := _active_menu()
	var feedback_visible := _input_feedback_visible()
	var joint_mode: bool = model_viewer != null and model_viewer.active and model_viewer.joints.editing
	var alphas := {}
	for hand in ControllerBindings.HANDS:
		var pose: Variant = _move_pose(hand) if focused else null
		# The head aims for the right hand: its pose and turns count as pointer activity, so the
		# reticle and the transport fade on the same idle rules as a controller that stopped moving.
		var head: Variant = _head_pose() if focused and pose == null and hand == HEAD_POINTER_HAND and _head_pointer_active() else null
		# The mouse cursor aims from the head too, even with a resting controller still tracked.
		# Only its own moves keep the transport up: a viewer shifting in the seat is not using it.
		var mouse_aims: bool = focused and hand == MousePointer.HAND and mouse_pointer.owning and not hand_lock.blocked(hand)
		# The menu draws its own cursor. In the room there is no panel to draw one,
		# so keep the beamless reticle awake, including over a paused picture.
		var room_mouse: bool = mouse_aims and menu == null and (photo_active or not _film_playing() or feedback_visible)
		if mouse_aims: head = _head_pose()
		if head is Transform3D: pose = head
		controller_feedback.beamless[hand] = head is Transform3D or gaze_pinch.drives(hand)
		if photo and photo.gallery: photo.gallery.beamless[hand] = controller_feedback.beamless[hand]
		# XR can cancel tracking while the trigger is down, then omit its release
		# signal. Reconcile the physical idle state before testing another sky hit.
		var controller := left_controller if hand == "left_hand" else right_controller
		if pose != null and controller != null and controller.get_is_active() and controller.get_has_tracking_data() and _beach_active():
			_sync_beach_trigger_release(hand,controller.is_button_pressed("trigger_click"))
		var ray: Variant = _ray(hand) if focused and (pose != null or photo_active) else null
		# Optical photo/beach aim does not require a physical controller grip pose.
		if (photo_active or _beach_active() or joint_mode or _concert_active()) and pose == null and focused: ray = _ray(hand)
		if (photo_active or _beach_active() or joint_mode or _concert_active()) and pose == null and ray != null: pose = Transform3D(Basis.IDENTITY, ray[0])
		# The hand updates its own arc, including eye aim and the feet cancel zone.
		# An optical pointer need not have a controller grip pose.
		if cinema_environment and hand != _scene_pinch.hand:
			var scene_held: bool = cinema_environment == beach_environment and beach_environment.scene_held(hand)
			if scene_held and beach_environment.screen_editing(): _sync_cinema_screen()
			# A held scene gesture keeps its ray while the playback bar is open.
			var valid_cinema_ray: bool = ray != null and focused and ((_cinema_interaction_owns() and not _cinema_input_blocked()) or scene_held)
			if _beach_active() and not (doodle and doodle.active) and beach_environment.scene_hover(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.FORWARD, focused and not _beach_scene_blocked(ray) and screen_edit_lock.beach_hover_allowed(ray)):
				_scene_target_pulse(hand)
			cinema_environment.update_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.FORWARD, valid_cinema_ray)
		if scene_import and scene_import.movable() and hand != _scene_pinch.hand:
			scene_import.update_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.FORWARD, ray != null and focused and _cinema_interaction_owns() and not _cinema_input_blocked())
		var engaged: bool = not controller_bindings.down[hand].is_empty() \
			or interface_move.capture.get("hand", "") == hand or _grab.get("hand", "") == hand \
			or (photo_active and (photo.gallery.capture.get("hand", "") == hand or photo.wrap.capture.get("hand", "") == hand))
		# A suspended latch or an unassigned/diagonal axis is not an accepted action.
		var pointer_engaged: bool = engaged or _menu_pointer_owned(menu, hand)
		engaged = engaged or stick_controls.active_hands.has(hand.trim_suffix("_hand")) or _menu_pointer_owned(menu, hand)
		var watched := _photo_watched()
		if photo_active and not watched: pointer_engaged = engaged
		var captured: bool = interface_move.capture.get("hand", "") == hand or _grab.get("hand", "") == hand
		var point: Variant = _media_move_anchor(_viewer(), ray) if ray != null else null
		if interface_move.capture.get("hand", "") == hand: point = interface_move.capture.anchor
		elif _grab.get("hand", "") == hand and _grab.has("resize"):
			point = _viewer().panel.to_global(_viewer().screen_corner(int(_grab.resize.corner)))
		elif ray != null and _viewer() and not (photo_active and (photo.inspect or photo.gallery.overview())):
			var corner := _resize_corner_at(ray)
			if corner >= 0: point = _viewer().panel.to_global(_viewer().screen_corner(corner))
		var world_pointer: bool = not (photo_active and photo.inspect) and not (_cinema_interaction_owns() and not menu)
		var revealed: bool = _ray_reveal.has(hand) and _ray_reveal_allowed() and pose != null and not _head_rays.get(hand, false)
		if _ray_reveal.has(hand) and not revealed: _ray_reveal.erase(hand)
		if controller_bindings.down[hand].has("grip_click") and stick_controls.active_hands.has(hand.trim_suffix("_hand")): _grip_tap.erase(hand)
		if not photo_active and video and video.geometry != Geometry.Geometry.FLAT: world_pointer = captured
		elif (not photo_active or watched) and stick_controls.active_hands.has(hand.trim_suffix("_hand")) and not captured: world_pointer = false
		if room_mouse and not (photo_active and photo.inspect): world_pointer = true
		if _grab.has("rotate") or _screen_rotation_hit(ray, hand) or screen_edit_lock.hit(ray, hand):
			world_pointer = false; engaged = true; pointer_engaged = true
		if recent_menu and recent_menu.web_browser.active(): world_pointer = false
		if not photo_active and video and video.get("pip") and ray != null and (not video.pip.hit(ray[0], ray[1]).is_empty() \
			or video.pip.resize.get("hand", "") == hand or video.pip.movement.capture.get("hand", "") == hand \
			or (video.pip.selecting > 0 and video.pip.selection_hand == hand)):
			# The local window draws its own endpoint; avoid a second ray through it to the video.
			world_pointer = false; engaged = true; pointer_engaged = true
		# Beach: with no menu up and nothing playing, a controller aimed at the screen
		# shows its ray to the exact spot, so corners and the panel can be found.
		var screen_aim: Variant = _beach_screen_aim(hand, ray, menu)
		if _concert_active():
			var pad := _concert_key(hand,ray)
			concert_environment.aim_console(hand,pad)
			if not pad.is_empty(): screen_aim = ray[0] + ray[1].normalized()*pad.distance
		if not room_mouse and _head_dot_hidden(hand): screen_aim = null; world_pointer = false
		if screen_aim != null: point = screen_aim; world_pointer = true
		# Decorating: each hand's ray shows what its grip would take, and ends on it.
		var decorating: bool = not joint_mode and menu == null and scene_props != null and _props_live()
		if decorating:
			var taken: Variant = scene_props.aim(hand)
			if scene_decor and scene_decor.decorating:
				var control: Variant = scene_decor.picture_editor.aim(hand)
				if control is Vector3: taken = control
			world_pointer = true
			if taken != null: point = taken
		var editor_captured: bool = joint_mode and model_viewer.editing_drag(hand)
		var joint_aim: bool = joint_mode and ray != null and (editor_captured or menu == null or (menu == model_viewer_bar \
			and not model_viewer_bar.has_pointer_capture() and model_viewer_bar.pointer_hit(ray[0], ray[1]).is_empty()))
		if joint_aim:
			point = model_viewer.joint_pointer(ray, hand)
			world_pointer = true
		if doodle and doodle.active: world_pointer = false
		alphas[hand] = controller_feedback.update_hand(hand, pose, ray, point, engaged, menu != null and not joint_aim, delta,
			world_pointer, ({"position": Vector3.ZERO if mouse_aims else head.origin, "direction": mouse_pointer.direction() if mouse_aims else -head.basis.z} if head is Transform3D else _controller_activity(hand)) if pose != null and feedback_visible else {}, false, pointer_engaged,
			room_mouse or feedback_visible or screen_aim != null or revealed, room_mouse or (photo_active and feedback_visible) or screen_aim != null or decorating or joint_aim)
		if revealed and not feedback_visible and float(alphas[hand]) <= 0.0: _ray_reveal.erase(hand)
		if menu and not photo_active and pose != null:
			_menu_touched_ms = maxi(_menu_touched_ms, Time.get_ticks_msec() - int(controller_feedback.activity_age(hand) * 1000.0))
		if photo: photo.gallery.hide_pointer(hand)
		if not feedback_visible and hand_marks.has(hand): hand_marks[hand].visible = false
	if photo and not feedback_visible: photo.hide_inspect_pointer()
	if input_visuals:
		var moving: bool = _cinema_interaction_owns() and not _cinema_input_blocked()
		if moving: alphas["right_hand"] = 1.0
		# Both hands stay drawn while the watch shows, so the finger can find its keys.
		var watching: bool = wrist_watch != null and wrist_watch.visible
		if watching:
			for hand in ["left_hand", "right_hand"]: alphas[hand] = 1.0
		var hidden_hands := {}
		var controllers_in_use := {}
		var reveal_only: bool = not feedback_visible and not watching and not _ray_reveal.is_empty()
		for hand in ["left_hand", "right_hand"]:
			controllers_in_use[hand] = controller_presence.suppresses_gestures(hand)
			hidden_hands[hand] = hand_lock.blocked(hand) or controller_presence.blocks_hand_route(hand) or (reveal_only and not _ray_reveal.has(hand))
		input_visuals.update_visibility(focused, alphas, feedback_visible or watching or reveal_only, hidden_hands, _hand_models_visible(),
			controllers_in_use, book != null and book.active)

func _menu_pointer_owned(menu: Node3D, hand: String) -> bool:
	if menu == null: return false
	if menu.has_method("footer_captured") and menu.footer_captured(hand): return true
	if recent_menu and recent_menu.web_browser.active() and menu == recent_menu.web_browser.input_host():
		return recent_menu.web_browser.hand == hand or recent_menu.web_browser.windows.values().any(
			func(item): return item.drag.get("hand", "") == hand or (item.effect_controls and item.effect_controls.footer_captured(hand)))
	if menu==photo_menu and photo_menu.online.hand==hand: return true
	if menu is PlayerMenu:
		if hand in [menu._seek_hand, menu._volume_hand, menu._depth_hand, menu._adjust_hand] or menu.choices.capture.get("hand", "") == hand or menu.bookmarks.capture.get("hand", "") == hand: return true
		return menu.has_expanded_library() and _menu_pointer_owned(menu.expanded_library, hand)
	if menu is LibraryMenu:
		return menu.release_notes.capture.get("hand", "") == hand or menu._drag.get("hand", "") == hand or menu.choices.capture.get("hand", "") == hand or menu.account_panel.web_hand == hand or menu.server_browser.gallery.capture.get("hand", "") == hand
	return false

## Upright screens resize only from above. The lock and rotation controls still
## need all four physical corners as the picture changes orientation.
func _resize_corner_at(ray: Array) -> int:
	var corner: int = _viewer().corner_at(ray[0], ray[1])
	if corner >= 0 and not photo_active and video.cinema.active(video):
		if (video.panel.global_basis * video.screen_corner(corner)).y <= 0.0: return -1
	return corner

## A ray near a flat screen corner shows its bracket: pressing there resizes.
func _update_corner_hover() -> void:
	if screen_edit_lock.locked() or not screen_edit_lock.capture.is_empty():
		if video: video.set_corner_hover(-1)
		return
	if _grab.has("rotate") or (is_instance_valid(screen_rotation_control) and screen_rotation_control._hover.values().has(ScreenRotationControl.ROTATE)):
		if _viewer(): _viewer().set_corner_hover(-1)
		return
	if not photo_active and video and video.get("pip") and video.pip.blocked():
		video.set_corner_hover(-1); return
	if _cinema_scene_active() and _cinema_video_locked() and not _cinema_picture_resizable():
		if video: video.set_corner_hover(-1)
		return
	if photo_active and photo.gallery.overview():
		photo.set_corner_hover(-1); return
	if not video or not _viewer().has_method("corner_at"):
		return
	var all_visible := _input_feedback_visible()
	if not all_visible and _ray_reveal.is_empty():
		_viewer().set_corner_hover(-1); return
	var corner := -1
	if _grab.has("resize"):
		corner = int(_grab.resize.corner)
	elif _grab.is_empty() and interface_move.capture.is_empty() and not recent_menu.visible and not _viewer().local_uri.is_empty() and not (photo_active and photo.inspect):
		for hand in ["right_hand", "left_hand"]:
			if _is_photo_hand(hand) or (not all_visible and not _ray_reveal.has(hand)): continue
			var ray: Variant = _ray(hand)
			if ray != null and not (player_menu.visible and player_menu._hover.get(hand, -1) != -1):
				if not photo_active and video.get("pip") and not video.pip.hit(ray[0], ray[1]).is_empty(): continue
				corner = _resize_corner_at(ray)
				if corner >= 0:
					break
	var distance: float = _viewer().panel.to_global(_viewer().screen_corner(corner)).distance_to(_eye()) if corner >= 0 and _cinema_picture_resizable() else 0.0
	# The lock icon replaces this corner's bracket while it is pointed at.
	if corner >= 0 and is_instance_valid(screen_edit_lock.control) and screen_edit_lock.control.visible and corner == ScreenEditLock.CornerControl.upper_left_corner(video): corner = -1
	_viewer().set_corner_hover(corner, distance)

func _try_corner_resize(hand: String) -> bool:
	if screen_edit_lock.press(hand): return true
	if _cinema_video_locked() and not _cinema_picture_resizable(): return false
	if not _grab.is_empty() or not interface_move.capture.is_empty() or not _has_open_media(): return false
	if _viewer().geometry != Geometry.Geometry.FLAT or (photo_active and (photo.inspect or photo.gallery.overview())): return false
	var menu := _active_menu()
	# Corners resize from the playback panel, or from a ray a plain grip revealed.
	if menu:
		if menu != player_menu or photo_active or not player_menu.allows_playback_sticks(): return false
	elif photo_active or not _ray_reveal.has(hand) or not _ray_reveal_allowed(): return false
	var ray: Variant = _ray(hand)
	if ray == null or _resize_corner_at(ray) < 0: return false
	if screen_edit_lock.deny(hand, "resize"): return true
	_begin_grab(hand, true)
	if not _grab.has("resize"): return false
	_grab["resize_only"] = true
	_video_control_tap.clear(); stick_controls.suspend()
	return true

func _begin_grab(hand: String, keep_controls: bool = false) -> void:
	if screen_edit_lock.press(hand): return
	if _try_screen_rotation(hand): return
	if not _picture_pinch_allowed(hand): return
	if not _grab.is_empty() or (photo_active and photo.inspect): return
	if view_follow.enabled and _head_pose() == null: return
	var ray: Variant = _ray(hand)
	if ray == null:
		if player_menu.visible:
			player_menu.dismiss()
		return
	var angles := _ray_angles(ray[1])
	_grab = {"hand": hand, "start": angles, "last": angles, "moved": false,
		"origin": ray[0], "start_direction": ray[1], "last_direction": ray[1], "picture_center_identity": _picture_center_identity(_viewer())}
	if picture_center_guide: picture_center_guide.clear()
	# Only the grip turns immersive photos on controllers. Bare hands still turn them by pinching.
	var immersive_trigger: bool = photo_active and photo.geometry != Geometry.Geometry.FLAT and not _hand_ray(hand)
	if immersive_trigger or _is_photo_hand(hand) or (photo_active and photo.gallery.overview()):
		_grab["tap_only"] = true
		return
	if photo_active: _grab["photo_geometry"] = photo.geometry
	var corner := _resize_corner_at(ray)
	var point: Variant = _viewer().screen_point(ray[0], ray[1]) if corner >= 0 else null
	if point != null and Vector2(point.x, point.y).length() > 0.05:
		_grab["resize"] = {"corner": corner, "start_length": Vector2(point.x, point.y).length(), "start_scale": _viewer().screen_scale}
		if _cottage_picture_active():
			# The room can shift a growing picture away from the floor or a wall.
			# Measure the ray from the original centre throughout this drag.
			var capture := CinemaPictureResize.begin(video, corner, ray, _cottage_screen.shown_factor, 0., video.screen_curve, true)
			if capture.is_empty(): _grab.erase("resize")
			else:
				_grab.resize["cottage_plane"] = cottage.room.global_transform.affine_inverse() * capture.plane
				_grab.resize["cottage_picture"] = capture
		elif _free_picture_active():
			var capture := CinemaPictureResize.begin(video, corner, ray, _free_screen.factor, 0., _free_screen.arc, true, _free_screen.rise if _free_screen.orbit else 0.)
			if capture.is_empty(): _grab.erase("resize")
			else: _grab.resize["scene_picture"] = capture
		elif _cinema_picture_resizable():
			var cabin := _cabin_picture_active()
			var shown_size: float = video.screen_scale / _cabin_wall_fit(video._rotated_bounds(video._screen_base)) if cabin else _cinema_picture_size()
			var capture := CinemaPictureResize.begin(video, corner, ray, shown_size, 0.0 if cabin else CINEMA_PICTURE_DROP,
				video.screen_curve if cabin else float(settings.get_value("appearance", _hall_key("cinema_curve_degrees"), video.screen_curve)), cabin)
			if capture.is_empty(): _grab.erase("resize")
			else: _grab.resize["scene_picture"] = capture
		elif not photo_active and video.cinema.active(video):
			_grab.resize["cinema_anchor"] = video.cinema.content_bottom(video)
			var anchor: Transform3D = _grab.resize.cinema_anchor
			var denominator: float = ray[1].dot(anchor.basis.z)
			if absf(denominator) > 0.00001:
				_grab.resize["cinema_vector"] = ray[0] + ray[1] * ((anchor.origin - ray[0]).dot(anchor.basis.z) / denominator) - anchor.origin
			else: _grab.erase("resize")
	# A deliberate screen press leaves the controls before sticks may affect playback.
	# Remember this on release so a tap does not immediately reopen the controls.
	if not keep_controls and not photo_active and _viewer().geometry == Geometry.Geometry.FLAT and _viewer().panel.visible and player_menu.visible:
		if point == null: point = _viewer().screen_point(ray[0], ray[1])
		if point != null and (corner >= 0 or (absf(point.x) <= _viewer()._flat.size.x / 2 and absf(point.y) <= _viewer()._flat.size.y / 2)):
			_grab["hid_menu"] = true
			player_menu.dismiss()

func _update_grab() -> void:
	if _grab.is_empty():
		return
	if _grab.has("rotate"):
		if not _screen_rotation_allowed() or _grab.get("photo", false) != photo_active or not ScreenRotationControl.valid_capture(_viewer(), _grab) or _ray(_grab.hand) == null:
			_finish_screen_rotation(true)
		else:
			var before: float = _viewer().screen_rotation
			ScreenRotationControl.drag(_viewer(), _grab, _ray(_grab.hand))
			ScreenRotationControl.hold_tick(_viewer(), _grab, Time.get_ticks_msec())
			# Input runs after room placement. Fit the new angle before drawing this frame.
			if before != _viewer().screen_rotation and _cabin_picture_active():
				_set_cabin_screen_rotation(video.screen_rotation)
			elif _free_picture_turns(): _sync_free_picture()
		return
	if view_follow.enabled and _head_pose() == null:
		_grab.clear()
		return
	if _grab.get("tap_only", false): return
	# A flat photo may finish switching to a panorama while the trigger is still down.
	if _grab.has("photo_geometry") and (not photo_active or photo.geometry != _grab.photo_geometry):
		_grab.clear()
		return
	var ray: Variant = _ray(_grab.hand)
	if ray == null \
		or not video or _viewer().local_uri.is_empty() or recent_menu.visible:
		_grab = {}
		return
	if _grab.has("inspect"):
		photo.inspect_ray(ray[0], ray[1], true)
		return
	# The eyes point and the hand went toward or away from the head, not across: it pushes the
	# picture further or nearer and this pinch turns nothing.
	if not photo_active and not _grab.has("resize") and pinch_reach.axis(str(_grab.hand)) == "depth":
		_grab.moved = true
		var push := pinch_reach.pushed(str(_grab.hand))
		if is_zero_approx(push) or screen_edit_lock.deny(str(_grab.hand), "drag"): return
		if video.geometry == Geometry.Geometry.FLAT: _push_screen_by_hand(push * REACH_SCREEN_GAIN)
		else:
			video.zoom_view(push * REACH_ZOOM_GAIN)
			_immersive_zoom_pending = true
			_show_immersive_adjustment("view_zoom")
		return
	var angles := _ray_angles(ray[1])
	var head: Variant = _head_pose()
	var local_drag: bool = view_follow.enabled and _flat_followable(_viewer()) and head != null
	if local_drag:
		angles = _ray_angles(head.basis.inverse() * ray[1])
	if not _grab.moved:
		var start_angles: Vector2 = _ray_angles(head.basis.inverse() * _grab.start_direction) if local_drag else _grab.start
		var turned: Vector2 = angles - start_angles
		turned.x = wrapf(turned.x, -PI, PI)
		if turned.length() < GRAB_START:
			return
		_grab.moved = true
		# Dragged without a grip first: the ray shows what is being moved.
		if photo_active and not _hand_ray(str(_grab.hand)): _reveal_ray(str(_grab.hand))
	if screen_edit_lock.deny(str(_grab.hand), "drag"):
		_grab["lock_blocked"] = true
		return
	if _grab.has("resize"):
		if _grab.resize.has("cottage_plane"):
			if not _cottage_picture_active():
				_grab.clear()
				return
			var capture: Dictionary = _grab.resize.cottage_picture
			capture.plane = cottage.room.global_transform * _grab.resize.cottage_plane
			_sync_cottage_film(CinemaPictureResize.size_at(capture, ray, _cottage_screen.limits.minimum * .01, _cottage_screen.limits.maximum * .01))
			return
		if _grab.resize.has("scene_picture"):
			if not _cinema_picture_resizable():
				_grab.clear(); video.set_corner_hover(-1); stick_controls.suspend()
				return
			if _free_picture_active():
				_change_free_picture(_free_screen.pose.origin, CinemaPictureResize.size_at(_grab.resize.scene_picture, ray, FreeScreen.MIN_SIZE, FreeScreen.MAX_SIZE))
			else:
				_set_cinema_picture_size(CinemaPictureResize.size_at(_grab.resize.scene_picture, ray, CINEMA_PICTURE_MIN))
			return
		if _grab.resize.has("cinema_anchor"):
			var anchor: Transform3D = _grab.resize.cinema_anchor
			var normal := anchor.basis.z
			var denominator: float = ray[1].dot(normal)
			if absf(denominator) > 0.00001:
				var t: float = (anchor.origin - ray[0]).dot(normal) / denominator
				if t > 0:
					var vector: Vector3 = _grab.resize.cinema_vector
					video.set_screen_scale(float(_grab.resize.start_scale) * maxf(0.0, (ray[0] + ray[1] * t - anchor.origin).dot(vector) / vector.length_squared()))
			return
		# The corner follows the ray: the screen grows or shrinks about its centre.
		var point: Variant = _viewer().screen_point(ray[0], ray[1])
		if point != null:
			_viewer().set_screen_scale(float(_grab.resize.start_scale) * Vector2(point.x, point.y).length() / float(_grab.resize.start_length))
		return
	var last_angles: Vector2 = _ray_angles(head.basis.inverse() * _grab.last_direction) if local_drag else _grab.last
	var step: Vector2 = angles - last_angles
	_grab.last = angles
	_grab.last_direction = ray[1]
	_turn_picture(wrapf(step.x, -PI, PI), step.y)

## Yaw (positive left) and pitch (positive up) of a direction.
static func _ray_angles(direction: Vector3) -> Vector2:
	var unit := direction.normalized()
	return Vector2(atan2(-unit.x, -unit.z), asin(clampf(unit.y, -1.0, 1.0)))

## The picture follows the pointer: immersive views turn, the flat screen moves around the head
## at its distance and keeps facing the eyes.
func _turn_picture(yaw: float, pitch: float) -> void:
	if (not is_zero_approx(yaw) or not is_zero_approx(pitch)) and screen_edit_lock.deny("", "drag"): return
	if _free_picture_turns():
		var from := _eye()
		var offset: Vector3 = _free_screen.pose.origin - from
		var angles := _ray_angles(offset) + Vector2(yaw, pitch)
		var aim := Basis(Vector3.UP, angles.x) * Basis(Vector3.RIGHT, clampf(angles.y, -1.3, 1.3))
		_change_free_picture(from - aim.z * offset.length(), _free_screen.factor)
		return
	if _free_picture_active():
		var plane := _free_screen.pose
		var shift := (plane.basis.y * pitch - plane.basis.x * yaw) * _free_screen.distance(_eye())
		_change_free_picture(plane.origin + shift, _free_screen.factor)
		return
	if _cinema_video_locked() and video.geometry == Geometry.Geometry.FLAT:
		if not is_zero_approx(yaw) or not is_zero_approx(pitch): _show_cinema_gesture_hint("Screen fixed · switch background to move")
		return
	if _scene_screen_pinned():
		if not is_zero_approx(yaw) or not is_zero_approx(pitch): _show_cinema_gesture_hint(SCENE_SCREEN_PINNED)
		return
	if photo_active and photo.inspect: return
	if not photo_active and video and (not is_zero_approx(yaw) or not is_zero_approx(pitch)): video.manual_portrait_pose()
	if not photo_active and video.cinema.active(video):
		var pose: Transform3D = video.global_transform * video.flat_pose
		pose.origin += pose.basis.x * (-yaw * video.screen_distance) + Vector3.UP * pitch * video.screen_distance
		video.set_flat_world_pose(pose)
		return
	if view_follow.enabled and _head_pose() == null: return
	if is_zero_approx(yaw) and is_zero_approx(pitch): return
	if _viewer().geometry != Geometry.Geometry.FLAT:
		_viewer().turn_view(yaw, pitch)
		return
	var head: Variant = _head_pose()
	if view_follow.enabled and _flat_followable(_viewer()) and head != null:
		var local: Transform3D = head.affine_inverse() * (_viewer().global_transform * _viewer().flat_pose)
		var offset := local.origin
		if offset.is_zero_approx(): return
		var angles := _ray_angles(offset) + Vector2(yaw, pitch)
		var facing := Basis(Vector3.UP, angles.x) * Basis(Vector3.RIGHT, clampf(angles.y, -1.5, 1.5))
		var direction := facing * Vector3.FORWARD
		# Both flat media types use head-relative yaw/pitch, just like the world
		# path below. Content rotation remains separate from placement orientation.
		local.basis = facing
		local.origin = direction * offset.length()
		_viewer().set_flat_world_pose(head * local)
		_capture_follow_screen(_viewer(), head)
		return
	var eye := _eye()
	var offset: Vector3 = (_viewer().global_transform * _viewer().flat_pose).origin - eye
	var distance := offset.length()
	if is_zero_approx(distance):
		return
	var angles := _ray_angles(offset) + Vector2(yaw, pitch)
	var facing := Basis(Vector3.UP, angles.x) * Basis(Vector3.RIGHT, clampf(angles.y, -1.3, 1.3))
	var pose := Transform3D(facing, eye + facing * Vector3(0, 0, -distance))
	if photo_active:
		photo.set_flat_world_pose(pose)
	else:
		_viewer().flat_pose = _viewer().global_transform.affine_inverse() * pose
		_viewer()._apply_geometry()
	_capture_follow_screen(_viewer(), head)

## How far away the picture that is held stands.
func _held_distance() -> float:
	if photo_active and photo.gallery.overview(): return photo.gallery.view_distance
	if _free_picture_active(): return _free_screen.distance(_eye())
	if _cabin_picture_active(): return _cabin_screen_distance()
	return _surface_distance(_viewer())

## By stick, hand or wheel: `metres` at the usual speed, farther for a screen that is far away.
func _push_screen_by_hand(metres: float) -> void:
	var before := _held_distance()
	_push_screen(InterfaceMove.pushed(before, metres) - before)

var _screen_growth := ScreenGrowth.new()

## Whether the film's screen or the single picture takes its size from its distance. Only a screen that
## stands freely does: one a scene holds keeps the scene's rules, and a cut-out person keeps their own
## size. So does a wall of pictures.
func _screen_grows() -> bool:
	if not bool(settings.get_value("screen", "push_grows", false)): return false
	if photo_active: return photo.geometry == Geometry.Geometry.FLAT and not photo.inspect and not photo.gallery.overview()
	return video != null and video.geometry == Geometry.Geometry.FLAT \
		and not portrait_screen.active and not _cinema_video_locked() and not _cabin_picture_active() and not _cottage_picture_active() and not _scene_screen_pinned()

func _grow_screen(before: float, after: float) -> void:
	if not _screen_grows() or is_equal_approx(before, after): return
	if photo_active: photo.grow(before, after); return
	_screen_growth.resize(video, before, after)
	_set_screen_preference("scale", video.screen_scale)

## The same for a screen held by the grip, which the push has already moved.
func _grow_gripped_screen() -> void:
	var capture := interface_move.capture
	if not capture.has("pushed_from"): return
	var before: float = capture.pushed_from
	capture.erase("pushed_from")
	for target in capture.targets:
		if target.node != _viewer() or target.kind != "screen": continue
		if photo_active: _grow_screen(before, interface_move.reach()); continue
		var stood: Vector3 = (video.global_transform * video.flat_pose).origin
		_grow_screen(before, interface_move.reach())
		# An upright screen grows from its bottom edge; the grip goes on from where that leaves it.
		if target.get("cinema", false): target.pose.origin += (video.global_transform * video.flat_pose).origin - stood

func _set_screen_push_grows(on: bool) -> void:
	settings.set_value("screen", "push_grows", on)
	settings.save(settings_path)
	if on: video.scale_limit = ScreenGrowth.SCALE_LIMIT
	elif video.screen_scale <= video.SCALE_LIMITS.y: video.scale_limit = video.SCALE_LIMITS.y
	if photo: photo.set_push_grows(on)
	Log.record("screen_push_grows", {"on": on})

## The flat screen nearer (negative) or farther along the line from the eyes, still facing them.
func _push_screen(amount: float, grow: bool = true) -> void:
	if not is_zero_approx(amount) and screen_edit_lock.deny("", "distance"): return
	if _free_picture_active():
		var limits := _free_screen.range_at(_eye())
		var before := _free_screen.distance(_eye())
		var delta_depth := clampf(before + amount, limits.x, limits.y) - before
		if _free_screen.orbit:
			var from := _eye()
			_change_free_picture(from + (_free_screen.pose.origin - from).normalized() * (before + delta_depth), _free_screen.factor)
			return
		_change_free_picture(_free_screen.pose.origin - _free_screen.pose.basis.z * delta_depth, _free_screen.factor)
		return
	if _cabin_picture_active():
		_set_cabin_screen_distance(_cabin_screen_distance() + amount)
		return
	if _cinema_video_locked():
		if not is_zero_approx(amount): _show_cinema_gesture_hint("Screen fixed · switch background to move")
		return
	if _scene_screen_pinned():
		if not is_zero_approx(amount): _show_cinema_gesture_hint(SCENE_SCREEN_PINNED)
		return
	if not photo_active and video and not is_zero_approx(amount): video.manual_portrait_pose()
	if not photo_active and portrait_screen.active:
		var world: Transform3D = video.global_transform * video.flat_pose
		var before := _surface_distance(video)
		var after := clampf(before + amount, video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y)
		if _cinema_scene_active() and _alpha_keep_background() and before > 0.001:
			# Keep an elevated auditorium cutout on the same sightline as it approaches.
			world.origin = _eye() + (world.origin - _eye()) * (after / before)
		else:
			world.origin -= world.basis.z.normalized() * (after - before)
		video.set_screen_distance(after)
		video.set_flat_world_pose(world)
		_capture_follow_screen(video, _head_pose())
		return
	if not photo_active and video.cinema.active(video):
		var before := _surface_distance(video)
		video.cinema.push(video, _eye(), amount)
		if grow: _grow_screen(before, _surface_distance(video))
		return
	if view_follow.enabled and _head_pose() == null: return
	var eye := _eye()
	var world: Transform3D = _viewer().global_transform * _viewer().flat_pose
	var offset: Vector3 = world.origin - eye
	if offset.is_zero_approx():
		return
	_viewer().set_screen_distance(offset.length() + amount)
	var pose := Transform3D(world.basis, eye + offset.normalized() * _viewer().screen_distance)
	_viewer().set_flat_world_pose(pose)
	if grow: _grow_screen(offset.length(), _viewer().screen_distance)
	_capture_follow_screen(_viewer(), _head_pose())
	if photo_active and photo.gallery.focus >= 0:
		photo.gallery.remember_focus_pose(photo.global_transform * photo.flat_pose)

## Explicit defaults are separate from the last viewing state written by gestures and sliders.
func _surface_distance(surface: Node3D) -> float:
	if surface == video and portrait_screen.active:
		var pose: Transform3D = video.portrait_world_pose()
		return (_eye() - pose.origin).dot(pose.basis.z.normalized())
	if surface == video and video.cinema.active(video): return video.cinema.distance(video, _eye())
	return (surface.global_transform * surface.flat_pose).origin.distance_to(_eye())

func _cinema_default(key: String = "default_cinema") -> Dictionary:
	var value: Variant = settings.get_value("screen", key, {})
	if not value is Dictionary: return {"enabled": false, "height": -0.5, "preset": ""}
	var height_value: Variant = value.get("height", -0.5)
	var height := float(height_value) if (height_value is float or height_value is int) and is_finite(float(height_value)) else -0.5
	var preset := str(value.get("preset", ""))
	if ScreenPresets.find(preset).is_empty(): preset = ""
	return {"enabled": value.get("enabled", false) == true, "height": clampf(height, -30, 30), "preset": preset}

func _apply_screen_preset(id: String) -> void:
	if _cinema_video_locked() or _cottage_picture_active(): return
	if photo_active or not video or video.local_uri.is_empty() or video.geometry != Geometry.Geometry.FLAT: return
	var preset: Dictionary = ScreenPresets.find(id)
	var head: Variant = _head_pose()
	if preset.is_empty() or not head is Transform3D: return
	_finish_flat_zoom()
	_set_cinema_mode(true)
	video.screen_preset = id
	video.set_screen_curve(0.0)
	video._apply_geometry()
	video.set_screen_distance(preset.distance)
	# A preset establishes a new seat; manual resizing afterwards retains the bottom anchor.
	video.cinema.height = -preset.size.y * preset.eye_level
	video.cinema.recenter(video, head)
	adjustment_grid.hide()
	_save_screen()

func _active_screen_preset() -> String:
	var preset: Dictionary = ScreenPresets.find(video.screen_preset)
	if preset.is_empty() or not video.cinema.active(video) or video.screen_curve != 0: return ""
	if not is_equal_approx(_surface_distance(video), float(preset.distance)): return ""
	if not is_equal_approx(video.cinema.eye_level(video, _eye()), float(preset.eye_level)): return ""
	return video.screen_preset

func _set_cinema_mode(enabled: bool) -> void:
	if _cinema_scene_active() or _cottage_picture_active() or _cabin_picture_active(): return
	if photo_active or not video or video.geometry != Geometry.Geometry.FLAT: return
	interface_move.cancel(); _grab.clear(); stick_controls.suspend()
	adjustment_grid.hide()
	var leaving: bool = video.cinema.enabled and not enabled
	# Cinema measures depth to the plane; its elevated centre is farther from the eyes.
	var distance: float = _surface_distance(video)
	if enabled and view_follow.enabled: _on_session_control("follow")
	interface_move.placements.erase(&"video"); view_follow.forget(&"video")
	video.cinema.configure(video, enabled, _head_pose())
	video.set_curve_modes_available(_curve_modes_available())
	video.set_screen_distance(clampf(distance, video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y))
	if leaving: _place_screen(true)

func _flat_video_is_default() -> bool:
	if not settings.has_section_key("screen", "default_view"): return false
	var distance: float = _surface_distance(video) if video.cinema.active(video) else video.screen_distance
	if not Vector2(distance, video.screen_scale).is_equal_approx(_flat_video_defaults()): return false
	var saved := _cinema_default()
	if video.cinema.enabled != saved.enabled: return false
	if video.screen_preset != saved.preset: return false
	return not saved.enabled or (video.cinema.bottom is Transform3D and is_equal_approx(video.cinema.bottom.origin.y - _eye().y, saved.height))

func _flat_video_defaults() -> Vector2:
	var value: Variant = settings.get_value("screen", "default_view", Vector2(video.SCREEN_DISTANCE, 1.0))
	if not value is Vector2 or not value.is_finite(): return Vector2(video.SCREEN_DISTANCE, 1.0)
	var preset := str(_cinema_default().preset)
	if not preset.is_empty(): value.y = video.screen_preset_scale(preset)
	return Vector2(clampf(value.x, video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y),
		clampf(value.y, video.SCALE_LIMITS.x, video.scale_limit))

func _restore_flat_video_settings() -> void:
	if bool(settings.get_value("screen", "push_grows", false)): video.scale_limit = ScreenGrowth.SCALE_LIMIT
	# Keep legacy viewing state until the user explicitly saves a default; never infer intent from it.
	var value := _flat_video_defaults()
	if not settings.has_section_key("screen", "default_view"):
		value = Vector2(float(settings.get_value("screen", "distance", video.SCREEN_DISTANCE)),
			float(settings.get_value("screen", "scale", 1.0)))
		if not value.is_finite(): value = Vector2(video.SCREEN_DISTANCE, 1.0)
	video.screen_distance = clampf(value.x, video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y)
	video.screen_scale = clampf(value.y, video.SCALE_LIMITS.x, video.scale_limit)
	var saved := _cinema_default("default_cinema" if settings.has_section_key("screen", "default_view") else "cinema")
	video.cinema.enabled = saved.enabled
	video.cinema.height = saved.height
	video.cinema.placed = false
	video.screen_preset = saved.preset

func _current_cinema_state() -> Dictionary:
	var height: float = video.cinema.bottom.origin.y - _eye().y if video.cinema.active(video) and video.cinema.bottom is Transform3D else video.cinema.height
	return {"enabled": video.cinema.enabled, "height": height, "preset": video.screen_preset}

## The viewer fixed the flat video in an imported scene: it keeps its place there and only resizes.
func _scene_screen_pinned() -> bool:
	return scene_import != null and scene_import.screen_pinned()

func _cinema_video_locked() -> bool:
	if portrait_screen.active and not photo_active: return false
	if _cottage_picture_active(): return false
	return not photo_active and (not _cinema_screen_saved.is_empty() or
		(CinemaFeature.enabled() and background != null and background.choice == "cinema"))

func _curve_modes_available() -> bool:
	return video != null and background != null and not photo_active and not portrait_screen.active \
		and video.geometry == Geometry.Geometry.FLAT and not video.cinema.enabled \
		and background.choice in ["belfast", "morning", "night", "custom", "dark"]

func _set_screen_preference(key: String, value: Variant) -> void:
	if portrait_screen.active: return
	# Last write boundary also covers a photo/context switch before screen restoration.
	if not _cinema_screen_saved.is_empty() or _cinema_video_locked(): return
	settings.set_value("screen", key, value)

func _remember_current_screen() -> void:
	if _cottage_picture_active(): return
	if portrait_screen.active:
		portrait_screen.remember(self)
		return
	if _cinema_video_locked(): return
	# A pinned screen's distance is the scene's, not one to bring to the next background.
	if not _scene_screen_pinned(): _set_screen_preference("distance", video.screen_distance)
	_set_screen_preference("scale", video.screen_scale)
	if video.geometry == Geometry.Geometry.FLAT:
		var cinema := _current_cinema_state()
		video.cinema.height = cinema.height
		_set_screen_preference("cinema", cinema)

func _save_flat_video_defaults(locked: bool = true) -> void:
	if portrait_screen.active or _cottage_picture_active(): return
	if _cinema_video_locked(): return
	if photo_active or not video or video.local_uri.is_empty() or video.geometry != Geometry.Geometry.FLAT: return
	var value := Vector2(_surface_distance(video) if video.cinema.active(video) else video.screen_distance, video.screen_scale)
	if not value.is_finite() or value.x < video.DISTANCE_LIMITS.x - 0.0001 or value.x > video.DISTANCE_LIMITS.y + 0.0001: return
	value.x = clampf(value.x, video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y)
	var previous := {}
	for key in ["default_view", "default_cinema", "distance", "scale", "cinema"]:
		if settings.has_section_key("screen", key): previous[key] = settings.get_value("screen", key)
	var cinema := _current_cinema_state()
	if locked:
		_set_screen_preference("default_view", value)
		_set_screen_preference("default_cinema", cinema)
	else:
		for key in ["default_view", "default_cinema"]:
			if settings.has_section_key("screen", key): settings.erase_section_key("screen", key)
	# Switching back to automatic must survive restart without resurrecting the old lock.
	_set_screen_preference("distance", value.x)
	_set_screen_preference("scale", value.y)
	_set_screen_preference("cinema", cinema)
	var error := settings.save(settings_path)
	if error != OK:
		for key in ["default_view", "default_cinema", "distance", "scale", "cinema"]:
			if previous.has(key): _set_screen_preference(key, previous[key])
			elif settings.has_section_key("screen", key): settings.erase_section_key("screen", key)
		Log.record("screen_default_save_failed", {"error": error})
	else: video.cinema.height = cinema.height

func _save_screen() -> void:
	if _free_picture_active():
		_save_background_preferences()
		return
	if _cottage_picture_active():
		_sync_cinema_screen()
		if _cottage_screen.flush(settings, settings_path, true): _log_attic_screen("saved")
		return
	if portrait_screen.active and not photo_active:
		portrait_screen.remember(self)
		settings.save(settings_path)
		return
	if _cinema_video_locked(): return
	if photo_active:
		_save_photo_adjustments()
		return
	_remember_current_screen()
	_set_screen_preference("curve_degrees", video.screen_curve)
	_set_screen_preference("curve_mode", video.screen_curve_mode)
	settings.save(settings_path)

func _zoom_video(amount: float, hand: String = "right_hand") -> void:
	if not is_zero_approx(amount) and screen_edit_lock.deny(hand, "zoom"):
		_stick_diagnostic_routes[hand] = "blocked.screen_locked"
		return
	if _free_picture_active():
		_change_free_picture(_free_screen.pose.origin, _free_screen.factor * exp(amount))
		_flat_zoom_hand = hand
		return
	if _cabin_picture_active():
		_set_cinema_picture_size(_cinema_picture_size() * exp(amount))
		_flat_zoom_hand = hand
		return
	if _cinema_video_locked() and video.geometry == Geometry.Geometry.FLAT:
		if not is_zero_approx(amount): _show_cinema_gesture_hint("Drag screen corners to resize")
		_stick_diagnostic_routes[hand] = "blocked.fixed_cinema_screen"
		return
	if video.geometry == Geometry.Geometry.FLAT:
		video.set_screen_scale(video.screen_scale * exp(amount))
		_set_screen_preference("scale", video.screen_scale)
		_flat_zoom_hand = hand
		_grid_stick_hand = hand
	else:
		video.zoom_view(amount)
		_immersive_zoom_pending = true
		_show_immersive_adjustment("view_zoom")

## The captured picture's own grip owns horizontal resizing; menu-only grabs keep their input.
func _resize_gripped_media(stick: Vector2, delta: float) -> bool:
	var surface := _viewer()
	if not surface or screen_edit_lock.locked(): return false
	var gallery_overview: bool = photo_active and photo.gallery.overview()
	if surface.geometry != Geometry.Geometry.FLAT and not gallery_overview: return false
	var capture := interface_move.capture
	if (photo_active and photo.inspect) or (not photo_active and (_cinema_video_locked() or _scene_screen_pinned()) and not capture.has("cabin_distance") and not _free_picture_active()): return false
	if capture.is_empty() or capture.input != "grip_click" or not capture.get("depth_ready", false): return false
	if not stick.is_finite() or not is_finite(delta) or delta <= 0.0 or absf(stick.x) <= 0.2 or absf(stick.x) <= absf(stick.y): return false
	if _move_pose(capture.hand) == null or controller_bindings.down[capture.hand].has("trigger_click"): return false
	for target in capture.targets:
		if gallery_overview:
			if target.node != photo.gallery or target.kind != "gallery": continue
		elif target.node != surface or target.kind not in ["screen", "cabin_screen"]: continue
		var before: Transform3D = surface.global_transform * surface.flat_pose
		var amount := signf(stick.x) * (absf(stick.x) - 0.2) / 0.8 * ZOOM_SPEED * InterfaceMove.far_size_gain(_held_distance()) * minf(delta, 0.1)
		if is_zero_approx(amount): return false
		if photo_active: _zoom_photo(amount, capture.hand)
		else: _zoom_video(amount, capture.hand)
		# Upright screens resize about their bottom edge. Keep the grip's original
		# movement baseline in step so its next update cannot undo that placement.
		if target.get("cinema", false) or target.has("scene_orbit"): target.pose.origin += (surface.global_transform * surface.flat_pose).origin - before.origin
		capture.moved = true
		return true
	return false

## A gripped browser window scales uniformly; its webpage layout does not reflow.
func _resize_gripped_browser(stick: Vector2, delta: float) -> bool:
	var capture := interface_move.capture
	if capture.is_empty() or capture.input != "grip_click" or not capture.get("depth_ready", false): return false
	if not stick.is_finite() or not is_finite(delta) or delta <= 0.0 or absf(stick.x) <= 0.2 or absf(stick.x) <= absf(stick.y): return false
	if controller_bindings.down[capture.hand].has("trigger_click"): return false
	if not recent_menu or not recent_menu.web_browser.active(): return false
	for target in capture.targets:
		if not is_instance_valid(target.node) or not recent_menu.web_browser.windows.values().has(target.node): continue
		if not target.node.grip_zoom(stick.x, delta, target): return false
		capture.moved = true
		return true
	return false

func _finish_flat_zoom() -> void:
	if _flat_zoom_hand.is_empty(): return
	# Commit the last scaled video's value, even if another media is now displayed.
	_remember_current_screen()
	settings.save(settings_path); _flat_zoom_hand = ""

func _zoom_photo(amount: float, hand: String) -> void:
	photo.zoom_picture(amount)
	_grid_stick_hand = hand

# --- Vertical strip and wrap-around (photo.wrap, comic_wrap.gd) ---

var _wrap_stick_free := false

func _release_wrap(hand: String) -> void:
	var ray: Variant = _ray(hand)
	var ended: Dictionary = photo.wrap.release(hand)
	if not ended.has("side") or _active_menu(): return
	if ray != null and photo.wrap.retry_at(ray[0], ray[1]): return
	if int(ended.side) == 0: _show_player_menu(); return
	var direction: int = photo.wrap.side_direction(int(ended.side))
	Log.record("photo_tap_turn", {"hand":hand, "side":ended.side, "direction":direction, "accepted":photo.navigate(direction)})

## Everything that opens in front of the comic has to be seen and reached there: the picture bar and its panels
## are brought inside the arc, and behind anything larger the comic waits unseen.
func _sync_wrap() -> void:
	var menu := _active_menu()
	photo.wrap.covered = menu != null and (menu != photo_menu or (_library_is_attached() and recent_menu.visible))
	photo.wrap.over_scene = _in_model_scene()
	photo.wrap.focused = _input_focused() and not _background_app_paused and _head_tracked()
	if menu != null or not photo.wrap.focused: _wrap_stick_free = false
	if menu != null and not photo.wrap.menu_open: photo.wrap.stop() # the pages do not run on behind it
	photo.wrap.menu_open = menu != null
	if menu == photo_menu: _bring_menu_inside(photo_menu, float(photo.wrap.view().distance))
	if photo.wrap.adjusting and (menu != photo_menu or photo_menu._adjustment != "comic_wrap"): photo.wrap.finish_adjusting()
	for hand in ["left_hand", "right_hand"]:
		var ray: Variant = _ray(hand)
		var free: bool = ray != null and (menu == null or (menu == photo_menu and photo.wrap.adjusting \
			and (photo.wrap.capture.get("hand", "") == hand or menu.ray_hit(ray[0], ray[1]).is_empty())))
		photo.wrap.update_pointer(hand, ray[0] if ray != null else Vector3.ZERO, ray[1] if ray != null else Vector3.ZERO, free)

func _bring_menu_inside(menu: Node3D, radius: float) -> void:
	var head: Variant = _head_pose()
	if head == null or not interface_move.capture.is_empty() or menu.get_meta("space_locked", false) or not menu.is_inside_tree(): return
	var bounds: Rect2 = menu.panel_bounds()
	var furthest := 0.0
	for corner in 4:
		var at := bounds.position + bounds.size * Vector2(corner & 1, corner >> 1)
		furthest = maxf(furthest, (menu.global_transform * Vector3(at.x, at.y, 0)).distance_to(photo.wrap.anchor.origin))
	if furthest <= radius - 0.08: return
	# Nearer and smaller by as much: it looks as large as before.
	var share := (radius - 0.12) / furthest
	var pose := menu.global_transform
	menu.global_transform = Transform3D(pose.basis * share, head.origin + (pose.origin - head.origin) * share)
	view_follow.capture(_menu_key(menu), head, menu.global_transform)

## The right stick moves the pages. What is left of it goes on to the other actions, which must not zoom or turn as well.
func _slide_wrap(stick: Vector2) -> Vector2:
	if stick.length() < 0.2: _wrap_stick_free = true
	photo.wrap.stick(stick if _wrap_stick_free else Vector2.ZERO)
	var across := ["stick_left", "stick_right"] if photo.wrap.strip() else ["stick_up", "stick_down"]
	if across.all(func(input): return controller_bindings.resolve("right_hand", input, _controller_context()) in ["", "photo_zoom_in", "photo_zoom_out", "photo_next", "photo_previous"]):
		return Vector2.ZERO
	return Vector2(stick.x, 0) if photo.wrap.strip() else Vector2(0, stick.y)

func _wrap_desktop_input(event: InputEventMouse) -> void:
	var origin: Vector3 = photo.view_camera.project_ray_origin(event.position)
	var direction: Vector3 = photo.view_camera.project_ray_normal(event.position)
	if event is InputEventMouseMotion: photo.wrap.update_pointer("desktop", origin, direction)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed: photo.wrap.press("desktop", origin, direction)
		else:
			var ended: Dictionary = photo.wrap.release("desktop")
			if not ended.has("side") or photo.wrap.retry_at(origin, direction): return
			if int(ended.side) == 0: _show_player_menu()
			else: photo.navigate(photo.wrap.side_direction(int(ended.side)))
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		photo.wrap.wheel(-1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0)

func _adjust_wrap(operation: String) -> void:
	if not photo.gallery.wrapping(): return
	match operation:
		"start": photo.wrap.start_adjusting()
		"done": photo.wrap.finish_adjusting()
		"cancel": photo.wrap.finish_adjusting(false)
		"recenter": photo.wrap.recenter()
		"defaults": photo.wrap.restore_defaults()
		"height", "width": photo.wrap.set_fit(operation)
		"scroll", "paged": photo.wrap.set_paged(operation == "paged")
		_: if operation.begins_with("preset_"): photo.wrap.set_preset(float(operation.trim_prefix("preset_")))
	photo.changed.emit()
	_save_photo_adjustments()

## Right stick press: the picture back at its natural size and distance (the curve stays). It stays
## where it is: only the menu's recenter button brings the screen in front of the head again.
func _reset_picture() -> void:
	if screen_edit_lock.deny("", "reset"): return
	if _free_picture_active():
		_reset_free_screen()
		return
	if _cabin_picture_active():
		_reset_cabin_screen()
		return
	if _cottage_picture_active():
		_on_setting_changed("cottage_reset", true)
		return
	if photo_active and photo.gallery.wrapping():
		photo.wrap.set_scale_factor(1.0); photo.changed.emit(); return
	immersive_sticks.clear_feedback()
	if _cinema_video_locked() and video.geometry != Geometry.Geometry.FLAT:
		video.reset_view(); return
	if _cinema_video_locked(): return
	if _scene_screen_pinned():
		video.set_screen_scale(1.0); return
	_viewer().reset_view()
	_viewer().set_screen_scale(1.0)
	var offset: Vector3 = (_viewer().global_transform * _viewer().flat_pose).origin - _eye()
	var distance: float = photo.DEFAULT_DISTANCE if photo_active else video.SCREEN_DISTANCE
	if _viewer().geometry == Geometry.Geometry.FLAT and not offset.is_zero_approx():
		_push_screen(distance - _surface_distance(_viewer()), false)
	_viewer().set_screen_distance(distance)
	_save_screen()

## The trigger as the bindings hold it: cleared by every release and cancel, whichever route takes it.
func _trigger_held(hand: String) -> bool:
	return controller_bindings.down.get(hand, {}).has("trigger_click")

## The same for whatever points: a pinch, by hand or by eye, is no controller button.
func _press_held(hand: String) -> bool:
	return _trigger_held(hand) or (hand_pointers.has(hand) and hand_pointers[hand].down)

func _update_menu_pointer(hand: String, pressed: bool = false) -> bool:
	var menu := _hand_menu(hand)
	# Playback controls forward both hands to their attached library. Clearing the
	# child between those updates discards the other hand's dwell and hover state.
	var attached_library: bool = menu is PlayerMenu and is_instance_valid(recent_menu) and recent_menu.visible and recent_menu.get_parent() == menu
	for previous in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, model_viewer_bar]:
		if is_instance_valid(previous) and previous != menu and not (attached_library and previous == recent_menu):
			# Hidden and already cleared: update_pointer() has not run since, or it would hold a hover.
			if previous.visible or not previous._hover.is_empty(): previous.clear_pointer_visuals()
	if not menu or hand not in ["left_hand", "right_hand"]:
		return false
	var ray: Variant = _ray(hand)
	var page := _keyboard_page()
	# One dot for each hand: the keyboard or the page under it, whichever the ray is not on, shows none.
	if page: (page if menu == ChineseInput.popup else ChineseInput.popup).update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
	_aim_menu(menu, hand)
	if attached_library: _aim_menu(recent_menu, hand)
	menu.idle_dot = true
	menu.pointer_held = _trigger_held
	menu.press_held = _press_held
	if attached_library: recent_menu.press_held = _press_held
	var tracked := ray != null
	var origin: Vector3 = ray[0] if tracked else Vector3.ZERO
	var direction: Vector3 = ray[1] if tracked else Vector3.ZERO
	if menu == model_viewer_bar and model_viewer.editing_drag(hand):
		menu.update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
		return true
	if not pressed and (_grab.has("rotate") or _screen_rotation_hit(ray, hand) or screen_edit_lock.hit(ray, hand)):
		menu.update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
		return true
	if not pressed and capture_overlay and capture_overlay.visible and not menu.has_pointer_capture() and tracked \
		and not capture_overlay.pointer_hit(origin, direction).is_empty():
		menu.update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
		return true
	if pressed:
		_menu_touched_ms = Time.get_ticks_msec(); _menu_worked = true
		var handled: bool = menu.press_pointer(hand, origin, direction, tracked)
		if menu != player_menu or photo_active or not player_menu.allows_playback_sticks():
			stick_controls.suspend()
		return handled
	if not interface_move.capture.is_empty():
		# Clear normal hover and child-browser rays, then draw only the owning grip's anchor.
		menu.update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
		if hand == interface_move.capture.hand:
			menu.update_move_pointer(hand, origin, interface_move.capture.anchor, tracked)
		return true
	# The floating PC keyboard draws the beam, but the stream owns the picture behind it.
	if tracked and pc_desktop and pc_desktop.active and menu == ChineseInput.popup and menu.key_layout:
		var screen: Node3D = pc_desktop.screen
		var uv: Vector2 = screen.hit(ray)
		menu.miss_points[hand] = screen.to_global(screen.position_at(uv)) if uv.is_finite() else null
	else:
		menu.miss_points[hand] = _media_move_anchor(_viewer(), ray) if tracked else null
	menu.update_pointer(hand, origin, direction, tracked)
	return true

func _on_pip_zoom_changed(slot: int, zoom: float) -> void:
	settings.set_value("pip", "zoom_%d" % slot, zoom)
	settings.save(settings_path)

func _pip_pointer_press(action: String, hand: String) -> bool:
	if hand_lock.blocked(hand): return false
	if is_instance_valid(airplay_session) and airplay_session.press(hand, action): stick_controls.suspend(); return true
	if photo_active or not video or not video.get("pip") or not video.pip.active() or not _input_focused(): return false
	if not _grab.is_empty() or not interface_move.capture.is_empty(): return false
	if video.pip.capturing():
		video.pip.press(hand, action, _ray(hand), _pip_move_pose(hand), _head_pose(), _pip_hand_pointer(hand))
		stick_controls.suspend(); return true
	var menu := _active_menu()
	if _menu_captured(menu): return false
	var ray: Variant = _ray(hand)
	if action not in ["by_button", "menu_button"] and menu:
		if menu != player_menu or not player_menu.allows_pip_input(): return false
		if ray != null and not menu.ray_hit(ray[0], ray[1]).is_empty(): return false
	if video.pip.press(hand, action, ray, _pip_move_pose(hand), _head_pose(), _pip_hand_pointer(hand)):
		_video_control_tap.clear(); stick_controls.suspend(); return true
	return false

func _pip_hand_pointer(hand: String) -> bool:
	return hand_pointers.has(hand) and hand_pointers[hand].source == "hand"

func _pip_move_pose(hand: String) -> Variant:
	if not _pip_hand_pointer(hand) and not _gripless(hand): return _move_pose(hand)
	# Reuse the validated/stabilized ray for Meta aim, hand profiles and joint fallback.
	# No controller grip or optional joint stream is required in hand mode.
	var ray: Variant = _ray(hand)
	if ray == null or not ray[0].is_finite() or not ray[1].is_finite() or ray[1].length_squared() < 0.00001: return null
	var direction: Vector3 = ray[1].normalized()
	var up := Vector3.RIGHT if absf(direction.dot(Vector3.UP)) > 0.999 else Vector3.UP
	return Transform3D(Basis.looking_at(direction, up), ray[0])

func _update_pip_input() -> void:
	if is_instance_valid(airplay_session): airplay_session.update_input()
	if not video or not video.get("pip") or not video.pip.active(): return
	var rays := {}; var poses := {}
	var menu := _active_menu()
	video.pip.identify(player_menu.pip_controls.hovered_slots() if menu == player_menu and player_menu and not photo_active and _input_focused() else [])
	var enabled: bool = not photo_active and _input_focused() and _grab.is_empty() and interface_move.capture.is_empty() \
		and (menu == null or (menu == player_menu and player_menu.allows_pip_input()))
	if not enabled: video.pip.cancel_interaction()
	for hand in ["left_hand", "right_hand"]:
		var ray: Variant = _ray(hand) if enabled else null
		if menu and ray != null and not menu.ray_hit(ray[0], ray[1]).is_empty() and video.pip.resize.is_empty() and video.pip.movement.capture.is_empty(): ray = null
		rays[hand] = ray; poses[hand] = _pip_move_pose(hand) if enabled else null
	for window in video.pip.windows.values(): window.head_pointers = _head_rays
	video.pip.update_input(rays, poses, _head_pose(), Time.get_ticks_msec())

## The framed picture is taken wherever the ray points; B puts the frame away and does nothing else.
func _capture_frame_press(action: String) -> bool:
	if not capture_frame or not capture_frame.visible or action not in ["trigger_click", "by_button"]: return false
	if action == "by_button" or video.captures.screenshot(): capture_frame.close()
	return true

func _capture_pointer_press(hand: String) -> bool:
	if not capture_overlay or not capture_overlay.visible or not _input_focused(): return false
	var menu := _active_menu()
	if menu and menu.has_pointer_capture(): return false
	if not interface_move.capture.is_empty(): return false
	var ray: Variant = _ray(hand)
	if ray == null: return false
	if capture_overlay.pointer_hit(ray[0], ray[1]).is_empty(): return false
	capture_overlay.press_pointer(hand, ray[0], ray[1], true)
	return true

func _on_capture_saved(result: Dictionary) -> void:
	if not recent_menu or recent_menu.section != recent_menu.Section.LOCAL: return
	var directory := str(result.get("directory", ""))
	var path: String = recent_menu._local_path().trim_suffix("/")
	if directory.is_empty() or not (path.ends_with("/" + directory) or path.ends_with("/" + directory.get_base_dir())): return
	# File lists are snapshots. Refresh an already open destination after atomic publication.
	recent_menu._load_section()

const CONTROLS_HIDE_MS := int(ControllerFeedback.IDLE_SECONDS * 1000.0)
## A ray lying still on the bar holds it this long, then the usual idle time runs: 20 seconds
## in all, so a controller put down on the lap cannot keep the bar in front of the film.
const CONTROLS_HOLD_SECONDS := 20.0 - ControllerFeedback.IDLE_SECONDS
## Debug A/B only (perf_tune hold_controls): an idle bar stays up for steady-state device samples.
var _debug_hold_controls := false
var _menu_touched_ms := 0
## Matches the bar's own 250 ms refresh, which any refresh postpones. At 100 ms the two together
## rebuilt the player state 10-14 times a second during playback (3-5 ms each on Quest 2).
const PLAYER_VALUES_MS := 250
var _player_values_due := 0
var _bar_appearance_return := false

func _toggle_controls_lock() -> void:
	if not player_menu: return
	interface_move.cancel(); _grab.clear(); stick_controls.suspend()
	var locked: bool = player_menu.get_meta("space_locked", false)
	player_menu.set_meta("space_locked", not locked)
	if not locked:
		player_menu.set_meta("space_pose", player_menu.global_transform)
		player_menu.set_meta("space_head", _head_pose())
	else:
		var head: Variant = _head_pose()
		if head is Transform3D:
			interface_move.placements[_menu_key(player_menu)] = InterfaceMove.menu_head(head, view_follow.enabled).affine_inverse() * player_menu.global_transform
			view_follow.capture(_menu_key(player_menu), head, player_menu.global_transform)
	player_menu.refresh()

func _clear_controls_locks() -> void:
	for menu in [video_menu, photo_menu]:
		if menu:
			var changed: bool = menu.get_meta("space_locked", false)
			menu.set_meta("space_locked", false)
			if menu.has_meta("space_pose"): menu.remove_meta("space_pose")
			if menu.has_meta("space_head"): menu.remove_meta("space_head")
			if changed and menu.visible: menu.refresh()

func _set_bar_transparency(value: float) -> void:
	if not is_finite(value): return
	value = clampf(value, 0, 80)
	settings.set_value("ui", "bar_transparency", value)
	for menu in [video_menu, photo_menu]:
		if menu: menu.set_bar_transparency(value)

func _open_bar_appearance() -> void:
	_bar_appearance_return = true
	if recent_menu: recent_menu.dismiss()
	_show_player_menu()
	player_menu.show_bar_appearance()

func _finish_bar_appearance() -> void:
	settings.save(settings_path)
	if not _bar_appearance_return: return
	_bar_appearance_return = false
	_show_full_library()
	recent_menu.section = recent_menu.Section.SETTINGS
	recent_menu.tab = recent_menu.DISPLAY_TAB
	recent_menu.reveal_display_interface()

func _viewer() -> Node3D:
	return photo if photo_active and photo else video

## [from] is a book on its way back from the system window, see quest_hybrid.gd.
func _open_book(uri: String, title: String, from: Dictionary = {}) -> void:
	_late.need("book")
	if video_directory: video_directory.cancel()
	_cancel_video_queue_wait()
	if photo_active and photo: photo.close_image()
	photo_active = false
	if video: video.close_video()
	player_menu = video_menu
	if player_menu: player_menu.dismiss()
	if recent_menu: recent_menu.dismiss()
	_grab = {}
	stick_controls.suspend()
	book.platform = platform_plugin
	if recent_menu is LibraryMenu and recent_menu.collections.selected_entry.get("uri") == uri:
		book.origin = recent_menu.collections.selected_location.duplicate(true)
	else: book.origin = MediaLocation.infer(uri)
	if not book.open(uri, title, from): _on_book_closed()

## Puts the book away for something else that is opening, without bringing the library up.
func _close_book_quietly() -> void:
	_book_reopening = true; book.close_book(); _book_reopening = false

func _on_book_closed() -> void:
	_book_trigger.clear()
	if not _book_reopening:
		if recent_menu is LibraryMenu:
			recent_menu.set_compact(false,true)
			recent_menu._playback_context.clear()
		_show_recent_menu()

## Wand buttons while a book is open and no other menu is up. Empty when the press is not the book's.
func _book_button(action: String, hand: String, first: bool) -> String:
	var menu := _active_menu()
	if menu and menu != book.bar: return ""
	match action:
		"trigger_click":
			if not first: return "ignored.duplicate_press"
			if menu == book.bar and _update_menu_pointer(hand, true): return "routed.book_bar"
			if book.failed(): book.close_book(); return "routed.book_close"
			# The trigger works the pages where the wand meets the book; anywhere else it calls the ring, or puts it away.
			# The wand may be in the other hand: ask where this hand's own ray is.
			if not (book.pointing if hand == _book_hand else _book_points(hand)):
				# The ring opens where this hand points, even when the wand was last in the other hand.
				var own: Variant = _ray(hand)
				if hand != _book_hand and own != null and not book.bar.visible:
					_book_hand = hand; book.wand.aim(own[0], own[1])
				if book.bar.visible: book.bar.back()
				else: book.bar.open()
				return "routed.book_bar"
			# On the book, past the ring's runes: the ring makes way and the wand takes the page.
			if book.bar.visible: book.bar.dismiss()
			_book_trigger[hand] = true
			return "routed.book_wand"
		"ax_button":
			# Turned off, the buttons still belong to the book: nothing else answers them while it is open.
			if first and book.turns.buttons: book.turn(1 if hand == "right_hand" else -1)
			return "routed.book_turn"
		"grip_click":
			# A grip on the tome carries it, as panels and screens are carried; elsewhere the grip is not the book's.
			if not first: return "ignored.duplicate_press"
			return _begin_book_move(hand)
		"by_button":
			if first and book.failed(): book.close_book(); return "routed.book_close"
			if first:
				if book.bar.visible: book.bar.back()
				else: book.bar.open()
			return "routed.book_bar"
	return ""

## The floor the tome must stay above: the attic's own, an imported room's under the viewer's eyes,
## or the real floor under the play space.
func _book_floor() -> Variant:
	if christmas_cabin and christmas_cabin.visible: return christmas_cabin.global_position.y
	if cottage and cottage.visible and cottage.aligned: return cottage.room.global_transform.origin.y
	var head: Variant = _head_pose()
	if scene_import and scene_import.movable() and head is Transform3D: return head.origin.y - scene_import.eye_height()
	if xr_origin == null: return null
	return xr_origin.global_position.y - XrFloor.offset() * XRServer.world_scale

## Whether this hand's ray meets the book or passes just beside it (as the wand's [member BookReader.pointing]).
func _book_points(hand: String) -> bool:
	var ray: Variant = _ray(hand)
	return ray != null and not book.model.hit(ray[0], ray[1], 1.35).is_empty()

## Takes hold of the tome under this hand's ray. Empty when the ray is not on it.
func _begin_book_move(hand: String) -> String:
	if not book.movable() or not interface_move.capture.is_empty(): return ""
	var ray: Variant = _ray(hand)
	# A panel or the ring in front of the book takes the grip itself.
	if ray != null and book.bar.visible and (book.bar.listing() or not book.bar.pointer_hit(ray[0], ray[1]).is_empty()): return ""
	var pose: Variant = _move_pose(hand)
	var head: Variant = _head_pose()
	if ray == null or pose == null or head == null: return ""
	var hit: Dictionary = book.model.hit(ray[0], ray[1])
	if hit.is_empty(): return ""
	if not interface_move.begin(hand, "grip_click", pose, [_book_move_target()], hit.point, head): return ""
	stick_controls.suspend()
	return "handled.book_move"

## Takes hold of the tome by the dot under it, for a pointer with no grip (_gripless).
func _begin_book_dot_move(hand: String) -> String:
	var pose: Variant = _ray_move_pose(hand)
	var head: Variant = _head_pose()
	if pose == null or head == null: return "blocked.no_move_or_head_pose"
	if not interface_move.begin(hand, "trigger_click", pose, [_book_move_target()], book.to_global(eye_move_handle.local), head): return "blocked.book_move"
	interface_move.capture["eye_handle"] = true
	# A page the other hand was turning is let go: its release is not dispatched during a move.
	_book_trigger.clear()
	stick_controls.suspend()
	return "handled.book_move"

## The tome as the grip carries it: swung about gravity as photos are, since shortest-arc transport
## banks it a little more on every sideways carry until it hangs askew or upside down.
func _book_move_target() -> Dictionary:
	return {"node": book, "kind": "book", "pose": book.global_transform, "key": "book", "distance_limits": BOOK_MOVE_LIMITS, "upright_facing": true}

func _book_tick(delta: float) -> void:
	# Pages turn by themselves only while the reader is there and looking at the book.
	var other_menu := _active_menu()
	book.held = not _input_focused() or (other_menu != null and other_menu != book.bar) or (music_menu != null and music_menu.visible)
	if OS.is_debug_build() and not _book_probe.is_empty():
		if Time.get_ticks_msec() > int(_book_probe.until): _book_probe = {}; book.aim(null, null, false, delta, false); return
		var head: Variant = _head_pose()
		var eye: Transform3D = head if head is Transform3D else Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0))
		var start: Vector3 = eye * Vector3(0.2, -0.2, -0.42)
		var size: Vector2 = book.model.page_size
		var spot: Vector3 = book.model.to_global(Vector3(_book_probe.aim.x * size.x, _book_probe.aim.y * size.y, 0))
		book.aim(start, (spot - start).normalized(), bool(_book_probe.press), delta, true); return
	# Carried by its dot: the hand's sweep moves the tome and turns no page.
	if interface_move.capture.get("eye_handle", false):
		book.aim(null, null, false, delta, false); return
	# The hand holding a page keeps it; otherwise the hand pointing at the book, the right one first.
	var hand := "left_hand" if _book_trigger.get("left_hand", false) and not _book_trigger.get("right_hand", false) else "right_hand"
	if not _book_trigger.get(hand, false) and not _book_points("right_hand") and _book_points("left_hand"): hand = "left_hand"
	var ray: Variant = _ray(hand)
	if ray == null: hand = "left_hand" if hand == "right_hand" else "right_hand"; ray = _ray(hand)
	_book_hand = hand
	if ray == null or not _input_focused():
		book.aim(null, null, false, delta, false); return
	var menu := _active_menu()
	# The wand points along the controller's ray, the same line the ring's laser takes, so what the
	# wand is on and what the laser is on never disagree. A bare hand points along its pinch ray and
	# holds no wand; pinching a page lifts it.
	var bare: bool = hand_pointers.has(hand) and hand_pointers[hand].source == "hand" and _book_debug_ray.is_empty()
	var wand: Variant = ray
	# The wand works the book only where no menu, including the book's own, is under it.
	var free: bool = menu == null or (menu == book.bar and not book.bar.listing() and book.bar.pointer_hit(wand[0], wand[1]).is_empty())
	book.aim(wand[0], wand[1], free and _book_trigger.get(hand, false), delta, free, bare, bool(_head_rays.get(hand, false)))

func _book_debug_ray_now() -> Variant:
	if Time.get_ticks_msec() > int(_book_debug_ray.until) or not book.active: _book_debug_ray = {}; return null
	var head: Variant = _head_pose()
	var eye: Transform3D = head if head is Transform3D else Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0))
	var start: Vector3 = eye * Vector3(0.18, -0.28, -0.3)
	var at: Vector2 = _book_debug_ray.at
	var spot: Vector3
	if str(_book_debug_ray.on) == "bar": spot = book.bar.to_global(Vector3(at.x, at.y, 0))
	# Fixed in view (metres across and up, 4 m ahead): a carried book does not drag its own aim along.
	elif str(_book_debug_ray.on) == "view": spot = eye * Vector3(at.x, at.y, -4.0)
	else: spot = book.model.to_global(Vector3(at.x * book.model.page_size.x, at.y * book.model.page_size.y, 0))
	return [start, (spot - start).normalized()]

func _book_waving() -> bool:
	# With the eyes pointing the hands rest in the lap: a turn of the head moves them across the
	# view just as a sweeping palm does, and pages turned by themselves.
	return book != null and book.active and book.turns.get("palm", false) and _active_menu() == null and _input_focused() and not gaze_pinch.owns_hands()

## Palm waves over the open book; true when one turned a page (the hands' other input waits a frame).
func _book_waves(inputs: Dictionary, delta: float) -> bool:
	var head := xr_camera.global_transform if xr_camera else Transform3D.IDENTITY
	# A pinch in progress is carrying a page, not waving.
	var busy: bool = not _book_trigger.is_empty() or inputs.values().any(func(input): return input.get("down", false))
	var waves: Array = book_swipe.update(inputs, _book_waving(), busy, head, XRServer.world_scale, delta)
	for detail in book_swipe.diagnostics: Log.record("book_wave", detail)
	book_swipe.diagnostics.clear()
	if waves.is_empty(): return false
	book.turn(int(waves[0].direction))
	return true

func _on_book_felt(strength: float) -> void:
	var controller := left_controller if _book_hand == "left_hand" else right_controller
	if controller is XRController3D: controller.trigger_haptic_pulse("haptic", 0.0, strength, 0.03, 0.0)

func _book_sticks(left: Vector2, right: Vector2) -> String:
	var push := right.x if absf(right.x) > absf(left.x) else left.x
	if absf(push) < 0.3: _book_stick_ready = true
	elif absf(push) > 0.65 and _book_stick_ready:
		_book_stick_ready = false
		if book.turns.stick: book.turn(1 if push > 0 else -1)
	stick_controls.suspend()
	return "routed.book_turn"

func _prepare_cast_switch() -> void:
	if recent_menu:
		# Dropping only the Godot dictionary leaves the retained Gecko document pinned.
		# Release its pause lease before hibernating, just as a library replacement does.
		recent_menu.web_browser.playback_selected("")
		recent_menu.web_browser.close(true)
	_clear_controls_locks()
	_grab.clear(); interface_move.cancel(); stick_controls.suspend()
	photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel()

func _poll_external_video() -> void:
	if _vr_passthrough_active(): return
	if not video or not recent_menu or not _input_focused() or Time.get_ticks_msec() < _external_video_poll_ms: return
	_external_video_poll_ms = Time.get_ticks_msec() + 200
	if not video.PlatformMethods.supports(video.platform, "external_playback_poll"): return
	# Wait for an active dialog, never for the user to unlock the favorites list.
	if recent_menu.visible and recent_menu.collections.active(): return
	if recent_menu.text_entry_active() or recent_menu.has_pointer_capture() or (player_menu and player_menu.has_pointer_capture()): return
	if not interface_move.capture.is_empty() or not _grab.is_empty(): return
	if (puzzle_game and puzzle_game.active) or recent_menu.voice_manager.opened or not recent_menu.file_actions.modal.is_empty(): return
	var request: Variant = JSON.parse_string(video.platform.external_playback_poll())
	if request is Dictionary:
		for refused in request.get("refused", []): Log.record("external_video_refused", refused)
	if not request is Dictionary or str(request.get("uri", "")).is_empty(): return
	cast_session.local_selection()
	if video_directory: video_directory.cancel()
	_cancel_video_queue_wait()
	video_queue_pages.cancel(); video_queue_pages.context = {}; video_queue.clear()
	_prepare_cast_switch()
	if book and book.active: _close_book_quietly()
	photo.close_image(); photo_active = false; player_menu = video_menu
	recent_menu.dismiss(); video_menu.dismiss(); recent_menu.web_browser.close(true)
	_external_video_uri = str(request.uri)
	video.cast_token = 0; video.cast_navigation = {}
	video.loop_enabled = false; video.requested_play = true
	video.open_local(_external_video_uri, str(request.get("title", "Video")), int(request.get("start_ms", 0)),
		true, false, "", {"external_temporary": bool(request.get("temporary", true)), "external_scheme": str(request.get("source_scheme", ""))})
	if not _external_video_uri.is_empty(): _show_player_menu()
	Log.record("external_video_open", {"temporary": bool(request.get("temporary", true)),
		"source_scheme": request.get("source_scheme", ""), "loopback": request.get("loopback", false),
		"action": request.get("action", ""),
		"reuse_last_mode": video.reuse_last_mode, "last_mode": video.last_mode.duplicate(),
		"mode_lock": video.mode_lock.duplicate()})

func _on_library_chosen(uri: String, title: String, retained_photo: Dictionary = {}) -> void:
	_external_video_uri = ""
	_camera_clips = []
	if recent_menu is LibraryMenu:
		var guides: Dictionary = recent_menu.sample_guides(uri)
		if video_menu is PlayerMenu: video_menu.sample_guides = guides
		if photo_menu is PhotoMenu: photo_menu.sample_guides = guides
		if photo: photo.sample_guides = guides
	var keep_browser: bool = recent_menu != null and recent_menu.web_browser.active() and recent_menu.collections.selected_entry.get("uri", "") == uri and recent_menu.collections.selected_entry.get("web_handoff", false) and recent_menu.collections.selected_entry.get("keep_browser", false)
	if recent_menu:
		var selected: Dictionary = recent_menu.collections.selected_entry
		recent_menu.web_browser.playback_selected(uri, selected.get("uri", "") == uri and selected.get("web_handoff", false))
	# A PDF chosen among the books is read in the book; elsewhere it opens as pages to browse.
	# So is one kept as a book in the history or the favourites, whatever filter is showing.
	var chosen_book: bool = recent_menu is LibraryMenu and str(recent_menu.collections.selected_entry.get("uri", "")) == uri and str(recent_menu.collections.selected_entry.get("kind", "")) == "book"
	if recent_menu is LibraryMenu and (recent_menu.media_filter == recent_menu.BOOK_FILTER or chosen_book) and preload("res://scripts/pdf_pages.gd").named(uri, title):
		_open_book(uri, title); return
	if preload("res://scripts/archive_panel.gd").named(uri, title):
		recent_menu.show(); recent_menu.archives.open({"uri":uri,"title":title}); return
	if BookFiles.named(uri, title) and BookFiles.offered():
		_open_book(uri, title); return
	if book and book.active: _close_book_quietly()
	cast_session.local_selection()
	if video_directory: video_directory.cancel()
	if puzzle_game and puzzle_game.active:
		puzzle_game.finish()
		if puzzle_game.active: return
	_cancel_video_queue_wait()
	var controls_pose: Variant = recent_menu.get_parent().global_transform if _library_is_attached() else null
	var controls_depth := _playback_menu_depth_mode()
	var controls_cinema := _cinema_scene_active()
	if recent_menu is LibraryMenu: recent_menu.playback_expanded = false
	var location: Dictionary = recent_menu.collections.selected_location.duplicate(true)
	if location.is_empty() or not retained_photo.is_empty(): location = MediaLocation.infer(uri)
	if title.get_extension().to_lower() == "strm": Privacy.sources[uri] = false
	video.source_location = location; photo.source_location = location
	var is_comic := preload("res://scripts/pdf_pages.gd").container_page(uri)
	var is_photo: bool = is_comic or ImageInfo.is_image(uri, title) or recent_menu.is_image_uri(uri)
	var directory_context: Dictionary = recent_menu.photo_directory_context() if is_photo and not is_comic and retained_photo.is_empty() else {}
	if is_photo and retained_photo.is_empty() and recent_menu._playback_context.get("uri", "") == uri:
		directory_context = recent_menu._playback_context.get("photo_directory", {}).duplicate(true)
	video_queue_pages.platform = video.platform
	if is_comic: video_queue_pages.cancel(); video_queue_pages.context = {}
	else: video_queue_pages.capture(recent_menu, uri)
	if not keep_browser: recent_menu.dismiss()
	if player_menu: player_menu.dismiss()
	_grab = {}
	stick_controls.suspend()
	if is_photo:
		video.close_video()
		photo_active = true
		player_menu = photo_menu
		_photo_open_hide_controls = not (controls_pose is Transform3D) and hand_pointers.values().any(func(pointer): return pointer.source == "hand")
		var image_queue: Array[Dictionary] = []
		if is_comic: image_queue.assign(recent_menu.archives.image_queue())
		elif recent_menu.section == recent_menu.Section.RECENT or not retained_photo.is_empty(): image_queue.append({"uri": uri, "title": title, "kind": "image"})
		else: image_queue.assign(recent_menu.image_queue())
		if not retained_photo.is_empty():
			if photo.archive_mode: photo.close_image()
			photo.set_layout_mode(0)
		photo.open_image(uri, title, image_queue, location, retained_photo, recent_menu.archives.history_entry() if is_comic else {})
		if is_comic:
			photo.archive_origin = str(recent_menu.archives.target.get("uri", ""))
			photo.archive_browser_session = recent_menu.archives.browsing
		photo.start_directory(directory_context)
		_show_player_menu()
	else:
		_photo_open_hide_controls = false
		photo.close_image()
		photo_active = false
		player_menu = video_menu
		video_queue.clear()
		video_queue.assign(recent_menu.video_queue())
		_reset_video_shuffle()
		var metadata: Dictionary = recent_menu.server_browser.selection.duplicate(true) if uri.begins_with("medialib://") else {}
		if not uri.begins_with("medialib://"):
			for row in recent_menu.rows:
				if str(row.get("uri", "")) == uri: metadata = row.duplicate(true); break
			var selected: Dictionary = recent_menu.collections.selected_entry
			if selected.get("uri", "") == uri and selected.get("web_handoff", false): metadata = selected.duplicate(true)
		recent_menu.server_browser.selection = {}
		if metadata.get("uri", "") != uri: metadata = {}
		metadata.location = location
		var browser_return: bool = metadata.get("web_handoff", false) and recent_menu.web_browser.has_playback_return(uri)
		if browser_return: recent_menu.web_browser.playback_return.opening = true
		video.loop_enabled = playback_mode == "repeat_one"
		# Queue browser teardown before the source worker starts another decoder.
		# Visible peer windows are explicitly retained by the multi-window handoff.
		if not keep_browser: recent_menu.web_browser.close(true)
		var opened: bool = video.open_library(uri, title, metadata)
		if browser_return:
			recent_menu.web_browser.playback_return.opening = false
			if metadata.get("web_fullscreen", false): video.loop_enabled = false
			if not opened: _return_to_web_video.call_deferred(true, uri)
		if opened:
			if keep_browser: recent_menu.web_browser.prepare_native_playback()
			else: _show_player_menu()
		var context: Dictionary = recent_menu._playback_context.get("photo_directory", {}) if recent_menu._playback_context.get("uri", "") == uri else recent_menu.photo_directory_context()
		if video_queue_pages.context.has("episode"):
			context = video_queue_pages.context if not video_queue_pages.context.query.is_empty() else {}
		if not context.is_empty(): _start_video_directory(context)
	# Switching sources through the attached browser must not copy a VR depth pose
	# over the flat/photo placement that the new source has just restored. Entering or
	# leaving the cinema moves the viewer, so a hall pose would land far off (and back).
	if controls_depth != _playback_menu_depth_mode() or controls_cinema != _cinema_scene_active(): controls_pose = null
	if controls_pose is Transform3D and not player_menu.space_locked() and not (_cinema_scene_active() and player_menu == video_menu):
		player_menu.global_transform = controls_pose
		var head: Variant = _head_pose()
		if head is Transform3D:
			player_menu.set_layout_viewer(head, view_follow.enabled, false)
			view_follow.capture(_menu_key(player_menu), head, controls_pose)
			interface_move.placements[_menu_key(player_menu)] = InterfaceMove.menu_head(head, view_follow.enabled).affine_inverse() * controls_pose

func _on_file_renamed(old_uri: String, new_uri: String, title: String) -> void:
	var target: Dictionary = recent_menu.file_actions.target
	var known: Array = video.recent_files.list_recent() + video_queue + target.get("affected_media", []) + recent_menu._local_entries + recent_menu._smb_entries + recent_menu._cloud_entries
	var mappings := []
	if target.get("folder", false):
		var prefix := old_uri.trim_suffix("/") + "/"
		var seen := {}
		for item in known:
			var uri := str(item.get("uri", ""))
			if not uri.begins_with(prefix) or seen.has(uri): continue
			seen[uri] = true
			mappings.append({"old": uri, "new": new_uri.trim_suffix("/") + "/" + uri.substr(prefix.length()),
				"title": str(item.get("title", MediaUri.filename(uri))), "size": int(item.get("size", -1))})
	else:
		mappings.append({"old":old_uri, "new":new_uri, "title":title, "size":int(target.get("size", -1))})
		for move in recent_menu.file_actions.rename.moves:
			var from := str(move.get("old_uri", old_uri.get_base_dir() + "/" + str(move.from).uri_encode()))
			if from == old_uri: continue
			var size := int(move.get("size", -1))
			for item in known:
				if str(item.get("uri", "")) == from and int(item.get("size", -1)) >= 0: size = int(item.size); break
			mappings.append({"old":from, "new":str(move.get("new_uri", new_uri.get_base_dir() + "/" + str(move.to).uri_encode())), "title":str(move.to), "size":size})
	for item in mappings: _relocate_file_records(item.old, item.new, item.title, item.size)
	if target.get("folder", false):
		# Nothing in it needs to have been played: its own setting goes by the folder alone.
		video.skip_range.memory.move_folder(old_uri.trim_suffix("/") + "/-", new_uri.trim_suffix("/") + "/-")
		for item in mappings: video.skip_range.memory.move_folder(item.old, item.new)
		if not video.skip_range.memory.save(): recent_menu.file_actions.rename.migration_failed = true
	_update_thumbnail_protection()

func _relocate_file_records(old_uri: String, new_uri: String, title: String, size: int) -> void:
	if favorites: favorites.relocate(old_uri, new_uri, title)
	video.recent_files.relocate(old_uri, new_uri, title)
	if not video.recent_files.save(): recent_menu.file_actions.rename.migration_failed = true
	for memory in _video_file_memories():
		if not memory.relocate_and_save(old_uri, new_uri): recent_menu.file_actions.rename.migration_failed = true
	photo.mode_memory.relocate(old_uri, new_uri)
	if not photo.mode_memory.save(): recent_menu.file_actions.rename.migration_failed = true
	photo.mirror_memory.relocate(old_uri, new_uri)
	if not photo.mirror_memory.save(): recent_menu.file_actions.rename.migration_failed = true
	photo.grade_memory.relocate(old_uri, new_uri)
	if not photo.grade_memory.save(): recent_menu.file_actions.rename.migration_failed = true
	if not video.bookmark_store.relocate(old_uri, new_uri, title, size): recent_menu.file_actions.rename.migration_failed = true
	_late.need("book")
	if book:
		book.mark_memory.relocate(old_uri, new_uri)
		if not book.mark_memory.save(): recent_menu.file_actions.rename.migration_failed = true
		book.relocate(old_uri, new_uri)
	LibraryMenu.Thumbnails.relocate(old_uri, new_uri)
	for item in video_queue:
		if str(item.get("uri", "")) == old_uri: item.uri = new_uri; item.title = title; item.erase("metadata")
	_update_thumbnail_protection()

func _prepare_file_delete(uri: String) -> void:
	# The book being read lets go of its file (the library is already up when files are deleted).
	if book and book.active and (book.uri == uri or MediaUri.inside(book.uri, uri)):
		_close_book_quietly()
	if background_audio:
		var song := str(background_audio.directory_track.get("uri", ""))
		if not song.is_empty() and (song == uri or MediaUri.inside(song, uri)):
			background_audio.release_directory_source()
	# Retain known child identities before closing readers clears their queues.
	if recent_menu and recent_menu.file_actions.modal == "rename" and recent_menu.file_actions.target.get("folder", false):
		var known: Array = video.recent_files.list_recent() + video_queue + photo.queue
		for surface in [video, photo]:
			if not surface.local_uri.is_empty(): known.append({"uri":surface.local_uri, "title":MediaUri.filename(surface.local_uri), "size":-1})
		recent_menu.file_actions.target["affected_media"] = known.duplicate(true)
	if video.local_uri == uri or MediaUri.inside(video.local_uri, uri): video.close_video()
	if photo.local_uri == uri or MediaUri.inside(photo.local_uri, uri) or photo.queue.any(func(item): return str(item.get("uri", "")) == uri or MediaUri.inside(str(item.get("uri", "")), uri)):
		# The library hangs under the photo bar, and putting the bar away resets its file operation.
		# The request is not with the platform yet, so the library moves out once it is.
		var attached: bool = _library_is_attached() and recent_menu.get_parent() == photo_menu
		photo.close_image(); photo_active = false
		if attached: _detach_photo_library.call_deferred()
		elif photo_menu: photo_menu.dismiss()
		player_menu = video_menu
		_update_background()
	_grab = {}; stick_controls.suspend()

func _detach_photo_library() -> void:
	if photo_active: return
	if recent_menu and recent_menu.get_parent() == photo_menu and not _has_open_media(): _show_full_library()
	if photo_menu: photo_menu.dismiss()

func _forget_deleted_file(uri: String) -> void:
	ThumbnailCache.forget(uri)
	video_queue = video_queue.filter(func(item): return str(item.get("uri", "")) != uri and not MediaUri.inside(str(item.get("uri", "")), uri))
	# Photo preload readers must be released before removing a queued image.
	if photo.queue.any(func(item): return str(item.get("uri", "")) == uri):
		photo.close_image(); photo_active = false; player_menu = video_menu
		_update_background()
	for entry in video.recent_files.list_recent():
		if str(entry.uri) == uri or MediaUri.inside(str(entry.uri), uri):
			if str(entry.uri) != uri: ThumbnailCache.forget(str(entry.uri))
			video.recent_files.forget(str(entry.uri))
	video.recent_files.save()
	_update_thumbnail_protection()

func _on_storage_eject_requested(volume: Dictionary) -> void:
	_release_storage_readers(volume)
	recent_menu.stop_storage(volume)

func _release_storage_readers(volume: Dictionary) -> void:
	if book and book.active and StorageVolume.contains_uri(volume, book.uri): book.close_book()
	if background_audio and StorageVolume.contains_uri(volume, str(background_audio.directory_track.get("uri", ""))):
		background_audio.release_directory_source()
	if video and StorageVolume.contains_uri(volume,video.local_uri): video.close_video()
	video_queue = video_queue.filter(func(item): return not StorageVolume.contains_uri(volume,str(item.get("uri",""))))
	if photo and photo.release_storage(volume):
		photo_active = false
		if photo_menu: photo_menu.dismiss()
		player_menu = video_menu
		_update_background()
	_grab = {}; stick_controls.suspend()

func _adjacent_video(direction: int) -> Dictionary:
	if photo_active or not video or direction == 0 or (_video_directory_reorder and video_directory and video_directory.loading): return {}
	if playback_mode == "shuffle":
		if not video_queue.any(func(row): return row.uri == video.local_uri): return {}
		if direction > 0: return video_queue[0] if not video_queue.is_empty() else {}
		for index in range(_video_shuffle_history.size() - 1, -1, -1):
			for row in video_queue:
				if row.uri == _video_shuffle_history[index] and row.uri != video.local_uri: return row
		return {}
	for index in video_queue.size():
		if str(video_queue[index].uri) != video.local_uri: continue
		var target := index + (1 if direction > 0 else -1)
		return video_queue[target] if target >= 0 and target < video_queue.size() else {}
	return {}

func _navigate_video(direction: int) -> void:
	if video and video.cast_token > 0:
		if cast_session.navigate(direction):
			playback_mode = "single"
			video.changed.emit()
		return
	_cancel_video_queue_wait()
	if playback_mode == "shuffle":
		if direction > 0: _advance_video_queue(false)
		elif direction < 0:
			var previous := _adjacent_video(-1)
			if not previous.is_empty():
				while not _video_shuffle_history.is_empty():
					if _video_shuffle_history.pop_back() == previous.uri: break
				_video_shuffle_seen.erase(video.local_uri)
				_open_queued_video(previous, false)
		return
	var item := _adjacent_video(direction)
	if item.is_empty():
		if direction > 0: _advance_video_queue(false)
		elif direction < 0: _wait_for_season(-1, false)
		return
	_open_queued_video(item, false)

func _open_queued_video(item: Dictionary, automatic: bool) -> void:
	_grab = {}
	interface_move.cancel()
	stick_controls.suspend()
	_menu_touched_ms = Time.get_ticks_msec()
	video.open_library(str(item.uri), str(item.title), item.get("metadata", {}), automatic)
	if player_menu and player_menu.visible: player_menu.refresh()

func _set_playback_mode(value: String) -> void:
	if value not in PLAYBACK_MODES: return
	if video and video.cast_token > 0:
		if not video.cast_allows(value): return
		playback_mode = value; video.loop_enabled = value == "repeat_one"; video.changed.emit(); return
	if playback_mode != value:
		_cancel_video_queue_wait()
		_reset_video_shuffle()
	playback_mode = value
	video.loop_enabled = value == "repeat_one"
	settings.set_value("video", "playback_mode", value); settings.save(settings_path)
	video.changed.emit()

func _cycle_playback_mode() -> void:
	if video and video.cast_token > 0:
		_set_playback_mode("single" if playback_mode == "repeat_one" else "repeat_one"); return
	_set_playback_mode(PLAYBACK_MODES[(PLAYBACK_MODES.find(playback_mode) + 1) % PLAYBACK_MODES.size()])

func _on_video_completed() -> void:
	if airplay_session and airplay_session.player_mode: return
	if _vr_passthrough_active(): return
	if recent_menu and recent_menu.web_browser.has_playback_return(video.local_uri):
		_return_to_web_video.call_deferred(false, video.local_uri); return
	if cast_session.token > 0: return
	if photo_active or playback_mode not in ["sequence", "repeat_all", "shuffle"]: video.skip_range.hold(); return
	_advance_completed_video.call_deferred(video.local_uri, video.media.session_id, video.control.sequence)

func _advance_completed_video(uri: String, session: int, sequence: int) -> void:
	if photo_active or playback_mode not in ["sequence", "repeat_all", "shuffle"] or video.local_uri != uri or video.media.session_id != session or video.control.sequence != sequence or not video.playback_end_ready():
		_pending_video_end.clear(); return
	var menu := _active_menu()
	if (menu and _menu_captured(menu)) or not _grab.is_empty() or not interface_move.capture.is_empty():
		_pending_video_end = {"uri": uri, "session": session, "sequence": sequence}; return
	_pending_video_end.clear()
	if not _advance_video_queue(true): video.skip_range.hold()

func _wait_for_season(direction: int, automatic: bool) -> bool:
	if not video_queue_pages.context.has("episode") or not video_directory or not video_directory.loading: return false
	_video_queue_wait = {"uri":video.local_uri, "session":video.media.session_id, "sequence":video.control.sequence,
		"automatic":automatic, "season_direction":direction, "page_context":video_queue_pages.context.duplicate(true)}
	return true

## False when no other film follows this one.
func _advance_video_queue(automatic: bool) -> bool:
	if _vr_passthrough_active(): return false
	if not _video_queue_wait.is_empty(): return true
	if photo_active or video.local_uri.is_empty(): return false
	if _video_directory_reorder and video_directory and video_directory.loading: return false
	if not video_queue.any(func(row): return row.uri == video.local_uri): return false
	if playback_mode == "shuffle":
		if not _wait_for_season(1, automatic): _advance_shuffled_video(automatic)
		return true
	var item := _adjacent_video(1)
	if not item.is_empty(): _open_queued_video(item, automatic); return true
	if _wait_for_season(1, automatic): return true
	var repeat_list := playback_mode == "repeat_all"
	if video_queue_pages.has_more() or (repeat_list and video_queue_pages.needs_first_page()):
		_video_queue_wait = {"uri": video.local_uri, "session": video.media.session_id, "sequence": video.control.sequence, "automatic": automatic, "page_context": video_queue_pages.context.duplicate(true)}
		video_queue_pages.start(not video_queue_pages.has_more())
		return true
	if not repeat_list: return false
	_open_queued_video(video_queue[0], automatic)
	return true

func _reset_video_shuffle() -> void:
	_video_shuffle_seen.clear(); _video_shuffle_history.clear()

func _advance_shuffled_video(automatic: bool) -> void:
	# Like music shuffle, exhaust unseen entries before starting another round.
	_video_shuffle_seen[video.local_uri] = true
	var candidates := video_queue.filter(func(row): return not _video_shuffle_seen.has(str(row.uri)))
	if candidates.is_empty() and (video_queue_pages.has_more() or video_queue_pages.needs_first_page()):
		_video_queue_wait = {"uri": video.local_uri, "session": video.media.session_id, "sequence": video.control.sequence, "automatic": automatic, "page_context": video_queue_pages.context.duplicate(true)}
		video_queue_pages.start(not video_queue_pages.has_more()); return
	if candidates.is_empty():
		_video_shuffle_seen.clear(); _video_shuffle_seen[video.local_uri] = true
		candidates = video_queue.filter(func(row): return row.uri != video.local_uri)
	if candidates.is_empty(): candidates = video_queue.duplicate()
	if candidates.is_empty(): return
	var item: Dictionary = candidates.pick_random()
	if item.uri != video.local_uri:
		_video_shuffle_history.append(video.local_uri)
		if _video_shuffle_history.size() > 512: _video_shuffle_history.pop_front()
	_video_shuffle_seen[str(item.uri)] = true
	_open_queued_video(item, automatic)

func _cancel_video_queue_wait() -> void:
	_pending_video_end.clear()
	if not _video_queue_wait.is_empty(): video_queue_pages.context = _video_queue_wait.page_context.duplicate(true)
	_video_queue_wait.clear()
	video_queue_pages.cancel()

func _valid_video_queue_wait() -> bool:
	return not _video_queue_wait.is_empty() and not photo_active and video.local_uri == _video_queue_wait.uri and video.media.session_id == _video_queue_wait.session and video.control.sequence == _video_queue_wait.sequence and (not _video_queue_wait.automatic or video.requested_play)

func _on_video_queue_page(items: Array[Dictionary], restart: bool) -> void:
	if not _valid_video_queue_wait(): _cancel_video_queue_wait(); return
	var automatic: bool = _video_queue_wait.automatic
	_video_queue_wait.clear()
	if restart and playback_mode != "shuffle": video_queue.clear()
	var existing := {}
	for row in video_queue: existing[str(row.uri)] = true
	var added: Array[Dictionary] = []
	for item in items:
		if not existing.has(str(item.uri)):
			existing[str(item.uri)] = true; added.append(item)
	if playback_mode != "shuffle" and not items.is_empty() and added.is_empty(): _on_video_queue_failed("Unable to load next video"); return
	video_queue.append_array(added)
	if playback_mode == "shuffle": _advance_video_queue(automatic); return
	if not added.is_empty(): _open_queued_video(added[0], automatic)
	elif playback_mode == "repeat_all" and not video_queue.is_empty():
		if video_queue_pages.needs_first_page(): _advance_video_queue(automatic)
		else: _open_queued_video(video_queue[0], automatic)
	else: video.skip_range.hold()

func _on_video_queue_failed(message: String) -> void:
	_video_queue_wait.clear()
	video.skip_range.hold()
	video.picker_error = message
	video.changed.emit()
	_on_video_playback_failed()

func _on_photo_changed() -> void:
	if not photo_active: return
	if recent_menu is LibraryMenu and not photo.loading and photo.panel.visible:
		recent_menu.directory_artwork.observed(photo.local_uri)
	var gallery_state := _photo_layout_state()
	if gallery_state != _gallery_saved_state:
		_gallery_saved_state = gallery_state; _gallery_save_after = Time.get_ticks_msec() + 450
	if _photo_open_hide_controls and not photo.loading and photo.panel.visible:
		_photo_open_hide_controls = false
		if photo.geometry == Geometry.Geometry.FLAT and not photo_menu.sample_guides.has(photo.local_uri): photo_menu.dismiss()
	_update_thumbnail_protection()
	_update_background()
	if player_menu and player_menu.visible: player_menu.refresh_values()
	if calibration_board: calibration_board.visible = false

func _tick_photo_autoplay(delta: float) -> void:
	if not photo or not photo.autoplay.enabled: return
	if not photo_active:
		photo.autoplay.set_enabled(false); photo.changed.emit(); return
	var menu := _active_menu()
	var blocked: bool = not _input_focused() or _vr_passthrough_active() or not _grab.is_empty() \
		or not interface_move.capture.is_empty() or not photo_hands.owners.is_empty() or ChineseInput.active() \
		or photo.comic.speech_state in ["preparing", "playing", "speaking"]
	if menu:
		blocked = blocked or menu != photo_menu or photo_menu.section != 0 or not photo_menu._adjustment.is_empty() \
			or photo_menu._gallery_open or photo_menu._layout_open or photo_menu._mode_open \
			or photo_menu._depth_open or photo_menu.online.opened or photo_menu.has_pointer_capture() \
			or (photo_menu is PhotoHost and photo_menu.tools_open())
	photo.autoplay.tick(photo, delta, blocked)

func _set_grip_rotation(value: Variant) -> void:
	if not value is bool: return
	settings.set_value("ui", "grip_rotation", value)
	settings.save(settings_path)

func _on_photo_adjustment(key: String, value: Variant) -> void:
	if key == "grip_rotation": _set_grip_rotation(value); return
	if key == "screen_rotation":
		if photo_active and value == 0.0: photo.straighten_image()
		return
	if key == "picture_mirror":
		if photo_active and value is Vector2i: photo.set_picture_mirror(value)
		return
	if key == "reuse_last_mode":
		if value is bool: photo.set_reuse_last_mode(value)
		return
	if key == "reuse_last_grade":
		if not value is bool: return
		photo.set_reuse_last_grade(value)
		settings.set_value("photo", "reuse_last_grade", value)
		return
	if key == "autoplay_interval":
		if photo.autoplay.set_interval(value): photo.changed.emit()
		settings.set_value("photo", key, photo.autoplay.interval)
		if not photo_menu.has_pointer_capture(): settings.save(settings_path)
		return
	if key == "autoplay_effect":
		if not photo.autoplay.set_effect(value): return
		photo.changed.emit()
		photo.save_layout_settings(settings); settings.save(settings_path)
		return
	if key == "screen_push_grows":
		if value is bool: _set_screen_push_grows(value)
		return
	if key == "ground_vertical":
		if not value is bool: return
		if _grab.has("rotate"): _finish_screen_rotation(true)
		_grab.clear(); interface_move.cancel(); stick_controls.suspend()
		photo.set_ground_vertical(value)
		interface_move.placements.erase(&"photo"); view_follow.forget(&"photo")
		photo.save_layout_settings(settings); settings.save(settings_path)
		photo_menu.refresh(); return
	if key == "depth_position":
		if value is Dictionary:
			if str(value.get("source_uri", "")) != photo.local_uri: return
			value = value.get("value")
		if photo.set_depth_position(value):
			settings.set_value("photo", key, photo.depth_position)
			if not photo_menu.has_pointer_capture(): settings.save(settings_path)
		return
	if key == "photo_depth_mode":
		if not photo.set_depth_mode(str(value)): return
		settings.set_value("photo", "depth_mode", photo.depth_mode); settings.save(settings_path)
		photo_menu.refresh(); return
	if key == "photo_fill_mode":
		if not photo.set_fill_mode(str(value)): return
		settings.set_value("photo", "fill_mode", photo.fill_mode); settings.save(settings_path)
		photo_menu.refresh(); return
	if key == "photo_edge_steady":
		photo.set_edge_steady(bool(value))
		settings.set_value("photo", "edge_steady", photo.edge_steady); settings.save(settings_path)
		photo_menu.refresh(); return
	if key == "photo_cache_each":
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(value)): return
		photo.set_cache_each(int(value))
		settings.set_value("photo", "cache_each", photo.cache_each); settings.save(settings_path)
		photo_menu.refresh(); return
	if key == "photo_tap_turns":
		if not value is bool: return
		photo.tap_turns = value
		settings.set_value("photo", "tap_turns", value); settings.save(settings_path)
		photo_menu.refresh(); return
	if key in ["alpha_keep_background", DepthEyes.KEY]: _on_setting_changed(key, value); return
	if key.begins_with("translation_"):
		if photo.comic.translation.option(key, value):
			photo.comic.refresh_mode()
			photo.comic.translation.save(settings); settings.save(settings_path); photo_menu.refresh()
		return
	if key == "narration_model":
		if video.narration.set_option(key, value): photo_menu.refresh()
		return
	if key.begins_with("comic_"):
		photo.comic.stop()
		if photo.comic.preferences.set_option(key, value, video.narration.snapshot().get("narration_personal_voices", [])):
			if key == "comic_enabled": photo.comic.set_enabled(photo.comic.preferences.enabled)
			else: photo.comic.configure()
			if not photo_menu.has_pointer_capture():
				photo.comic.preferences.save(settings); settings.save(settings_path); photo_menu.refresh()
		return
	if key == "bar_transparency": _set_bar_transparency(float(value)); return
	if key.begins_with("grade_") or photo.ColorGrade.DEFAULTS.has(key):
		if photo_active: photo.adjust_color_grade(key, value)
		return
	if not photo_active or not is_finite(float(value)): return
	_menu_touched_ms = Time.get_ticks_msec()
	match key:
		"wrap_before", "wrap_after", "wrap_turn", "wrap_size", "wrap_distance", "wrap_gap", "wrap_speed":
			if not photo.gallery.wrapping(): return
			match key:
				"wrap_before": photo.wrap.set_edge("from", -float(value))
				"wrap_after": photo.wrap.set_edge("to", float(value))
				"wrap_turn": photo.wrap.set_turn(float(value))
				"wrap_size": photo.wrap.set_size(float(value))
				"wrap_distance": photo.wrap.set_distance(float(value))
				"wrap_gap": photo.wrap.set_gap(float(value))
				"wrap_speed": photo.wrap.set_speed(float(value))
			photo.changed.emit()
		"gallery_scale":
			photo.gallery.set_view_scale(float(value)); photo.changed.emit()
		"gallery_distance":
			photo.gallery.set_view_distance(float(value)); photo.changed.emit()
		"screen_distance":
			if photo.geometry != Geometry.Geometry.FLAT: return
			if photo.gallery.focus >= 0: photo.gallery.set_focus_distance(float(value))
			else: _push_screen(clampf(float(value), photo.PHOTO_DISTANCE_LIMITS.x, photo.PHOTO_DISTANCE_LIMITS.y) - (photo.global_transform * photo.flat_pose).origin.distance_to(_eye()))
			photo.changed.emit()
		"screen_scale":
			if photo.geometry != Geometry.Geometry.FLAT: return
			photo.set_screen_scale(float(value))
			photo.changed.emit()
		"screen_curve":
			if photo.geometry != Geometry.Geometry.FLAT or photo.portrait_requested: return
			photo.set_screen_curve(float(value)); photo.changed.emit()
		"inspect_magnification":
			photo.set_inspect_magnification(float(value))
		"edge_feather_strength":
			photo.set_edge_feather_strength(float(value))

func _photo_layout_state() -> String:
	return "%d/%s/%s/%s" % [photo.gallery.mode, str(photo.gallery._scales), str(photo.gallery._distances), str(photo.wrap.views)]

func _save_photo_adjustments() -> void:
	if photo.wrap.adjusting: photo.wrap.settle()
	settings.set_value("photo_screen", "distance", photo.screen_distance)
	settings.set_value("photo_screen", "scale", photo.screen_scale)
	settings.set_value("photo_screen", "curve_degrees", photo._portrait_curve if photo.portrait_requested else photo.screen_curve)
	settings.set_value("photo_screen", "magnification", photo.inspect_magnification)
	settings.set_value("photo_screen", "edge_feather_strength", photo.edge_feather_strength)
	photo.save_layout_settings(settings)
	photo.save_color_grade()
	settings.set_value("photo", "last_grade", photo.last_grade)
	_gallery_save_after = 0
	_gallery_saved_state = _photo_layout_state()
	settings.save(settings_path)

func _toggle_photo_inspect(hand: String = "") -> void:
	if not photo.panel.visible or photo.portrait_requested: return
	photo.gallery.cancel_all()
	if photo.inspect:
		_close_photo_inspect()
		return
	_grab = {}
	interface_move.cancel()
	photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
	_inspect_hand = hand if hand in ["left_hand", "right_hand"] else _photo_pointer_hand
	_inspect_desktop_ray = null
	photo.toggle_inspect()
	if player_menu: player_menu.dismiss()
	_update_photo_inspect()

func _close_photo_inspect(show_controls: bool = true) -> void:
	for hand in hand_pointers:
		if hand_pointers[hand].source == "hand" and hand_pointers[hand].down: _inspect_blocked[hand] = true
	_grab = {}
	interface_move.cancel()
	photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
	_inspect_hand = ""; _inspect_desktop_ray = null
	photo.close_inspect()
	if show_controls: _show_player_menu()

func _update_photo_inspect() -> void:
	if not photo_active or not photo.inspect or not _input_focused() or _active_menu():
		if photo: photo.hide_inspect_pointer()
		return
	if not interface_move.capture.is_empty() and interface_move.capture.targets.any(func(target): return target.kind == "detail"):
		photo.hide_inspect_pointer()
		return
	var ray: Variant = _ray(_inspect_hand) if _inspect_hand in ["left_hand", "right_hand"] else null
	if ray == null:
		for hand in ["right_hand", "left_hand"]:
			ray = _ray(hand)
			if ray != null:
				_inspect_hand = hand
				break
	if ray == null and display.preview: ray = _inspect_desktop_ray
	if ray == null:
		photo.hide_inspect_pointer()
	else:
		photo.update_inspect_pointer(ray[0], ray[1], _inspect_hand, bool(_head_rays.get(_inspect_hand, false)))

func _on_photo_action(operation: String) -> void:
	if operation.begins_with("shortcut_"): _bar_shortcut(operation.trim_prefix("shortcut_")); return
	if operation == "photo_autoplay": photo.toggle_autoplay(); return
	if operation == "comic_toggle":
		photo.comic.set_enabled(not photo.comic.enabled); photo.comic.preferences.save(settings); settings.save(settings_path); photo_menu.refresh(); return
	if operation == "comic_preview": photo.comic.preview(); return
	if operation == "translation_retry": photo.comic.translation.retry(); return
	if operation == "comic_stop": photo.comic.stop(); return
	if operation == "comic_voices":
		photo.comic.stop(); _show_full_library()
		recent_menu._leave_settings_page()
		recent_menu.section = LibraryMenu.Section.SETTINGS
		recent_menu._state = video.narration.voice_manager_snapshot()
		recent_menu.voice_manager.open(true)
		return
	if operation == "space_lock": _toggle_controls_lock(); return
	if operation == "bar_appearance_done": _finish_bar_appearance(); return
	if operation=="save_pictures": photo.save_to_pictures(); photo_menu.refresh_values(); return
	if operation=="online_panoramas": _show_online_panoramas(); return
	if operation == "photo_puzzle":
		_open_puzzle_hub()
		return
	if operation == "music_open": _show_music_management(true); return
	if operation == "music_toggle": background_audio.toggle_pause(); return
	if operation in ["photo_magazine_ltr", "photo_magazine_rtl"]:
		Log.record("photo_layout_action", {"operation": operation, "layout": photo.gallery.mode, "archive": photo.archive_mode})
		_grab = {}; photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
		var was_magazine: bool = photo.magazine.active()
		photo.magazine.right_to_left = operation == "photo_magazine_rtl"
		settings.set_value("photo_screen", "magazine_rtl", photo.magazine.right_to_left)
		if photo.gallery.wrapping():
			photo.wrap.jump(photo.wrap._page) # the same page ahead, its neighbours on their other sides
			_save_photo_adjustments(); return
		photo.set_layout_mode(4)
		if was_magazine: photo.magazine.reload()
		_save_photo_adjustments()
		return
	if operation.begins_with("magazine_"):
		if not photo.magazine.active(): return
		Log.record("photo_layout_action", {"operation": operation, "layout": photo.gallery.mode, "index": photo.index, "single": photo.magazine.single(photo.index)})
		_grab = {}; photo_hands.cancel(); photo_swipe.cancel(); stick_controls.suspend()
		match operation:
			"magazine_previous": photo.magazine.shift(-1)
			"magazine_next": photo.magazine.shift(1)
			"magazine_single": photo.magazine.toggle_single()
		return
	if operation.begins_with("photo_wall_rows_"):
		_grab = {}; photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
		photo.gallery.set_wall_rows(int(operation.trim_prefix("photo_wall_rows_")))
		photo.set_layout_mode(2); photo.changed.emit()
		_save_photo_adjustments()
		return
	if operation.begins_with("comic_wrap_"):
		_adjust_wrap(operation.trim_prefix("comic_wrap_")); return
	if operation.begins_with("photo_layout_"):
		Log.record("photo_layout_action", {"operation": operation, "layout": photo.gallery.mode, "archive": photo.archive_mode})
		_grab = {}; photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
		photo.set_layout_mode(int(operation.trim_prefix("photo_layout_")))
		_save_photo_adjustments()
		return
	_menu_touched_ms = Time.get_ticks_msec()
	match operation:
		"photo_shuffle":
			if photo.gallery.mode == 2: photo.gallery.change_batch(1)
			elif photo.gallery.shuffle_fragments(): Log.record("memory_shuffle", {"input": "menu"})
		"photo_spatial", "photo_spatial_on", "photo_static":
			_grab={}; photo_hands.cancel(); memory_swipe.cancel(); stick_controls.suspend()
			var enabled: bool=not photo.spatial_preferred if operation=="photo_spatial" else operation=="photo_spatial_on"
			if photo.set_spatial_mode(enabled,operation=="photo_static") and not photo.experience_depth_active():
				settings.set_value("photo","spatial_preferred",photo.spatial_preferred)
				settings.set_value("effects","auto_3d",photo.auto_depth)
				settings.save(settings_path)
		"photo_panorama_download": photo.fetch_panorama_model()
		"photo_panorama_cancel": photo.panorama_model.stop(); photo.changed.emit()
		"photo_splat_cancel":
			if photo.portrait_splat.requested: photo.toggle_photo_splat()
		"photo_splat", "photo_splat_detail":
			_grab = {}; photo_hands.cancel(); memory_swipe.cancel(); stick_controls.suspend()
			photo.toggle_photo_splat(operation == "photo_splat_detail")
		"photo_portrait":
			_grab = {}; photo_hands.cancel(); memory_swipe.cancel(); stick_controls.suspend()
			photo.set_portrait(not photo.portrait_requested)
		"photo_return":
			if photo.portrait_requested: photo.set_portrait(false)
			else: photo.gallery.return_focus()
		"photo_return_to_wall":
			if photo.gallery.mode in [2, 3] and photo.gallery.focus >= 0:
				if photo.portrait_presentation_active(): photo.set_portrait(false)
				photo.gallery.return_focus()
		"photo_rotate", "photo_rotate_left":
			photo.rotate_quarter_turn(operation == "photo_rotate")
		"photo_previous":
			photo.navigate(-1)
		"photo_animation":
			photo.animation.toggle()
		"photo_next":
			photo.navigate(1)
		"photo_inspect": _toggle_photo_inspect()
		"photo_fit": _close_photo_inspect()
		"spatial_match_fov":
			if photo.match_spatial_fov(): _save_photo_adjustments()
		"stop": _close_current_media()
		"recenter": _recenter()
		"depth":
			if photo.set_depth_by_hand(not photo.depth_requested): _remember_photo_auto_depth(photo.auto_depth)
		"depth_strength":
			var current: float = photo.shown_depth_strength()
			_on_depth_strength(0.5 if current >= photo.DepthStrength.PHOTO_MAX else minf(current + 0.5, photo.DepthStrength.PHOTO_MAX), true)
			_save_depth_strength(true)
		"projection_0", "projection_1", "projection_2", "projection_3": photo.set_projection(int(operation.right(1)))
		"lock_mode":
			photo.toggle_mode_lock()
		"stereo_2d": _remember_photo_auto_depth(false); photo.set_depth(false); photo.set_stereo_layout(0)
		"stereo_sbs": photo.set_stereo_layout(1)
		"stereo_tb": photo.set_stereo_layout(2)
		"eyes": photo.toggle_eye_order()
		"fov_180", "fov_190", "fov_200", "fov_220": photo.set_fisheye_fov(int(operation.right(3)))
		"screen_curve": photo.cycle_screen_curve(); _save_screen(); photo.changed.emit()
		"global_background":
			_late.need("scenery")
			if scenery: scenery.import_current(photo.background_source(), photo.display_name)
		_:
			if operation.begins_with("photo_index_"): photo.select_image(int(operation.trim_prefix("photo_index_")))

var _screen_uri := ""
var portrait_screen := preload("res://scripts/video_portrait_placement.gd").new()
var _background_updating := false

## Preserve the full tracked pose; each surface chooses its placement frame.
func _head_pose() -> Variant:
	var camera: Camera3D = xr_camera
	if not is_instance_valid(camera) and (video or photo): camera = _viewer().view_camera
	if not is_instance_valid(camera) or not camera.is_inside_tree(): return null
	if not display.preview and not _head_tracked(): return null
	var pose := camera.global_transform
	if not pose.is_finite(): return null
	return Transform3D(pose.basis.orthonormalized(), pose.origin)

func _view_pose(distance: float, drop: float) -> Variant:
	if not is_instance_valid(_viewer().view_camera) or not _viewer().view_camera.is_inside_tree():
		return null # host tests and desktop preview without an XR camera
	var head: Transform3D = _viewer().view_camera.global_transform
	var forward: Vector3 = -head.basis.z
	forward.y = 0.0
	if forward.length() <= 0.01:
		# At the zenith/nadir the head's right axis still defines a horizontal heading.
		forward = Vector3.UP.cross(head.basis.x)
	forward = forward.normalized() if forward.length() > 0.01 else Vector3.FORWARD
	return Transform3D(Basis(Vector3.UP, atan2(-forward.x, -forward.z)), head.origin + forward * distance + Vector3(0, -drop, 0))

func _place_screen(recenter: bool = false) -> void:
	if portrait_screen.active and not photo_active:
		if not portrait_screen.pending and recenter:
			var pose: Variant = _view_pose(video.screen_distance, 0.0)
			if pose != null:
				video.portrait.reset()
				video.set_flat_world_pose(pose)
		return
	if photo_active and photo.gallery.wrapping(): photo.wrap.recenter(); return
	if recenter and not photo_active and video: video.portrait.reset()
	if (_cinema_scene_active() or _cottage_picture_active() or _cabin_picture_active()) and not photo_active and video and video.geometry == Geometry.Geometry.FLAT:
		_sync_cinema_screen(); return
	if not photo_active and _scene_screen_pinned(): return  # the scene puts it back in its place
	var head: Variant = _head_pose()
	if not photo_active and video.cinema.active(video):
		if view_follow.enabled: _on_session_control("follow")
		if head != null and (recenter or not video.cinema.placed): video.cinema.recenter(video, head)
		else: video._apply_geometry()
		return
	var pose: Variant = _view_pose(_viewer().screen_distance, 0.0)
	if recenter and photo_active and photo.gallery.mode in [0, 1, 4] and head != null:
		pose = photo.layout_head(head) * Transform3D(Basis.IDENTITY, Vector3(0, 0, -photo.screen_distance))
	var moved: Variant = interface_move.placement(_surface_key(_viewer()), head) if not recenter and _flat_followable(_viewer()) else null
	if moved != null:
		pose = moved
		view_follow.capture(_surface_key(_viewer()), head, pose)
	elif view_follow.enabled and _flat_followable(_viewer()) and head != null:
		pose = _follow_screen_pose(_viewer(), head, recenter)
	if pose != null:
		_viewer().set_flat_world_pose(pose)
		if _viewer().geometry == Geometry.Geometry.FLAT:
			_viewer()._apply_geometry()

func _flat_followable(surface: Node3D) -> bool:
	if surface == video and _scene_screen_pinned(): return false
	if surface == video and (_cinema_scene_active() or _cottage_picture_active() or _cabin_picture_active()): return false
	if surface == video and video and video.cinema.active(video): return false
	return surface != null and surface.geometry == Geometry.Geometry.FLAT and (surface != photo or photo.gallery.mode in [0, 4] or photo.portrait_requested)

func _surface_key(surface: Node3D) -> StringName:
	if surface == video and portrait_screen.active: return &"video_portrait"
	return &"photo" if surface == photo else &"video"

func _menu_key(menu: Node3D) -> StringName:
	return _menu_depth_key(menu, _playback_menu_depth_mode() if menu == video_menu else PlaybackMenuDepth.DEFAULT)

func _menu_depth_key(menu: Node3D, mode: String) -> StringName:
	if mode != PlaybackMenuDepth.DEFAULT: return StringName("menu_%d_%s" % [menu.get_instance_id(), mode])
	return StringName("menu_%d" % menu.get_instance_id())

func _playback_menu_depth_mode() -> String:
	# Projection defines VR playback; a stereo flat screen still uses ordinary UI.
	if photo_active or not video or not _has_open_media() or video.geometry == Geometry.Geometry.FLAT:
		return PlaybackMenuDepth.DEFAULT
	return PlaybackMenuDepth.load_mode(settings)

func _mono_playback_menu() -> Node3D:
	if not video_menu or not video_menu.is_visible_in_tree() or photo_active or not _has_open_media(): return null
	return video_menu if _playback_menu_depth_mode() == PlaybackMenuDepth.MONO else null

func _set_playback_menu_depth(value: Variant) -> void:
	if not value is String or value not in PlaybackMenuDepth.MODES: return
	if value == PlaybackMenuDepth.load_mode(settings): return
	interface_move.cancel(); _grab.clear(); stick_controls.suspend()
	settings.set_value("ui", PlaybackMenuDepth.KEY, value); settings.save(settings_path)
	_sync_playback_menu_depth()

func _sync_playback_menu_depth() -> void:
	var mode := _playback_menu_depth_mode()
	if mode == _playback_menu_depth_applied: return
	_playback_menu_depth_applied = mode
	if video_menu and not photo_active:
		var locked: bool = video_menu.get_meta("space_locked", false)
		video_menu.set_meta("space_locked", false)
		_place_menu(video_menu, _cinema_scene_active())
		if locked:
			video_menu.set_meta("space_locked", true)
			video_menu.set_meta("space_pose", video_menu.global_transform)
			video_menu.set_meta("space_head", _head_pose())
	if mono_menu_capture: mono_menu_capture.update()

func _follow_screen_pose(surface: Node3D, head: Transform3D, recenter: bool = false) -> Transform3D:
	var key := _surface_key(surface)
	var saved: Variant = null if recenter else view_follow.pose(key, head)
	if saved != null: return saved
	var frame: Transform3D = photo.layout_head(head) if surface == photo else head
	var pose := frame * Transform3D(Basis.IDENTITY, Vector3(0, 0, -surface.screen_distance))
	view_follow.capture(key, head, pose)
	return pose

func _capture_follow_screen(surface: Node3D, head: Variant) -> void:
	if head != null and _flat_followable(surface):
		var world: Transform3D = surface.global_transform * surface.flat_pose
		interface_move.placements[_surface_key(surface)] = head.affine_inverse() * world
		view_follow.capture(_surface_key(surface), head, world)

func _update_floating_windows(head: Variant) -> void:
	if head == null: return
	view_follow.sync_windows(head, not _cinema_scene_active() or photo_active)
	if pc_desktop and pc_desktop.state == "select": pc_desktop.align_selection_bar()

func _update_view_follow(include_windows := true) -> void:
	var head: Variant = _head_pose()
	if head == null: return
	if include_windows: _update_floating_windows(head)
	if not view_follow.enabled: return
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, model_viewer_bar, pc_desktop]:
		if not menu or not menu.visible: continue
		if menu == pc_desktop and pc_desktop.state == "select": continue
		if menu.space_locked(): continue
		if menu == recent_menu and _library_is_attached(): continue
		var pose: Variant = view_follow.pose(_menu_key(menu), head)
		if pose == null:
			view_follow.capture(_menu_key(menu), head, menu.global_transform)
		else:
			menu.global_transform = pose
	var surface := _viewer() if video or photo else null
	if surface and _flat_followable(surface) and (not surface.local_uri.is_empty() or (surface == photo and photo.loading)):
		surface.set_flat_world_pose(_follow_screen_pose(surface, head))

func _configure_library_distance(preview: bool) -> void:
	_library_distance_default = LIBRARY_DISTANCE_PREVIEW if preview else LIBRARY_DISTANCE_DEFAULT
	var value: Variant = settings.get_value("ui", "library_distance", _library_distance_default)
	if (value is float or value is int) and is_finite(float(value)) and float(value) > InterfaceMove.MENU_DISTANCE_LIMITS.y:
		settings.set_value("ui", "library_distance", _library_distance_default)
		settings.save(settings_path)

func _library_distance() -> float:
	var value: Variant = settings.get_value("ui", "library_distance", _library_distance_default)
	if not (value is float or value is int) or not is_finite(float(value)) or float(value) <= 0.0 or float(value) > InterfaceMove.MENU_DISTANCE_LIMITS.y:
		return _library_distance_default
	return clampf(float(value), InterfaceMove.MENU_DISTANCE_LIMITS.x, InterfaceMove.MENU_DISTANCE_LIMITS.y)

func _remember_library_distance(head: Variant) -> void:
	if not head is Transform3D or not recent_menu is LibraryMenu or _library_is_attached() or not recent_menu.is_visible_in_tree(): return
	var distance: float = recent_menu.to_global(recent_menu.panel_centre()).distance_to(head.origin)
	if not is_finite(distance): return
	distance = clampf(distance, InterfaceMove.MENU_DISTANCE_LIMITS.x, InterfaceMove.MENU_DISTANCE_LIMITS.y)
	if settings.has_section_key("ui", "library_distance") and is_equal_approx(_library_distance(), distance): return
	settings.set_value("ui", "library_distance", distance)
	settings.save(settings_path)

func _place_menu(menu: Node3D, recenter: bool = false) -> void:
	# Closing a source can emit changes after the UI has left the scene tree.
	if not is_instance_valid(menu) or not menu.is_inside_tree(): return
	if _cinema_scene_active() and menu == video_menu:
		_sync_cinema_transport()
		if _cinema_transport_saved.is_empty(): return # Wait for a tracked head on entry.
	_place_menu_at_view(menu, recenter)

## Scene screens stay fixed, but their controls use the same viewer-relative
## placement and grip offsets as controls over an ordinary background.
func _place_menu_at_view(menu: Node3D, recenter: bool = false) -> void:
	if menu.get_meta("space_locked", false):
		menu.global_transform = menu.get_meta("space_pose")
		return
	if menu == recent_menu and _library_is_attached(): return
	# The player bar sits low; its popups (settings too) open above it.
	var drop := 0.45 if menu == player_menu else 0.05
	var head: Variant = _head_pose()
	# A viewer already lying down must be able to reach the posture button
	# before correcting the view. Only use their pitch at placement time.
	var steep_seat := head is Transform3D and _view_tilt_host() != null and absf(head.basis.z.y) > .5
	# Match the last video calibration even when it came from the one-shot shortcut.
	# Only placement uses the full pose. The follow switch still owns live updates.
	var use_pose: bool = view_follow.enabled or steep_seat or (menu == video_menu and not photo_active and video != null \
		and video.geometry != Geometry.Geometry.FLAT and video.centered_with_head and _has_open_media())
	var frame: Variant = InterfaceMove.menu_head(head, use_pose) if head != null else null
	var moved: Variant = null if recenter else interface_move.placement(_menu_key(menu), frame)
	var placed_at := Transform3D(Basis.IDENTITY, Vector3(0, -drop, -1.4))
	# The model viewer's menu opens beside the model, not over it: turned 30 degrees to the right, under the eyes.
	if menu == model_viewer_bar:
		var side := Basis(Vector3.UP, deg_to_rad(-30.0))
		placed_at = Transform3D(side, side * Vector3(0, -0.3, -1.3))
	var pose: Variant = moved if moved != null else (frame * placed_at if frame != null else null)
	if menu == video_menu and moved == null and pose != null and _has_open_media() and not photo_active:
		pose = PlaybackMenuDepth.place(pose, head, _playback_menu_depth_mode())
	var factor := 1.0
	if moved == null and menu in [recent_menu, video_menu, photo_menu]:
		factor = ui_prefs.size_factor(menu == recent_menu)
	if pose == null:
		menu.transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6 - drop, -1.55))
		if factor != 1.0: menu.transform = LayoutPrefs.resized(menu.transform, menu.panel_centre(), factor)
	else:
		if menu == recent_menu and menu is LibraryMenu:
			# Persist only the comfort distance. Recenter returns the panel centre to the
			# current gaze on that sphere; facing() below keeps standard menus upright.
			var offset: Vector3 = -head.basis.z if recenter else pose * menu.panel_centre() - head.origin
			if offset.length_squared() < 0.0001: offset = -head.basis.z
			pose.origin = head.origin + offset.normalized() * _library_distance() - pose.basis * menu.panel_centre()
		if factor != 1.0: pose = LayoutPrefs.resized(pose, menu.panel_centre(), factor)
		menu.global_transform = pose
		menu.set_layout_viewer(head, use_pose)
		view_follow.capture(_menu_key(menu), head, menu.global_transform if menu.is_inside_tree() else pose)

## A disc menu's button area under a ray, unless an app panel is in front of it.
func _disc_menu_uv(hand: String) -> Variant:
	if photo_active or not video or not video.disc.menu_session: return null
	var ray: Variant = _ray(hand)
	if ray == null: return null
	var menu := _active_menu()
	if menu and (_menu_captured(menu) or not menu.ray_hit(ray[0], ray[1]).is_empty()): return null
	return video.disc_menu_uv(ray[0], ray[1])

## The remote's missing keys under a playing disc menu.
func _sync_disc_menu_bar() -> void:
	if not disc_menu_bar: return
	var shown: bool = video != null and not photo_active and video.disc.menu_session and video.media.accepts(video.media.session_id) \
		and video.media.frame_counter > 0 and video.panel.visible and video.geometry == Geometry.Geometry.FLAT
	disc_menu_bar.sync(shown)
	if not shown: return
	disc_menu_bar.place(video.panel, video._flat.size, xr_camera.global_position if xr_camera else video.panel.to_global(Vector3(0, 0, 2.0)))
	for hand in ["left_hand", "right_hand"]:
		_update_side_menu(disc_menu_bar, hand, _ray(hand))

func _disc_menu_bar_press(hand: String) -> bool:
	if not disc_menu_bar or not disc_menu_bar.visible or not _input_focused(): return false
	var ray: Variant = _ray(hand)
	if ray == null: return false
	var menu := _active_menu()
	if menu and (menu.has_pointer_capture() or not menu.ray_hit(ray[0], ray[1]).is_empty()): return false
	if disc_menu_bar.pointer_hit(ray[0], ray[1]).is_empty(): return false
	disc_menu_bar.press_pointer(hand, ray[0], ray[1], true)
	_controller_consumed[hand + "/trigger_click"] = true
	return true

func _on_disc_menu_bar(action: String) -> void:
	if not video or not video.disc.menu_session: return
	match action:
		"top_menu": video.disc_menu.top_menu(video.platform)
		"resume": video.play_disc_main(false)
		"restart": video.play_disc_main(true)
		"eject": _close_current_media()

func _disc_menu_press(hand: String) -> bool:
	if photo_active or not video or not video.disc.menu_session: return false
	var uv: Variant = _disc_menu_uv(hand)
	var sent: bool = uv != null and video.disc_menu.activate(video.platform, uv)
	Log.record("disc_menu_press", {"hand": hand, "result": "sent" if sent else _disc_menu_miss(hand),
		"uv": [snappedf(uv.x, 0.001), snappedf(uv.y, 0.001)] if uv != null else [], "menu": video.disc_menu.state})
	if not sent: return false
	_controller_consumed[hand + "/trigger_click"] = true
	return true

## Why a disc menu press did not reach a button (diagnostics only).
func _disc_menu_miss(hand: String) -> String:
	var ray: Variant = _ray(hand)
	if ray == null: return "no_ray"
	var menu := _active_menu()
	if menu and _menu_captured(menu): return "panel_capture"
	if menu and not menu.ray_hit(ray[0], ray[1]).is_empty(): return "panel_hit"
	if video.disc_menu.bitmap.is_empty(): return "no_buttons"
	if video.screen_uv(ray[0], ray[1]) == null: return "off_screen"
	return "outside_buttons"

var _disc_menu_hover_log_ms := 0
## The pointing ray selects the button under it, as a mouse does on a disc player.
func _disc_menu_hover() -> void:
	if not video or not video.disc.menu_session or not _input_focused(): return
	for hand in ["right_hand", "left_hand"]:
		var uv: Variant = _disc_menu_uv(hand)
		if uv != null:
			video.disc_menu.point(video.platform, uv, Time.get_ticks_msec())
			if Time.get_ticks_msec() >= _disc_menu_hover_log_ms:
				_disc_menu_hover_log_ms = Time.get_ticks_msec() + 2000
				Log.record("disc_menu_hover", {"hand": hand, "uv": [snappedf(uv.x, 0.001), snappedf(uv.y, 0.001)]})
			return

func _active_menu() -> Node3D:
	if pc_desktop and pc_desktop.visible: return pc_desktop
	if toolbox and toolbox.visible: return toolbox
	if ChineseInput.active(): return ChineseInput.popup
	return _menu_under_keyboard()

## The web page the in-app keyboard types into. The keyboard takes only the hands that aim at it, so the
## page can be clicked and scrolled beside it, as under a system keyboard (user, 2027-01-01). Null for
## every other text field: there the keyboard has both hands.
func _keyboard_page() -> Node3D:
	if not ChineseInput.active() or ChineseInput.popup.owner_id != "browser" or _active_menu() != ChineseInput.popup: return null
	if not recent_menu or not recent_menu.web_browser.active(): return null
	var page: Node3D = recent_menu.web_browser.input_host()
	return page if page.has_method("holds") and _menu_under_keyboard() == page else null

## The menu this hand works. With a keyboard over a page, a press keeps its side until it ends, whatever
## the ray crosses; otherwise the ray decides, and one that is lost is the keyboard's.
func _hand_menu(hand: String) -> Node3D:
	var page := _keyboard_page()
	if page == null: return _active_menu()
	if page.holds(hand): return page
	if ChineseInput.popup.holds(hand): return ChineseInput.popup
	var ray: Variant = _ray(hand)
	return page if ray != null and ChineseInput.popup.ray_hit(ray[0], ray[1]).is_empty() else ChineseInput.popup

func _menu_under_keyboard() -> Node3D:
	if doodle and doodle.active and not doodle.music_open: return doodle.panel
	if scenery_menu and scenery_menu.visible: return scenery_menu
	if model_viewer and model_viewer.active and model_viewer_bar.visible: return model_viewer_bar
	if _vr_passthrough_active(): return vr_passthrough_menu
	if puzzle_game and puzzle_game.active: return puzzle_game.input_menu()
	if music_menu and music_menu.visible: return music_menu
	if recent_menu and recent_menu.web_browser.active(): return recent_menu.web_browser.input_host()
	if recent_menu and recent_menu.visible:
		if _library_is_attached(): return recent_menu.get_parent() as Node3D
		return recent_menu
	# Both belong to a picture on show. Asking them otherwise, over ten times a frame, only re-checked that.
	if photo_magazine_controls and (photo_active or photo_magazine_controls.visible):
		var magazine_controls: Node3D = photo_magazine_controls.input_menu()
		if magazine_controls: return magazine_controls
	if puzzle_game and (photo_active or (is_instance_valid(puzzle_game.photo_entry) and puzzle_game.photo_entry.visible)):
		var entry: Node3D=puzzle_game.photo_entry_menu()
		if entry: return entry
	if book and book.active and book.bar.visible: return book.bar
	if player_menu and player_menu.visible:
		return player_menu
	return null

func _library_is_compact() -> bool:
	return recent_menu is LibraryMenu and recent_menu.compact

func _library_is_attached() -> bool:
	return recent_menu is LibraryMenu and recent_menu.get_parent() is PlayerMenu

func _has_open_media() -> bool:
	if photo_active and photo: return not photo.local_uri.is_empty() or photo.loading or not photo.queue.is_empty()
	return video != null and not video.local_uri.is_empty() and video.media.state not in ["closed", "failed"]

func _library_preview_can_run() -> bool:
	if not _input_focused() or _background_app_paused or video.cast_token > 0 or not video.captures.recording.is_empty():
		return false
	if photo_active:
		return photo.library_preview_idle()
	return video.local_uri.is_empty() or video.library_preview_idle()

## Return one visible layer at a time, even when the browser is attached to the player bar.
func _navigate_back() -> void:
	if pc_desktop and pc_desktop.active:
		pc_desktop._back()
		return
	if toolbox and toolbox.visible:
		toolbox.request_close()
		return
	if ChineseInput.active(): ChineseInput.popup.navigate_back(); stick_controls.suspend(); return
	if doodle and doodle.active: doodle.back(); return
	if _vr_passthrough_active(): return
	if _bar_appearance_return and player_menu and player_menu._adjustment == "bar_transparency":
		player_menu._finish_adjustment(); player_menu._adjustment = ""
		_finish_bar_appearance(); return
	_video_control_tap = {}
	stick_controls.suspend()
	if not _grab.is_empty():
		_cancel_pointer(str(_grab.hand))
		return
	var menu := _active_menu()
	if _menu_captured(menu):
		for hand in ControllerBindings.HANDS: menu.cancel_pointer(hand)
		return
	if scenery_menu and scenery_menu.visible:
		if not scenery_menu.navigate_back(): scenery_menu.dismiss()
		return
	if model_viewer and model_viewer.active:
		model_viewer.back(); return
	if music_menu and music_menu.visible:
		if not music_menu.navigate_back(): _close_music_menu()
		return
	# A returned webpage may coexist with leftover player controls. Consume this
	# press on those controls; only a later press belongs to browser history.
	if recent_menu and recent_menu.web_browser.active() and player_menu and player_menu.visible:
		if not player_menu.navigate_back(): player_menu.dismiss()
		return
	if recent_menu and recent_menu.visible:
		if recent_menu.has_method("navigate_back") and recent_menu.navigate_back(): return
		# The library was opened from the book: B goes back to the book, its ring up.
		if book and book.active:
			recent_menu.dismiss(); stick_controls.suspend(); book.bar.open()
			return
		if _has_open_media():
			recent_menu.dismiss()
			_show_player_menu()
		# Without media, retain the last visible library instead of leaving an empty scene.
		return
	if player_menu and player_menu.visible:
		if player_menu.has_method("navigate_back") and player_menu.navigate_back(): return
		if _has_open_media(): _close_viewed_media()
		else: _show_full_library()
	elif _has_open_media():
		_close_viewed_media()
	elif not _has_open_media():
		_show_full_library() # B alone is also a recovery entry for a right-controller-only user.

## B on a picture leaves it the way it leaves a video, bar shown or not. A photo enlarged from
## the wall goes back to the wall first.
func _close_viewed_media() -> void:
	if photo_active and photo.gallery.mode in [2, 3] and photo.gallery.focus >= 0:
		if not photo.gallery.returning:
			if photo.portrait_requested: photo.set_portrait(false)
			photo.gallery.return_focus()
		return
	_close_current_media()

## Login is modal. Restore its existing host once tracking returns, without toggling
## the library (which can reset the account workflow) or enabling continuous follow.
func _sync_login_window(recall: bool = false) -> bool:
	if not is_instance_valid(recent_menu) or not recent_menu is LibraryMenu or recent_menu.account_panel.view != "web": return false
	var panel: RefCounted = recent_menu.account_panel
	if panel.paused or _background_app_paused or not _input_focused() or _head_pose() == null:
		panel.web_recall_pending = true
		return true
	if not recall and not panel.web_recall_pending: return true
	panel.web_recall_pending = false
	panel.web_cancel()
	interface_move.cancel()
	var host: Node3D = recent_menu.get_parent() if _library_is_attached() else recent_menu
	host.show()
	recent_menu.show()
	_place_menu(host, true)
	recent_menu.composition_layout_changed.emit()
	return true

## A missed press should not move a visible page. Allow one-handed recovery when
## the page was left behind and the headset never reported a focus change.
func _recall_missing_login(menu: Node3D) -> bool:
	if not recent_menu is LibraryMenu or recent_menu.account_panel.view != "web": return false
	if menu != recent_menu and not (_library_is_attached() and menu == recent_menu.get_parent()): return false
	var head: Variant = _head_pose()
	if head is Transform3D and recent_menu.is_visible_in_tree():
		var offset: Vector3 = head.affine_inverse() * recent_menu.to_global(recent_menu.panel_centre())
		if preload("res://scripts/web_browser_window.gd").offset_in_view(offset): return false
	return _sync_login_window(true)

func _toggle_player_menu() -> void:
	if ChineseInput.active(): ChineseInput.close("", true); return
	if _vr_passthrough_active(): return
	if scenery_menu and scenery_menu.visible: scenery_menu.dismiss(); return
	if model_viewer and model_viewer.active:
		model_viewer.toggle_menu()
		if model_viewer_bar.visible: _place_menu(model_viewer_bar)
		return
	if _sync_login_window(true): return
	if _controller_context() == "web" and recent_menu.web_browser.recall_cinema_toolbar(): return
	if music_menu and music_menu.visible: _close_music_menu(); return
	if photo_active and photo.inspect:
		_close_photo_inspect()
		return
	# With a book open there are no player controls: the menu key leaves the library for the book's ring.
	if book and book.active and not _has_open_media():
		if recent_menu: recent_menu.dismiss()
		if player_menu and player_menu.visible: player_menu.dismiss()
		stick_controls.suspend(); book.bar.open()
		return
	if player_menu and player_menu.visible:
		player_menu.dismiss()
	else:
		_show_player_menu()

func _show_player_menu() -> void:
	_scene_pinch.cancel()
	if _vr_passthrough_active(): return
	if _sync_login_window(true): return
	if _cinema_interaction_owns(): _move_host().suspend(); stick_controls.suspend()
	if music_menu: music_menu.dismiss()
	memory_swipe.cancel()
	if photo: photo.gallery.cancel_all()
	if recent_menu:
		recent_menu.dismiss()
	if player_menu and not player_menu.visible:
		_menu_touched_ms = Time.get_ticks_msec()
		player_menu.toggle()
		# Build the current bar before locating its centre. A never-opened photo bar
		# still has RayMenu's placeholder backdrop and would otherwise face the wrong point.
		_place_menu(player_menu)
		if mouse_pointer.owning:
			# Draw immediately even if the controls opened after this frame's hover pass.
			_update_menu_pointer(MousePointer.HAND)

func _browser_keeps_cinema_video() -> bool:
	return _cinema_scene_active() and not photo_active and video != null and not video.local_uri.is_empty() and video.geometry == Geometry.Geometry.FLAT

func _on_web_browser_opened() -> void:
	# A speed test must not share the line with the film the cinema would keep playing.
	if recent_menu is LibraryMenu and recent_menu.browser_pauses_video: video.pause_for_speed_test()
	elif not _browser_keeps_cinema_video(): video.pause_playback()

func _show_recent_menu() -> void:
	if _vr_passthrough_active(): return
	if _sync_login_window(true): return
	memory_swipe.cancel()
	if photo: photo.gallery.cancel_all()
	if photo_active and photo.inspect: _close_photo_inspect(false)
	if recent_menu is LibraryMenu and _has_open_media():
		if photo_active: _photo_open_hide_controls = false
		if player_menu.has_expanded_library():
			recent_menu.dismiss(); stick_controls.suspend(); return
		_show_player_menu()
		player_menu.refresh_layout_reference()
		player_menu._reset_navigation(); player_menu.refresh(); player_menu.expanded_library = recent_menu
		if recent_menu.get_parent() != player_menu: recent_menu.reparent(player_menu, false)
		recent_menu.playback_expanded = false
		recent_menu.show_playback_files(true, _playback_browser_cursor())
		recent_menu.visible = true
		recent_menu.composition_layout_changed.emit()
		stick_controls.suspend(); _menu_touched_ms = Time.get_ticks_msec()
		return
	_show_full_library()

func _show_full_library() -> void:
	if _vr_passthrough_active(): return
	if music_menu: music_menu.dismiss()
	var was_attached := _library_is_attached()
	if recent_menu is LibraryMenu: recent_menu.playback_expanded = false
	if player_menu:
		player_menu.dismiss()
	if mono_menu_capture: mono_menu_capture.stop()
	if was_attached:
		recent_menu.hide_for_layout()
		if recent_menu.get_parent() != self: recent_menu.reparent(self, false)
		recent_menu.set_compact(false)
		_place_menu(recent_menu)
		recent_menu.visible = true; recent_menu.refresh()
		recent_menu.composition_layout_changed.emit()
	if recent_menu and not recent_menu.visible:
		_place_menu(recent_menu)
		recent_menu.toggle()
	stick_controls.suspend()

func _toggle_library_layout() -> void:
	if not recent_menu is LibraryMenu: return
	if not _has_open_media():
		_show_full_library()
		return
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	var expand: bool = _library_is_compact()
	player_menu.refresh_layout_reference()
	recent_menu.hide_for_layout()
	recent_menu.playback_controls_pose = null
	recent_menu.playback_expanded = expand
	if recent_menu.get_parent() != player_menu: recent_menu.reparent(player_menu, false)
	player_menu.visible = true; player_menu.refresh()
	recent_menu.set_compact(not expand)
	recent_menu.visible = true; recent_menu.refresh()
	recent_menu.composition_layout_changed.emit()
	_menu_touched_ms = Time.get_ticks_msec()

func _on_directory_order_changed() -> void:
	if not _has_open_media() or not recent_menu is LibraryMenu: return
	if not photo_active and video_queue_pages.context.has("episode"): return
	if recent_menu.archives.browsing and photo_active and photo.archive_mode:
		photo.reorder(recent_menu.archives.image_queue(), {})
		if player_menu: player_menu.refresh()
		return
	var captured: Dictionary = recent_menu._playback_context
	if captured.get("section", -1) != recent_menu.section or captured.get("location", "") != recent_menu._filter_location(): return
	var context: Dictionary = recent_menu.photo_directory_context()
	if photo_active:
		photo.reorder(recent_menu.image_queue(), context)
	else:
		_cancel_video_queue_wait()
		if not context.is_empty(): _start_video_directory(context, true)
		else:
			video_queue.assign(recent_menu.video_queue())
			video_queue_pages.capture(recent_menu, video.local_uri)
	recent_menu.remember_playback_context(_viewer().local_uri)
	if player_menu: player_menu.refresh()

func _start_video_directory(context: Dictionary, reorder: bool = false) -> void:
	if not video_directory:
		video_directory = preload("res://scripts/photo_directory.gd").new()
		add_child(video_directory)
		video_directory.completed.connect(_on_video_directory)
	_video_directory_reorder = reorder
	_video_directory_location = video.source_location.duplicate(true)
	video_directory.platform = video.platform
	var query := context.duplicate(true); query.kind = "video"
	video_directory.start(query)

func _on_video_directory(entries: Array[Dictionary], complete: bool, _error: String) -> void:
	var reordered := _video_directory_reorder; _video_directory_reorder = false
	var episode: Dictionary = video_queue_pages.context.get("episode", {})
	if not episode.is_empty() and complete:
		entries = preload("res://scripts/media_server_episodes.gd").ordered(episode, entries, true)
	if photo_active or video.local_uri.is_empty() or not complete or not entries.any(func(row):return str(row.uri) == video.local_uri):
		if _video_queue_wait.has("season_direction"): _cancel_video_queue_wait()
		return
	if episode.is_empty() and not reordered and not preload("res://scripts/library_order.gd").preserves_order(video_queue, entries): return
	var waiting: Dictionary = _video_queue_wait.duplicate(true) if _valid_video_queue_wait() else {}
	_cancel_video_queue_wait()
	if episode.is_empty(): video_queue_pages.context = {}
	video_queue.clear()
	for row in entries:
		var metadata := row.duplicate(true); metadata.location = _video_directory_location.duplicate(true)
		if not episode.is_empty(): metadata.location.item_id = row.id
		video_queue.append({"uri":str(row.uri),"title":str(row.title),"metadata":metadata})
	if waiting.get("season_direction", 0) == -1: _navigate_video(-1)
	elif not waiting.is_empty(): _advance_video_queue(bool(waiting.get("automatic", false)))
	video.changed.emit()

func _playback_browser_cursor() -> Dictionary:
	if photo_active: return photo.directory.cursor(photo.local_uri)
	if video_directory:
		var cursor: Dictionary = video_directory.cursor(video.local_uri)
		if not cursor.is_empty(): return cursor
	if video_queue_pages.context.get("type", "") != "cloud": return {}
	var context: Dictionary = video_queue_pages.context
	for entry in video_queue:
		if str(entry.uri) == video.local_uri:
			return {"path":context.path,"order":context.order,"offsets":context.get("offsets", []).duplicate(),
				"offset":entry.get("metadata", {}).get("browse_offset", context.get("offset", 0))}
	return {}

func _close_current_media(restore_browser: bool = true) -> void:
	_external_video_uri = ""
	if is_instance_valid(airplay_session) and airplay_session.player_mode:
		airplay_session.return_to_pip(true)
		video.close_video(); video.cast_token = 0; video.cast_navigation = {}
		if player_menu: player_menu.dismiss()
		_clear_controls_locks(); stick_controls.suspend()
		_show_full_library(); cast_session.refresh()
		return
	if restore_browser and recent_menu and recent_menu.web_browser.has_playback_return(video.local_uri):
		_return_to_web_video(false, video.local_uri); return
	if not restore_browser and recent_menu: recent_menu.web_browser.playback_selected("")
	if cast_session.token > 0: cast_session.detach()
	_clear_controls_locks()
	if puzzle_game and puzzle_game.active:
		puzzle_game.finish()
		if puzzle_game.active: return
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	if player_menu: player_menu.dismiss()
	# Restoring the browser rebuilds its rows immediately. Checkpoint first so
	# returning within the history-save interval cannot draw the old resume point.
	if not photo_active: video.checkpoint_playback()
	var resume_clip: bool = restore_browser and _reviewing_clip()
	var resume_camera: bool = resume_clip or (restore_browser and photo_active and photo.camera_review)
	_camera_clips = []
	var returning: bool = restore_browser and not resume_camera and recent_menu is LibraryMenu and _has_open_media()
	if returning:
		recent_menu.show_playback_files(true, _playback_browser_cursor())
		recent_menu.collections.reveal_uri = photo.archive_origin if photo_active and photo.archive_mode and not photo.archive_browser_session else _viewer().local_uri
		recent_menu.collections.reveal_pending = false
		recent_menu.set_compact(false)
	if video_directory: video_directory.cancel()
	if photo_active:
		photo.close_image(); photo_active = false; player_menu = video_menu
		if resume_camera:
			_open_toolbox("stereo",true)
			return
		# Release the photo's temporary immersive or portrait presentation before placing the library.
		_update_background()
	else:
		video.close_video()
		if resume_clip:
			_open_toolbox("stereo",true,true)
			return
	if recent_menu is LibraryMenu: recent_menu.returning_from_playback = returning
	_show_full_library()
	if recent_menu is LibraryMenu:
		recent_menu.returning_from_playback = false
		recent_menu._playback_context.clear()

func _restore_subtitle_settings() -> void:
	video.subtitle_auto_load = bool(settings.get_value("subtitles", "auto_load", true))
	video.subtitle_below_screen = bool(settings.get_value("subtitles", "below_screen", false))
	var backdrop: Variant = settings.get_value("subtitles", "backdrop", false)
	video.subtitle_backdrop = backdrop is bool and backdrop
	video.subtitle_eye = video.SubtitleDepth.eye(settings.get_value("subtitles", "eye", 0))
	video.subtitle_pop_out = video.SubtitleDepth.pop_out(settings.get_value("subtitles", "pop_out_percent", video.SubtitleDepth.DEFAULT_POP_OUT))
	video.subtitle_distance = float(settings.get_value("subtitles", "distance", 5.0))
	video.subtitle_follow_view = bool(settings.get_value("subtitles", "follow_view", false))
	video.subtitle_follow_horizontal_offset = video.SubtitleDepth.restore_follow(settings, false)
	video.subtitle_follow_vertical_offset = video.SubtitleDepth.restore_follow(settings, true)
	video.set_stereo_focus(float(settings.get_value("video", "stereo_focus_distance", video.stereo_focus)))
	video.set_stereo_focus_mode(int(settings.get_value("video", "stereo_focus_mode", 0)))
	video.set_space_lock(bool(settings.get_value("video", "space_lock", false)))
	video.insta360_steady = bool(settings.get_value("video", "insta360_steady", true))
	video.captures.view = CaptureView.load_value(settings)
	video.captures.clip_view = CaptureView.load_value(settings, CaptureView.CLIPS)
	video.captures.name_rule = CaptureName.load_value(settings)
	video.set_space_lock_distance(float(settings.get_value("video", "space_lock_distance", video.SpaceLock.DEFAULT_RADIUS)))
	video.subtitle_position = video.SubtitleDepth.restore_position(settings)
	video.subtitle_horizontal_center = video.SubtitleDepth.restore_center(settings, false)
	video.subtitle_vertical_center = video.SubtitleDepth.restore_center(settings, true)
	video.subtitle_size = video.SubtitleStyle.size_ratio(float(settings.get_value("subtitles", "size", 1.0)))
	video.subtitle_style = video.SubtitleStyle.normalize(settings.get_value("subtitles", "style", video.SubtitleStyle.DEFAULT))
	video.subtitle_transparency = float(settings.get_value("subtitles", "transparency", 0.0))
	video.subtitle_pgs_tint = video.SubtitleStyle.normalize_pgs(settings.get_value("subtitles", "pgs_tint", video.SubtitleStyle.PGS_DEFAULT))
	video.subtitle_line = video.SubtitleStyle.normalize_line(settings.get_value("subtitles", "line", 0))
	video.subtitle_flat_position = float(settings.get_value("subtitles", "flat_position", 0.0))
	video.subtitle_direction = int(settings.get_value("subtitles", "direction", 0))

## Video 2D->3D view: "fill" warps forward and fills the uncovered background; "stretch" samples
## through the near map, stretching the background edge (no fill). "stretch" is the default (user
## choice after headset tests, 2026-10-30).
const DEPTH_RENDER_MODES := ["fill", "stretch"]
const DepthEdgeSteady := preload("res://scripts/depth_edge_steady.gd")
const DepthFullSize := preload("res://scripts/depth_full_size.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
## Where the 2D to 3D depth model runs: the user's choice, else the CPU, on PICO Space Pro the GPU.
var depth_gpu_default := false
var _depth_gpu_default_read := false
func _depth_backend() -> String:
	if not _depth_gpu_default_read and Engine.has_singleton("QuestPlayer"): # asked before platform_plugin is set
		_depth_gpu_default_read = true
		var plugin: Object = Engine.get_singleton("QuestPlayer")
		depth_gpu_default = PlatformMethods.supports(plugin, "depth_gpu_default") and bool(plugin.depth_gpu_default())
	return DepthBackend.load_value(settings, depth_gpu_default)

const MatteBackend := preload("res://scripts/matte_backend.gd")
const MatteModel := preload("res://scripts/matte_model.gd")
## Where the matting model of AI portrait passthrough runs: the user's choice, by default the chip (matte_backend.gd).
func _matte_backend() -> String:
	return MatteBackend.load_value(settings, low_end_gpu)

## Everything a model's first preparation depends on, before the launch warm-up asks for one. Set after it, the
## headsets that matte on the CPU spent their first launch compiling a GPU model they never run (user logs:
## 44 s to minutes on XR2 Gen 1), and pictures, pages and Space Pro videos waited behind it for their 3D.
## A depth model on the GPU compiles first (RvmWarmup waits for it): 2D to 3D is the effect most viewers try.
func _apply_model_settings(plugin: Object) -> void:
	if PlatformMethods.supports(plugin, "set_rvm_model"): plugin.set_rvm_model(MatteModel.load_value(settings))
	if PlatformMethods.supports(plugin, "set_rvm_fp32"):
		plugin.set_rvm_fp32(Quality.alpha_fp32(Quality.load_alpha_precision(settings)))
	var depth_cpu := _depth_backend() == DepthBackend.CPU
	if PlatformMethods.supports(plugin, "set_depth_backend"): plugin.set_depth_backend(depth_cpu)
	if PlatformMethods.supports(plugin, "set_depth_model"): plugin.set_depth_model(DepthModel.load_value(settings) == DepthModel.OWN)
	if PlatformMethods.supports(plugin, "set_matte_backend"):
		plugin.set_matte_backend(_matte_backend() == MatteBackend.CPU)
	if not depth_cpu and PlatformMethods.supports(plugin, "warm_depth"): plugin.warm_depth()
const DepthEdgeFade := preload("res://scripts/depth_edge_fade.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const DepthSweep := preload("res://scripts/depth_sweep.gd")
const DEPTH_RENDER_DEFAULT := "stretch"
## Every panel with 2D to 3D controls shows and sets this one choice; videos, pictures and scene pictures follow
## DepthEyes.current by themselves, web pages and streams the native one.
func _set_depth_eyes(value: Variant) -> void:
	DepthEyes.current = DepthEyes.normalize(value)
	settings.set_value("video", DepthEyes.KEY, DepthEyes.current); settings.save(settings_path)
	if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_eyes"):
		platform_plugin.set_depth_eyes(DepthEyes.mode())
	if recent_menu:
		recent_menu.refresh()
		if recent_menu.web_browser:
			for page in recent_menu.web_browser.windows.values(): page.refresh()
	for panel in [player_menu, photo_menu, pc_desktop]:
		if is_instance_valid(panel): panel.refresh()
func _depth_render_mode() -> String:
	var mode := str(settings.get_value("video", "depth_render", DEPTH_RENDER_DEFAULT))
	return mode if mode in DEPTH_RENDER_MODES else DEPTH_RENDER_DEFAULT

## Diagnostic log (Settings > General): the plugin's last result per action.
var diagnostic_state := {}
## The one-tap log of a failure (player failure panel, browser after a Beta failure), keyed by the
## failure it reports: busy, code, error, path, save_error. Changed in place: the library menu holds it too.
var quick_upload := {}
## Who asked for each pending log action ("settings" or "quick"): one plugin worker answers in order.
var _diagnostic_origins: Array[String] = []

## Versions and the settings that shape playback, on top of the log.
func _diagnostic_header() -> String:
	var xr: Dictionary = display.capabilities() if display.has_method("capabilities") else {}
	var info := {"version": str(ProjectSettings.get_setting("application/config/version", "")), "debug": OS.is_debug_build(),
		"gpu": gpu_adapter, "package": display.package_kind(), "wrong_package": display.on_wrong_package(), "low_end_gpu": low_end_gpu, DepthModel.KEY: DepthModel.load_value(settings), DepthBackend.KEY: _depth_backend(), "depth_backend_chosen": settings.has_section_key("video", DepthBackend.KEY), MatteBackend.KEY: _matte_backend(), MatteModel.KEY: MatteModel.load_value(settings), "matte_backend_chosen": settings.has_section_key("alpha", MatteBackend.KEY), "memory_mode": Quality.load_memory_choice(settings), "memory_saver": memory_saver,
		"render_scale": display.render_scale, "refresh_cap": _refresh_cap(xr.get("refresh_rates", [])), "output_width": Quality.load_output_choice(settings),
		"alpha_fps": _alpha_fps(), "alpha_profile": video.default_profile, "background": str(settings.get_value("appearance", "background", "")),
		"language": I18n.choice, "ui_language": I18n.language, "system_locale": OS.get_locale(), "xr": xr, "ui_layout": ui_prefs.diagnostics(_active_menu()),
		LayerRoute.KEY: "eye_buffer" if LayerRoute.eye_buffer else "layers",
		"controller_input": _controller_input_report(), "hand_gestures": hand_gestures.snapshot(), "hand_trial": hand_trial.snapshot(), "gaze_pinch": gaze_pinch.snapshot()}
	if scene_import:
		var scene: Dictionary = scene_import.diagnostic()
		if not scene.is_empty(): info["scene_import"] = scene
	if recent_menu:
		var thumbnails: Dictionary = recent_menu.thumbnail_prefetch.diagnostics_snapshot()
		if not thumbnails.is_empty(): info["library_thumbnails"] = thumbnails
	return "Player: " + JSON.stringify(info)

func _on_diagnostic_log(payload: String) -> void:
	var origin: String = _diagnostic_origins.pop_front() if not _diagnostic_origins.is_empty() else "settings"
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary: return
	if origin == "quick":
		_on_quick_diagnostic(result); return
	diagnostic_state.erase("busy")
	var ok := bool(result.get("ok", false))
	match str(result.get("action", "")):
		"save":
			diagnostic_state["path"] = str(result.get("path", "")) if ok else ""
			if ok: diagnostic_state.erase("save_error")
			else: diagnostic_state["save_error"] = I18n.t("Could not save")
		"share":
			if ok:
				diagnostic_state["url"] = str(result.get("url", "")); diagnostic_state.erase("share_error")
				var until := int(float(result.get("expires_ms", 0)) / 1000.0) + int(Time.get_time_zone_from_system().get("bias", 0)) * 60
				diagnostic_state["until"] = Time.get_time_string_from_unix_time(until).left(5)
			else: diagnostic_state.erase("url"); diagnostic_state["share_error"] = I18n.t("Connect to Wi-Fi first")
		"upload":
			diagnostic_state["code"] = str(result.get("code", "")) if ok else ""
			# A sent report starts the next one empty; a failed one keeps what the user chose and typed.
			if ok:
				for key in ["upload_error", "category", "note"]: diagnostic_state.erase(key)
			else: diagnostic_state["upload_error"] = I18n.t(Log.upload_failure(str(result.get("error", "")), _yvr_openxr, false))
		"stop":
			diagnostic_state.erase("url")
		"recent":
			if ok: diagnostic_state["lines"] = result.get("lines", [])
	if recent_menu and recent_menu.visible: recent_menu.refresh()

## One tap sends the log of the failure in front of the user: the problem type follows the failure and
## [report] rides on top of the log. [action] is "upload", or "save" once an upload of it has failed.
func quick_diagnostic(identity: String, action: String, report: Dictionary) -> void:
	if identity.is_empty() or action not in ["upload", "save"]: return
	if not platform_plugin or not PlatformMethods.supports(platform_plugin, "diagnostic_log"): return
	if str(quick_upload.get("identity", "")) != identity:
		quick_upload.clear(); quick_upload["identity"] = identity
	# One log per failure: a sent or saved one stays, a busy one is not asked twice.
	if quick_upload.has("busy") or quick_upload.has("code") or (action == "save" and quick_upload.has("path")): return
	for key in ["error", "save_error"]: quick_upload.erase(key)
	quick_upload["busy"] = action
	_diagnostic_origins.append("quick")
	var header := "Report: " + JSON.stringify(report.merged({"note": ""})) + "\n" + _diagnostic_header()
	if video: video.network.report(false) # the failure in front of the user: its readings go with the log
	platform_plugin.diagnostic_log(action, header, bool(diagnostic_state.get("full", false)))
	_quick_diagnostic_changed()

func _on_quick_diagnostic(result: Dictionary) -> void:
	quick_upload.erase("busy")
	var ok := bool(result.get("ok", false))
	match str(result.get("action", "")):
		"upload":
			if ok: quick_upload["code"] = str(result.get("code", ""))
			else: quick_upload["error"] = I18n.t(Log.upload_failure(str(result.get("error", "")), _yvr_openxr, true))
		"save":
			if ok: quick_upload["path"] = str(result.get("path", ""))
			else: quick_upload["save_error"] = I18n.t("Could not save")
	_quick_diagnostic_changed()

func _quick_diagnostic_changed() -> void:
	if player_menu and player_menu.visible: player_menu.refresh_values()

## The failure the player panel shows: the session and its message tell one failure from the next.
func _failure_identity() -> String:
	return "video:%d:%s" % [video.media.session_id, _menu_error()]

func _failure_report() -> Dictionary:
	var failure: Dictionary = video.media.error_report if video.picker_error.is_empty() else {}
	return {"category": PlaybackErrors.report_category(failure, video.picker_error), "trigger": "failure_panel",
		"ui_layout": _failed_layout if _failed_layout_identity == _failure_identity() else ui_prefs.diagnostics(_active_menu()),
		"source": source_scheme(video.local_uri), "error": video.picker_error if not video.picker_error.is_empty() else video.media.error, "failure": failure}

## The kind of source a failed address was, never the address: "smb", "https", "content", "file".
static func source_scheme(uri: String) -> String:
	if uri.is_empty(): return ""
	if not uri.contains("://"): return "file"
	var scheme := uri.get_slice("://", 0).to_lower()
	return scheme if scheme.length() <= 16 and RegEx.create_from_string("^[a-z][a-z0-9+.-]*$").search(scheme) else "other"

## Output width and memory saver for sources opened from now on.
func _apply_memory_mode(plugin: Object) -> void:
	var total_mb := int(plugin.total_memory_mb()) if plugin and PlatformMethods.supports(plugin, "total_memory_mb") else 0
	memory_saver = Quality.memory_saver(Quality.load_memory_choice(settings), low_end_gpu, total_mb)
	if not plugin: return
	if PlatformMethods.supports(plugin, "set_mpv_memory_saver"): plugin.set_mpv_memory_saver(memory_saver)
	if video: video.alpha_copy_packed = memory_saver
	var output_cap := Quality.output_width(Quality.load_output_choice(settings), low_end_gpu or memory_saver, QiyuController.runtime)
	if video: video.output_cap = output_cap
	plugin.set_mpv_output_width(output_cap)
	# Insta360 panoramas: Auto does not lower them on the slower headsets or with the memory saver; a chosen size holds.
	if PlatformMethods.supports(plugin, "set_mpv_insv_output_width"):
		plugin.set_mpv_insv_output_width(Quality.output_width(Quality.load_output_choice(settings), false, QiyuController.runtime))

## New videos start in these languages; the video already open keeps its tracks.
func _apply_track_languages() -> void:
	video.track_preferences = TrackLanguage.preferences(settings)

func _restore_seek_settings() -> void:
	video.seek_mode = video.SeekPolicy.normalize(settings.get_value("video", "seek_mode", video.SeekPolicy.SPEED))
	video.bookmark_seek_mode = video.SeekPolicy.bookmark_override(settings.get_value("video", "bookmark_seek_mode", video.SeekPolicy.GLOBAL))
	video.set_hdr_to_sdr(str(settings.get_value("video", "hdr_to_sdr", "")))
	_apply_track_languages()

func _restore_playback_speed() -> void:
	var saved: Variant = settings.get_value("video", "playback_speed", 1.0)
	var valid := (saved is float or saved is int) and is_finite(float(saved)) and float(saved) >= 0.25 and float(saved) <= 3.0
	video.preferred_playback_speed = float(saved) if valid else 1.0
	video.playback_speed = video.preferred_playback_speed

## The lengths last set, offered to a folder that has none of its own.
func _restore_skip_range() -> void:
	var longest: int = video.skip_range.LONGEST_S
	video.skip_range.last = Vector2i(clampi(int(settings.get_value("video", "skip_intro_seconds", 0)), 0, longest),
		clampi(int(settings.get_value("video", "skip_outro_seconds", 0)), 0, longest)) * 1000

func _save_skip_range() -> void:
	if not video.skip_range.commit(): Log.record("skip_range_save_failed", {"error": video.skip_range.memory.last_error})
	settings.set_value("video", "skip_intro_seconds", video.skip_range.last.x / 1000)
	settings.set_value("video", "skip_outro_seconds", video.skip_range.last.y / 1000)

## The scene menu polls on the XR thread. Keep its settings independent of
## speech, subtitle jobs, model readiness and display capability queries.
func _scenery_settings() -> Dictionary:
	return {
		"background": background.choice if background else "cinema",
		"background_custom": background.has_custom() if background else false,
		"background_title": background.custom_title if background else "",
		"background_yaw": background.yaw if background else 0.0,
		"background_brightness": background.brightness if background else 1.0,
		"background_loading": background.loading if background else false,
		"background_error": background.error if background else "",
		"cinema_lights": str(settings.get_value("appearance", "cinema_lights", "auto")),
		"cinema_screen_light": _cinema_screen_light(),
		"cinema_viewing_brightness": str(settings.get_value("appearance", "cinema_viewing_brightness", "low")),
		"cinema_ready": cinema_environment.is_ready if cinema_environment else false,
		"cinema_loading": cinema_environment.loading if cinema_environment else false,
		"cinema_error": cinema_environment.error if cinema_environment else "",
		"cinema_interaction": cinema_environment.interaction if cinema_environment else "watch",
		"cinema_seat": str(cinema_environment.snapshot().get("seat", "")) if cinema_environment else "",
		"concert_color": str(settings.get_value("galaxy_concert","color","#37ecfa")),
		"concert_wave": settings.get_value("galaxy_concert","wave",false) == true,
		"concert_lights": settings.get_value("galaxy_concert","lights",true) == true,
		"concert_volume": _concert_volume(),
		"terrace": _terrace_options(),
		"beach_time_mode": _beach_time_mode(),
		"beach_volume": _beach_volume(),
		"beach_screen_light": float(settings.get_value("private_beach", "screen_light", 1.0)),
		"beach_screen": _beach_screen_values(),
		"beach_screen_default": _beach_screen_values(true),
		"beach_screen_loading": beach_environment.beach.screen_loading if beach_environment else false,
		"beach_screen_error": beach_environment.beach.screen_error if beach_environment else ""}

func _library_settings() -> Dictionary:
	var rates := display.available_refresh_rates()
	var state := {"subtitle_defaults": subtitle_tasks.snapshot() if subtitle_tasks else {},"cloud_page_sizes": settings.get_value("library", "cloud_page_sizes", {}), "output_width": Quality.load_output_choice(settings), "memory_mode": Quality.load_memory_choice(settings), "diagnostic_log": diagnostic_state, "alpha_fps": _alpha_fps(),
		"photo_originals_mb": LibraryMenu.original_limit(settings.get_value("photo", "originals_mb", LibraryMenu.ORIGINAL_LIMIT)),
		"watch_color": WristWatch.Palette.load_choice(settings),
		"color_theme": UiTheme.current,
		"playback_menu_depth": PlaybackMenuDepth.load_mode(settings),
		"stick_seek_overlay": bool(settings.get_value("ui", "stick_seek_overlay", true)),
		"immersive_adjustment_gauges": bool(settings.get_value("ui", "immersive_adjustment_gauges", true)),
		ScreenAdjustmentGrid.MEDIA_KEY: ScreenAdjustmentGrid.load_media(settings),
		"grid_in_3d_scenes": settings.get_value("ui", "grid_in_3d_scenes", false),
		"qiyu": QiyuController.runtime,
		QiyuController.SHADOW_LIFT_KEY: QiyuController.shadow_lift,
		"qiyu_sharp_supported": QiyuController.sharp_supported, "qiyu_sharp_running": QiyuController.sharp,
		"qiyu_fixed_eye_buffer": QiyuController.fixed_eye_buffer(),
		QiyuController.SHARP_KEY: QiyuController.sharp_wanted(settings),
		"yvr_vr_layer_supported": video.video_layer != null and YvrVrLayer.supported(video.platform),
		"yvr_vr_layer": video.video_layer.yvr_trial.mode if video.video_layer else 0,
		LayerRoute.KEY: LayerRoute.EYE_BUFFER if LayerRoute.eye_buffer else LayerRoute.LAYERS,
		"layer_route_supported": LayerRoute.offered(video.platform) and video.video_layer != null and video.video_layer.offered(),
		"yvr_vr_layer_refused": video.video_layer != null and video.video_layer.yvr_trial.state == "refused",
		"bar_transparency": float(settings.get_value("ui", "bar_transparency", 14.0)),
		"library_backdrop": str(settings.get_value("ui", "library_backdrop", "slideshow")),
		ServerPlayback.INTERVAL_KEY: ServerPlayback.load_interval(settings),
		"voice_manager": video.narration.voice_manager_snapshot(),
		"alpha_profile": video.default_profile, "alpha_profile_default": _alpha_profile_default(), "alpha_fps_default": _alpha_fps_default(),
		"alpha_precision": Quality.load_alpha_precision(settings), "alpha_warming": video.warming.keys(),
		"alpha_keep_background": _alpha_keep_background(),
		"alpha_auto_from_filename": video.auto_passthrough_from_filename,
		"video_matching": video.layout_match_settings(),
		"alpha_cold": video.ALPHA_PROFILES.filter(func(p): return not video.profile_ready(p)),
		"alpha_feather": _alpha_edge_value("alpha_feather"), "alpha_shrink": _alpha_edge_value("alpha_shrink"), "alpha_mask_blend": _alpha_mask_blend(),
		"show_status_info": bool(settings.get_value("ui", "show_status_info", true)),
		"hand_model": str(settings.get_value("ui", "hand_model", "auto")),
		"show_fps": fps_overlay != null and fps_overlay.visible,
		"display_quality": display_quality, "display_quality_pending": not is_equal_approx(display.render_scale, Quality.render_scale(display_quality, low_end_gpu, QiyuController.runtime or QiyuController.sharp)),
		"dynamic_resolution": display.dynamic_resolution,
		"scene_foveation": display.scene_foveation,
		"sharpness": Quality.load_video_sharpness(settings),
		"supersampling": Quality.load_supersampling(settings, low_end_gpu),
		"refresh_cap": _refresh_cap(rates), "low_end_gpu": low_end_gpu, "refresh_rates": rates, "pico": _pico_build,
		"history": video.history_enabled, "privacy_mode": Privacy.mode, "file_settings_memory": Privacy.file_settings, "favorites_lock_level": favorites.lock_level if favorites else "relaxed",
		"library_restore_position": bool(settings.get_value("library", "restore_position", true)),
		"external_videos": bool(settings.get_value("library", "external_videos", true)) if video.PlatformMethods.supports(video.platform, "external_playback_offer") else null,
		"airplay_require_password": bool(settings.get_value("casting", "airplay_require_password", false)),
		"show_typed_passwords": bool(settings.get_value("privacy", "show_typed_passwords", false)),
		"seek_mode": video.SeekPolicy.normalize(video.seek_mode),
		"subtitle_auto_load": video.subtitle_auto_load,
		SoundField.KEY: video.film_sound.preference if video.film_sound.supported(video.platform) else null,
		SoundStage.KEY: sound_stage.enabled if SoundStage.supported(video.platform) else null,
		SoundEars.KEY: sound_ears.ears if SoundEars.supported(video.platform) else null,
		"hdr_to_sdr": video.hdr_to_sdr_mode(),
		SeekStep.KEY: SeekStep.seconds(settings),
		CaptureView.KEY: video.captures.view if video.captures.views_supported() else null,
		CaptureView.CLIPS: video.captures.clip_view if video.captures.views_supported() else null,
		CaptureName.KEY: video.captures.name_rule if video.captures.names_supported() else null,
		SpeedHold.KEY: SpeedHold.load_rate(settings),
		"scene_body_height": scene_import.body_height if scene_import != null else 0.0,
		"depth_render": _depth_render_mode(),
		DepthEdgeSteady.KEY: DepthEdgeSteady.load_enabled(settings),
		DepthEdgeFade.KEY: DepthEdgeFade.load_enabled(settings),
		DepthEyes.KEY: DepthEyes.current,
		DepthMotion.KEY: DepthMotion.load_value(settings),
		DepthFullSize.KEY: DepthFullSize.load_enabled(settings, modern_gpu),
		DepthModel.KEY: DepthModel.load_value(settings),
		DepthBackend.KEY: _depth_backend(),
		MatteBackend.KEY: _matte_backend(),
		MatteModel.KEY: MatteModel.load_value(settings),
		"depth_position_default": video.depth_position,
		"depth_foreground_default": video.depth_foreground,
		"video_auto_3d": video.default_auto_depth,
		DepthSweep.KEY: DepthSweep.load_enabled(settings),
		"depth_text_protection": false,
		"subtitle_eye": video.subtitle_eye, "subtitle_pop_out": video.subtitle_pop_out,
		"subtitle_backdrop": video.subtitle_backdrop,
		"subtitle_distance": video.subtitle_distance, "subtitle_follow_view": video.subtitle_follow_view,
		"subtitle_position": video.subtitle_position,
		"subtitle_horizontal_position": video.subtitle_horizontal_position,
		"subtitle_vertical_position": video.subtitle_vertical_position,
		"subtitle_direction": video.subtitle_direction,
		"subtitle_size": video.subtitle_size * 100.0,
		"subtitle_style": video.subtitle_style,
		"subtitle_transparency": video.subtitle_transparency,
		"subtitle_pgs_tint": video.subtitle_pgs_tint,
		"subtitle_line": video.subtitle_line,
		"version": str(ProjectSettings.get_setting("application/config/version", ""))}
	state.merge(_scenery_settings())
	state.merge(video.danmaku.preferences())
	state.merge(video.track_preferences)
	return state

func _sync_airplay_password() -> void:
	if PlatformMethods.supports(platform_plugin, "airplay_receiver_require_password"):
		platform_plugin.airplay_receiver_require_password(bool(settings.get_value("casting", "airplay_require_password", false)))

func _save_toolbar() -> void:
	if not ui_prefs.modern(): return
	ui_prefs.store_toolbar(settings)
	settings.save(settings_path)
	# The editor redraws its own host after emitting. Only a second visible
	# surface needs a refresh (Display opened while a video is playing).
	if recent_menu.visible and video_menu.visible: _refresh_ui_layout.call_deferred(false)

func _resize_ui_hosts(previous: String) -> void:
	if previous == ui_prefs.layout: return
	var old := LayoutPrefs.new()
	old.layout = previous
	old.library_zoom = ui_prefs.library_zoom
	for host: Node3D in [recent_menu, video_menu, photo_menu]:
		if not is_instance_valid(host): continue
		var library := host == recent_menu
		var factor := ui_prefs.size_factor(library) / old.size_factor(library)
		_rescale_ui_host(host, Vector3(0.13, 0, 0) if library else Vector3(0, -0.025, 0), factor)

func _rescale_ui_host(host: Node3D, centre: Vector3, factor: float) -> void:
	var modes := PlaybackMenuDepth.MODES if host == video_menu else [PlaybackMenuDepth.DEFAULT]
	for mode in modes:
		var key := _menu_depth_key(host, mode)
		if interface_move.placements.has(key):
			interface_move.placements[key] = LayoutPrefs.resized(interface_move.placements[key], centre, factor)
		view_follow.forget(key)
	if host == recent_menu and _library_is_attached(): return
	if host == video_menu and not _cinema_transport_saved.is_empty():
		var saved := _cinema_transport_saved
		saved.pose = LayoutPrefs.resized(saved.pose, centre, factor)
		if saved.locks.get("space_pose") is Transform3D:
			saved.locks.space_pose = LayoutPrefs.resized(saved.locks.space_pose, centre, factor)
		host._cinema_popup_centres.clear()
	var original := host.global_transform
	host.global_transform = LayoutPrefs.resized(original, centre, factor)
	if host.has_meta("space_pose"):
		host.set_meta("space_pose", LayoutPrefs.resized(host.get_meta("space_pose"), centre, factor))
	if host._layout_eye != null:
		host._layout_eye = host.to_local(original * host._layout_eye)
		host._layout_up /= factor

func _refresh_ui_layout(changed: bool) -> void:
	while _menu_captured(recent_menu) or _menu_captured(video_menu) or _menu_captured(photo_menu):
		await get_tree().process_frame
	if changed:
		var previous := ui_prefs.layout
		ui_prefs.restore_layout(settings)
		_resize_ui_hosts(previous)
		# A palette change already queues one full redraw on every visible RayMenu.
		if ui_prefs.apply_theme(settings):
			# Theme refresh restores the old pose. Refit an attached library to the
			# new navigation and bar bounds once both hosts have finished drawing.
			if recent_menu.visible and recent_menu.playback_expanded:
				recent_menu._align_playback_panel.call_deferred()
			_log_ui_layout.call_deferred()
			return
	if video_menu.visible: video_menu.refresh()
	if changed:
		if photo_menu.visible: photo_menu.refresh()
		if recent_menu.visible: recent_menu.refresh()
		_log_ui_layout()

func _log_ui_layout() -> void:
	DiagnosticLog.trail("ui.layout", ui_prefs.layout)
	DiagnosticLog.record("ui_layout", ui_prefs.diagnostics(_active_menu()))

func _apply_photo_originals_limit() -> void:
	var platform: Variant = video.platform if video else null
	if PlatformMethods.supports(platform, "set_photo_originals_limit"):
		platform.set_photo_originals_limit(LibraryMenu.original_limit(settings.get_value("photo", "originals_mb", LibraryMenu.ORIGINAL_LIMIT)))

func _on_setting_changed(key: String, value: Variant) -> void:
	if key == LayoutPrefs.LayoutKey:
		if value in [LayoutPrefs.CLASSIC, LayoutPrefs.MODERN]:
			settings.set_value("ui", "layout", value)
			settings.save(settings_path)
			_refresh_ui_layout.call_deferred(true)
		return
	if key in ["cinema_free_screen", "cinema_free_reset"]:
		var scene := _free_screen_scene()
		if scene == FreeScreen.TERRACE and key == "cinema_free_screen": return
		if scene.is_empty() or not cinema_environment.is_ready or screen_edit_lock.deny("", key): return
		if key == "cinema_free_reset":
			_reset_free_screen()
		elif scene == FreeScreen.BEACH:
			beach_environment.beach.request_screen_hidden(bool(value))
		else:
			_save_free_screen_mode(bool(value), scene)
			_sync_cinema_screen()
		return
	if key in ["cabin_screen_distance", "cabin_screen_reset"]:
		_change_cabin_screen(key, value)
		return
	if key.begins_with("danmaku_"):
		if video.danmaku.setting(key, value, settings): settings.save(settings_path)
		if recent_menu and recent_menu.visible: recent_menu.refresh()
		return
	if key in ROOM_SCENE_SETTINGS and room_scene_denied(): return
	if key in ["attic_time","attic_weather","attic_volume","attic_screen_light"]:
		var id: String = cottage.style if cottage else _attic_style()
		if preload("res://environments/magic_cottage/vistas/conditions.gd").save(settings,id,key,value):
			settings.save(settings_path)
			if cottage: cottage.refresh_environment()
		return
	if key == "attic_style":
		if cottage: cottage.choose_style(str(value))
		else:
			settings.set_value("magic_cottage", "style", str(value)); settings.save(settings_path)
		return
	if key == "seat_forward":
		_adjust_seat_forward(roundi(float(value)))
		return
	if key in ["cabin_style", "cabin_lift", "cabin_play_dim", "cabin_volume"]:
		if not background or background.choice != "christmas_cabin": return
		match key:
			"cabin_style":
				if not ChristmasCabin.STYLES.has(str(value)): return
				settings.set_value(ChristmasCabin.SECTION, "style", str(value))
			"cabin_lift":
				settings.set_value(ChristmasCabin.SECTION, "seat_lift", clampf(float(value) / 100., 0., ChristmasCabin.LIFT_MAX))
			"cabin_play_dim":
				if not float(value) in ChristmasCabin.PLAY_LEVELS: return
				settings.set_value(ChristmasCabin.SECTION, "play_dim", float(value))
			"cabin_volume":
				settings.set_value(ChristmasCabin.SECTION, "volume", clampf(float(value), 0., 100.))
		if christmas_cabin: christmas_cabin.configure(settings)
		settings.save(settings_path)
		return
	if key == "attic_lift":
		var lift := clampf(float(value) / 100., 0., AtticSeat.LIFT_MAX)
		settings.set_value("magic_cottage", "seat_lift", lift); settings.save(settings_path)
		if cottage: cottage.set_seat_lift(lift)
		return
	if key == "attic_wand":
		var style: String = BookWand.valid_style(str(value))
		settings.set_value("appearance", "attic_wand", style); settings.save(settings_path)
		if cottage: cottage.set_wand_style(style)
		if book and not book.scene_wand.is_empty(): book.set_scene_wand(style)
		return
	if key.begins_with("cottage_"):
		var option := key.trim_prefix("cottage_")
		if option != "play_dim" and screen_edit_lock.deny("", "cottage_screen"): return
		if _cottage_screen.change(settings, option, value):
			if _cottage_picture_active():
				if option == "reset":
					_grab.clear()
					if interface_move.capture.get("targets", []).any(func(target): return target.node == video):
						interface_move.cancel()
				_sync_cinema_screen()
			settings.save(settings_path)
		return
	if key == UiTheme.CUSTOM_KEY:
		UiTheme.save_custom(settings, value)
		settings.save(settings_path)
		return
	if key == "color_theme":
		UiTheme.save_choice(settings, value)
		settings.save(settings_path)
		return
	if key == UiTheme.MATERIAL_KEY:
		UiTheme.save_material(settings, value)
		settings.save(settings_path)
		return
	if key == "listening_model" and video.listening.opens_computer(value): _open_listening_computer(); return
	if key.begins_with("listening_"):
		if video.listening.set_option(key, value): video.listening.save(settings, key == "listening_enabled"); settings.save(settings_path)
		recent_menu.refresh(); video.changed.emit(); return
	if key.begins_with("subtitle_task_action/"):
		if str(value) != "": subtitle_tasks.command({"operation": str(value), "id": key.trim_prefix("subtitle_task_action/")})
		recent_menu.refresh(); return
	if key == "subtitle_task_command": subtitle_tasks.command(value); recent_menu.refresh(); return
	if key == "subtitle_task_files":
		for film: Dictionary in value: subtitle_tasks.enqueue_file(str(film.uri), str(film.title))
		recent_menu._activate(recent_menu.NAV_BASE + recent_menu.Section.TOOLBOX); recent_menu.translation_settings.open(); return
	if subtitle_tasks and subtitle_tasks.option(key, value, settings): settings.save(settings_path); recent_menu.refresh(); return
	if key.begins_with("cloud_page_size/"):
		var provider := key.trim_prefix("cloud_page_size/")
		if not recent_menu.CloudPagination.DEFAULTS.has(provider): return
		if not recent_menu.CloudPagination.choices(provider).any(func(option): return int(option.value) == int(value)): return
		var sizes: Dictionary = settings.get_value("library", "cloud_page_sizes", {}).duplicate()
		sizes[provider] = int(value)
		settings.set_value("library", "cloud_page_sizes", sizes); settings.save(settings_path)
		recent_menu.refresh(); return
	match key:
		"show_typed_passwords":
			if not value is bool: return
			settings.set_value("privacy", key, value); settings.save(settings_path)
		"airplay_require_password":
			if not value is bool: return
			settings.set_value("casting", key, value); settings.save(settings_path)
			_sync_airplay_password()
		"watch_color":
			settings.set_value("watch", "color", WristWatch.Palette.normalize(value))
			settings.save(settings_path)
			if wrist_watch: wrist_watch.set_color(WristWatch.Palette.load_choice(settings))
		"bar_transparency": _open_bar_appearance(); return
		"playback_menu_depth": _set_playback_menu_depth(value)
		"library_backdrop":
			if str(value) not in ["off", "static", "slideshow"]: return
			settings.set_value("ui", key, str(value)); settings.save(settings_path)
			recent_menu.server_browser.backdrop.mode = str(value)
		ServerPlayback.INTERVAL_KEY:
			settings.set_value("media_server", "report_interval_ms", ServerPlayback.normalize_interval(value))
			settings.save(settings_path)
			_sync_server_report_interval()
		"autoplay_animated_covers":
			settings.set_value("media_server", key, bool(value))
			settings.save(settings_path)
			recent_menu.server_browser.artwork.auto_covers = bool(value)
		"narration_voice_manager": video.narration.global_voice_command(value)
		"narration_model": if video.narration.set_option(key, value): recent_menu.refresh()
		"external_bindings":
			_release_external()
			external_input.restore(value)
			settings.set_value("input", "wheel_defaults", true)
			settings.set_value("input", "external_bindings", external_input.snapshot()); settings.save(settings_path)
		"controller_bindings":
			controller_bindings.restore(value)
			interface_move.cancel(); _grab.clear(); photo_hands.cancel(); stick_controls.suspend()
			settings.set_value("input", "controller_bindings", controller_bindings.snapshot()); settings.save(settings_path)
		"file_editing":
			recent_menu.file_actions.set_enabled(bool(value))
			settings.set_value("library", "file_editing", bool(value))
			settings.save(settings_path)
		"external_videos":
			# Saved only when Android took it, so the row never says what is not so.
			if video.platform.external_playback_offer(bool(value)):
				settings.set_value("library", "external_videos", bool(value))
				settings.save(settings_path)
		"library_orders":
			settings.set_value("library", "orders", value)
			settings.save(settings_path)
			# Browsing remembers directories too; keep diagnostics bounded as the map grows.
			Log.record("setting_changed", {"key": key, "directory_count": value.get("directories", {}).size()})
			return
		"library_default_order", "library_default_folders_first":
			recent_menu.file_actions.set_default(key, value)
			recent_menu.refresh()
		"library_restore_position":
			settings.set_value("library", "restore_position", bool(value)); settings.save(settings_path)
			if recent_menu:
				recent_menu.restore_directory_position = bool(value); recent_menu.refresh()
		"library_thumbnail_prefetch", "library_thumbnail_smb", "library_thumbnail_dlna", "library_thumbnail_cloud", "library_thumbnail_limit", "library_thumbnail_frame_protection":
			var setting := key.trim_prefix("library_")
			settings.set_value("library", setting, LibraryMenu.ThumbnailPrefetch.normalized_limit(value) if setting == "thumbnail_limit" else bool(value))
			settings.save(settings_path)
			if recent_menu:
				recent_menu.thumbnail_prefetch.configure(bool(settings.get_value("library", "thumbnail_prefetch", true)),
					int(settings.get_value("library", "thumbnail_limit", LibraryMenu.ThumbnailPrefetch.DEFAULT_LIMIT)),
					bool(settings.get_value("library", "thumbnail_smb", true)), bool(settings.get_value("library", "thumbnail_dlna", true)),
					bool(settings.get_value("library", "thumbnail_frame_protection", true)),
					bool(settings.get_value("library", "thumbnail_cloud", true)))
				recent_menu.refresh()
		"photo_originals_mb":
			settings.set_value("photo", "originals_mb", LibraryMenu.original_limit(value)); settings.save(settings_path)
			_apply_photo_originals_limit()
			if recent_menu:
				recent_menu._cache_usage = null # a smaller limit has just removed some
				recent_menu.refresh()
		"library_thumbnail_fit":
			ThumbnailCache.whole = str(value) == "whole"
			settings.set_value("library", "thumbnail_fit", "whole" if ThumbnailCache.whole else "crop"); settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		"library_view_mode":
			settings.set_value("library", "view_mode", recent_menu.Presentation.mode(value))
			settings.save(settings_path)
		"library_quick_access":
			settings.set_value("library", "quick_access", bool(value))
			settings.save(settings_path)
		"seek_mode":
			video.seek_mode = video.SeekPolicy.normalize(value)
			settings.set_value("video", "seek_mode", video.seek_mode)
			settings.save(settings_path)
		TrackLanguage.AUDIO, TrackLanguage.AUDIO_SECOND, TrackLanguage.SUBTITLE, TrackLanguage.SUBTITLE_SECOND:
			TrackLanguage.store(settings, key, value)
			settings.save(settings_path)
			_apply_track_languages()
			if recent_menu: recent_menu.refresh()
		SoundField.KEY:
			video.film_sound.set_preference(str(value))
			settings.set_value("audio", SoundField.KEY, video.film_sound.preference)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		SoundStage.KEY:
			sound_stage.enabled = bool(value)
			settings.set_value("audio", SoundStage.KEY, sound_stage.enabled)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		SoundEars.KEY:
			sound_ears.choose(video.platform, value)
			settings.set_value("audio", SoundEars.KEY, sound_ears.ears)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		SoundEarsPage.KEY: _quiet_for_ears(bool(value))
		"hdr_to_sdr":
			video.set_hdr_to_sdr(str(value))
			settings.set_value("video", "hdr_to_sdr", video.hdr_to_sdr)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		"scene_body_height":
			if scene_import: scene_import.set_body_height(float(value))
			if recent_menu: recent_menu.refresh()
		SeekStep.KEY:
			value = SeekStep.normalize(value)
			settings.set_value("video", SeekStep.KEY, value)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		CaptureName.KEY:
			video.captures.name_rule = CaptureName.normalize(value)
			CaptureName.store(settings, video.captures.name_rule)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		CaptureView.KEY, CaptureView.CLIPS:
			if key == CaptureView.KEY: video.captures.view = CaptureView.normalize(value)
			else: video.captures.clip_view = CaptureView.normalize(value, CaptureView.CLIPS)
			CaptureView.store(settings, video.captures.view, video.captures.clip_view)
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		SpeedHold.KEY:
			settings.set_value("video", SpeedHold.KEY, SpeedHold.normalize(value))
			settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		"depth_text_protection":
			# Temporarily unavailable for this release; retain the stored preference for later.
			video.set_text_protection(false)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_text_protection"):
				platform_plugin.set_depth_text_protection(false)
		"video_auto_3d":
			# Only the next normal open uses this default; leave the current file and photos alone.
			video.default_auto_depth = bool(value)
			settings.set_value("video", "auto_3d", video.default_auto_depth); settings.save(settings_path)
			if recent_menu: recent_menu.refresh()
		DepthSweep.KEY:
			settings.set_value("video", DepthSweep.KEY, bool(value)); settings.save(settings_path)
			video.depth_sweep = bool(value)
			if photo: photo.depth_sweep = bool(value)
			if recent_menu: recent_menu.refresh()
		"depth_position_default":
			video.set_depth_position(value)
			settings.set_value("video", "depth_position", video.depth_position); settings.save(settings_path)
		"depth_foreground_default":
			video.set_depth_foreground(value)
			settings.set_value("video", "depth_foreground", video.depth_foreground); settings.save(settings_path)
		"depth_render":
			if str(value) in DEPTH_RENDER_MODES:
				settings.set_value("video", "depth_render", str(value)); settings.save(settings_path)
				if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_render_mode"):
					platform_plugin.set_depth_render_mode(str(value))
				if recent_menu: recent_menu.refresh()
		DepthEdgeSteady.KEY:
			settings.set_value("video", DepthEdgeSteady.KEY, bool(value)); settings.save(settings_path)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_edge_steady"):
				platform_plugin.set_depth_edge_steady(bool(value))
			if recent_menu: recent_menu.refresh()
		DepthEdgeFade.KEY:
			settings.set_value("video", DepthEdgeFade.KEY, bool(value)); settings.save(settings_path)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_edge_fade"):
				platform_plugin.set_depth_edge_fade(bool(value))
			if recent_menu: recent_menu.refresh()
		DepthEyes.KEY: _set_depth_eyes(value)
		DepthMotion.KEY:
			settings.set_value("video", DepthMotion.KEY, DepthMotion.normalize(value)); settings.save(settings_path)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_motion"):
				platform_plugin.set_depth_motion(DepthMotion.mode(value))
			if recent_menu and recent_menu.web_browser: recent_menu.web_browser.set_depth_motion(DepthMotion.normalize(value))
			if recent_menu: recent_menu.refresh()
			if is_instance_valid(player_menu): player_menu.refresh()
		DepthFullSize.KEY:
			settings.set_value("video", DepthFullSize.KEY, bool(value)); settings.save(settings_path)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_full_size"):
				platform_plugin.set_depth_full_size(bool(value))
			if recent_menu: recent_menu.refresh()
		MatteBackend.KEY:
			var matte := MatteBackend.normalize(value, low_end_gpu)
			if matte != _matte_backend():
				settings.set_value("alpha", MatteBackend.KEY, matte); settings.save(settings_path)
				if platform_plugin and PlatformMethods.supports(platform_plugin, "set_matte_backend"):
					platform_plugin.set_matte_backend(matte == MatteBackend.CPU)
				DiagnosticLog.record("matte_backend", {"backend": matte, "low_end_gpu": low_end_gpu})
				# The rate an untouched headset starts with follows where the model runs.
				if PlatformMethods.supports(platform_plugin, "set_mpv_alpha_fps"): platform_plugin.set_mpv_alpha_fps(_alpha_fps())
				# A playing AI passthrough reopens with it; a GPU size never compiled here starts compiling.
				video.reload_rvm()
				if is_instance_valid(player_menu): player_menu.refresh()
		MatteModel.KEY:
			var model := MatteModel.normalize(value)
			if model != MatteModel.load_value(settings):
				settings.set_value("alpha", MatteModel.KEY, model); settings.save(settings_path)
				if platform_plugin and PlatformMethods.supports(platform_plugin, "set_rvm_model"):
					platform_plugin.set_rvm_model(model)
					if is_instance_valid(photo): photo.reload_portrait_model()
				DiagnosticLog.record("matte_model", {"model": model, "backend": _matte_backend()})
				# A playing AI passthrough reopens with it; a model never compiled on this GPU starts compiling.
				video.reload_rvm()
				if recent_menu: recent_menu.refresh()
				if is_instance_valid(player_menu): player_menu.refresh()
		DepthModel.KEY:
			var depth_model := DepthModel.normalize(value)
			if depth_model != DepthModel.load_value(settings):
				settings.set_value("video", DepthModel.KEY, depth_model); settings.save(settings_path)
				if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_model"):
					platform_plugin.set_depth_model(depth_model == DepthModel.OWN)
				DiagnosticLog.record("depth_model", {"model": depth_model, "backend": _depth_backend()})
				# As a move between the GPU and the CPU: what converts now goes on with it.
				video.restart_depth_model()
				if recent_menu:
					recent_menu.web_browser.set_depth_model(depth_model)
					recent_menu.refresh()
				if is_instance_valid(player_menu): player_menu.refresh()
		DepthBackend.KEY:
			var backend := DepthBackend.normalize(value, depth_gpu_default)
			if backend != _depth_backend():
				settings.set_value("video", DepthBackend.KEY, backend); settings.save(settings_path)
				if platform_plugin and PlatformMethods.supports(platform_plugin, "set_depth_backend"):
					platform_plugin.set_depth_backend(backend == DepthBackend.CPU)
				# What converts now moves at once: the video reopens its depth session, pages restart their effect.
				video.restart_depth_model()
				if recent_menu:
					recent_menu.web_browser.set_depth_backend(backend)
					recent_menu.refresh()
				if is_instance_valid(player_menu): player_menu.refresh()
		"restart_app", "quit_app":
			_finish_app(key == "restart_app")
		"hand_trial":
			_finish_app(true, bool(value))
		"gaze_pinch":
			_switch_gaze_pinch(bool(value), true)
		"eye_dot":
			eye_dot = bool(value)
			settings.set_value("ui", "eye_dot", eye_dot); settings.save(settings_path)
			recent_menu.controls_page.eye_dot = eye_dot
			if recent_menu.visible: recent_menu._draw()
		"web_clarity":
			# Gecko's density is process-wide: the page raster changes at the next app start.
			var browser: RefCounted = recent_menu.web_browser if recent_menu else null
			if browser and browser.CLARITY_UNITS.has(str(value)):
				browser.clarity = str(value)
				settings.set_value("web", "clarity", browser.clarity); settings.save(settings_path)
				for window in browser.windows.values(): window.refresh()
		"web_curve":
			settings.set_value("web", "curve_degrees", WebBrowserBend.normalize_degrees(value)); settings.save(settings_path)
		"web_pause_on_handoff":
			settings.set_value("web", "pause_on_handoff", bool(value)); settings.save(settings_path)
			if recent_menu: recent_menu.web_browser.pause_on_handoff = bool(value)
		"web_webxr":
			# Gecko starts differently for it: from the next app start.
			settings.set_value("web", "webxr", bool(value)); settings.save(settings_path)
			if recent_menu:
				recent_menu.web_browser.web_vr = bool(value)
				for window in recent_menu.web_browser.windows.values(): window.refresh()
		"web_cinema_screen":
			settings.set_value("web", "cinema_screen", bool(value)); settings.save(settings_path)
			if recent_menu: recent_menu.web_browser.cinema_screen_default = bool(value)
		"web_picture_quality":
			var browser: RefCounted = recent_menu.web_browser if recent_menu else null
			if browser:
				browser.picture_quality = bool(value)
				settings.set_value("web", "picture_quality", browser.picture_quality); settings.save(settings_path)
				for window in browser.windows.values():
					window.picture_failed = false; window.refresh()
		"web_picture_sharpness", "web_picture_denoise":
			var field := str(key).trim_prefix("web_")
			web_picture = Video.PictureMemory.new().edited(web_picture, field, value)
			settings.set_value("video", field, web_picture[field]); settings.save(settings_path)
			if recent_menu:
				for window in recent_menu.web_browser.windows.values(): window.refresh()
		"display_quality":
			display_quality = clampi(int(value), Quality.AUTO, Quality.SCALES.size() - 1)
			# Apply at next startup: live OpenXR resizing fails to free GLES3 targets on Quest.
			settings.set_value("video", "display_quality", display_quality)
			settings.save(settings_path)
		"dynamic_resolution":
			display.dynamic_resolution = bool(value)
			settings.set_value("video", key, display.dynamic_resolution)
			settings.save(settings_path)
		"scene_foveation":
			display.scene_foveation = bool(value)
			settings.set_value("video", key, display.scene_foveation)
			settings.save(settings_path)
		"qiyu_shadow_lift": # QiyuController.SHADOW_LIFT_KEY
			QiyuController.shadow_lift = bool(value)
			settings.set_value("video", QiyuController.SHADOW_LIFT_KEY, QiyuController.shadow_lift)
			settings.save(settings_path)
			if video: video.color_grade.apply(video.material)
		"qiyu_sharp": # QiyuController.SHARP_KEY, applies at next startup
			settings.set_value("video", QiyuController.SHARP_KEY, bool(value))
			settings.save(settings_path)
		"yvr_vr_layer": # YvrVrLayer.KEY
			if video.video_layer: video.video_layer.choose_vr_layer(int(value))
		"layer_route": # LayerRoute.KEY, applies at once
			video.set_layer_route(int(value))
			settings.set_value("video", LayerRoute.KEY, LayerRoute.EYE_BUFFER if LayerRoute.eye_buffer else LayerRoute.LAYERS)
			settings.save(settings_path)
		"refresh_cap":
			if Quality.REFRESH_CAPS.has(int(value)):
				settings.set_value("video", "refresh_cap", int(value))
				settings.save(settings_path)
		"supersampling":
			settings.set_value("video", "supersampling", clampi(int(value), 0, Quality.SUPERSAMPLING_NAMES.size() - 1))
			if video.video_layer: video.video_layer.supersampling = Quality.load_supersampling(settings, low_end_gpu)
			settings.save(settings_path)
		"sharpness":
			video.sharpness = float(value)
			photo.sharpness = float(value)
			if photo._detail_material: photo._detail_material.set_shader_parameter("sharpness", photo.sharpness)
			settings.set_value("video", "sharpness", video.sharpness)
			settings.save(settings_path)
		"scene_open":
			_open_scenery(recent_menu)
		"background":
			if background.select(str(value)): _save_background()
		"background_remove":
			if background.remove_custom(): _on_custom_background_saved("", "", 1)
		"cinema_lights":
			if str(value) in ["auto", "on", "off"]:
				_cinema_viewing_preview = false
				settings.set_value("appearance", "cinema_lights", str(value)); settings.save(settings_path)
				_sync_cinema_lights()
		"cinema_viewing_brightness":
			if CinemaEnvironment.VIEWING_LIGHT_LEVELS.has(str(value)):
				settings.set_value("appearance", "cinema_viewing_brightness", str(value)); settings.save(settings_path)
				_cinema_viewing_preview = true
				_sync_cinema_lights()
		"cinema_interaction":
			_cinema_request_interaction(str(value))
		"concert_volume":
			if not (value is float or value is int) or not is_finite(float(value)): return
			settings.set_value("galaxy_concert", "volume", clampf(float(value), 0., 100.))
			settings.save(settings_path)
			if concert_environment: concert_environment.preview_volume(_concert_volume())
		"concert_color", "concert_wave", "concert_lights":
			if key == "concert_color":
				if not value is String or not Color.html_is_valid(value): return
				value = "#" + Color.html(value).to_html(false)
			elif not value is bool: return
			settings.set_value("galaxy_concert",key.trim_prefix("concert_"),value)
			settings.save(settings_path)
			_apply_cheering()
		"terrace_time", "terrace_pool", "terrace_volume":
			if TerraceOptions.write(settings, key, value):
				settings.save(settings_path)
				_apply_terrace_settings()
		"beach_hours":
			# Dragging the sun or moon chooses that time and leaves automatic switching.
			var night: bool = TimeOfDay.state(float(value)).daylight < .5
			settings.set_value("private_beach", "night_hours" if night else "hours", float(value))
			settings.set_value("private_beach", "time_mode", "night" if night else "day"); settings.save(settings_path)
			if beach_environment: beach_environment.set_hours(float(value))
		"beach_time_mode":
			settings.set_value("private_beach", "time_mode", str(value)); settings.save(settings_path)
		"beach_volume":
			settings.set_value("private_beach", "ambient_volume", clampf(float(value), 0.0, 100.0))
			settings.save(settings_path)
			if beach_environment: beach_environment.beach.surf_volume = _beach_volume()
		"beach_screen_light":
			settings.set_value("private_beach", "screen_light", float(value)); settings.save(settings_path)
			if beach_environment: beach_environment.set_screen_light(float(value))
			_update_cinema_film_light(0.0)
			_update_background()
		"cinema_screen_light":
			var strength := float(value)
			if strength not in [0.0, 0.5, 1.0, 1.6]: return
			settings.set_value("appearance", "cinema_screen_light", strength); settings.save(settings_path)
			for host in [grand_cinema_environment, terrace_environment]:
				if host: host.set_screen_light(strength)
			_update_cinema_film_light(0.0)
		"cinema_home":
			if cinema_environment and cinema_environment.home():
				stick_controls.suspend(); _sync_cinema_screen(); _reposition_cinema_menus()
		"background_yaw":
			if value is bool: background.rotate_sky()
			else: background.set_yaw(float(value))
			_save_background()
		"background_brightness":
			if value is bool: background.cycle_brightness()
			else: background.set_brightness(float(value))
			_save_background()
		"alpha_fps":
			_apply_alpha_fps(value)
			settings.save(settings_path)
		"match_filename", "match_frames", "match_ratio":
			video.set(key, bool(value))
			settings.set_value("video", key, bool(value))
			settings.save(settings_path)
		"alpha_auto_from_filename":
			video.auto_passthrough_from_filename = bool(value)
			settings.set_value("alpha", "auto_from_filename", bool(value))
			settings.save(settings_path)
		"alpha_keep_background":
			settings.set_value("alpha", "keep_background", bool(value))
			settings.save(settings_path)
			if recent_menu: recent_menu.web_browser.set_keep_background(bool(value))
			_update_background()
			for menu in [recent_menu, video_menu, photo_menu]:
				if menu and menu.visible: menu.refresh()
		"alpha_profile":
			if str(value) in video.ALPHA_PROFILES:
				settings.set_value("alpha", "profile", str(value))
				settings.save(settings_path)
				video.select_profile(str(value))
		"alpha_precision":
			settings.set_value("alpha", "precision", int(value))
			settings.save(settings_path)
			if platform_plugin and PlatformMethods.supports(platform_plugin, "set_rvm_fp32"):
				platform_plugin.set_rvm_fp32(Quality.alpha_fp32(Quality.load_alpha_precision(settings)))
				# A precision not used before compiles in the background now, not when AI passthrough starts.
				video._warm_rvm()
		"alpha_feather", "alpha_shrink":
			_apply_alpha_edge(key, value)
			settings.save(settings_path)
		"alpha_mask_blend":
			settings.set_value("video", "alpha_mask_blend", bool(value))
			settings.save(settings_path)
			if PlatformMethods.supports(platform_plugin, "set_mpv_alpha_mask_blend"):
				platform_plugin.set_mpv_alpha_mask_blend(_alpha_mask_blend())
			for menu in [recent_menu, player_menu]:
				if is_instance_valid(menu) and menu.visible: menu.refresh()
		"portrait_auto": video.set_portrait_auto(bool(value))
		"portrait_enhanced": video.set_portrait_enhanced(bool(value))
		"show_status_info":
			settings.set_value("ui", "show_status_info", bool(value))
			settings.save(settings_path)
			if playback_status_overlay: playback_status_overlay.refresh()
			if player_menu and player_menu.visible: player_menu.refresh()
			if recent_menu and recent_menu.visible: recent_menu.refresh()
		"hand_model":
			settings.set_value("ui", "hand_model", str(value) if str(value) in ["auto", "show", "hide"] else "auto")
			settings.save(settings_path)
			if recent_menu and recent_menu.visible: recent_menu.refresh()
		"show_fps":
			if fps_overlay: fps_overlay.set_shown(bool(value))
			settings.set_value("ui", "show_fps", bool(value))
			settings.save(settings_path)
			if player_menu and player_menu.visible: player_menu.refresh()
		"immersive_adjustment_gauges":
			if not value is bool: return
			settings.set_value("ui", key, value); settings.save(settings_path)
			immersive_sticks.clear_feedback()
			if immersive_adjustment_overlay: immersive_adjustment_overlay.refresh()
			if not value and not photo_active and picture_center_guide: picture_center_guide.hide()
			if player_menu and player_menu.visible: player_menu.refresh_values()
			if recent_menu and recent_menu.visible: recent_menu.refresh()
		"passthrough_relight":
			# Legacy diagnostic commands apply to the video profile only.
			screen_style.change(settings,"video","light_style","glow" if value else "off")
			settings.save(settings_path)
			DiagnosticLog.record("passthrough_relight", {"enabled": bool(value)})
		"ambient_soft_edge":
			settings.set_value("video", "ambient_soft_edge", bool(value))
			settings.save(settings_path)
		ScreenAdjustmentGrid.MEDIA_KEY, "grid_in_3d_scenes":
			if key == ScreenAdjustmentGrid.MEDIA_KEY:
				if not value is String or value not in ScreenAdjustmentGrid.MEDIA_MODES: return
			elif not value is bool: return
			settings.set_value("ui", key, value)
			settings.save(settings_path)
			_update_adjustment_grid()
		"stick_seek_overlay":
			settings.set_value("ui", "stick_seek_overlay", bool(value))
			settings.save(settings_path)
			if seek_overlay: seek_overlay.refresh()
		"output_width":
			settings.set_value("video", "output_width", int(value))
			settings.save(settings_path)
			_apply_memory_mode(platform_plugin)
		"diagnostic_log":
			if platform_plugin and PlatformMethods.supports(platform_plugin, "diagnostic_log"):
				var header := _diagnostic_header()
				if str(value) == "upload":
					# An upload carries what the user says went wrong, on top of the log (DiagnosticLogs reads the type).
					var category := str(diagnostic_state.get("category", ""))
					if category.is_empty(): return
					header = "Report: " + JSON.stringify({"category": category, "note": str(diagnostic_state.get("note", ""))}) + "\n" + header
					diagnostic_state["report"] = false
				diagnostic_state["busy"] = str(value)
				_diagnostic_origins.append("settings")
				if video: video.network.report(false)
				platform_plugin.diagnostic_log(str(value), header, bool(diagnostic_state.get("full", false)))
		"diagnostic_report":
			diagnostic_state["report"] = bool(value)
		"diagnostic_category":
			diagnostic_state["category"] = str(value)
		"diagnostic_note":
			diagnostic_state["note"] = str(value).strip_escapes().left(200)
		"diagnostic_detail":
			diagnostic_state["full"] = bool(value)
		"diagnostic_crash_save":
			settings.set_value("privacy", "crash_report_save", bool(value))
			settings.save(settings_path)
			_sync_crash_report_save()
		"diagnostic_quick":
			if value is Dictionary and value.get("report") is Dictionary:
				quick_diagnostic(str(value.get("identity", "")), str(value.get("action", "")), value.report)
		"memory_mode":
			settings.set_value("video", "memory_mode", int(value))
			settings.save(settings_path)
			_apply_memory_mode(platform_plugin)
		"history":
			if recent_menu: recent_menu.checkpoint_browse()
			_cancel_capability_refresh()
			Privacy.configure(Privacy.ALL if bool(value) else Privacy.NONE)
			if recent_menu: recent_menu.browse_policy_changed()
			video.history_enabled = bool(value)
			photo.history_enabled = bool(value)
			settings.set_value("library", "history", bool(value))
			settings.set_value("privacy", "history", Privacy.mode)
			settings.save(settings_path)
			_sync_native_privacy()
		"clear_history":
			_clear_private_history(false)
		"privacy_mode":
			if recent_menu: recent_menu.checkpoint_browse()
			_cancel_capability_refresh()
			Privacy.configure(str(value)); video.history_enabled = Privacy.mode != Privacy.NONE; photo.history_enabled = video.history_enabled
			if recent_menu: recent_menu.browse_policy_changed()
			settings.set_value("privacy", "history", Privacy.mode); settings.save(settings_path)
			_sync_native_privacy()
		"file_settings_memory":
			Privacy.configure_file_settings(str(value))
			settings.set_value("privacy", "file_settings", Privacy.file_settings); settings.save(settings_path)
		"favorites_lock_level":
			favorites.lock_level = str(value) if str(value) in ["relaxed", "balanced", "strict", "manual"] else "relaxed"
			settings.set_value("privacy", "lock_level", favorites.lock_level); settings.save(settings_path)
			favorites.tick(Time.get_ticks_msec())
		"privacy_clear":
			_clear_private_history(str(value) == "network")
		"file_settings_clear":
			_clear_file_settings(str(value) == "network")
		"web_keyboard":
			ChineseInput.configure_browser(str(value))
			settings.set_value("ui", "web_keyboard", ChineseInput.browser_keyboard)
			settings.save(settings_path)
		"quest_chinese_keyboard", "openxr_chinese_keyboard":
			if key != ChineseInput.app_setting_key(): return
			ChineseInput.configure(bool(value))
			settings.set_value("ui", key, bool(value))
			settings.save(settings_path)
		"language":
			settings.set_value("ui", "language", str(value))
			settings.save(settings_path)
			I18n.use(str(value))
			ChineseInput.configure(ChineseInput.selected)
			if PlatformMethods.supports(platform_plugin, "set_ui_language"):
				platform_plugin.set_ui_language(I18n.choice)
			for menu in [recent_menu, player_menu, photo_menu, music_menu]:
				if menu.visible:
					menu.refresh()
		"subtitle_auto_load":
			video.set_subtitle_auto_load(bool(value))
			settings.set_value("subtitles", "auto_load", video.subtitle_auto_load)
			settings.save(settings_path)
		"subtitle_backdrop":
			video.subtitle_backdrop = bool(value)
			settings.set_value("subtitles", "backdrop", video.subtitle_backdrop)
			settings.save(settings_path)
		"subtitle_eye":
			video.subtitle_eye = video.SubtitleDepth.eye(value)
			settings.set_value("subtitles", "eye", video.subtitle_eye)
			settings.save(settings_path)
		"subtitle_pop_out":
			_on_playback_adjustment(key, value)
			settings.set_value("subtitles", "pop_out_percent", video.subtitle_pop_out)
			settings.save(settings_path)
		"subtitle_distance":
			video.subtitle_distance = float(value)
			settings.set_value("subtitles", "distance", video.subtitle_distance)
			settings.save(settings_path)
		"subtitle_transparency":
			_on_playback_adjustment(key, value)
			settings.set_value("subtitles", "transparency", video.subtitle_transparency)
			settings.save(settings_path)
		"subtitle_size":
			_on_playback_adjustment(key, value)
			settings.set_value("subtitles", "size", video.subtitle_size)
			settings.save(settings_path)
		"subtitle_style":
			video.subtitle_style = video.SubtitleStyle.normalize(value)
			settings.set_value("subtitles", "style", video.subtitle_style)
			settings.save(settings_path)
		"subtitle_pgs_tint":
			video.subtitle_pgs_tint = video.SubtitleStyle.normalize_pgs(value)
			settings.set_value("subtitles", "pgs_tint", video.subtitle_pgs_tint)
			settings.save(settings_path)
		"subtitle_line":
			video.subtitle_line = video.SubtitleStyle.normalize_line(value)
			settings.set_value("subtitles", "line", video.subtitle_line)
			settings.save(settings_path)
		"subtitle_follow_view":
			video.subtitle_follow_view = int(value) != 0
			settings.set_value("subtitles", "follow_view", video.subtitle_follow_view)
			settings.save(settings_path)
		"stereo_focus_mode":
			video.set_stereo_focus_mode(int(value))
			settings.set_value("video", "stereo_focus_mode", video.stereo_focus_mode)
			settings.save(settings_path)
		"subtitle_direction":
			video.subtitle_direction = int(value)
			settings.set_value("subtitles", "direction", video.subtitle_direction)
			_save_subtitle_centers()
			settings.save(settings_path)
		"subtitle_horizontal_position", "subtitle_vertical_position":
			video.set(key, float(value))
			_save_subtitle_centers()
			settings.save(settings_path)
		"subtitle_position":
			video.subtitle_position = float(value)
			settings.set_value("subtitles", "elevation_degrees", video.subtitle_position)
			_save_subtitle_centers()
			settings.save(settings_path)
	# The note's own words reach the developer in the upload's Report line; logging every key of it
	# (voice input types thousands) pushed all earlier events out of the log.
	if key == "diagnostic_note": return
	Log.record("setting_changed", {"key": key, "value": value})

func _on_menu_action(operation: String) -> void:
	if screen_edit_lock.guard(operation): return
	if _vr_passthrough_active(): return
	if operation.begins_with("shortcut_"): _bar_shortcut(operation.trim_prefix("shortcut_")); return
	if operation.begins_with("pip_focus_") and video and not photo_active:
		video.pip.focus(operation.trim_prefix("pip_focus_").to_int()); return
	if operation.begins_with("pip_slot_") and video and not photo_active:
		var head: Variant = _head_pose()
		if head is Transform3D: video.toggle_pip_slot(operation.trim_prefix("pip_slot_").to_int(), head)
		return
	if operation.begins_with("pip_count_") and video and not photo_active:
		var head: Variant = _head_pose()
		if head is Transform3D: video.set_pip_count(operation.trim_prefix("pip_count_").to_int(), head)
		return
	if operation == "space_lock": _toggle_controls_lock(); return
	if operation == "wrist_watch_toggle": _toggle_wrist_watch(); return
	if operation == "hand_lock_toggle": hand_lock.set_locked(not hand_lock.effective()); return
	if operation == "bar_appearance_done": _finish_bar_appearance(); return
	if operation in ["diagnostic_upload", "diagnostic_save"] and not photo_active and not _menu_error().is_empty():
		quick_diagnostic(_failure_identity(), operation.trim_prefix("diagnostic_"), _failure_report()); return
	if operation == "usb_takeover" and not photo_active and _usb_takeover_offer():
		_close_current_media(false)
		if recent_menu is LibraryMenu: recent_menu.open_usb_takeover()
		return
	if operation == "usb_reconnect" and not photo_active and _usb_reconnect_offer():
		_close_current_media(false)
		if recent_menu is LibraryMenu: recent_menu.open_usb_reconnect()
		return
	if not photo_active and video and operation in ["capture_screenshot", "capture_record"]:
		if operation == "capture_screenshot" and video.captures.wants_frame() and not video.captures.busy("screenshot"):
			if player_menu: player_menu.dismiss()
			capture_frame.open(video.local_uri)
		elif operation == "capture_screenshot": video.captures.screenshot()
		else: video.captures.toggle()
		return
	if operation == "screen_curve" and (_cinema_video_locked() or _cottage_picture_active()):
		var next := 0.0
		for value in _cinema_curve_presets():
			if value > video.screen_curve + 0.001:
				next = value; break
		_set_cinema_curve(next); return
	if operation.begins_with("screen_") and _cinema_video_locked(): return
	if operation == "cinema_seat": return # Retired action, including stale UI events.
	if operation.begins_with("cinema_lights_"):
		_on_setting_changed("cinema_lights", operation.trim_prefix("cinema_lights_")); return
	if operation == "cinema_move": _cinema_request_interaction("move"); return
	if operation == "cinema_home":
		if cinema_environment and cinema_environment.home():
			stick_controls.suspend(); _reposition_cinema_menus()
		return
	if photo_active:
		_on_photo_action(operation)
		return
	if operation == "music_open": _show_music_management(false, true); return
	if operation == "music_toggle":
		if background_audio and background_audio.play_during_video: background_audio.toggle_pause()
		return
	if video and not video.mode_action_allowed(operation): return
	match operation:
		"open_file": _show_recent_menu()
		"seek_mode":
			_on_setting_changed("seek_mode", video.SeekPolicy.EXACT if video.seek_mode == video.SeekPolicy.SPEED else video.SeekPolicy.SPEED)
		"play": video.toggle_play()
		"alpha": video.set_alpha(not video.alpha_wanted())
		"depth":
			video.toggle_depth()
		"depth_strength":
			video.cycle_depth_strength()
			_save_depth_strength(false)
		"clone_voice":
			if video.toggle_clone_voice():
				settings.set_value("audio", "prefer_clone_voice", video.prefer_clone_voice)
				settings.save(settings_path)
		"previous_video": _navigate_video(-1)
		"next_video": _navigate_video(1)
		"loop": _cycle_playback_mode()
		"stop": _close_current_media()
		"stereo": video.toggle_stereo()
		"eyes": video.toggle_eye_order()
		"projection": video.cycle_projection()
		"projection_0", "projection_1", "projection_2", "projection_3", "projection_4": video.set_projection(int(operation.right(1)))
		"stereo_2d":
			if video.frame_sequential:
				video.set_frame_sequential(false) # reopens as the ordinary track; a revision first would race it
			else:
				video.set_depth(false) # plain 2D: also ends 2D -> 3D
				video.set_stereo_layout(0)
		"lock_mode":
			video.toggle_mode_lock()
		"match_retry":
			video.retry_layout_match()
		"stereo_sbs": video.set_stereo_layout(1)
		"stereo_fs3d": video.set_frame_sequential(true)
		"stereo_tb": video.set_stereo_layout(2)
		"stereo_half_sbs": video.set_stereo_layout(3)
		"stereo_half_tb": video.set_stereo_layout(4)
		"fov_180", "fov_190", "fov_200", "fov_220": video.set_fisheye_fov(int(operation.right(3)))
		"packed_mask": video.set_packed_mask(not video.packed_mask_on())
		"chroma_key": video.set_chroma_key(not video.chroma_wanted())
		"chroma_pick": _begin_key_pick()
		"recenter": _recenter()
		"screen_curve":
			video.cycle_screen_curve()
			_save_screen()
		"calibration": video.play_calibration_clip()
		"volume_down": video.change_volume(-10.0)
		"volume_up": video.change_volume(10.0)
		"mute": video.toggle_mute()
		"audio": video.cycle_audio_track()
		"capabilities": request_capabilities()

func _on_menu_seek(position_ms: int) -> void:
	if photo_active: return
	video.seek_absolute(position_ms)

func _on_player_setting(key: String, value: Variant) -> void:
	if key == "video_trim":
		if not video or photo_active or not value is Dictionary or value.get("session") != video.media.session_id: return
		var action := str(value.get("action",""))
		if action != "cancel" and screen_edit_lock.guard(key): return
		if video.trim_action(action, value.get("value")) and action in ["off","auto"]:
			settings.set_value("video", "black_bars", action)
			settings.save(settings_path)
		return
	if key in ["cabin_screen_distance", "cabin_screen_reset"]:
		if _cabin_picture_active(): _change_cabin_screen(key, value)
		return
	if key in [SkipRange.SWITCH, SkipRange.HERE]:
		if photo_active or not video or not video.skip_range.available(): return
		if key == SkipRange.SWITCH: video.skip_range.set_enabled(bool(value))
		elif not video.skip_range.take_here(str(value)): return
		_save_skip_range(); settings.save(settings_path)
		video.changed.emit()
		return
	if key == "chroma_preset":
		if not photo_active and video: video.set_chroma_preset(str(value))
		return
	if key == "danmaku_settings":
		_show_full_library()
		recent_menu._leave_settings_page()
		recent_menu.section = LibraryMenu.Section.SETTINGS
		recent_menu.tab = LibraryMenu.VIDEO_TAB
		recent_menu.open_settings_page("danmaku")
		if value == "danmaku_service": recent_menu.open_settings_page("danmaku_service")
		return
	if key.begins_with("danmaku_"):
		if not photo_active and video and video.danmaku.setting(key, value, settings):
			settings.save(settings_path)
		return
	if key == "screen_edit_locked": screen_edit_lock.set_locked(bool(value)); return
	if key == "video_aspect_locked":
		if not photo_active and video: video.set_video_aspect_lock(bool(value))
		return
	if screen_edit_lock.guard(key): return
	if key == "picture_upscale_locked": # for every video, not part of this one's look
		if not photo_active and video: video.set_upscale_lock(bool(value))
		return
	if key in ["picture_quality", "picture_upscale", "picture_denoise", "picture_interpolation", "picture_interpolation_limit", "picture_perspective", "picture_anime4k", "picture_anime4k_mode", "picture_anime4k_tier",
			"picture_mono", "picture_mono_style", "picture_mono_grain"]:
		if photo_active or not video: return
		if not _picture_controls_current(): return
		if key == "picture_perspective" and bool(value):
			# The active layer or its effects may have changed since the row was drawn.
			if not video.picture_quality_available() or not video.picture_perspective_blocker().is_empty(): return
			if not video.picture_quality: _next_interpolation_sample = 0
		if key in ["picture_denoise", "picture_upscale", "picture_interpolation"] and bool(value) \
				and video.picture_quality and video.picture_perspective and video.picture_perspective_blocker().is_empty(): return
		if key in ["picture_interpolation", "picture_interpolation_limit", "picture_quality"]:
			_next_interpolation_sample = 0
			if key == "picture_interpolation_limit" or not bool(value): interpolation_feedback.update({}, Time.get_ticks_msec())
		if key == "picture_interpolation" and bool(value): video.retry_interpolation()
		if key == "picture_upscale" and int(value) > 0: video.retry_upscale()
		video.preview_picture(key, value)
		_commit_picture_adjustment()
		return
	if key == "reuse_last_picture":
		if photo_active or not video or not _picture_controls_current(): return
		video.set_reuse_last_picture(bool(value))
		return
	if key == "clear_current_picture":
		if not photo_active and video and _picture_controls_current(): video.clear_current_picture()
		return
	if key == "depth_position":
		if value is Dictionary:
			if str(value.get("source_uri", "")) != video.local_uri: return
			value = value.get("value")
		if not photo_active and video.cast_allows(key) and video.set_depth_position(value):
			settings.set_value("video", key, video.depth_position); settings.save(settings_path)
		return
	if key == "depth_foreground":
		if value is Dictionary:
			if str(value.get("source_uri", "")) != video.local_uri: return
			value = value.get("value")
		if not photo_active and video.cast_allows(key) and video.set_depth_foreground(value):
			settings.set_value("video", key, video.depth_foreground); settings.save(settings_path)
		return
	if key == "dual_subtitles" and not photo_active:
		video.dual_subtitles.set_enabled(bool(value)); return
	if key == "subtitle_edit_secondary" and not photo_active:
		video.dual_subtitles.editing_secondary = video.dual_subtitles.enabled and bool(value)
		video.changed.emit(); return
	if key == "recenter_with_head":
		if value is bool and _can_recenter_immersive():
			video.recenter_with_head = value
			_recenter_immersive(value)
		return
	if key == "insta360_steady":
		if not value is bool or photo_active: return
		video.set_insta360_steady(value)
		settings.set_value("video", "insta360_steady", value); settings.save(settings_path)
		return
	if key == "space_lock":
		if not value is bool or photo_active: return
		video.set_space_lock(value)
		settings.set_value("video", "space_lock", value); settings.save(settings_path)
		immersive_sticks.suspend(); immersive_sticks.clear_feedback()
		Log.record("space_lock_toggled", {"enabled": value})
		return
	if key == "immersive_adjustment_gauges":
		_on_setting_changed(key, value)
		return
	if key == "listening_generate": subtitle_tasks.enqueue(); video.changed.emit(); return
	if key == "listening_cancel": subtitle_tasks.command({"operation": "cancel", "id": str(value)}); video.changed.emit(); return
	if key == "listening_cache_delete": video.listening.discard_cache(); video.changed.emit(); return
	if key == "listening_model" and not photo_active and video.listening.opens_computer(value): _open_listening_computer(); return
	if key == "subtitle_tasks_open":
		# The toolbox page holds the queue together with search and the translation service.
		_show_full_library(); recent_menu._activate(recent_menu.NAV_BASE + recent_menu.Section.TOOLBOX)
		recent_menu.translation_settings.open(); return
	if not photo_active and video and not video.cast_allows(key): return
	if not photo_active and video and video.cast_token > 0 and key.begins_with("narration_clone"): return
	if key == "video_aspect_preset":
		if not photo_active and video:
			_on_playback_adjustment(key, value)
			video.commit_stereo_view()
		return
	if key == "playback_mode" and not photo_active and video and not video.cast_allows(str(value)): return
	if key == "narration_add_voice":
		_show_full_library()
		recent_menu._leave_settings_page()
		recent_menu.section = LibraryMenu.Section.SETTINGS
		recent_menu._state = video.narration.voice_manager_snapshot()
		recent_menu.voice_manager.open(true)
		recent_menu.voice_manager.sample.begin()
		return
	if key == "cinema_picture_size":
		# The cinema screen itself stays fixed; this only scales the picture on it.
		_set_cinema_picture_size(float(value) / 100.0)
		return
	if _free_picture_adjustment(key, value): return
	if key == "screen_curve" and (_cinema_video_locked() or _cottage_picture_active()): _set_cinema_curve(float(value)); return
	if key == "screen_curve_mode":
		if not _curve_modes_available(): return
		video.set_curve_modes_available(true)
		if video.set_screen_curve_mode(str(value)):
			_save_screen(); video.changed.emit()
		return
	if _cinema_video_locked() and key.begins_with("screen_"): return
	if photo_active: return
	if key == "translation_engine":
		var engines := preload("res://scripts/translation_service.gd")
		if value is String and video.listening.choose_service(value):
			engines.save(settings); settings.save(settings_path)
			video.changed.emit()
		return
	if key == "translation_style":
		var translation := preload("res://scripts/translation_service.gd")
		if value is String and value in translation.Protocol.STYLE_IDS and value != translation.config.style:
			translation.apply({"style": value}); translation.save(settings); settings.save(settings_path)
			video.changed.emit()
		return
	if key.begins_with("listening_"):
		if video.listening.set_option(key, value):
			video.listening.save(settings, key == "listening_enabled"); settings.save(settings_path)
			video.changed.emit()
		return
	if key == "narration_model": video.narration.set_option(key, value); return # Nothing of the film's settings.
	if key.begins_with("narration_"):
		if video.narration.set_option(key, value):
			video.narration.save(settings); settings.save(settings_path)
		return
	match key:
		"subtitle_auto_load": _on_setting_changed(key, value)
		"subtitle_below_screen":
			if video.depth_subtitles_available():
				video.set_subtitle_below_screen(bool(value))
				settings.set_value("subtitles", "below_screen", video.subtitle_below_screen)
				settings.save(settings_path)
		"subtitle_encoding":
			if value is Dictionary and not video.set_subtitle_encoding(value):
				if is_instance_valid(player_menu): player_menu.refresh()
		SoundField.KEY: video.set_sound_field(str(value))
		"audio_delay":
			if value is Dictionary and not video.commit_audio_delay(float(value.value), str(value.source_uri), str(value.audio_key)):
				if is_instance_valid(player_menu): player_menu.refresh()
		"subtitle_delay", "secondary_subtitle_delay":
			if value is Dictionary and not video.commit_subtitle_delay(float(value.value), str(value.source_uri), str(value.get("subtitle_key", "__current__"))):
				if is_instance_valid(player_menu): player_menu.refresh()
		"alpha_keep_background", "alpha_mask_blend", "seek_mode", "hdr_to_sdr", "depth_render", "depth_edge_steady", "depth_edge_fade", DepthEyes.KEY, DepthMotion.KEY, DepthFullSize.KEY, DepthModel.KEY, DepthBackend.KEY, MatteBackend.KEY, MatteModel.KEY, "video_auto_3d", "depth_text_protection", "subtitle_distance", "subtitle_follow_view", "stereo_focus_mode", "subtitle_position", "subtitle_horizontal_position", "subtitle_vertical_position", "subtitle_direction", "subtitle_style", "subtitle_pgs_tint", "subtitle_line": _on_setting_changed(key, value)
		"viewing_eye": video.set_viewing_eye(int(value))
		"auto_vertical": video.set_auto_vertical(bool(value))
		"spatial_auto_disparity": video.set_spatial_auto_disparity(bool(value))
		"spatial_match_fov":
			if video.match_spatial_fov(): _save_screen()
		"subtitle_eye", "subtitle_pop_out", "subtitle_backdrop": _on_setting_changed(key, value)
		"subtitle_size", "subtitle_transparency", "subtitle_flat_position": _on_playback_adjustment(key, value); _save_playback_adjustments()
		"loop": _set_playback_mode("repeat_one" if bool(value) else "single")
		"reuse_last_mode": video.set_reuse_last_mode(bool(value))
		"playback_mode": _set_playback_mode(str(value))
		"show_status_info", "show_fps": _on_setting_changed(key, value)
		"screen_curve": video.set_screen_curve(float(value)); _save_screen(); video.changed.emit()
		"disc_title": video.select_disc_title(int(value))
		"disc_menu":
			# The disc's menu owns the screen: our bar steps aside (it returns as usual).
			if video.open_disc_menu() and player_menu: player_menu.dismiss()
		"audio_track":
			if video.select_audio_track(int(value)):
				settings.set_value("audio", "prefer_clone_voice", video.prefer_clone_voice)
				settings.save(settings_path)

func _on_bookmark_mode_requested(mode: String, scope: String) -> void:
	if photo_active or scope != video.bookmark_scope() or mode not in [video.SeekPolicy.GLOBAL, video.SeekPolicy.SPEED, video.SeekPolicy.EXACT]: return
	_menu_touched_ms = Time.get_ticks_msec()
	video.bookmark_seek_mode = mode
	settings.set_value("video", "bookmark_seek_mode", mode)
	settings.save(settings_path)
	Log.record("setting_changed", {"key": "bookmark_seek_mode", "value": mode})

func _on_bookmark_loop_request(operation: String, payload: Dictionary, scope: String) -> void:
	if video and video.cast_token > 0: return
	if photo_active: return
	_menu_touched_ms = Time.get_ticks_msec()
	var message: String = video.bookmark_loop.action(operation, payload, scope)
	if not message.is_empty(): player_menu.bookmarks.notify(I18n.t(message))
	else: player_menu.refresh_values()

func _on_bookmark_request(operation: String, marker_id: String, scope: String) -> void:
	if photo_active: return
	# Stick preview moves the displayed clock before a decoder seek is submitted.
	# Do not silently bookmark the original frame behind that preview clock.
	if operation == "add" and seek_feedback.phase in ["preview", "waiting"]: return
	_menu_touched_ms = Time.get_ticks_msec()
	var message: String = video.bookmark_action(operation, marker_id, scope)
	if message.is_empty():
		player_menu.refresh_values()
		return
	var caption := I18n.t(message)
	var flash_id := ""
	if message == "Bookmark added":
		caption += " · " + player_menu._time(int(video.bookmark_last_added.position_ms))
		flash_id = str(video.bookmark_last_added.id)
	if player_menu.visible:
		_bookmark_hint.clear()
		player_menu.bookmarks.notify(caption, flash_id)
	else:
		# A shortcut can save a frame without opening or rebuilding the playback bar.
		_bookmark_hint = {"caption": caption, "scope": scope, "until": Time.get_ticks_msec() + 1500}

## Muting keeps the level, so unmuting (left stick) brings the sound back where it was.
func _on_menu_volume(volume: float, muted: bool) -> void:
	if photo_active: return
	if video.system_volume.supported(): video.set_volume_level(0 if muted else volume)
	else: video.set_audio_options(video.audio_track_id, video.audio_volume if muted else volume, muted)

func _on_file_audio(step: int, enhanced: bool, uri: String, session: int, commit: bool) -> void:
	if not photo_active and uri == video.local_uri and session == video.media.session_id:
		video.set_file_audio(step, enhanced, commit)

func _on_whisper_haptic(hand: String) -> void:
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D: controller.trigger_haptic_pulse("haptic", 0.0, 0.25, 0.04, 0.0)

func _restore_audio_preferences() -> void:
	video.film_sound.set_preference(SoundField.preference(settings))
	sound_stage.enabled = SoundStage.preference(settings)
	sound_ears.ears = SoundEars.preference(settings)
	if video.system_volume.supported():
		video.system_volume.poll(true); return
	var level := float(settings.get_value("audio", "volume", 100.0))
	video.audio_volume = clampf(level, 1.0, 100.0) if is_finite(level) and level > 0.0 else 100.0
	video.audio_muted = bool(settings.get_value("audio", "muted", false))

func _on_audio_options_changed(volume: float, muted: bool) -> void:
	if video.system_volume.supported(): return
	if settings.get_value("audio", "volume", 100.0) == volume and settings.get_value("audio", "muted", false) == muted: return
	settings.set_value("audio", "volume", volume); settings.set_value("audio", "muted", muted)
	_audio_save_after = Time.get_ticks_msec() + 350

func _save_audio_preferences() -> void:
	_audio_save_after = 0
	settings.save(settings_path)

func _exit_tree() -> void:
	_cancel_capability_refresh()
	PointerRay.hand_starts.clear()
	_cottage_screen.detach(settings, settings_path)
	ThumbnailCache.finish()
	ChineseInput.release_host(self)
	_beach_video.detach()
	if is_instance_valid(airplay_session): airplay_session.close()
	cast_session.close()
	if is_instance_valid(recent_menu): recent_menu.checkpoint_browse()
	_cancel_video_queue_wait()
	video_queue_pages.dispose()
	if background_audio:
		background_audio.save_settings(settings); _save_background_preferences()
	if _audio_save_after > 0: _save_audio_preferences()

func _on_keyboard_visibility_changed() -> void:
	# Neither the previous menu's dot nor the keyboard's should survive an IME switch.
	if eye_move_handle and (ChineseInput.active() or eye_move_handle.menu == ChineseInput.popup):
		eye_move_handle.place(null, {}, Vector3.ZERO, false)

func _on_chinese_keyboard_opened() -> void:
	stick_controls.suspend(); interface_move.cancel(); _video_control_tap.clear()
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
		if menu: menu.clear_pointer_visuals()
	if recent_menu:
		for window in recent_menu.web_browser.windows.values(): window.clear_pointer_visuals()

func _on_depth_strength(strength: float, for_photo: bool) -> void:
	var viewer: Node3D = photo if for_photo else video
	if viewer.set_depth_strength(strength):
		if for_photo:
			if photo.experience_depth_active(): return
			if viewer.geometry == viewer.Geometry.Geometry.EQUIRECT_360:
				settings.set_value("photo", "panorama_depth_strength", viewer.panorama_strength)
			else:
				settings.set_value("photo", "depth_strength", viewer.depth_strength)
				_remember_photo_auto_depth(viewer.auto_depth)

func _remember_photo_auto_depth(enabled: bool) -> void:
	if photo: photo.auto_depth = enabled
	if photo and photo.experience_depth_active(): return
	if not settings.has_section_key("effects", "auto_3d") or settings.get_value("effects", "auto_3d") != enabled:
		settings.set_value("effects", "auto_3d", enabled)
		settings.save(settings_path)

func _on_last_video_mode_changed(mode: Dictionary) -> void:
	settings.set_value("video", "last_mode", mode)
	settings.save(settings_path)

func _on_picture_reuse_changed(preference: Video.PictureReuse) -> void:
	preference.store(settings)
	settings.save(settings_path)

func _on_upscale_lock_changed(locked: bool) -> void:
	settings.set_value("video", Video.UPSCALE_LOCK_KEY, locked)
	settings.save(settings_path)

func _on_last_photo_mode_changed(mode: Dictionary) -> void:
	settings.set_value("photo", "last_mode", mode)
	settings.save(settings_path)

func _on_reuse_last_photo_mode_changed(enabled: bool) -> void:
	settings.set_value("photo", "reuse_last_mode", enabled)
	settings.save(settings_path)

func _on_reuse_last_video_mode_changed(enabled: bool) -> void:
	settings.set_value("video", "reuse_last_mode", enabled)
	settings.save(settings_path)

func _on_mode_lock_changed(lock: Dictionary, media_kind: String) -> void:
	settings.set_value(media_kind, "mode_lock", lock)
	settings.save(settings_path)

func _save_depth_strength(for_photo: bool = false) -> void:
	# Keep dragging live without writing settings on every pointer movement.
	if not for_photo and video and video.portrait_requested():
		video._remember_mode()
		return
	if for_photo: settings.save(settings_path)
	elif video and video._remember_file and video.media.accepts(video.media.session_id):
		settings.set_value("video", "depth_strength", video.preferred_depth_strength)
		settings.save(settings_path)
		video._remember_mode()

func _menu_state() -> Dictionary:
	if not video:
		return {}
	var details: Dictionary = video.media.playback.get("details", {})
	var audio_options: Array = [{"value": -1, "label": "Auto"}]
	var playing_track := int(preload("res://scripts/media_info_page.gd").number(details.get("audio_track_id")))
	for track in details.get("audio_tracks", []):
		if track is Dictionary and int(track.get("id", 0)) > 0:
			var label := _audio_option_label(track)
			var layout := preload("res://scripts/media_info_page.gd").audio_path(details if int(track.id) == playing_track else {}, track)
			var suffix := " · " + layout if not layout.is_empty() else ""
			var option := {"value": int(track.id), "label": label, "suffix": suffix, "hint": label + suffix}
			if track.get("external", false) and (str(track.get("title", "")) == "Clone voice" or str(track.get("title", "")).to_lower().ends_with(".si.mix.m4a")): audio_options.insert(1, option)
			else: audio_options.append(option)
	audio_options.append({"value": 0, "label": "Off"})
	var text_tracks: Array = video.subtitle_tracks()
	var cottage_film := _cottage_screen.attached and _cottage_picture_active()
	var free_picture := _free_picture_active()
	var result := {"has_video": not video.local_uri.is_empty() and video.media.accepts(video.media.session_id),
		"danmaku": video.danmaku.snapshot(), "danmaku_transparency": video.danmaku.transparency,
		"has_previous_video": not _adjacent_video(-1).is_empty(), "has_next_video": not _adjacent_video(1).is_empty() or (video_queue.any(func(row): return row.uri == video.local_uri) and (video_queue_pages.has_more() or playback_mode == "repeat_all")),
		"playing": video.requested_play, "reversing": video.reverse.active, "playback_state": video.media.state, "loading_caption": _video_loading_caption(),
		"alpha_requested": video.alpha_wanted(), "alpha_enabled": video.alpha_shown(),
		"loop": video.loop_enabled, "playback_mode": playback_mode, "stereo": video.stereo_sbs, "swap_eyes": video.swap_eyes,
		"viewing_eye": video.viewing_eye, "stereo_horizontal": video.stereo_horizontal, "stereo_vertical": video.shown_stereo_vertical(), "stereo_focus": video.stereo_focus, "stereo_focus_mode": video.stereo_focus_mode,
		"auto_vertical_available": video.supports_auto_vertical(), "auto_vertical": video.auto_vertical,
		"stereo_size": video.stereo_size,
		"view_horizontal": video.view_horizontal * 100.0, "view_vertical": video.view_vertical * 100.0, "view_zoom": video.view_zoom * 100.0,
		"immersive_adjustment_gauges": bool(settings.get_value("ui", "immersive_adjustment_gauges", true)),
		"immersive_alignment_hand": controller_bindings.alignment_hand(), "grip_stereo_axis": controller_bindings.grip_stereo_axis,
		"space_lock": video.space_lock.enabled,
		"recenter_with_head": video.recenter_with_head,
		"insta360_steady_available": bool(video.media.format.get("insv_steady", false)), "insta360_steady": video.insta360_steady,
		"space_lock_distance": video.space_lock.radius,
		"top_bottom": video.stereo_sbs and video.top_bottom, "stereo_half": video.stereo_sbs and video.stereo_half, "fisheye_fov": video.fisheye_fov,
		"frame_sequential": video.frame_sequential, "frame_sequential_offered": video.frame_sequential_offered(),
		"frame_sequential_refused": video.frame_sequential_refused(),
		"packed_mask": video.packed_mask_on(), "packed_mask_available": video.packed_mask_available(),
		"chroma_requested": video.chroma_wanted(), "chroma_active": video.chroma_active(),
		"chroma_available": video.chroma_available(), "chroma_recording_blocked": video.chroma_recording_blocked(),
		"chroma_preset": video.chroma.preset, "chroma_picked": video.chroma.picked if video.chroma.has_picked else null,
		"chroma_defaults": video.chroma.default_values(),
		"chroma_similarity": video.chroma.similarity * 100.0,
		"chroma_smoothness": video.chroma.smoothness * 100.0,
		"chroma_despill": video.chroma.despill * 100.0,
		"youtube_eac": video.eac_active(), "eac_available": video.eac_available(),
		"projection": "YouTube EAC" if video.eac_active() else ["Flat", "VR180", "Fisheye", "360"][video.geometry], "geometry": video.geometry, "profile": video.profile,
		"mode_lock": video.mode_lock,
		"mode_match": video.layout_match_control(),
		"spatial_video": video.is_spatial_video(),
		"spatial_metadata": video.spatial_metadata(), "spatial_auto_disparity": video.spatial_auto_disparity,
		"spatial_fov_available": video.spatial_fov_scale() > 0.0,
		"volume": video.system_volume.level() if video.system_volume.supported() else video.audio_volume, "muted": video.audio_muted,
		"volume_writable": video.system_volume.writable if video.system_volume.supported() else true,
		"file_volume_step": video.file_volume_step, "audio_session": video.media.session_id,
		"system_volume": video.system_volume.supported(), "unmute_volume": video.system_volume.last_nonzero if video.system_volume.supported() else video.audio_volume,
		"audio_whisper": video.audio_whisper, "whisper_available": PlatformMethods.supports(video.platform, "set_mpv_file_audio"),
		"whisper_error": video.whisper_error,
		SoundField.KEY: video.film_sound.choice if video.film_sound.supported(video.platform) else null,
		"surround_available": video.film_sound.available, "surround_error": video.film_sound.error,
		"audio_available": details.get("audio_tracks", []).size() > 0,
		"audio_options": audio_options, "audio_track_id": video.audio_track_id,
		"disc_titles": video.disc.titles if video.disc.uri == video.local_uri else [],
		"disc_playlist": video.disc.playing, "disc_main": video.disc.main, "disc_first_view": video.disc.first_view,
		"disc_menu_available": video.disc.menu_available() and video.disc.uri == video.local_uri, "disc_menu_session": video.disc.menu_session,
		"disc_menu_unsupported": video.disc.menu_unsupported() and video.disc.uri == video.local_uri,
		"audio_delay": video.audio_delay, "audio_timing_key": video.audio_timing_key(),
		"audio_tracks": details.get("audio_tracks", []).size(), "audio_track": _audio_track_name(details),
		"clone_voice": video.clone_voice_track() > 0, "clone_voice_active": video.clone_voice_active(),
		"depth_requested": video.portrait.strength > 0.0 if video.portrait_requested() else video.depth_requested,
		"depth_enabled": video.portrait.active if video.portrait_requested() else video.depth_enabled,
		"depth_position": video.depth_position,
		"depth_foreground": video.depth_foreground,
		"depth_strength": video.portrait.strength if video.portrait_requested() else video.depth_strength,
		"portrait_requested": video.portrait_requested(), "portrait_auto": video.portrait.automatic,
		"flat_passthrough_requested": video.flat_passthrough_requested(),
		"portrait_distance": _surface_distance(video),
		"portrait_scale": video.screen_scale * 100.0,
		"portrait_enhanced": video.portrait.enhanced,
		"portrait_depth_status": video.portrait_depth_status(),
		"screen_curve": video.screen_curve, "screen_distance": _cottage_screen.SEAT.z - _cottage_screen.local_pose.origin.z if cottage_film else _surface_distance(video) if video.cinema.active(video) else video.screen_distance,
		"screen_curve_max": _cinema_curve_max() if _cinema_video_locked() else video.MAX_CURVE,
		"screen_curve_ticks": _cinema_curve_presets() if _cinema_video_locked() else video.CURVES,
		"screen_curve_mode": video.screen_curve_mode, "screen_curve_modes_available": _curve_modes_available(),
		"screen_edit_locked": screen_edit_lock.locked(),
		"screen_push_grows": bool(settings.get_value("screen", "push_grows", false)), "screen_scale_limit": video.scale_limit,
		"grip_rotation": bool(settings.get_value("ui", "grip_rotation", false)),
		"mirror_axes": video.active_mirror(),
		"screen_is_default": _flat_video_is_default(), "screen_default_locked": settings.has_section_key("screen", "default_view"), "screen_cinema": video.cinema.enabled,
		"screen_scene_locked": _cinema_video_locked(),
		"cottage_film_limits": _cottage_screen.limits if cottage_film else {},
		"screen_scene_free": free_picture,
		"screen_scene_curve": free_picture or not _one_seat_scene() and (cottage_film or _cabin_picture_active() or _current_hall() != CinemaHalls.VHS),
		"cabin_screen_distance": _cabin_screen_distance(),
		"cabin_distance_range": _cabin_distance_range() if _cabin_picture_active() else Vector3.ZERO,
		"screen_scene_picture": free_picture or not (_one_seat_scene() or _beach_active()),
		"cinema_lights": str(settings.get_value("appearance", "cinema_lights", "auto")),
		"cinema_picture_size": _cinema_picture_size() * 100.0,
		"screen_scene_turns": _free_picture_turns(),
		"screen_preset": _active_screen_preset(), "screen_dimensions": video.screen_measurement(),
		"screen_eye_level": video.cinema.eye_level(video, _eye()),
		"screen_scale": (_free_screen.factor if free_picture else _cottage_screen.factor if cottage_film else video.screen_scale) * 100., "screen_rotation": video.screen_rotation, "playback_speed": video.playback_speed,
		"video_aspect_preset": video.video_aspect_preset, "video_aspect_factor": video.video_aspect_factor,
		"video_aspect_locked": video.video_aspect_locked,
		"black_bars": video.trim_menu_state() if not photo_active else {},
		"skip_range": video.skip_range.snapshot(), "skip_intro": video.skip_range.intro_ms / 1000, "skip_outro": video.skip_range.outro_ms / 1000,
		"alpha_fps": _alpha_fps(), "alpha_fps_default": _alpha_fps_default(), "alpha_feather": _alpha_edge_value("alpha_feather"), "alpha_shrink": _alpha_edge_value("alpha_shrink"), "alpha_mask_blend": _alpha_mask_blend(),
		"alpha_keep_background": _alpha_keep_background(),
		"show_status_info": bool(settings.get_value("ui", "show_status_info", true)),
		"show_fps": fps_overlay != null and fps_overlay.visible,
		"subtitle_stereo": video.stereo_subtitles(), "subtitle_eye": video.subtitle_eye, "subtitle_pop_out": video.subtitle_pop_out,
		"subtitle_backdrop": video.subtitle_backdrop,
		"subtitle_size": video.subtitle_size * 100, "subtitle_flat_position": video.subtitle_flat_position * 100,
		"subtitle_transparency": video.subtitle_transparency,
		"subtitle_below_screen": video.depth_subtitles_below(),
		"subtitle_below_available": video.depth_subtitles_available(),
		"subtitle_style": video.subtitle_style,
		"subtitle_pgs_tint": video.subtitle_pgs_tint,
		"subtitle_line": video.subtitle_line,
		"subtitle_distance": video.subtitle_distance, "subtitle_follow_view": video.subtitle_follow_view,
		"subtitle_distance_measured": video.subtitle_follow_view and video.autofocus_measures, "color_grade": video.color_grade.snapshot(),
		"subtitle_position": video.subtitle_position,
		"subtitle_horizontal_position": video.subtitle_horizontal_position,
		"subtitle_vertical_position": video.subtitle_vertical_position,
		"subtitle_direction": video.subtitle_direction,
		"grade_values": video.color_grade.values(true), "grade_curves_locked": video.color_grade.curves_locked,
		"oversized": video.oversized_source(),
		"picture_quality": video.picture_quality, "picture_quality_supported": video.picture_quality_supported(),
		"picture_quality_available": video.picture_quality_available(), "picture_quality_blocker": video.picture_quality_blocker(),
		"picture_sharpness": roundf(video.picture_sharpness * 100.0),
		"picture_upscale": video.picture_upscale, "picture_upscale_available": video.picture_upscale_available(),
		"picture_upscale_blocker": video.picture_upscale_blocker(),
		"picture_upscale_locked": video.picture_upscale_locked,
		"picture_denoise": video.picture_denoise,
		"picture_interpolation": video.picture_interpolation, "picture_interpolation_blocker": video.picture_interpolation_blocker(),
		"picture_interpolation_limit": video.picture_interpolation_limit,
		"picture_perspective": video.picture_perspective, "picture_perspective_blocker": video.picture_perspective_blocker(),
		"interpolation_caption": interpolation_feedback.caption(),
		"picture_anime4k": video.picture_anime4k, "picture_anime4k_mode": video.picture_anime4k_mode, "picture_anime4k_tier": video.picture_anime4k_tier,
		"picture_anime4k_blocker": video.picture_anime4k_blocker(), "picture_anime4k_tiers": video.anime4k_tiers(),
		"picture_mono": video.picture_mono, "picture_mono_style": video.picture_mono_style, "picture_mono_grain": video.picture_mono_grain,
		"picture_upscale_sizes": video.picture_upscale_sizes(),
		# Options that leave the compositor layer carry a warning only where the layer exists.
		"layer_available": video.video_layer != null and video.video_layer.available(),
		"grade_on_layer": video.video_layer != null and video.video_layer.color_scale_bias,
		"depth_error": video.portrait_error() if video.portrait_requested() else str(video.media.playback.get("depth_error", "")),
		"text_subtitle_tracks": text_tracks.size(), "subtitle_options": text_tracks,
		"subtitle_search": video.subtitle_search.state, "subtitle_search_revision": video.subtitle_search.revision,
		"subtitle_search_filename": video._layout_basename,
		"subtitle_track": video.subtitles.requested_track, "source_uri": video.local_uri,
		"subtitle_auto_load": video.subtitle_auto_load,
		"subtitle_delay": video.subtitle_delay,
		"subtitle_timing_key": video.subtitle_timing_key(),
		"subtitle_encoding_row": video.subtitle_encoding_row(video.dual_subtitles.state.requested_track if video.dual_subtitles.editing_secondary else -1),
		"subtitle_files_available": video.subtitle_files_available(), "subtitle_files": video.subtitle_files,
		"subtitle_browse_available": video.PlatformMethods.supports(video.platform, "load_mpv_subtitle_uri"),
		"subtitle_files_revision": video.subtitle_files_revision,
		"subtitle_files_state": video.subtitle_files_state, "subtitle_file_loading": video.subtitle_file_loading, "subtitle_file_error": video.subtitle_file_error,
		"title": video.shown_title(), "source_size": "%s x %s" % [video.media.format.get("width", "?"), video.media.format.get("height", "?")],
		"shown_picture": video.shown_picture(), "output_fps": video.menu_output_fps(interpolation_feedback),
		"alpha_mask_fps": video.alpha_mask_fps(),
		"network": video.network.snapshot(),
		"media_details": details, "media_format": video.media.format, # the info page reads both (media_info_page.gd)
		"codec": str(details.get("codec", "Unknown codec")) + (" · " + I18n.t("Software decoding") if video.software_decode_limited() else ""),
		"position_ms": video.control.display_position_ms(), "duration_ms": video.control.duration_ms,
		"seek_feedback": seek_feedback.snapshot(),
		"xr_state": "Desktop preview" if display.preview else display.session_state,
		"capabilities_available": platform_plugin != null,
		"error": _menu_error(), "error_report": video.media.error_report if video.picker_error.is_empty() else {},
		"usb_takeover_offer": _usb_takeover_offer(), "usb_reconnect_offer": _usb_reconnect_offer()}
	if free_picture:
		result.screen_distance = _free_screen.distance(_eye())
		result["free_screen_range"] = _free_screen.range_at(_eye())
		result["free_screen_size"] = Vector2(FreeScreen.MIN_SIZE, FreeScreen.MAX_SIZE) * 100.
		if _free_screen.orbit:
			result["screen_distance_default"] = _free_screen.home.distance_to(_free_screen.seat)
			result["screen_scale_default"] = terrace_environment.USUAL_SIZE * 100.
	if not str(result.error).is_empty() and str(quick_upload.get("identity", "")) == _failure_identity():
		result["diagnostic_upload"] = quick_upload.duplicate()
	result.merge(video.bookmarks_snapshot())
	if seek_feedback.phase in ["preview", "waiting"]: result["bookmark_ready"] = false
	result["watch_available"] = wrist_watch != null
	result["hand_lock_available"] = hand_lock.context()
	result["hand_locked"] = hand_lock.effective()
	result["depth_render"] = _depth_render_mode()
	result[DepthEdgeSteady.KEY] = DepthEdgeSteady.load_enabled(settings)
	result[DepthEdgeFade.KEY] = DepthEdgeFade.load_enabled(settings)
	result[DepthEyes.KEY] = DepthEyes.current
	result[DepthMotion.KEY] = DepthMotion.load_value(settings)
	result[DepthFullSize.KEY] = DepthFullSize.load_enabled(settings, modern_gpu)
	result[DepthModel.KEY] = DepthModel.load_value(settings)
	result[DepthBackend.KEY] = _depth_backend()
	result[MatteBackend.KEY] = _matte_backend()
	result[MatteModel.KEY] = MatteModel.load_value(settings)
	result["model_cold"] = video.model_cold()
	result["video_auto_3d"] = video.default_auto_depth
	result["hdr_to_sdr"] = video.hdr_to_sdr_mode()
	result["reuse_last_mode"] = video.reuse_last_mode
	result["reuse_last_picture"] = video.reuse_last_picture
	result["picture_source"] = video.picture_source
	result["picture_open_id"] = video.picture_open_id
	result["picture_inherit_available"] = video._picture_can_inherit()
	result["picture_clear_available"] = video._picture_can_remember() and video.picture_source == "file"
	result["depth_text_protection"] = false
	result["watch_enabled"] = bool(settings.get_value("watch", "enabled", true))
	result["capture"] = video.captures.snapshot()
	if ui_prefs.modern():
		result["bar_shortcuts"] = {"frame": video.frame_step.available(), "rotate": _quarter_turn_allowed(), "reset": _can_reset_picture(), "reverse": video.reverse.reason(),
			"preview": video.preview_needs(), "preview_chosen": ThumbnailCache.Chosen.has(video.local_uri), SeekStep.KEY: SeekStep.seconds(settings)}
	result["pip_count"] = video.pip.windows.size()
	result["pip_slots"] = video.pip.windows.keys()
	result["pip_available"] = video.pip_available()
	result.merge(video.dual_subtitles.snapshot())
	result.merge(video.narration.snapshot())
	result.merge(video.listening.snapshot())
	if subtitle_tasks: result.merge(subtitle_tasks.snapshot())
	if background_audio: result.merge(background_audio.snapshot())
	if video.cast_token > 0: result = preload("res://scripts/cast_capabilities.gd").apply(result, preload("res://scripts/cast_capabilities.gd").capabilities(video))
	return result

## Preserve native titles/IDs for sidecar recognition; localize their presentation only.
func _audio_option_label(track: Dictionary) -> String:
	if track.get("external", false):
		var filename := str(track.get("title", "")).replace("\n", " ").replace("\r", " ").strip_edges()
		if filename == "Clone voice": return I18n.t("Dubbing")
		return I18n.t("Dubbing") + ": " + filename
	var title := str(track.get("title", "")).replace("\n", " ").replace("\r", " ").strip_edges()
	var language_label: String = preload("res://scripts/media_info_page.gd").language_name(track.get("language", ""))
	if title.is_empty():
		return I18n.t("Track %d") % int(track.get("id", 0)) + (" · " + language_label if not language_label.is_empty() else "")
	# A long embedded title can be shortened between its language and its layout.
	return title if language_label.is_empty() or title.begins_with(language_label) else language_label + " · " + title

func _audio_track_name(details: Dictionary) -> String:
	var current := str(details.get("audio_track_id", ""))
	for track in details.get("audio_tracks", []):
		if track is Dictionary and str(track.get("id", "")) == current:
			return _audio_option_label(track)
	return current if not current.is_empty() else "Auto"

func _menu_error() -> String:
	if video.picker_error == Video.CHECKING_ACCESS: return ""
	var error: String = video.picker_error if not video.picker_error.is_empty() else video.media.error
	if error.is_empty():
		error = display.error_code
	match error:
		"PERMISSION_LOST", "LOCAL_DOCUMENT_PERMISSION_LOST": error = "File access lost. Select the video again (PERMISSION_LOST)."
		"MISSING", "LOCAL_DOCUMENT_MISSING": error = "Video no longer exists. Select another file (MISSING)."
		"LOCAL_DOCUMENT_PROVIDER_FAILED": error = "The system file provider could not open this file. Try again."
		"LOCAL_DOCUMENT_NO_VOLUME": error = PlaybackErrors.REASONS.volume_absent
		"TIMEOUT", "LOCAL_DOCUMENT_TIMEOUT": error = "File access timed out. Try opening again."
		"UNREADABLE", "LOCAL_DOCUMENT_UNREADABLE": error = "Unable to read the video. Select another file."
	if _usb_takeover_offer(): error = USB_TAKEOVER_ERROR
	elif _usb_reconnect_offer(): error = USB_RECONNECT_ERROR
	return I18n.t(error)

## A history or favorite entry from an earlier USB session whose volume is not on a disk the
## app can open now (unplugged, or never browsed since the restart): reopen it from Local files.
const USB_RECONNECT := "USB drive changed; open it again from Local files"
const USB_RECONNECT_ERROR := "This USB drive was reconnected. Open it again from Local files, then play again."
func _usb_reconnect_offer() -> bool:
	return usb_reconnect_offer(video.local_uri, video.picker_error, video.media.error_report)

static func usb_reconnect_offer(uri: String, picker_error: String, report: Dictionary) -> bool:
	if not uri.begins_with("usb://") or not picker_error.is_empty(): return false
	return USB_RECONNECT in [str(report.get("detail", "")), str(report.get("message", ""))]

## PICO lists a system-mounted USB disk but its file provider cannot hand files to apps;
## the app's own USB entry can open the same disk after the user's explicit takeover.
const USB_TAKEOVER_ERROR := "The system cannot read this USB drive. Tap Open directly to play from it."
func _usb_takeover_offer() -> bool:
	return usb_takeover_offer(OS.has_feature("pico"), video.local_uri, video.picker_error, video.media.error, video.media.error_report)

static func usb_takeover_offer(pico: bool, uri: String, picker_error: String, error: String, report: Dictionary) -> bool:
	if not pico or not uri.begins_with("content://com.android.externalstorage.documents/"): return false
	return "LOCAL_DOCUMENT_PROVIDER_FAILED" in [picker_error, error] 		or (picker_error.is_empty() and str(report.get("reason", "")) == "storage_provider_failed")

func _reverse_photo_stick() -> bool:
	return photo_active and photo.turns_left() \
		and not controller_bindings.overrides.has("photo_previous") and not controller_bindings.overrides.has("photo_next")

func _apply_stick_actions(actions: Array[Dictionary], delta: float = 1.0 / 72.0) -> void:
	var mapped: Array[Dictionary] = actions.filter(func(action): return action.operation == "shortcut")
	for action in mapped:
		if photo_active and photo.inspect and (action.id not in ["photo_next", "photo_previous"] or not _shortcut_allowed(action.id)):
			_stick_diagnostic_routes[str(action.get("hand", "right_hand"))] = "blocked.photo_inspect"
			continue
		if interface_move.pending(): interface_move.cancel()
		if action.id in ["back10", "forward10", "back20", "forward20"] and not photo_active:
			if _shortcut_allowed(action.id, _is_chord(action.id, str(action.get("hand", "")), str(action.get("input", "")))):
				_begin_stick_seek(str(action.get("hand", "right_hand")), str(action.get("input", "stick_right")),
					SeekStep.milliseconds(settings) * (-1 if str(action.id).begins_with("back") else 1), action.id)
			else:
				_stick_diagnostic_routes[str(action.get("hand", "right_hand"))] = "blocked." + _shortcut_block_reason(action.id)
		else:
			_execute_shortcut(action.id, action.get("hand", "right_hand"), float(action.get("amount", 1.0)), delta)
	if not mapped.is_empty(): actions = actions.filter(func(action): return action.operation != "shortcut")
	if photo_active:
		for action in actions:
			if action.operation == "zoom" and not photo.inspect:
				if photo.geometry != Geometry.Geometry.FLAT and not photo.gallery.overview(): _toggle_photo_inspect("left_hand" if action.get("hand") == "left" else "right_hand")
				else: _zoom_photo(float(action.amount) * ZOOM_SPEED * delta, "right_hand")
			elif action.operation == "seek" and action.get("hand", "right") == "right":
				var direction := -int(action.direction) if _reverse_photo_stick() else int(action.direction)
				if not photo.inspect or _shortcut_allowed("photo_next" if direction > 0 else "photo_previous"):
					photo.navigate(direction)
		return
	for action in actions:
		match action.operation:
			"zoom": _zoom_video(float(action.amount) * ZOOM_SPEED * delta)
			"seek": _begin_stick_seek(str(action.get("hand", "right")) + "_hand", "stick_right" if action.direction > 0 else "stick_left", int(action.direction) * SeekStep.milliseconds(settings))
			"volume": video.change_volume(float(action.direction) * 10)
			"audio_track": video.cycle_audio_track(int(action.direction))
			"mute": video.toggle_mute()
			"subtitle": video.cycle_subtitle_track(int(action.direction))
			"swap_eyes": video.toggle_eye_order()

func _request_rvm_benchmark(vulkan: bool, profile: String = "256x144") -> void:
	if not platform_plugin:
		rvm_status = "Android RVM benchmark requires Quest"
		_update_status()
		return
	var id: int = platform_plugin.request_rvm_profile_benchmark(vulkan, profile)
	if id <= 0:
		rvm_status = "RVM benchmark busy or unavailable"
	else:
		last_rvm_request = id
		var profile_index := RVM_PROFILES.find(profile)
		next_rvm_case = (profile_index * 2 + (2 if vulkan else 1)) % (RVM_PROFILES.size() * 2)
		rvm_status = "RVM %s %s validation running" % [profile, "Vulkan" if vulkan else "CPU"]
	_update_status()

func _on_rvm_result(id: int, payload: String) -> void:
	if id != last_rvm_request:
		return
	var parser := JSON.new()
	if parser.parse(payload) != OK or not parser.data is Dictionary:
		rvm_status = "RVM benchmark report invalid"
		_update_status()
		return
	rvm_report = parser.data
	rvm_status = "RVM %s %s: %s" % [rvm_report.get("profile_key", rvm_report.get("requested_profile", "?")),
		rvm_report.get("backend", "native"), rvm_report.get("state", "unknown")]
	Log.record("rvm_validation_result", rvm_report)
	_save_report()

func _request_controlled_probe() -> void:
	if not platform_plugin or not video or video.local_uri.is_empty():
		controlled_status = "Select a video or calibration clip first"
		_update_status()
		return
	if controlled_request > 0:
		platform_plugin.close_controlled_video(controlled_request)
	# The probe has a video-only clock. Pause normal audio/video while validating it.
	platform_plugin.set_mpv_playing(video.media.session_id, false)
	controlled_report = {}
	controlled_request = platform_plugin.request_controlled_probe(video.local_uri, 0, video.stereo_sbs,
		"256x256" if video.stereo_sbs else "256x144")
	controlled_status = "Controlled decode probe running" if controlled_request > 0 else "Controlled decode probe unavailable"
	_update_status()

func _on_controlled_event(id: int, payload: String, kind: String) -> void:
	if id != controlled_request:
		return
	var parser := JSON.new()
	if parser.parse(payload) != OK or not parser.data is Dictionary:
		controlled_status = "Controlled probe invalid report"
		return
	controlled_report[kind] = parser.data
	if kind == "frame":
		controlled_status = "Controlled frames: %s | PTS matched | immutable slot" % parser.data.get("captured_frames", 0)
	else:
		controlled_status = "Controlled probe: %s" % parser.data.get("state", parser.data.get("code", "unknown"))
		Log.record("controlled_" + kind, parser.data)
	_update_status()

func _toggle_display() -> void:
	if photo_active:
		_on_photo_action("photo_portrait"); return
	if not video.local_uri.is_empty():
		video.set_alpha(not video.alpha_wanted())
	else:
		background.select("dark" if background.choice == "passthrough" else "passthrough")
		_save_background()
	_save_report()

func _open_listening_computer() -> void:
	_show_full_library(); recent_menu._activate(recent_menu.NAV_BASE + recent_menu.Section.TOOLBOX)
	recent_menu.translation_settings.open_computer()

func _on_translation_key_rejected() -> void:
	recent_menu.translation_service_changed.emit()
	if recent_menu.visible and recent_menu.translation_settings.opened and recent_menu.translation_settings.page == "settings":
		recent_menu.refresh()
	if video_menu.visible: video_menu.refresh()

func _on_video_changed() -> void:
	# close_video restores narration during tree teardown. Its final change
	# signal can arrive after the menu surfaces have already left the tree.
	if is_instance_valid(video_menu) and not video_menu.is_inside_tree() and is_inside_tree(): return
	var _ft := FrameTimer.start()
	_on_video_changed_now()
	FrameTimer.stop("main.video_changed", _ft)

func _on_video_changed_now() -> void:
	_sync_vr_media_entry()
	if not _video_queue_wait.is_empty() and not _valid_video_queue_wait(): _cancel_video_queue_wait()
	_sync_background_audio()
	_update_seek_feedback(0.0)
	if playback_status_overlay: playback_status_overlay.refresh()
	if photo_active: return
	if recent_menu is LibraryMenu and video.media.state in ["playing", "paused"] and not video.media.last_pair.is_empty():
		recent_menu.directory_artwork.observed(video.local_uri)
	_sync_playback_menu_depth()
	_update_thumbnail_protection()
	_update_background()
	_update_status()
	_queue_report()
	# Every presented frame reports a change (24-60 a second while the video is in the eye buffers,
	# as with 2D->3D). A value refresh rebuilds the whole player state and has the menu layers compare
	# their capture, ~3 ms on Quest 3. In steady playback the bar's own once-a-second pace stands
	# (PlayerMenu._next_values_ms); seeks, loading and the like refresh at the quick pace from here too.
	if player_menu and player_menu.visible and Time.get_ticks_msec() >= _player_values_due \
			and (player_menu.values_due() or not player_menu.values_steady()):
		_player_values_due = Time.get_ticks_msec() + PLAYER_VALUES_MS
		player_menu.refresh_values()
	if recent_menu: recent_menu.refresh_alpha_sizes() # first-use compile of the Alpha model sizes

func _refresh_mode_match() -> void:
	if player_menu and player_menu.visible and player_menu._mode_open:
		player_menu.refresh()

func _on_video_thumbnail_ready(uri: String) -> void:
	if not recent_menu: return
	recent_menu.directory_artwork.observed(uri)
	if recent_menu.visible: recent_menu.refresh()

func _on_video_playback_failed() -> void:
	_failed_layout = ui_prefs.diagnostics(_active_menu())
	_failed_layout_identity = _failure_identity()
	if not _external_video_uri.is_empty() and video.local_uri == _external_video_uri:
		var message := _menu_error()
		_close_current_media(false)
		recent_menu.status = message if not message.is_empty() else I18n.t("Media loading failed. No specific cause was reported.")
		recent_menu.refresh()
		return
	if recent_menu and recent_menu.web_browser.has_playback_return(video.local_uri):
		_return_to_web_video.call_deferred(true, str(recent_menu.web_browser.playback_return.get("native_uri", ""))); return
	_cancel_video_queue_wait()
	if photo_active or not video_menu: return
	_grab = {}; stick_controls.suspend(); interface_move.cancel()
	player_menu = video_menu
	_show_player_menu()
	player_menu.show_playback_error()

func _return_to_web_video(failed: bool, uri: String) -> void:
	if not recent_menu or str(recent_menu.web_browser.playback_return.get("native_uri", "")) != uri: return
	_clear_controls_locks()
	var position: int = video.control.display_position_ms() if video.local_uri == uri and video.media.frame_counter > 0 else -1
	# What failed goes back with the page: the browser shows it and can send its log.
	var failure := {"message": _menu_error(), "error": video.media.error, "failure": video.media.error_report.duplicate(true),
		"source": source_scheme(video.local_uri), "ui_layout": _failed_layout} if failed and video.local_uri == uri else {}
	_cancel_video_queue_wait()
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	if video_directory: video_directory.cancel()
	video.pause_playback(); video.close_video()
	video.loop_enabled = playback_mode == "repeat_one"
	_show_full_library()
	recent_menu._playback_context.clear()
	recent_menu.web_browser.restore_playback(failed, position, failure)

var _thumbnail_history_sequence := -1
func _update_thumbnail_protection() -> void:
	if not video or _thumbnail_history_sequence == video.recent_files.sequence: return
	_thumbnail_history_sequence = video.recent_files.sequence
	ThumbnailCache.protect_keys(video.recent_files.list_recent().map(func(e): return str(e.uri)))

func _on_background_changed() -> void:
	_update_background()
	if photo_menu and photo_menu.visible: photo_menu.refresh_values()
	if recent_menu and recent_menu.visible and recent_menu.section == recent_menu.Section.SETTINGS and recent_menu.tab == recent_menu.BACKGROUND_TAB:
		recent_menu.refresh()

func _cinema_scene_active() -> bool:
	return CinemaFeature.enabled() and cinema_environment != null and cinema_environment.active

func environment_for_background(id: String) -> Node3D:
	if id == "galaxy_concert":
		_late.need("concert")
		return concert_environment
	if id == "aegean_terrace":
		_late.need("terrace")
		return terrace_environment
	if id=="private_beach": _late.need("beach")
	return beach_environment if id=="private_beach" else grand_cinema_environment if id=="cinema" else null

func _beach_time_mode() -> String:
	var mode := str(settings.get_value("private_beach", "time_mode", "auto"))
	return mode if mode in ["auto", "day", "night"] else "auto"

## Daytime and night-time hours the viewer last chose; automatic mode moves between them.
func _beach_target_hours() -> float:
	var mode := _beach_time_mode()
	var night: bool = mode == "night" or (mode == "auto" and _film_dark())
	if night: return float(settings.get_value("private_beach", "night_hours", BEACH_NIGHT_HOURS))
	var day := _beach_hours()
	return day if TimeOfDay.state(day).daylight >= .5 else BEACH_DAY_HOURS

## Hours sweep forward, so a film start plays out as a sunset and its end as a sunrise.
func _update_beach_time(delta: float) -> void:
	if not _beach_active() or beach_environment.beach.dragging(): return
	var current: float = beach_environment.beach.hours
	var ahead := fposmod(_beach_target_hours() - current, 24.0)
	if ahead < .001 or ahead > 23.999: return
	var step := minf(ahead, BEACH_SWEEP_HOURS_PER_SECOND * delta)
	beach_environment.set_hours(fposmod(current + step, 24.0), ahead - step < .001)

func _concert_volume() -> float:
	var value: Variant = settings.get_value("galaxy_concert", "volume", 25.)
	if (value is float or value is int) and is_finite(float(value)): return clampf(float(value), 0., 100.)
	return 25.

func _beach_volume() -> float:
	var value: Variant = settings.get_value("private_beach", "ambient_volume", BEACH_SURF_VOLUME)
	return clampf(float(value), 0.0, 100.0)

## Keep the playback fade independent of the user's surf volume.
func _beach_surf_audible() -> bool:
	return _beach_active() and _ambient_audio_free()

func _web_media_playing() -> bool:
	if not recent_menu is LibraryMenu: return false
	var browser: RefCounted = recent_menu.web_browser
	# The scene picker hides the windows without closing their tabs. Only an open
	# browser owns its last snapshot, whose top-level playing flag covers all tabs.
	return browser.opened and browser.data.get("playing", false)

func _ambient_audio_free(allow_film := false) -> bool:
	if _ears_quiet: return false
	if pc_desktop and pc_desktop.active: return false
	if photo_active and photo and photo.comic.speech_state in ["preparing", "speaking"]: return false
	if not _input_focused(): return false
	if (not allow_film and _film_playing()) or _web_media_playing(): return false
	if doodle and doodle.active and background_audio: return background_audio.allows_scene_music()
	var music: Variant = music_menu.audio if music_menu else null
	return music == null or music.paused or music.player == null or not music.player.playing

func _beach_hours() -> float:
	# Earlier versions stored only a day/night choice.
	var legacy_night: bool = settings.get_value("private_beach", "night", false)
	return float(settings.get_value("private_beach", "hours", 21.0 if legacy_night else 9.0))

func _beach_active() -> bool:
	return beach_environment != null and cinema_environment==beach_environment and beach_environment.active

func _beach_screen_values(defaults := false) -> Dictionary:
	if not beach_environment or not beach_environment.beach.is_ready: return {}
	var host: Node3D = beach_environment.beach
	return BeachScreenEdit.parameters(host.bundle.config.screen if defaults else host.screen_layout.parameters)

func _beach_edit_pose() -> Transform3D:
	if _beach_active(): return xr_camera.global_transform
	var movement: RefCounted = beach_environment.beach.movement if beach_environment else null
	return Transform3D(Basis(Vector3.UP,movement.yaw),movement.eye_position) if movement else Transform3D.IDENTITY

func _save_beach_screen(parameters: Dictionary) -> void:
	settings.set_value("private_beach", "screen", parameters)
	var view: Dictionary = beach_environment.view_record()
	if not view.is_empty(): settings.set_value("private_beach", "view", view)
	settings.save(settings_path)

func _save_beach_view(view: Dictionary) -> void:
	if settings.get_value("private_beach", "view", {})==view: return
	settings.set_value("private_beach", "view", view)
	settings.save(settings_path)

## Free movement belongs to whichever scene is showing: a built-in one, or the viewer's own.
func _move_host() -> Object:
	if _cinema_scene_active(): return cinema_environment
	return scene_import if scene_import != null and scene_import.movable() else null

## Walking the auditorium or the beach, the movement button leads back to where the viewer watched from.
func _cinema_seat_return() -> bool:
	return not photo_active and _cinema_scene_active() and cinema_environment.interaction == "move"

func _cinema_interaction_owns() -> bool:
	# Suspend walking without teleporting a viewer back to their saved seat.
	if photo_active: return false
	var host := _move_host()
	return host != null and host.interaction != "watch"

func _cinema_input_blocked() -> bool:
	if doodle and doodle.active:
		return not doodle.allows_motion()
	return not _input_focused() or _active_menu() != null or not interface_move.capture.is_empty() \
		or not _grab.is_empty() or not _inspect_blocked.is_empty() or photo_active or (puzzle_game != null and puzzle_game.active)

func _cinema_request_interaction(value: String) -> bool:
	var host: Object = _move_host()
	if host == null: host = cinema_environment
	if host == null or not host.set_interaction(value): return false
	_suspend_cinema_move_stick()
	interface_move.cancel(); _grab.clear(); _video_control_tap.clear(); stick_controls.suspend()
	if value != "watch":
		_scene_move_hint_until = Time.get_ticks_msec() + 6000
		if pc_desktop: pc_desktop.suspend_for_scene()
		for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
			if menu and menu.visible: menu.dismiss()
	_refresh_session_controls()
	return true

func _cinema_return_to_playback() -> void:
	if not _cinema_request_interaction("watch"): return
	_cinema_desktop_look = false
	if display.preview: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_show_player_menu()

func _cinema_pointer_press(hand: String) -> bool:
	if hand_lock.blocked(hand): return false
	if not _cinema_interaction_owns() or _cinema_input_blocked(): return false
	var ray: Variant = _ray(hand)
	if ray == null: return false
	_video_control_tap.clear(); stick_controls.suspend()
	_cinema_move_hands[hand] = true
	_move_host().pointer_press(hand, ray[0], ray[1])
	return true

func _begin_scene_pinch(hand: String, input: Dictionary) -> void:
	if not input.get("sample_valid", false) or not _hand_ray(hand) or mouse_pointer.owning \
			or not _beach_prop_inputs.is_empty() or (scene_props and scene_props.holding()) \
			or not _cinema_move_hands.is_empty() or not _trigger_moves.is_empty() or _cinema_stick_direction != Vector2.ZERO: return
	var head: Variant = _head_pose()
	if head == null: return
	var host := _move_host()
	var flying: bool = host == scene_import and scene_import.motion.mode == "fly"
	_scene_pinch.begin(host, hand, flying, gaze_pinch.drives(hand), input, head, XRServer.world_scale)
	_video_control_tap.clear()
	stick_controls.suspend()

func _update_scene_pinch(input: Dictionary, delta: float) -> void:
	var hand := _scene_pinch.hand
	var head: Variant = _head_pose()
	if head == null or not _cinema_interaction_owns() or _cinema_input_blocked() or _move_host() != _scene_pinch.host \
			or (scene_import == _scene_pinch.host and _scene_pinch.flying != (scene_import.motion.mode == "fly")) \
			or hand_lock.blocked(hand) or not _picture_pinch_allowed(hand) or mouse_pointer.owning or hand_pointers[hand].space_aim == "held" \
			or (scene_props and scene_props.holding()) or not screen_edit_lock.capture.is_empty() \
			or (_watch_owned and hand == "right_hand") or (doodle and doodle.active):
		_scene_pinch.cancel()
		return
	var floor_y: float = scene_import.movement_floor_y() if _scene_pinch.host == scene_import else head.origin.y - cinema_environment.Locomotion.EYE_HEIGHT
	var ray: Variant
	if _scene_pinch.gaze_aim:
		# The ordinary pinch ray is locked for dragging. Only a landing follows
		# the eyes, even with the hand resting in the lap or out of joint range.
		if gaze_pinch.drives(hand):
			ray = gaze_pinch.live_ray() if input.get("released", false) and _scene_pinch.aiming else gaze_pinch.ray
	else:
		ray = _head_ray() if _head_pointer_active() else _ray(hand)
	if _scene_pinch.update(input, head, ray, floor_y, delta): _show_player_menu()

## Scene gestures also work with the playback bar open, unless the ray is on the bar.
func _beach_scene_blocked(ray: Variant) -> bool:
	if ray == null or not _input_focused() or photo_active or not interface_move.capture.is_empty() or not _grab.is_empty() or not _inspect_blocked.is_empty(): return true
	if puzzle_game != null and puzzle_game.active: return true
	var menu := _active_menu()
	return menu != null and (menu != player_menu or _menu_captured(menu) or not menu.ray_hit(ray[0], ray[1]).is_empty())

var _beach_prop_inputs := {}

func _beach_prop_release(hand: String, cancelled := false) -> bool:
	var owned := _beach_prop_inputs.erase(hand)
	var returned: bool=beach_environment != null and beach_environment.beach.return_handheld(hand, cancelled)
	if not owned and not returned: return false
	_controller_consumed.erase(hand+"/trigger_click"); _vr_release_guard.erase(hand)
	return true

func _sync_beach_trigger_release(hand: String,pressed: bool) -> void:
	if pressed or not _beach_active(): return
	# Recover only a tracking-cancellation latch. A polled value must never
	# terminate a live gesture accepted by the controller's press signal.
	if controller_bindings.blocked[hand].has("trigger_click"):
		Log.record("beach_trigger_release_recovered",{"hand":hand,"blocked":controller_bindings.blocked[hand].has("trigger_click")})
		_on_controller_release("trigger_click",hand)

func _beach_prop_press(hand: String) -> bool:
	if hand_lock.blocked(hand): return false
	if not _beach_active() or not _input_focused(): return false
	if _beach_prop_inputs.has(hand): return true
	var ray: Variant = _ray(hand)
	if _beach_scene_blocked(ray): return false
	# Explicit sky aim wins over a nearby prop within hand reach.
	if beach_environment.beach.celestial_hit(ray[1]): return false
	var pose: Variant = _move_pose(hand)
	var point: Variant=pose.origin if pose != null else null
	var tracker := _hand_tracker(hand)
	if point == null and xr_origin and HandPointer.is_optical(tracker):
		point=HandPointer.pinch_position(tracker,xr_origin.global_transform*XRServer.get_reference_frame(),XRServer.world_scale)
	if not beach_environment.beach.grab_handheld(hand,point,ray): return false
	_beach_prop_inputs[hand]=true
	_video_control_tap.clear(); stick_controls.suspend()
	return true

func _beach_scene_press(hand: String) -> bool:
	if not _beach_active(): return false
	var ray: Variant = _ray(hand)
	if _beach_scene_blocked(ray): return false
	if screen_edit_lock.beach_attempt(ray, hand, true): return true
	if not beach_environment.scene_press(hand, ray[0], ray[1]): return false
	_video_control_tap.clear(); stick_controls.suspend()
	_scene_target_pulse(hand)
	return true

func _beach_easter_egg_press(hand: String, activate: bool) -> bool:
	if not _beach_active(): return false
	# Modified A remains available for configured chords; left X is not an A key.
	if controller_bindings.down[hand].has("grip_click") or controller_bindings.down[hand].has("trigger_click"): return false
	var ray: Variant = _ray(hand)
	if _beach_scene_blocked(ray): return false
	var menu := _active_menu()
	if menu and not menu.grab_hit(ray[0], ray[1]).is_empty(): return false
	if not beach_environment.celestial_easter_egg(ray[1], activate): return false
	if activate: _scene_target_pulse(hand)
	return true

func _beach_screen_grab(hand: String) -> bool:
	if not _beach_active(): return false
	var ray: Variant = _ray(hand)
	var menu := _active_menu()
	# An aimed panel (including its blank background) owns the grip even when
	# the hand is next to a beach prop or is already holding a refreshment.
	if menu and ray != null and not menu.grab_hit(ray[0], ray[1]).is_empty(): return false
	if _beach_scene_blocked(ray): return false
	if screen_edit_lock.beach_attempt(ray, hand, false): return true
	if not beach_environment.screen_grab(hand, ray[0], ray[1]): return false
	_video_control_tap.clear(); stick_controls.suspend()
	_scene_target_pulse(hand)
	return true

## Both hands may hold a firework. Controllers give their grip pose; tracked hands
## give a palm grip. Press/release routing owns pickup and return for both.
func _update_beach_handhelds() -> void:
	if not beach_environment or not beach_environment.beach.is_ready: return
	var study: Variant = beach_environment.beach.beach_study
	if study and study.active: study.begin_frame()
	var poses := {}
	if _beach_active() and _input_focused():
		var space: Transform3D = xr_origin.global_transform * XRServer.get_reference_frame() if xr_origin else Transform3D.IDENTITY
		for hand in ControllerBindings.HANDS:
			var pose: Variant = _move_pose(hand)
			if hand_lock.blocked(hand):
				beach_environment.beach.aim_handheld(hand, null, null)
				continue
			var tracker := _hand_tracker(hand)
			if pose == null and xr_origin and HandPointer.is_optical(tracker):
				pose = HandPointer.grip_pose(tracker, space, XRServer.world_scale)
			if pose != null: poses[hand] = pose
			var ray: Variant = _ray(hand)
			var reach: Variant = pose.origin if pose != null else null
			if HandPointer.is_optical(tracker) and xr_origin: reach = HandPointer.pinch_position(tracker, space, XRServer.world_scale)
			var blocked := _beach_scene_blocked(ray)
			beach_environment.beach.aim_handheld(hand, reach, ray if not blocked else null)
			if study and study.active and not blocked and HandPointer.is_optical(tracker):
				var joint := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
				if tracker.get_hand_joint_flags(joint) & HandPointer.POSITION_FLAGS == HandPointer.POSITION_FLAGS:
					var tip: Vector3 = tracker.get_hand_joint_transform(joint).origin
					if tip.is_finite(): study.fingertip(hand, space * (tip * XRServer.world_scale))
	beach_environment.beach.handheld_poses = poses

## Where this hand's ray meets the beach screen, or null: only in watch mode, with
## no menu and no playing video, unless the hand is already dragging the screen.
func _beach_screen_aim(hand: String, ray: Variant, menu: Node3D) -> Variant:
	if photo_active or not _beach_active() or ray == null or menu != null or _cinema_interaction_owns(): return null
	var dragging: bool = beach_environment.scene_held(hand) and beach_environment.screen_editing()
	if not dragging and _film_playing(): return null
	var hit: Dictionary = beach_environment.beach.screen_hit(ray[0], ray[1])
	return hit.point if not hit.is_empty() else null

func _beach_handheld_pulse(hand: String, strength: float) -> void:
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D and _controller_allowed(hand) and controller.get_is_active() and controller.get_has_tracking_data():
		controller.trigger_haptic_pulse("haptic", 0.0, strength, .09, 0.0)

func _cottage_pulse(hand: String, strength: float, seconds: float) -> void:
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D and _controller_allowed(hand) and controller.get_is_active() and controller.get_has_tracking_data():
		controller.trigger_haptic_pulse("haptic", 0.0, strength, seconds, 0.0)

func _scene_target_pulse(hand: String) -> void:
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D and _controller_allowed(hand) and controller.get_is_active() and controller.get_has_tracking_data():
		controller.trigger_haptic_pulse("haptic", 0.0, .10, .018, 0.0)

func _on_cinema_seat_hovered(hand: String) -> void:
	if not _cinema_interaction_owns() or _cinema_input_blocked() or hand not in ["left_hand", "right_hand"]: return
	if cinema_environment.snapshot().capture_hand != hand: return
	var controller := left_controller if hand == "left_hand" else right_controller
	if controller is XRController3D and _controller_allowed(hand) and controller.get_is_active() and controller.get_has_tracking_data():
		controller.trigger_haptic_pulse("haptic", 0.0, .10, .018, 0.0)

## Some runtimes map controllers only to the basic OpenXR profile, which has no stick: free movement
## then aims (walk) or flies (fly) while the trigger is held, and a short tap still brings the controls.
const TRIGGER_MOVE_TAP_MS := 300
## Hands moving on the trigger: {hand: {since: msec, fly: bool}}.
var _trigger_moves := {}

func _stickless(hand: String) -> bool:
	var tracker := _hand_action_tracker(hand)
	return tracker != null and str(tracker.get_tracker_profile()) == HandPointer.SIMPLE_PROFILE

func _trigger_move_press(hand: String) -> bool:
	if not _stickless(hand) or not _trigger_moves.is_empty(): return false
	var fly: bool = _move_host() == scene_import and scene_import.motion.mode == "fly"
	if not fly and not _cinema_pointer_press(hand): return false
	_trigger_moves[hand] = {"since": Time.get_ticks_msec(), "fly": fly}
	return true

func _trigger_move_release(hand: String) -> bool:
	if not _trigger_moves.has(hand): return false
	var move: Dictionary = _trigger_moves[hand]
	_trigger_moves.erase(hand)
	var host := _move_host()
	if Time.get_ticks_msec() - int(move.since) < TRIGGER_MOVE_TAP_MS:
		_cinema_move_hands.erase(hand)
		if host:
			host.cancel_pointer(hand); host.suspend()
		if not _cinema_input_blocked(): _show_player_menu()
	elif not move.fly: _cinema_pointer_release(hand)
	return true

## A held trigger flies forward, once it is plainly not a tap.
func _trigger_fly() -> Vector2:
	for hand in _trigger_moves:
		if _trigger_moves[hand].fly and Time.get_ticks_msec() - int(_trigger_moves[hand].since) >= TRIGGER_MOVE_TAP_MS: return Vector2(0, 1)
	return Vector2.ZERO

func _cinema_pointer_release(hand: String) -> bool:
	if not _cinema_move_hands.has(hand): return false
	_cinema_move_hands.erase(hand)
	var host := _move_host()
	if not host: return true
	var ray: Variant = _ray(hand)
	if _cinema_input_blocked() or ray == null:
		host.cancel_pointer(hand)
	else:
		host.pointer_release(hand, ray[0], ray[1], true)
	stick_controls.suspend()
	return true

func _suspend_cinema_move_stick() -> void:
	if not _scene_pinch.hand.is_empty(): _scene_pinch.cancel()
	_cinema_stick_direction = Vector2.ZERO
	_cinema_stick_waiting_for_neutral = true
	for hand in _cinema_move_hands:
		if cinema_environment: cinema_environment.cancel_pointer(hand)
		if scene_import: scene_import.cancel_pointer(hand)
	_cinema_move_hands.clear()
	_trigger_moves.clear()

func _process_cinema_move_stick(left: Vector2, right: Vector2, delta: float) -> void:
	var host := _move_host()
	if host == null: return
	if not left.is_finite() or not right.is_finite():
		_suspend_cinema_move_stick(); host.suspend(); return
	if _cinema_stick_waiting_for_neutral:
		if left.length() <= .18 and right.length() <= .18:
			host.poll_sticks(Vector2.ZERO, Vector2.ZERO, delta)
			_cinema_stick_waiting_for_neutral = false
		return
	# Either stick does the same, so one controller is enough.
	if not _scene_pinch.hand.is_empty():
		if left.length() > .18 or right.length() > .18: _scene_pinch.cancel()
		elif _scene_pinch.flying: left = _scene_pinch.stick
	if host == scene_import and scene_import.motion.mode == "fly":
		host.poll_sticks(left if left.length() > right.length() else right, Vector2.ZERO, delta)
		return
	if _cinema_stick_direction == Vector2.ZERO:
		_cinema_stick_hand = "left_hand" if left.length() > right.length() else "right_hand"
	if _cinema_stick_hand == "left_hand": right = left
	left = Vector2.ZERO
	if right.length() <= .18:
		if _cinema_stick_direction.y > 0: _cinema_pointer_release(_cinema_stick_hand)
		_cinema_stick_direction = Vector2.ZERO
		host.poll_sticks(left, Vector2.ZERO, delta)
		return
	if _cinema_stick_direction == Vector2.ZERO:
		if maxf(absf(right.x), absf(right.y)) < .65: return
		if absf(right.x) > absf(right.y): _cinema_stick_direction = Vector2(signf(right.x), 0)
		elif absf(right.y) > absf(right.x): _cinema_stick_direction = Vector2(0, signf(right.y))
		if _cinema_stick_direction.y > 0: _cinema_pointer_press(_cinema_stick_hand)
	# Keep the chosen gesture until neutral, even if the thumb rolls sideways.
	var turn := Vector2.ZERO
	if _cinema_stick_direction.x != 0: turn.x = _cinema_stick_direction.x
	elif _cinema_stick_direction.y < 0: turn.y = -1
	host.poll_sticks(left, turn, delta)

## Raising the seated view turns the tracking frame about the eyes without taking the viewer anywhere.
var _tilting_view := false

## The scene took the viewer elsewhere: another seat, a step, in or out of a hall. What they keep around
## them comes along; the film on the scene's own screen stays where it is.
func _on_cinema_view_relocated(previous: Transform3D, current: Transform3D) -> void:
	var motion := current * previous.affine_inverse()
	_carry_menus(motion)
	view_follow.carry_windows(motion)
	for pictures in [video.get("pip") if video else null, airplay_session.pip if airplay_session else null]:
		if pictures: pictures.relocate_view(motion)
	_carry_watched(previous, current)
	# The gallery and its expanded picture are world-fixed siblings of the XR origin.
	# Carry both, including the saved flat pose while a panorama temporarily hides the room.
	if photo_active and photo and not photo.local_uri.is_empty():
		photo.gallery.transform_layout(motion)
		photo.set_flat_world_pose(motion * photo.global_transform * photo.flat_pose)
	# The beach lands the viewer after its scene loads, far from where menus were placed.
	# Preserve grip offsets when sitting/standing; hidden controls relocate on open.
	if _beach_active():
		for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
			if menu and menu.visible: _place_menu(menu)
	if not recent_menu is LibraryMenu: return
	var browser: RefCounted = recent_menu.web_browser
	if not interface_move.capture.is_empty() and interface_move.capture.targets.any(func(target): return browser.windows.values().has(target.get("node"))):
		interface_move.cancel()
	browser.relocate_view(previous, current)

## Open menus move with the tracking frame, so a slider being dragged stays under the ray. A pinned one
## stays where it was pinned when the viewer goes elsewhere, and only follows the view being raised.
func _carry_menus(motion: Transform3D) -> void:
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, pc_desktop]:
		if not menu or not menu.visible or (menu == recent_menu and _library_is_attached()): continue
		var pinned: bool = menu.space_locked()
		if pinned and not _tilting_view: continue
		menu.global_transform = motion * menu.global_transform
		if pinned:
			menu.set_meta("space_pose", menu.global_transform)
			menu.set_meta("space_head", _head_pose())

## What is being read or watched in front of the viewer rather than on the scene's screen. The view is
## raised to bring that up with the scene, so it stays with the scene then.
func _carry_watched(previous: Transform3D, current: Transform3D) -> void:
	portrait_screen.relocate_view(self, previous, current, not _tilting_view)
	if _tilting_view: return
	var motion := current * previous.affine_inverse()
	if book and book.active: book.relocate_view(motion)
	var lock: Variant = video.get("space_lock") if video else null
	if lock and lock.anchor != null: lock.anchor = motion * lock.anchor

func _on_cinema_environment_changed() -> void:
	_apply_beach_curve()
	if _switching_hall and not grand_cinema_environment.loading:
		_switching_hall = false
		shader_warmup.changing_hall(false)
		_cinema_was_active = false
	if _cinema_scene_active() and cinema_environment == grand_cinema_environment:
		var seat := str(cinema_environment.snapshot().get("seat", ""))
		if not room_scene_locked and not room_scene_changing and CinemaHalls.record(settings, cinema_environment.hall_id, seat):
			settings.save(settings_path)
	var moved_context := _cinema_was_active != _cinema_scene_active()
	_cinema_was_active = _cinema_scene_active()
	if cinema_environment and _cinema_last_mode != cinema_environment.interaction:
		_cinema_last_mode = cinema_environment.interaction
		stick_controls.suspend()
	_update_background()
	if moved_context: _reposition_cinema_menus()
	if player_menu and player_menu.visible: player_menu.refresh()
	if recent_menu and recent_menu.visible and recent_menu.section == recent_menu.Section.SETTINGS and recent_menu.tab == recent_menu.BACKGROUND_TAB:
		recent_menu.refresh()

func _reposition_cinema_menus() -> void:
	_sync_scene_menu_overlays()
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
		if menu:
			interface_move.placements.erase(_menu_key(menu)); view_follow.forget(_menu_key(menu))
			if menu.visible: _place_menu(menu, true)

func _cottage_picture_active() -> bool:
	return cottage != null and cottage.visible and cottage.aligned and video != null and not photo_active \
		and not portrait_screen.active and video.geometry == Geometry.Geometry.FLAT and video.has_active_presentation()

func _cabin_picture_active() -> bool:
	# Keep pauses, seeks and the last frame on the wall. Closing retains the URI for history.
	return christmas_cabin != null and christmas_cabin.visible and not photo_active and _has_open_media() \
		and not portrait_screen.active and video.geometry == Geometry.Geometry.FLAT

func _seat_entry_ready(head: Variant) -> bool:
	if display.preview: return head is Transform3D
	return _room_seat.ready(head if _input_focused() else null, Time.get_ticks_msec())

func _seated_room() -> Node3D:
	if cottage and cottage.visible and cottage.aligned: return cottage
	if christmas_cabin and christmas_cabin.visible and _cabin_aligned: return christmas_cabin
	return null

func _sync_room_tilt(recenter := false) -> void:
	var room := _seated_room()
	# A previously aligned room can reappear before tracking resumes.
	if room and _room_seat.view_tilt_degrees > 0 and (not _input_focused() or _head_pose() == null):
		_room_tilt_pending = true
		return
	_room_seat.present(room, recenter or _room_tilt_pending)
	_room_tilt_pending = false

## Trim the current placement in room space. Never sample a new origin while
## dragging the slider. A viewer leaning forward can move further back.
func _adjust_seat_forward(cm: int) -> void:
	if not _attic_settings_shortcut(): return
	var head: Variant = _head_pose()
	if head == null: return
	var room: Node3D = cottage if cottage else christmas_cabin
	var change := clampi(cm, -50, 50) - _seat_forward_cm
	if change < 0:
		# Keep ten centimetres behind the nominal eye as the rear limit.
		var clearance := AtticSeat.SEAT.z + .10 - room.to_local(head.origin).z
		change = maxi(change, -maxi(0, floori(clearance * 100. + .001)))
	if change == 0: return
	_seat_forward_cm += change
	room.global_position += room.global_basis.z * (change * .01)
	_sync_cinema_screen()

func _align_christmas_cabin(pose: Transform3D) -> void:
	_cancel_cabin_gift()
	var facing := SeatPlacement.upright(pose.basis)
	var eye := AtticSeat.SEAT + SeatPlacement.offset(_seat_posture) + Vector3.UP * float(christmas_cabin.lift)
	christmas_cabin.global_transform = Transform3D(facing, pose.origin - facing * eye)
	_cabin_aligned = true

func _enter_christmas_cabin() -> void:
	var head: Variant = _head_pose()
	if not background.cabin_scene or not _seat_entry_ready(head): return
	if not christmas_cabin:
		christmas_cabin = background.cabin_scene.instantiate() as Node3D
		add_child(christmas_cabin)
		christmas_cabin.configure(settings, true)
		_cabin_winter_picture = christmas_cabin.get_node_or_null("WinterPicture")
		# A build without the cabin does not need to package its toys or their script.
		var play = load("res://environments/christmas_cabin/gift_play.gd")
		var models := load(play.CATALOG) as PackedScene
		if models:
			_cabin_gifts = play.new()
			_cabin_gifts.setup(christmas_cabin, models, settings, settings_path)
			if shader_warmup and not shader_warmup.warmed(ChristmasCabin.WARM_KEY):
				_cabin_gifts.prepare_shaders()
		ShaderWarmup.cover(christmas_cabin, ChristmasCabin.WARM_KEY)
	_seat_forward_cm = 0
	_align_christmas_cabin(head)
	christmas_cabin.show()
	_sync_room_tilt()
	_refresh_session_controls()

func _cancel_cabin_gift() -> bool:
	if not _cabin_gifts or _cabin_gifts.carrying_hand.is_empty(): return false
	_cabin_gifts.cancel()
	return true

func _release_cabin_gift_press(hand: String) -> bool:
	if not _cabin_gift_presses.erase(hand): return false
	_controller_consumed.erase(hand + "/trigger_click")
	_vr_release_guard.erase(hand)
	return true

func _cabin_gift_ray(hand: String) -> Variant:
	if hand == "right_hand" and _cabin_gift_mouse and display.preview and xr_camera:
		var point := get_viewport().get_mouse_position()
		return [xr_camera.project_ray_origin(point), xr_camera.project_ray_normal(point)]
	return _ray(hand)

func _cabin_gift_blocked(hand: String, ray: Variant) -> bool:
	if not _cabin_presented or hand_lock.blocked(hand) or (book and book.active) or _beach_scene_blocked(ray): return true
	if recent_menu is LibraryMenu and recent_menu.web_browser.active(): return true
	return video != null and video.get("pip") and not video.pip.hit(ray[0], ray[1]).is_empty()

func _cabin_press_gift(hand: String, pointer: Variant = null) -> bool:
	if not _cabin_gifts or ShaderWarmup.covering(christmas_cabin): return false
	var ray: Variant = _cabin_gift_ray(hand) if pointer == null else pointer
	if _cabin_gift_blocked(hand, ray): return false
	if _cabin_gift_presses.has(hand): return true
	if not _cabin_gifts.press(hand, ray): return false
	_cabin_gift_presses[hand] = true
	_cabin_gift_menu = _active_menu()
	_cabin_gift_uri = str(video.local_uri) if video else ""
	_scene_target_pulse(hand)
	return true

func _tick_cabin_gifts() -> void:
	# The warm-up owns visibility of the placement ring for its draw frame.
	if ShaderWarmup.covering(christmas_cabin): return
	if _cabin_gifts.carrying_hand.is_empty():
		# A stationary rack needs only a hover update. Presses still use the current ray.
		var now := Time.get_ticks_msec()
		if now < _cabin_next_hover_ms: return
		_cabin_next_hover_ms = now + 40
	elif _cabin_gift_menu != _active_menu() or (video and _cabin_gift_uri != video.local_uri) or not _input_focused():
		_cancel_cabin_gift()
	for hand in ControllerBindings.HANDS:
		var ray: Variant = _cabin_gift_ray(hand)
		if _cabin_gifts.update_aim(hand, null if _cabin_gift_blocked(hand, ray) else ray):
			_scene_target_pulse(hand)

func _cabin_gift_desktop_input(event: InputEvent) -> bool:
	if not display.preview or not _cabin_gifts or not _cabin_presented or not xr_camera: return false
	if event is InputEventMouseMotion: _cabin_gift_mouse = true
	if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed: return _cancel_cabin_gift()
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return false
	_cabin_gift_mouse = true
	if not event.pressed: return _release_cabin_gift_press("right_hand")
	return _cabin_press_gift("right_hand", [xr_camera.project_ray_origin(event.position), xr_camera.project_ray_normal(event.position)])

func _sync_cottage_film(requested_factor := -1.) -> void:
	var frame: Transform3D = cottage.room.global_transform
	var opening := not _cottage_screen.attached
	_cottage_screen.front = cottage.screen_front
	_cottage_screen.opening = cottage.screen_opening
	_cottage_screen.over = cottage.screen_over
	_cottage_screen.sync(video, frame, settings, requested_factor, _room_curve(_cottage_screen.SECTION))
	cottage.film_pose = frame.affine_inverse() * video.panel.global_transform
	cottage.film_size = video._flat.size
	cottage.set_film_curve(video._curve_radius() if video.screen_curve > 0. else 0., video._curve_rotation())
	if opening: _log_attic_screen("open")
	if _cottage_screen.flush(settings, settings_path): _log_attic_screen("saved")

## Where the attic's picture stands and where the viewer is in the room: tells a picture that was
## turned or moved and kept from a room that was set straight while the viewer looked elsewhere.
func _log_attic_screen(why: String, room_turn: Variant = null) -> void:
	if not cottage: return
	var details := {"why": why, "style": cottage.style, "lift": snappedf(_attic_lift(), .01)}
	# A save on leaving comes just after the picture let go of the room; what it saved still stands.
	if _cottage_screen.attached or why == "saved": details.merge(_cottage_screen.describe())
	var head: Variant = _head_pose()
	if head != null:
		var local: Transform3D = cottage.room.global_transform.affine_inverse() * head
		details.head_yaw = _cottage_screen.yaw_left(-SeatPlacement.upright(local.basis).z)
		details.head_x = snappedf(local.origin.x - _cottage_screen.SEAT.x, .01)
		details.head_z = snappedf(local.origin.z - _cottage_screen.SEAT.z, .01)
	if room_turn != null: details.room_turn = room_turn
	Log.record("attic_screen", details)

func _free_screen_scene() -> String:
	if not cinema_environment or not background: return ""
	if background.choice == "private_beach" and cinema_environment == beach_environment: return FreeScreen.BEACH
	if background.choice == FreeScreen.TERRACE and cinema_environment == terrace_environment: return FreeScreen.TERRACE
	if background.choice == "cinema" and _current_hall() == CinemaHalls.VHS: return FreeScreen.VHS
	return ""

func _free_screen_enabled(scene: String) -> bool:
	if scene == FreeScreen.BEACH: return beach_environment.beach.screen_hidden
	if scene == FreeScreen.TERRACE: return true # Nothing on the terrace holds a screen.
	return scene == FreeScreen.VHS and settings.get_value(scene, "free_screen", false) == true

func _free_picture_active() -> bool:
	return not _free_screen.scene.is_empty() and _cinema_scene_active() and not photo_active and not portrait_screen.active \
		and video != null and video.geometry == Geometry.Geometry.FLAT and not video.browser_screen_owned

## Where the picture is carried around the seat, the film may be turned on its side as well.
func _free_picture_turns() -> bool:
	return _free_screen.orbit and _free_picture_active()

func _save_free_screen_mode(enabled: bool, scene: String) -> void:
	settings.set_value(scene, "free_screen", enabled)
	settings.save(settings_path)
	if scene != _free_screen_scene(): return
	interface_move.cancel()
	_grab.clear()
	_video_control_tap.clear()
	stick_controls.suspend()
	_cinema_gesture_hint_until = 0
	if player_menu and player_menu.visible: player_menu.refresh()

func _reset_free_screen() -> void:
	var scene := _free_screen_scene()
	if not _free_screen_enabled(scene): return
	for key in ["free_screen_placement", "free_screen_curve_degrees"]:
		if settings.has_section_key(scene, key): settings.erase_section_key(scene, key)
	_free_screen.scene = ""
	interface_move.cancel()
	_grab.clear()
	_sync_cinema_screen()
	_save_background_preferences()

func _change_free_picture(center: Vector3, size: float) -> void:
	_free_screen.change(settings, center, size)
	_background_save_after = Time.get_ticks_msec() + 350
	_sync_free_picture()

func _free_picture_adjustment(key: String, value: Variant) -> bool:
	if key not in ["screen_distance", "screen_scale"] or not _free_picture_active(): return false
	if not (value is float or value is int) or not is_finite(float(value)): return true
	if key == "screen_distance":
		_push_screen(float(value) - _free_screen.distance(_eye()))
	else:
		_change_free_picture(_free_screen.pose.origin, float(value) * .01)
	return true

func _sync_free_picture() -> void:
	_free_screen.sync(video)
	if _free_screen.scene == FreeScreen.BEACH:
		beach_environment.beach.set_free_screen_light(_free_screen.pose.origin, video._flat.size * .5)

func pc_window_scene() -> String:
	if scene_import and not scene_import.active_id.is_empty(): return "scene/" + scene_import.active_id
	var id: String = scenery.global_background_id()
	if id == "cinema": return id + "/" + _current_hall()
	return id

## Seed a PC projection from this hall's real screen, without writing the
## cinema, movie or beach preferences when its controls change.
func pc_projection() -> Dictionary:
	var panel := _cinema_browser_screen().duplicate()
	if panel.is_empty(): return {}
	var p: Array = panel.position
	var center := Vector3(p[0],p[1],p[2])
	var axes := Basis(Vector3.UP,float(panel.get("yaw",0))) * Basis(Vector3.RIGHT,float(panel.get("pitch",0)))
	panel.anchor = Transform3D(axes,center+axes.z*.07)
	panel.viewer = _eye()
	panel.reach = maxf(.4,panel.viewer.distance_to(panel.anchor.origin))
	var free := not _free_screen.scene.is_empty() and _free_screen.scene == _free_screen_scene()
	panel.beach = _beach_active()
	panel.free = free
	if free:
		panel.arc = _free_screen.arc
		panel.limit = video.MAX_CURVE
	elif panel.beach:
		var radius: float = beach_environment.beach.screen_layout.get("radius",0.0)
		panel.arc = rad_to_deg(panel.width/radius) if radius>0 else 0.0
		panel.limit = 120.0
	else:
		panel.arc = _cinema_curve(panel.width)
		panel.limit = _cinema_curve_max(panel.width)
	return panel

func _cinema_browser_screen() -> Dictionary:
	if not _cinema_scene_active() and not _changing_cinema_screen(): return {}
	var screen: Dictionary = cinema_environment.snapshot().get("screen", {})
	if not screen.is_empty() and not _free_screen.scene.is_empty() and _free_screen.scene == _free_screen_scene():
		return _free_screen.page_screen(screen)
	return screen

func _cinema_screen_page() -> Node3D:
	var browser: RefCounted = recent_menu.web_browser
	if browser.active():
		for item in browser.windows.values():
			if item.visible and item.on_screen(): return item
	return null

func _cinema_projecting(page: Node3D) -> bool:
	# A floating browser or a background tab can be playing beside a blank screen.
	if page:
		return recent_menu.web_browser.window_state(page.window_id).get("playing", false)
	if photo_active or portrait_screen.active or video.geometry != Geometry.Geometry.FLAT \
			or video.local_uri.is_empty() or video._waiting_first: return false
	# Retain the light across a rebuffer of an already visible picture.
	return _film_playing() or (video.requested_play and video.media.state == "buffering" and not video.media.last_pair.is_empty())

func _vhs_position_ms(page: Node3D) -> int:
	if page: return recent_menu.web_browser.window_position_ms(page.window_id)
	if photo_active or portrait_screen.active or video.geometry != Geometry.Geometry.FLAT \
			or video.local_uri.is_empty() or video._waiting_first \
			or video.media.state not in ["playing", "paused", "buffering", "seeking"]: return 0
	# Match the transport bar, including its pending target during a seek.
	return video.control.display_position_ms()

func _changing_cinema_screen() -> bool:
	return _switching_hall and cinema_environment == grand_cinema_environment and background.choice == "cinema" and not photo_active

func _sync_cinema_screen() -> void:
	# The old model is already gone under the veil. Keep the presentation and
	# its original free-screen settings until the replacement is ready.
	if _changing_cinema_screen(): return
	if video: video.set_curve_modes_available(_curve_modes_available())
	var scene := _free_screen_scene() if _cinema_scene_active() else ""
	var free := _free_screen_enabled(scene)
	if free and video:
		if _free_screen.scene != scene:
			var beach := scene == FreeScreen.BEACH
			var screen: Dictionary = cinema_environment.snapshot().screen
			var radius: float = beach_environment.beach.screen_layout.radius if beach else 0.
			_free_screen.attach(scene, screen, settings, video._screen_base, 1. if beach else _cinema_picture_size(), CINEMA_PICTURE_DROP, radius)
			# Coming straight from a hall, which holds every film level.
			if _free_screen.orbit and not _cinema_screen_saved.is_empty() and video.geometry == Geometry.Geometry.FLAT:
				video.screen_rotation = _cinema_screen_saved.screen_rotation if _cinema_screen_saved.source == video.local_uri else video.file_rotation
	else: _free_screen.scene = ""
	var beach_fixed: bool = not free and _beach_active() and not photo_active and video != null and video.geometry==Geometry.Geometry.FLAT and not portrait_screen.active
	# Portrait placement already captured the ordinary preferences and now owns
	# the pose. Release only the beach's facing/material policy in that case.
	if not beach_fixed: _beach_video.detach(not portrait_screen.active)
	if video and recent_menu:
		var page := _cinema_screen_page()
		# Explicitly putting a webpage on the movie screen replaces its presentation.
		if page and not video.browser_screen_owned: video.pause_playback()
		video.set_browser_screen_owned(page != null or recent_menu.web_browser.netflix.active)
		if grand_cinema_environment and grand_cinema_environment.active:
			if grand_cinema_environment.hall_id == CinemaHalls.VHS:
				grand_cinema_environment.set_vhs_position(_vhs_position_ms(page))
			else:
				grand_cinema_environment.set_projecting(_cinema_projecting(page))
	_sync_cinema_lights()
	_sync_cinema_transport()
	_sync_scene_film()
	if not video: return
	var cabin_fixed := _cabin_picture_active()
	if _cabin_winter_picture: _cabin_winter_picture.visible = not cabin_fixed
	var cottage_fixed := _cottage_picture_active()
	if _cottage_screen.attached and not cottage_fixed and _cottage_screen.detach(settings, settings_path): _log_attic_screen("saved")
	if portrait_screen.active and _alpha_keep_background() and (_cinema_scene_active() or (cottage and cottage.visible) or (christmas_cabin and christmas_cabin.visible)):
		# Portrait placement already owns the ordinary screen snapshot. The hall may
		# stay visible, but must not pin the cutout back onto its movie screen.
		_cinema_screen_saved.clear()
		video.curve_radius = 0.0
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.0)
		return
	var fixed: bool = (_cinema_scene_active() or cottage_fixed or cabin_fixed) and not photo_active and video.geometry == Geometry.Geometry.FLAT
	if not fixed:
		_cinema_gesture_hint_until = 0
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.0)
		if _cinema_screen_saved.is_empty(): return
		var saved := _cinema_screen_saved
		_cinema_screen_saved = {}
		video.curve_radius = 0.0
		for key in ["screen_distance", "screen_scale", "screen_rotation", "screen_curve", "screen_preset"]: video.set(key, saved[key])
		for key in saved.cinema: video.cinema.set(key, saved.cinema[key])
		if saved.get("source", video.local_uri) != video.local_uri:
			video.cinema.free_rotation = video.file_rotation
			video.screen_rotation = video.file_rotation if video.geometry == Geometry.Geometry.FLAT else 0.0
		video.set_curve_modes_available(_curve_modes_available())
		view_follow.set_enabled(saved.follow)
		video.flat_pose = saved.pose
		video._apply_geometry()
		if not photo_active and video.geometry == Geometry.Geometry.FLAT:
			interface_move.cancel(); _grab.clear(); _video_control_tap.clear(); stick_controls.suspend()
			interface_move.placements.erase(&"video"); view_follow.forget(&"video")
			# The viewer may have turned or moved in the auditorium. Rebase the ordinary
			# screen from restored preferences, rather than reusing entry-time coordinates.
			_place_screen(true)
		return
	if _cinema_screen_saved.is_empty():
		_cinema_screen_saved = {"source": video.local_uri, "screen_distance": video.screen_distance, "screen_scale": video.screen_scale,
			"screen_rotation": video.base_screen_rotation, "screen_curve": video.screen_curve,
			"screen_preset": video.screen_preset, "pose": video.flat_pose, "follow": view_follow.enabled,
			"cinema": {"enabled": video.cinema.enabled, "bottom": video.cinema.bottom, "height": video.cinema.height,
				"placed": video.cinema.placed, "free_rotation": video.cinema.free_rotation}}
		interface_move.cancel(); _grab.clear(); stick_controls.suspend()
		view_follow.set_enabled(false)
	if free:
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.)
		_sync_free_picture()
		if _free_screen.orbit: _cinema_screen_saved.screen_rotation = video.base_screen_rotation
		return
	if beach_fixed:
		_beach_video.sync(beach_environment.beach, video)
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.0)
		return
	if cottage_fixed:
		_sync_cottage_film()
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.)
		return
	var envelope := CABIN_SCREEN_SIZE
	var anchor: Transform3D
	var rotation := 0.
	if cabin_fixed:
		rotation = _cabin_screen_rotation()
		video.screen_distance = _cabin_screen_distance()
		anchor = _cottage_screen.HOME
		anchor.origin.z = AtticSeat.SEAT.z - video.screen_distance
		anchor = christmas_cabin.global_transform * anchor
	else:
		var screen: Dictionary = cinema_environment.snapshot().get("screen", {})
		if screen.is_empty(): return
		envelope = Vector2(float(screen.width), float(screen.height))
		anchor = Transform3D(Basis(Vector3.UP, float(screen.get("yaw", 0.0))), Vector3(float(screen.position[0]), float(screen.position[1]), float(screen.position[2])))
		anchor.origin += anchor.basis.z * 0.035
	video.cinema.enabled = false
	video.screen_preset = ""
	var dimensions: Vector2 = video.screen_base_at(rotation)
	var turned: bool = video.base_screen_rotation != rotation or video.wrist_tilt != 0.
	if turned: video.screen_rotation = rotation
	# Like the attic, bend the horizontal span after rotation. The projected height
	# and both curved edges must fit the clear aisle, even between quarter turns.
	if cabin_fixed: dimensions = video._rotated_bounds(dimensions)
	var fit := minf(envelope.x / maxf(dimensions.x, 0.01), envelope.y / maxf(dimensions.y, 0.01))
	var scale := fit * _cinema_picture_size()
	var curve := 0.
	var radius := 0. # In the cabin the surface derives the radius from the final size.
	if cabin_fixed:
		curve = _room_curve("christmas_cabin")
		scale = _cabin_fitted_scale(AtticSeat.SEAT.z - video.screen_distance, dimensions, scale, curve)
	else:
		# A smaller picture settles a little below the screen centre: 30% of the freed
		# height above it, 70% below, which is easier on the neck from the seats.
		var lower: float = dimensions.y * (fit - scale) * CINEMA_PICTURE_DROP
		anchor.origin -= anchor.basis.y * lower
		var width := dimensions.x * scale
		curve = _cinema_curve(width)
		if curve > 0.: radius = maxf(CinemaPictureResize.MIN_RADIUS, width / deg_to_rad(curve))
	if turned or not is_equal_approx(video.screen_scale, scale) or video.screen_curve != curve or video.curve_radius != radius:
		video.screen_scale = scale; video.screen_curve = curve; video.curve_radius = radius
		video._apply_geometry()
	if not (video.global_transform * video.flat_pose).is_equal_approx(anchor): video.set_flat_world_pose(anchor)
	if cabin_fixed:
		if cinema_screen_border: cinema_screen_border.update(Vector2.ZERO, 0.0)
		return
	if not cinema_screen_border:
		cinema_screen_border = CinemaScreenBorder.new(); video.panel.add_child(cinema_screen_border)
	# A cutout over the hall has no screen edge to frame.
	var framed: bool = video.screen_curve > 0.0 and not video._cinema_alpha_overlay
	cinema_screen_border.update(video._flat.size, video._curve_radius() if framed else 0.0)

func _cinema_screen_light() -> float:
	# Old boolean preferences map to Off (0) and the original Medium (1).
	return float(settings.get_value("appearance", "cinema_screen_light", 1.0))

func _update_cinema_film_light(delta: float) -> void:
	if not cinema_environment or not cinema_environment.active or not video:
		if cinema_film_light: cinema_film_light.set_enabled(false)
		return
	if not cinema_film_light:
		cinema_film_light = CinemaFilmLight.new(); cinema_film_light.name = "CinemaFilmLight"; add_child(cinema_film_light)
		cinema_film_light.fast_layer = modern_gpu
	var strength: float = beach_environment.beach.screen_light if _beach_active() else cinema_environment.screen_light
	if _terrace_active(): terrace_environment.glowing = _ambient_light_on()
	# A paused picture may never produce a new sample after switching scenes.
	var sample_picture: bool = terrace_environment.wants_film() if _terrace_active() else strength > 0.0
	if cinema_film_light.set_enabled(sample_picture) or _film_light_receiver != cinema_environment:
		_film_light_receiver = cinema_environment
		cinema_environment.set_film_light(cinema_film_light.colors)
	if not cinema_film_light.enabled: return
	cinema_film_light.detail = _terrace_active() and terrace_environment.pool_reflection
	var screen: Dictionary = cinema_environment._manifest.get("screen", {})
	var fraction := 1.0
	if not screen.is_empty():
		# The picture lights the room in proportion to how much of the screen it fills.
		var area := maxf(float(screen.width) * float(screen.height), 0.01)
		fraction = clampf(video._flat.size.x * video._flat.size.y / area, 0.0, 1.0)
		if _terrace_active(): fraction = terrace_environment.film_share()
	if cinema_film_light.update(delta, video, _cinema_scene_active() and not photo_active, fraction):
		cinema_environment.set_film_light(cinema_film_light.colors)
	if _terrace_active(): terrace_environment.reflect(cinema_film_light.picture)

## The terrace takes either: its screen has the normal video profile, and while that glows
## none of the film's light falls on the walls.
func _scene_uses_reflected_light() -> bool:
	return _cinema_scene_active() and not _terrace_active()

func _sync_screen_styles() -> void:
	if not video or not display: return
	video.set_trim_blocked(photo_active or portrait_screen.active or _scene_uses_reflected_light() \
		or _cottage_picture_active() or _cabin_picture_active() or _scene_screen_pinned())
	if video.black_bars.editing and (not player_menu.visible or player_menu._adjustment != "screen" or screen_edit_lock.locked()):
		video.trim_action("cancel")
	var transparent: bool = display.applied_passthrough and not display.keep_scenery and not display.preview
	if screen_style.video_needs_update():
		var allowed: bool = not photo_active and video.geometry == Geometry.Geometry.FLAT and not portrait_screen.active \
			and not _scene_uses_reflected_light() and not _cottage_picture_active() and not _cabin_picture_active()
		screen_style.sync_video(video, allowed, transparent)
	if recent_menu is LibraryMenu and recent_menu.web_browser:
		screen_style.sync_windows(recent_menu.web_browser.windows, transparent)

## The cinema and beach light their own surfaces. Clear any previous halo,
## extension and floor shadow without changing the saved source profiles.
func _update_passthrough_relight(delta: float) -> void:
	if _scene_uses_reflected_light():
		if passthrough_relight: passthrough_relight.suspend()
		return
	var pc: bool = pc_desktop != null and pc_desktop.active
	var page := _passthrough_relight_page() if not pc else null
	var source := "pc" if pc else "web" if page != null else "video"
	var options: Dictionary = screen_style.lights[source]
	var wanted := screen_style.lit(source)
	var cutout: bool = pc_desktop.screen.matte if pc else recent_menu.web_browser.person_passthrough_active() if page else screen_style.video_cutout(video)
	if cutout or (pc and (not wanted or not pc_desktop.screen.visible or pc_desktop.state == "select")) or (page != null and not wanted):
		if passthrough_relight: passthrough_relight.suspend()
		return
	if not passthrough_relight:
		if not wanted and page == null and not (video and video.trim_available() and video.black_bars.wants_sample()): return
		passthrough_relight = PassthroughRelight.new(); passthrough_relight.name = "PassthroughRelight"; add_child(passthrough_relight)
	var floor_y := xr_origin.global_position.y - XrFloor.offset() if xr_origin else 0.0
	passthrough_relight.set_look(options.ambient_range / 100.0, options.ambient_brightness / 100.0)
	var extend: bool = options.light_style in ["extend","radial"]
	passthrough_relight.set_wrap(options.extension_wrap if extend else options.glow_wrap, _eye())
	passthrough_relight.set_extension(extend, options.extension_range / 100.0, options.extension_brightness / 100.0,
		options.light_style == "radial")
	passthrough_relight.soft_edge = source == "video" and options.light_style == "glow" and screen_style.video.frame == "plain" and bool(settings.get_value("video", "ambient_soft_edge", false))
	passthrough_relight.set_color_mode("follow" if extend else options.light_mode, Color(screen_style.PALETTE[options.light_color]))
	passthrough_relight.gentle = options.gentle
	passthrough_relight.show_floor = options.floor
	passthrough_relight.color_room = options.tint
	# Only the camera picture can be tinted; other backgrounds get the halo and floor shadow.
	passthrough_relight.tint_room = display.applied_passthrough
	passthrough_relight.scene = terrace_environment if _terrace_active() else null
	if pc:
		passthrough_relight.set_enabled(true)
		passthrough_relight.soft_edge = false
		passthrough_relight.update_pc(delta,pc_desktop.screen,not display.preview,floor_y)
		return
	# An open browser window takes over from the video.
	if page != null:
		passthrough_relight.set_enabled(true)
		passthrough_relight.update_browser(delta, page, not display.preview, floor_y)
		return
	passthrough_relight.set_enabled(wanted)
	var flat: bool = video != null and video.geometry == Geometry.Geometry.FLAT
	var active: bool = not display.preview and flat and not photo_active
	var plain_camera: bool = display.applied_passthrough and not display.keep_scenery \
		and not screen_style.active(screen_style.video) and not passthrough_relight.soft_edge
	passthrough_relight.update(delta, video, active, floor_y, plain_camera)

## Which screen the ambient light goes round just now, and whether it is cut out of its picture and has none.
func _glow_source() -> Array:
	if pc_desktop != null and pc_desktop.active: return ["pc", pc_desktop.screen.matte]
	if recent_menu is LibraryMenu and recent_menu.web_browser != null and recent_menu.web_browser.opened: return ["web", recent_menu.web_browser.style_cutout()]
	return ["video", screen_style.video_cutout(video) and video.media.state not in ["closed", "failed"]]

func _ambient_light_on() -> bool:
	var source := _glow_source()
	return screen_style.lit(source[0]) and not source[1] and not _scene_uses_reflected_light()

## For the Scene menu.
func mood_light_state() -> Dictionary:
	var source := _glow_source()
	return {"on": _ambient_light_on(), "cutout": source[1], "pc_open": source[0] == "pc", "pc":screen_style.pc.duplicate(),
		"ambient_soft_edge": bool(settings.get_value("video", "ambient_soft_edge", false)),
		"video": screen_style.video.duplicate(), "web": screen_style.web.duplicate(), "lights": screen_style.lights.duplicate(true),
		"browser_open": recent_menu is LibraryMenu and recent_menu.web_browser != null and recent_menu.web_browser.opened,
		"tint_supported": not passthrough_relight or passthrough_relight.lut_supported}

## The browser window that lights the room: a focus-selected one first, then the nearest.
func _passthrough_relight_page() -> Node:
	if not recent_menu is LibraryMenu: return null
	var browser: RefCounted = recent_menu.web_browser
	if browser == null or not browser.active(): return null
	var best: Node = null
	var best_score := INF
	for window in browser.windows.values():
		if not is_instance_valid(window) or not window.visible or window.surface == null: continue
		var score: float = window.page_layout().pose.origin.distance_to(window.head().origin) - (100.0 if window.is_focused() else 0.0)
		if score < best_score:
			best = window; best_score = score
	return best

func _cinema_curve_max(width: float = -1.0) -> float:
	if _free_picture_active() or _cabin_picture_active(): return video.MAX_CURVE
	if _one_seat_scene(): return 0.
	if _current_hall() == CinemaHalls.VHS: return 0.0
	if width < 0.0: width = video._flat.size.x if video else 32.0
	# Never bend more tightly than the old Full radius, even with a smaller picture.
	return rad_to_deg(minf(maxf(width, 0.0), 32.0) / CinemaPictureResize.MIN_RADIUS)

func _cinema_curve_presets() -> Array:
	if _free_picture_active() or _cabin_picture_active() or _cottage_picture_active(): return video.CURVES
	var width: float = video._flat.size.x if video else 32.0
	var limit := _cinema_curve_max(width)
	return [0.0, minf(rad_to_deg(width / 50.0), limit), minf(rad_to_deg(width / 35.0), limit), limit]

func _cinema_curve(width: float = -1.0) -> float:
	if _free_picture_active(): return _free_screen.arc
	if _one_seat_scene(): return 0.
	if width < 0.0: width = video._flat.size.x if video else 32.0
	var key := _hall_key("cinema_curve_degrees")
	if key == "cinema_curve_degrees" and not settings.has_section_key("appearance", key):
		var legacy := float(settings.get_value("appearance", "cinema_curve", 0.0))
		var radius: float = CINEMA_CURVE_RADII.get(legacy, 0.0)
		settings.set_value("appearance", "cinema_curve_degrees", rad_to_deg(width / radius) if radius > 0.0 else 0.0)
	var value := float(settings.get_value("appearance", key, 0.0))
	return clampf(value, 0.0, _cinema_curve_max(width)) if is_finite(value) else 0.0

var _beach_curve_pending := -1.0
## Degrees of arc across the beach screen, as on the cinema slider.
func _set_beach_curve(value: float) -> void:
	_beach_curve_pending = clampf(value, 0.0, 120.0)
	_apply_beach_curve()

func _apply_beach_curve() -> void:
	if beach_environment and beach_environment.beach.screen_hidden: _beach_curve_pending = -1.
	if _beach_curve_pending < 0.0 or not beach_environment or beach_environment.beach.screen_loading or beach_environment.beach.screen_previewing(): return
	var width: float = beach_environment.beach.screen_layout.half_size.x * 2.0
	var degrees := _beach_curve_pending
	_beach_curve_pending = -1.0
	beach_environment.request_screen({"curve": 1.0 if degrees > .5 else 0.0, "curve_radius": width / deg_to_rad(degrees) if degrees > .5 else 0.0})

func _room_curve(section: String) -> float:
	var value: Variant = settings.get_value(section, "curve_degrees", 0.)
	return clampf(value, 0., video.MAX_CURVE) if (value is float or value is int) and is_finite(value) else 0.

func _set_cinema_curve(value: float, persist: bool = true) -> void:
	if _one_seat_scene() and not _free_picture_active(): return
	if not is_finite(value): return
	if _cabin_picture_active() or _cottage_picture_active():
		var section := "christmas_cabin" if _cabin_picture_active() else _cottage_screen.SECTION
		settings.set_value(section, "curve_degrees", clampf(value, 0., video.MAX_CURVE))
	elif _free_picture_active():
		_free_screen.set_curve(settings, value)
	elif _current_hall() == CinemaHalls.VHS: return
	elif _beach_active():
		_set_beach_curve(value)
		return
	else:
		settings.set_value("appearance", _hall_key("cinema_curve_degrees"), clampf(value, 0.0, _cinema_curve_max()))
	if persist: settings.save(settings_path)
	_sync_cinema_screen()
	video.changed.emit()

func _cinema_picture_size() -> float:
	if _concert_active(): return 1.
	if _terrace_active(): return _free_screen.factor if _free_screen.scene == FreeScreen.TERRACE else terrace_environment.USUAL_SIZE
	var fallback: float = CABIN_DEFAULT_PICTURE if background and background.choice == "christmas_cabin" else 1.0
	var size: Variant = settings.get_value("appearance", _cinema_picture_key(), fallback)
	return clampf(float(size), CINEMA_PICTURE_MIN, 1.0) if (size is float or size is int) and is_finite(float(size)) else fallback

func _cabin_distance_range() -> Vector3:
	return Vector3(3.0, AtticSeat.SEAT.z - _cottage_screen.HOME.origin.z, 0.1)

func _cabin_screen_rotation() -> float:
	var angle: Variant = settings.get_value("christmas_cabin", "rotation", 0.)
	return clampf(angle, -180., 180.) if (angle is float or angle is int) and is_finite(angle) else 0.

func _set_cabin_screen_rotation(angle: float) -> void:
	if not is_finite(angle): return
	# Save with the room on release, independently of the file and the free screen.
	settings.set_value("christmas_cabin", "rotation", angle)
	_sync_cinema_screen()

func _cabin_screen_distance() -> float:
	var limits := _cabin_distance_range()
	var distance: Variant = settings.get_value("appearance", "cabin_screen_distance", limits.y)
	if (distance is float or distance is int) and is_finite(float(distance)):
		return clampf(float(distance), limits.x, limits.y)
	return limits.y

func _set_cabin_screen_distance(distance: float) -> void:
	if not is_finite(distance): return
	var limits := _cabin_distance_range()
	var value := clampf(distance, limits.x, limits.y)
	if is_equal_approx(_cabin_screen_distance(), value): return
	settings.set_value("appearance", "cabin_screen_distance", value)
	_background_save_after = Time.get_ticks_msec() + 350
	_sync_cinema_screen()

func _reset_cabin_screen() -> void:
	if interface_move.capture.has("cabin_distance"): interface_move.cancel()
	_grab.clear()
	settings.set_value("appearance", "cabin_screen_distance", _cabin_distance_range().y)
	settings.set_value("appearance", "cabin_picture_size", CABIN_DEFAULT_PICTURE)
	settings.set_value("christmas_cabin", "rotation", 0.)
	settings.save(settings_path)
	_sync_cinema_screen()

func _change_cabin_screen(key: String, value: Variant) -> void:
	if not background or background.choice != "christmas_cabin" or screen_edit_lock.deny("", key): return
	if key == "cabin_screen_reset":
		_reset_cabin_screen()
	elif value is float or value is int:
		_set_cabin_screen_distance(float(value))

func _cabin_wall_fit(dimensions: Vector2) -> float:
	return minf(CABIN_SCREEN_SIZE.x / maxf(dimensions.x, 0.01), CABIN_SCREEN_SIZE.y / maxf(dimensions.y, 0.01))

## A bent picture occupies the depth from the wall tangent to the two edges.
## The tree is widest between -4.51 and -3.44. Gift and rack limits tighten toward the seat.
static func _cabin_fitted_scale(z: float, base: Vector2, requested: float, arc: float) -> float:
	var clearance := _cabin_screen_clearance(z)
	if arc <= 0.:
		return minf(requested, minf(clearance.x / maxf(base.x, .01), clearance.y / maxf(base.y, .01)))
	var half := deg_to_rad(maxf(arc, .001)) * .5
	var radius := base.x / (2. * half)
	var chord := 2. * radius * sin(half)
	var rise := radius * (1. - cos(half))
	var low := 0.
	var high := requested
	var scale := requested
	for step in 14:
		var edge := z + rise * scale
		var available := _cabin_screen_clearance(edge)
		available.x = minf(clearance.x, available.x)
		if z <= -3.44 and edge >= -4.51: available.x = minf(available.x, 4.70)
		if chord * scale <= available.x and base.y * scale <= available.y:
			if step == 0: return requested
			low = scale
		else: high = scale
		scale = (low + high) * .5
	return low

## Largest clear rectangle at a room-local Z. The tree reaches toward the screen
## on the left, and a placed toy can reach 30 cm above the carpet.
static func _cabin_screen_clearance(z: float) -> Vector2:
	var tree := smoothstep(-4.725, -4.51, z) * (1.0 - smoothstep(-3.44, -3.06, z))
	var carpet := smoothstep(-3.93, -3.70, z)
	# The stocking cabinet projects into the near screen's lower left corner.
	# Its closest edge is 2.296 m off centre at 3 m depth from the left eye.
	var rack_width := 1.48 * (AtticSeat.SEAT.z - z)
	return Vector2(minf(lerpf(CABIN_SCREEN_SIZE.x, 4.70, tree), rack_width), lerpf(CABIN_SCREEN_SIZE.y, 2.80, carpet))

func _cinema_picture_resizable() -> bool:
	if _free_picture_active(): return not _cinema_interaction_owns()
	if _cabin_picture_active(): return not video.browser_screen_owned
	return _cinema_scene_active() and cinema_environment == grand_cinema_environment and _cinema_video_locked() \
		and video != null and video.geometry == Geometry.Geometry.FLAT and not _cinema_interaction_owns() \
		and not video.browser_screen_owned

func _set_cinema_picture_size(value: float) -> void:
	if _concert_active(): return
	if not is_finite(value): return
	if _free_picture_active():
		_change_free_picture(_free_screen.pose.origin, value)
		return
	if _terrace_active(): return
	settings.set_value("appearance", _cinema_picture_key(), clampf(value, CINEMA_PICTURE_MIN, 1.0))
	if _cabin_picture_active(): _background_save_after = Time.get_ticks_msec() + 350
	_sync_cinema_screen()

func _show_cinema_gesture_hint(message: String) -> void:
	if not _cinema_scene_active() or cinema_environment != grand_cinema_environment \
		or photo_active or not video or video.geometry != Geometry.Geometry.FLAT: return
	_cinema_gesture_hint = message
	_cinema_gesture_hint_until = Time.get_ticks_msec() + 2500
	if playback_status_overlay: playback_status_overlay.refresh()

func _cinema_picture_key() -> String:
	if background and background.choice == "christmas_cabin": return "cabin_picture_size"
	return "beach_picture_size" if cinema_environment==beach_environment and beach_environment else _hall_key("cinema_picture_size")

## True while a film is playing or just stopped: the hall dims and the beach turns to night.
## A held seek stick pauses the decoder on each landed frame; the film is still running. The
## decoder reports its resume a moment after the last frame, while the gesture fades out.
func _stick_seek_paused() -> bool:
	return not seek_feedback.phase.is_empty() and video != null and video.get("requested_play") == true and video.media.state == "paused"

## What the scene treats as a playing film: its lights, sounds and locks ignore a stick seek.
func _film_playing() -> bool:
	return video != null and not video.local_uri.is_empty() and (video.media.state == "playing" or _stick_seek_paused())

func _film_dark() -> bool:
	if not video: return false
	var now := Time.get_ticks_msec()
	# Only an open file can be "loading": with nothing open, auto keeps the lights up.
	var opening := not str(video.get("local_uri") if video.get("local_uri") != null else "").is_empty()
	if opening and video.get("requested_play") == true and (_stick_seek_paused() or video.media.state not in ["paused", "ended", "error", "failed", "closed"]):
		_cinema_lights_idle_since = -1
	elif _cinema_lights_idle_since < 0:
		_cinema_lights_idle_since = now
	# Lights come up only once playback has really stopped for a moment.
	return _cinema_lights_idle_since < 0 or now - _cinema_lights_idle_since < CINEMA_LIGHTS_UP_DELAY_MS

func _sync_cinema_lights() -> void:
	if not cinema_environment or not video: return
	if cinema_environment==beach_environment or _concert_active(): return
	var settings_preview: bool=recent_menu and recent_menu.is_visible_in_tree() and recent_menu.section==recent_menu.Section.SETTINGS and recent_menu.tab==recent_menu.BACKGROUND_TAB
	var scene_preview: bool=scenery_menu and scenery_menu.visible and scenery_menu.mode=="global" and scenery_menu.view=="adjust" and scenery_menu.modal.is_empty()
	if _cinema_viewing_preview and not (_cinema_scene_active() and (settings_preview or scene_preview)):
		_cinema_viewing_preview = false
	cinema_environment.set_viewing_brightness(str(settings.get_value("appearance", "cinema_viewing_brightness", "low")), _cinema_viewing_preview)
	# Requested playback keeps the house dark, including while a newly opened file
	# is still loading; otherwise auto would flash the lights up between films.
	var dark := _film_dark()
	cinema_environment.set_lighting(str(settings.get_value("appearance", "cinema_lights", "auto")), dark)

func _room_visible() -> bool:
	return _cinema_scene_active() or _cottage_presented or _cabin_presented or (scene_import != null and scene_import.movable())

## Furniture can hide a nearby menu even when the room has no cinema screen.
## Keep one depth policy across direct room switches, independent of the playback bar's anchor.
func _sync_scene_menu_overlays() -> void:
	var over := _room_visible() or _changing_cinema_screen()
	if not over and _scene_menu_overlays.is_empty(): return
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, ChineseInput.popup]:
		if not is_instance_valid(menu): continue
		var id: int = menu.get_instance_id()
		if over:
			if _scene_menu_overlays.has(id): continue
			_scene_menu_overlays[id] = menu.scene_overlay
			if not menu.scene_overlay: menu.set_scene_overlay(true)
		elif _scene_menu_overlays.has(id):
			var previous: bool = _scene_menu_overlays[id]
			_scene_menu_overlays.erase(id)
			if menu.scene_overlay != previous: menu.set_scene_overlay(previous)

func _sync_cinema_transport(recenter: bool = false) -> void:
	_sync_scene_menu_overlays()
	if not is_instance_valid(video_menu) or not video_menu.is_inside_tree(): return
	# EOF/close restores the hall while retaining the source's VR geometry. Menu
	# placement follows the presented hall, independently of the flat movie screen.
	var fixed: bool = _cinema_scene_active() and not photo_active and video != null
	if not fixed:
		if not _cinema_transport_saved.is_empty():
			var saved := _cinema_transport_saved
			_cinema_transport_saved = {}
			video_menu.set_cinema_world_anchor(false)
			video_menu.ray_max_distance = saved.ray_distance
			video_menu.global_transform = saved.pose
			for key in saved.locks:
				if saved.locks[key] == null:
					if video_menu.has_meta(key): video_menu.remove_meta(key)
				else: video_menu.set_meta(key, saved.locks[key])
			# The saved pose dates from entering the hall. A transport still shown (a VR source
			# chosen from the attached files) faces the viewer instead of reappearing there.
			if video_menu.visible and not video_menu.space_locked(): _place_menu(video_menu, true)
		return
	var entering := _cinema_transport_saved.is_empty()
	var head: Variant = null
	if entering or recenter:
		head = _head_pose()
		# Restoring a saved cinema can finish before XR head tracking is ready.
		# Leave entry pending so the regular frame sync retries with a real pose.
		if not head is Transform3D: return
	if entering:
		_cinema_transport_saved = {"pose": video_menu.global_transform, "ray_distance": video_menu.ray_max_distance,
			"locks": {}}
		for key in ["space_locked", "space_pose", "space_head"]:
			_cinema_transport_saved.locks[key] = video_menu.get_meta(key) if video_menu.has_meta(key) else null
	# Entry translates the ordinary lock into the scene. Only explicitly locked
	# controls keep that world anchor; ordinary opens use _place_menu_at_view.
	if entering or (recenter and not video_menu.space_locked()):
		var locked: bool = video_menu.space_locked()
		if locked: video_menu.set_meta("space_locked", false)
		_place_menu_at_view(video_menu, true)
		if locked:
			video_menu.set_meta("space_locked", true)
			video_menu.set_meta("space_pose", video_menu.global_transform)
			video_menu.set_meta("space_head", head)
	if entering:
		video_menu.ray_max_distance = 5.0
		video_menu.set_cinema_world_anchor(true)
	# Keep the native high-density menu compositor enabled in the auditorium.

func _cinema_desktop_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE and not event.pressed and _cinema_desktop_look:
		_cinema_desktop_look = false; Input.mouse_mode = Input.MOUSE_MODE_VISIBLE; return true
	if not display.preview or not _cinema_interaction_owns() or _active_menu() or not xr_camera: return false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		_cinema_desktop_look = event.pressed
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if event.pressed else Input.MOUSE_MODE_VISIBLE
		return true
	if event is InputEventMouseMotion and _cinema_desktop_look:
		var pivot := xr_camera.global_position
		xr_origin.rotate_y(-event.relative.x * MOUSE_TURN)
		xr_origin.global_position += pivot - xr_camera.global_position
		xr_camera.rotation.x = clampf(xr_camera.rotation.x - event.relative.y * MOUSE_TURN, -1.3, 1.3)
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed: _move_host().suspend(); _show_player_menu()
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		var origin := xr_camera.project_ray_origin(event.position)
		var direction := xr_camera.project_ray_normal(event.position)
		if event.pressed: _move_host().pointer_press("desktop", origin, direction)
		else: _move_host().pointer_release("desktop", origin, direction, not _cinema_input_blocked())
		return true
	return false

## create: build the room now if its resources are in; false only queues it for the next frame.
func _sync_cottage(selected: bool, shown: bool, create := true) -> void:
	_cottage_pending.clear()
	_cottage_presented = selected and shown
	if not selected:
		if cottage:
			cottage.present(false)
			cottage.queue_free()
			cottage = null
			_cottage_mouse = false
			if book: book.set_scene_wand("")
		_cottage_resources.clear()
		return
	if not cottage:
		if not create or not _cottage_resources_loaded():
			_cottage_pending = [selected, shown]
			return
		cottage = load(COTTAGE_SCRIPT).new()
		cottage.name = "MagicCottage"
		cottage.archive.directory = settings_path.get_base_dir().path_join("magic_cottage")
		cottage.film_library_requested.connect(_open_cottage_films)
		cottage.pulse.connect(_cottage_pulse)
		cottage.style_refused.connect(func() -> void: room_scene_denied())
		cottage.wand_style = _attic_wand()
		cottage.style_locked = room_scene_locked
		cottage.style = _attic_style()
		cottage.scene_settings = settings
		cottage.high_quality = not low_end_gpu
		cottage.set_seat_lift(_attic_lift(), true)
		cottage.style_changed.connect(func(style: String):
			settings.set_value("magic_cottage", "style", style); settings.save(settings_path))
		add_child(cottage)
		# The live room owns its meshes and picking data now. In a restored
		# skin, don't retain the discarded observatory's packed materials.
		_cottage_resources.clear()
		cottage.warm_entry()
	if shown and not cottage.aligned: _try_align_cottage(_head_pose())
	cottage.present(shown and cottage.aligned)
	cottage.set_brightness(background.brightness)

func _cottage_resources_loaded() -> bool:
	if _cottage_resources.size() == COTTAGE_RESOURCES.size(): return true
	var waiting := false
	for path in COTTAGE_RESOURCES:
		match ResourceLoader.load_threaded_get_status(path):
			ResourceLoader.THREAD_LOAD_IN_PROGRESS: waiting = true
			ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				if not ResourceLoader.has_cached(path) and ResourceLoader.load_threaded_request(path) == OK: waiting = true
	if waiting: return false
	# Loaded, cached or failed: the room's own load() reports any real failure.
	_cottage_resources.clear()
	for path in COTTAGE_RESOURCES:
		var item: Resource = ResourceLoader.load_threaded_get(path) if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_LOADED else null
		if item: _cottage_resources.append(item)
	if _cottage_resources.size() != COTTAGE_RESOURCES.size(): _cottage_resources.resize(COTTAGE_RESOURCES.size())
	return true

func _open_cottage_films() -> void:
	_show_full_library()
	if recent_menu is LibraryMenu and recent_menu.section in [LibraryMenu.Section.WEB, LibraryMenu.Section.SETTINGS]:
		recent_menu._activate(LibraryMenu.NAV_BASE + LibraryMenu.Section.RECENT)

## The attic's last style: "" is the attic itself, otherwise one of its skins.
func _attic_style() -> String:
	return str(settings.get_value("magic_cottage", "style", ""))

## How high the attic's seat floats, in metres; the same in every style.
func _attic_lift() -> float:
	return clampf(float(settings.get_value("magic_cottage", "seat_lift", 0.)), 0., AtticSeat.LIFT_MAX)

## The attic's wand; a book read in the attic uses it too, so the wand stays put when a book is opened.
func _attic_wand() -> String:
	return BookWand.valid_style(str(settings.get_value("appearance", "attic_wand", BookWand.DEFAULT_STYLE)))

func _try_align_cottage(pose: Variant) -> void:
	if not _seat_entry_ready(pose): return
	_seat_forward_cm = 0
	cottage.align_to(pose, 0., SeatPlacement.offset(_seat_posture))
	cottage.present(true)
	_sync_room_tilt()
	_log_attic_screen("align")
	_refresh_session_controls()

func _tick_cottage(delta: float) -> void:
	var pose: Variant = _head_pose()
	if _cottage_presented and not cottage.aligned: _try_align_cottage(pose)
	if book: book.set_scene_wand(_attic_wand() if cottage.visible else "")
	var has_picture := cottage.visible and _cottage_picture_active()
	if cottage.visible: cottage.set_film(has_picture)
	cottage.ambient_enabled = cottage.visible and cottage.vista != null and not has_picture and _ambient_audio_free()
	cottage.tick(delta,preload("res://scripts/session_usage.gd").milliseconds(),pose)
	if not cottage.visible: return
	# Same rule as the cinema: a seek passes through buffering and paused, so the lights wait
	# for a real stop instead of rising and falling with every jump.
	var watching := has_picture and _film_dark()
	cottage.fade_lights(_cottage_screen.limits.play_dim if watching else 1., delta)
	if cottage.vista and has_picture:
		cottage.vista.update_screen(delta,video,watching,cottage.film_pose,cottage.film_size,modern_gpu)
	if doodle and doodle.active: return
	for hand in ControllerBindings.HANDS:
		var ray: Variant = _ray(hand)
		if hand=="right_hand" and _cottage_mouse and xr_camera:
			var p := get_viewport().get_mouse_position()
			ray = [xr_camera.project_ray_origin(p),xr_camera.project_ray_normal(p)]
		if hand_lock.blocked(hand) or _beach_scene_blocked(ray) or (book and book.active):
			cottage.cancel(hand)
		else: cottage.aim(hand,ray,delta,bool(_head_rays.get(hand,false)))

func _cottage_press(hand: String) -> bool:
	if not cottage or not cottage.visible or hand_lock.blocked(hand): return false
	var ray: Variant = _ray(hand)
	return not _beach_scene_blocked(ray) and not (book and book.active) and cottage.press(hand,ray)

func _cottage_release(hand: String) -> bool:
	if not cottage or not cottage.owners.has(hand): return false
	var ray: Variant = _ray(hand)
	cottage.release(hand,null if _beach_scene_blocked(ray) else ray)
	_controller_consumed.erase(hand+"/trigger_click")
	_vr_release_guard.erase(hand)
	return true

func _cottage_desktop_input(event: InputEvent) -> bool:
	if not display.preview or not cottage or not cottage.visible or not xr_camera: return false
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT: return false
	var ray := [xr_camera.project_ray_origin(event.position),xr_camera.project_ray_normal(event.position)]
	if not event.pressed and _cottage_mouse:
		_cottage_mouse=false
		return cottage.release("right_hand",null if _beach_scene_blocked(ray) else ray)
	if event.pressed and not _beach_scene_blocked(ray):
		_cottage_mouse=cottage.press("right_hand",ray)
		return _cottage_mouse
	return false

func _active_background() -> Node:
	if model_viewer and model_viewer.active and model_background: return model_background
	return background

func _update_background() -> void:
	if not background or not display.environment or _background_updating: return
	# Closing the video can signal one last change after the beach has released its sky.
	if _beach_active() and not beach_environment.beach.is_inside_tree(): return
	if _concert_active() and not concert_environment.is_inside_tree(): return
	_background_updating = true
	portrait_screen.prepare(self)
	var scenery := _active_background()
	var covering: bool = (model_viewer != null and model_viewer.active) or (puzzle_game != null and puzzle_game.active)
	var immersive := false
	var alpha := false
	if puzzle_game and puzzle_game.active and puzzle_game.session!=null:
		immersive=puzzle_game.session.spherical
	elif photo_active and photo:
		immersive = photo.immersive_viewing()
		alpha = photo.portrait_session_active()
	elif video:
		var active: bool = video.has_active_presentation()
		# A packed mask only exists once a frame shows it (alpha_enabled). Counting the file's
		# packed marker while a slow stream (PTMediaServer live) opens left bare passthrough
		# with no video for seconds before playback.
		alpha = active and (video.alpha_requested or video.alpha_enabled or video.chroma_active())
		immersive = active and video.geometry != Geometry.Geometry.FLAT
	if recent_menu and recent_menu.web_browser.person_passthrough_active(): alpha = true
	if pc_desktop and pc_desktop.person_passthrough_active(): alpha = true
	# Alpha chooses between the saved scenery and the camera without changing either
	# the saved background or the temporary camera request restored after Alpha ends.
	var keep_background := _alpha_keep_background()
	# Keep the original camera/scenery policy intact unless retention is active.
	var wants_passthrough: bool = alpha or temporary_passthrough or scenery.choice == "passthrough"
	var hide_scenery: bool = immersive
	if alpha and keep_background:
		wants_passthrough = scenery.choice == "passthrough"
		hide_scenery = false
	if video: video.alpha_over_scenery = keep_background and scenery.choice != "passthrough"
	# Background updates can come while the app is still adding its own children (a setting restored
	# at startup), where add_child fails: the room is built on the next frame instead.
	var show_room: bool = not hide_scenery and not wants_passthrough and not covering
	# Give back the level rig before a built-in room can capture its origin.
	var show_import: bool = scenery.choice == "dark" and show_room
	if scene_import and not show_import: scene_import.present(false)
	if not show_room or background.choice not in ["magic_cottage", "christmas_cabin"] \
			or (background.choice == "magic_cottage" and not _cottage_presented) \
			or (background.choice == "christmas_cabin" and not _cabin_presented):
		_room_seat.reset()
	_sync_cottage(background.choice == "magic_cottage", show_room, false)
	_cabin_presented = background.choice == "christmas_cabin" and show_room
	if christmas_cabin:
		christmas_cabin.visible = _cabin_presented and _cabin_aligned
		if not _cabin_presented and _cabin_gifts: _cabin_gifts.cancel()
		if background.choice != "christmas_cabin":
			_cabin_gifts = null
			_cabin_winter_picture = null
			_cabin_gift_mouse = false
			_cabin_gift_menu = null
			christmas_cabin.queue_free()
			christmas_cabin = null
			_cabin_aligned = false
	# Restore level tracking before a cinema or an imported room takes it over.
	_sync_room_tilt()
	if cinema_environment:
		var wanted := environment_for_background(background.choice)
		if not wanted: wanted = grand_cinema_environment
		if wanted and wanted!=cinema_environment:
			# Restore the old rig/screen before the next scene captures its origin.
			_suspend_cinema_move_stick()
			cinema_environment.select(false)
			_sync_cinema_screen()
			cinema_environment.set_presented(false)
			cinema_environment=wanted
		cinema_environment.select(background.choice in ["cinema", "private_beach", "galaxy_concert", "aegean_terrace"])
		cinema_environment.set_presented(show_room)
		_sync_cinema_screen()
	# Both scenery paths use the same sky. Do not spend a cube-map pass on a
	# fixed, distant reflection in the stadium. Restore even on temporary hides.
	if not _concert_active() and not _concert_light_saved.is_empty():
		for key in _concert_light_saved: display.environment.set(key,_concert_light_saved[key])
		_concert_light_saved.clear()
	if not _beach_active() and not _beach_ambient_saved.is_empty():
		for key in _beach_ambient_saved: display.environment.set(key, _beach_ambient_saved[key])
		_beach_ambient_saved.clear()
	if _concert_active():
		if _concert_light_saved.is_empty():
			_apply_cheering()
			for key in ["ambient_light_source", "ambient_light_color", "ambient_light_energy", "reflected_light_source"]:
				_concert_light_saved[key]=display.environment.get(key)
		var sky_host: Node3D = concert_environment.cosmos()
		display.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
		display.environment.ambient_light_color=Color("636e91")
		display.environment.ambient_light_energy=.46
		display.environment.reflected_light_source=Environment.REFLECTION_SOURCE_DISABLED
		display.set_scenery(sky_host.sky,0.,sky_host.backdrop_material)
	elif _beach_active():
		var host: Node3D = beach_environment.beach
		if _beach_ambient_saved.is_empty():
			for key in ["ambient_light_source", "ambient_light_color", "ambient_light_energy"]:
				_beach_ambient_saved[key]=display.environment.get(key)
		for key in _beach_ambient_saved: display.environment.set(key, host.background_environment.get(key))
		display.set_scenery(host.background_environment.sky, 0.0, host.backdrop_material)
	else:
		# A missing sky can also mean a panorama is loading or the scene is hidden.
		var plain_color := Color.BLACK if scenery.choice == "dark" else DisplayController.FALLBACK_COLOR
		display.set_scenery(null if hide_scenery or wants_passthrough else scenery.ready_sky(), scenery.yaw, null, plain_color)
	# An imported scene shows over the plain dark background, under the same rules as scenery.
	if scene_import and show_import and scene_import.present(true):
		if scene_import.sky(): display.set_scenery(scene_import.sky(), 0.0, scene_import.backdrop())
		# A scene without a sky takes the panorama its viewer chose for it.
		elif scene_import.panorama(): display.set_scenery(scene_import.panorama(), 0.0)
	_sync_scene_menu_overlays()
	if scene_decor:
		scene_decor.present(hide_scenery or covering, wants_passthrough)
		if photo_active and scene_decor.decorating: scene_decor.set_decorating(false)
	# Window passthrough runs the camera beneath everything but keeps the scenery; only its hole shows the room.
	var window_on: bool = passthrough_window.on()
	display.set_keep_scenery(window_on and not wants_passthrough)
	var passthrough: bool = (wants_passthrough or window_on) and display.supports_passthrough()
	if display.applied_passthrough != passthrough or display.requested_passthrough != passthrough:
		display.set_passthrough(passthrough)
	portrait_screen.finish(self)
	# A VR cutout lies on the 50 m sphere, behind every wall of a room; only the flat
	# portrait has a real place among the scene's surfaces.
	var scene_shown: bool = _cinema_scene_active() or (_room_visible() \
		and video != null and video.geometry != Geometry.Geometry.FLAT)
	if video: video.set_cinema_alpha_overlay(alpha and keep_background and scene_shown and not photo_active)
	if photo:
		photo.transparent_background = display.applied_passthrough and not display.keep_scenery and not display.preview
		photo.set_scene_overlay(photo_active and immersive and alpha and keep_background and _room_visible())
	if video:
		# A native Surface mask cannot recover scenery erased from the projection.
		# Mixed image/video windows are independently excluded by direct_compatible().
		video.pip.compositor.surface_background = display.applied_passthrough and not display.keep_scenery and not display.preview \
			and not photo_active and not _cinema_scene_active() and not (puzzle_game and puzzle_game.active)
	if pc_desktop and pc_desktop.active: pc_desktop.sync_scene()
	_place_sound("" if immersive else str(scenery.choice))
	_refresh_session_controls()
	_background_updating = false

var sound_stage := SoundStage.new()
var sound_ears := SoundEars.new()
var _sound_choice := ""

## The scene whose speakers "Match the scene" plays from. A camera view opened for a moment does not change it.
func _place_sound(choice: String) -> void:
	var hall := grand_cinema_environment
	var place := SceneSound.scene(choice, hall.hall_id if hall else CinemaHalls.GRAND, hall.seat_eye() if hall else Vector3.INF)
	if choice == "dark" and scene_import: place = scene_import.sound.place # Empty on the plain dark background.
	_sound_choice = choice
	if video and video.get("film_sound") != null: video.film_sound.scene = place
	if background_audio: background_audio.set_scene(place)

## Ears are compared in silence. Afterwards a film that was playing goes on, with the ears just chosen.
var _ears_over := 0
var _ears_quiet := false
func _quiet_for_ears(quiet: bool) -> void:
	_ears_quiet = quiet
	if background_audio: background_audio.set_hushed(quiet)
	if quiet:
		_ears_over = video.media.session_id if video.requested_play and video.media.state not in ["ended", "failed", "closed"] else 0
		if _ears_over: video.pause_playback()
	elif _ears_over:
		if video.media.session_id == _ears_over and not video.requested_play: video.toggle_play()
		_ears_over = 0

func scene_sound_wanted() -> bool:
	return (video != null and SoundField.SCENE in [video.film_sound.preference, video.film_sound.choice]) \
		or (background_audio != null and background_audio.sound_field == SoundField.SCENE)

## In every frame, whatever menu or tool is open over the film. Without a tracked head the last direction stays.
func _turn_sound() -> void:
	var film: bool = video != null and video.get("film_sound") != null and video.film_sound.placed(video.media.session_id)
	var music: bool = background_audio != null and background_audio.placed()
	if not film and not music: return
	sound_ears.send(video.platform if film else background_audio.importer.platform)
	var head: Variant = _head_pose()
	if head == null: return
	if film:
		var picture: Transform3D = video.subtitle_transform()
		sound_stage.turn(video.platform, false, SoundStage.facing(head.origin, picture, video.film_sound.in_scene()) \
			if video.geometry == Geometry.Geometry.FLAT else picture.basis.orthonormalized(), head.basis)
	if music: sound_stage.turn(background_audio.importer.platform, true, _music_ahead().orthonormalized(), head.basis)

## The attic and the cabin turn around the viewer, in the other scenes the viewer is moved. Without a scene
## songs keep to the headset's own front.
func _music_ahead() -> Basis:
	var room: Node3D = {"magic_cottage": cottage, "christmas_cabin": christmas_cabin}.get(_sound_choice)
	if room: return room.global_basis
	if background_audio.scene.is_empty() and xr_origin: return xr_origin.global_basis
	if _sound_choice == "dark" and scene_import: return scene_import.front()
	return Basis(Vector3.UP, deg_to_rad(-SceneSound.front(background_audio.scene))) # From a side seat the screen is not straight on.

func _connect_session_controls(menu: Node3D) -> void:
	if menu == recent_menu:
		recent_menu.server_browser.backdrop.mode = str(settings.get_value("ui", "library_backdrop", "slideshow"))
		recent_menu.server_browser.artwork.auto_covers = bool(settings.get_value("media_server", "autoplay_animated_covers", false))
	if menu.has_method("set_bar_transparency"):
		menu.set_bar_transparency(float(settings.get_value("ui", "bar_transparency", 14.0)))
	menu.layout_head_provider = _head_pose
	menu.scenery_requested.connect(func(): _open_scenery(menu))
	menu.session_controls_provider = func():
		var state:=_session_controls_state()
		if doodle and doodle.active and (menu == music_menu or menu == recent_menu):
			# The playlist and file picker return to the wrist. A scene change
			# or movement shortcut would dismiss them without that handoff.
			state.merge({"scenery_enabled": false, "cinema_visible": false, "cinema_seats": false,
				"scene_move": "", "seat_posture": "", "cinema_tilt": null, "attic_settings": false}, true)
			return state
		if scenery and scenery.show_builtin_notice(menu): state["new_scenery"] = true
		if menu == recent_menu and (recent_menu.image_picker_mode or recent_menu.audio_import_mode or recent_menu.subtitle_picker_mode or recent_menu.voice_picker_mode):
			state["scenery_enabled"] = false
			state["cinema_seats"] = false
		if menu == scenery_menu and (scenery_menu.view == "seats" or not scenery_menu.modal.is_empty()):
			state["cinema_seats"] = false
		return state
	menu.session_control_requested.connect(_on_session_control)
	menu.cinema_tilt_requested.connect(_set_cinema_view_tilt)
	menu.app_action_requested.connect(_on_app_action.bind(menu))
	menu.app_action_feedback.connect(_on_whisper_haptic)
	menu.placement_changed.connect(_on_menu_placement_changed.bind(menu))

func _on_menu_placement_changed(menu: Node3D) -> void:
	var head: Variant = _head_pose()
	if head != null: view_follow.capture(_menu_key(menu), head, menu.global_transform)

func _person_passthrough() -> bool:
	if pc_desktop and pc_desktop.person_passthrough_active(): return true
	if recent_menu and recent_menu.web_browser.person_passthrough_active(): return true
	if puzzle_game and puzzle_game.active and puzzle_game.session!=null: return false
	if photo_active and photo: return photo.portrait_session_active()
	return not photo_active and video != null and video.has_active_presentation() and (video.alpha_wanted() or video.alpha_enabled or video.chroma_active())

func _can_choose_cinema_seat() -> bool:
	return _cinema_scene_active() and cinema_environment == grand_cinema_environment and not _vr_passthrough_active()

func _current_hall() -> String:
	return grand_cinema_environment.hall_id if grand_cinema_environment and cinema_environment == grand_cinema_environment else CinemaHalls.GRAND

func _hall_key(key: String) -> String:
	return CinemaHalls.key(_current_hall(), key)

func _switch_cinema_hall(id: String, seat: String) -> bool:
	if not _can_choose_cinema_seat() or room_scene_locked or room_scene_changing or _switching_hall: return false
	if not CinemaHalls.allowed(settings, id) or id == _current_hall(): return false
	if not grand_cinema_environment.switch_hall(id, seat): return false
	_switching_hall = true
	shader_warmup.changing_hall(true)
	_suspend_cinema_move_stick()
	interface_move.cancel()
	_grab.clear()
	stick_controls.suspend()
	return true

func _set_cinema_decor(index: int) -> void:
	if not _can_choose_cinema_seat() or _current_hall() != CinemaHalls.VHS or index not in [0,1,2]: return
	if room_scene_locked or room_scene_changing: return
	grand_cinema_environment.set_wall_art(index)
	settings.set_value("appearance", CinemaHalls.ART, index)
	settings.save(settings_path)

func _after_cinema_seating() -> void:
	_suspend_cinema_move_stick(); interface_move.cancel(); _grab.clear(); stick_controls.suspend()
	_sync_cinema_screen(); _reposition_cinema_menus()

func _seated_in_scene() -> bool:
	if photo_active: return false
	return _attic_settings_shortcut() or (_cinema_scene_active() and cinema_environment.has_seat())

func _view_tilt_host() -> Object:
	if photo_active or _vr_passthrough_active(): return null
	if scene_import and scene_import.can_tilt(): return scene_import
	if _seated_room(): return _room_seat
	if _one_seat_scene() and cinema_environment.has_seat(): return cinema_environment
	if grand_cinema_environment and _can_choose_cinema_seat() and grand_cinema_environment.has_seat():
		return grand_cinema_environment
	return null

func _set_cinema_view_tilt(degrees: int) -> void:
	var host := _view_tilt_host()
	if not host or not _input_focused() or _head_pose() == null: return
	_tilting_view = true
	host.set_view_tilt(degrees)
	_tilting_view = false
	_refresh_session_controls()

## Rooms are moved to the viewer, so only the tilt moves the tracking frame in them. They also level
## and restore the view on movement and visibility changes.
func _on_room_view_relocated(previous: Transform3D, current: Transform3D) -> void:
	_tilting_view = true
	_on_cinema_view_relocated(previous, current)
	_tilting_view = false

## The viewer may be looking down at the button. Re-anchor position only,
## without turning the room or restoring screen and menu defaults.
func _choose_seat_posture(action: String) -> void:
	if not _seated_in_scene() or not _input_focused(): return
	var head: Variant = _head_pose()
	if head == null: return
	var posture := _seat_posture if action == "recenter" else action
	if not posture in SeatPlacement.POSTURES: return
	if posture != _seat_posture:
		_seat_posture = posture
		settings.set_value("appearance", "seat_posture", posture)
		settings.save(settings_path)
		for host in [grand_cinema_environment, beach_environment, concert_environment, terrace_environment]:
			if host: host.seat_posture = posture
	if _cinema_scene_active():
		cinema_environment.apply_seat_posture(posture, false)
		_after_cinema_seating()
	else:
		_seat_forward_cm = 0
		if cottage:
			cottage.align_to(Transform3D(cottage.global_basis, head.origin), 0., SeatPlacement.offset(_seat_posture))
			_log_attic_screen("seat")
		else:
			_align_christmas_cabin(Transform3D(christmas_cabin.global_basis, head.origin))
		_sync_cinema_screen()
	_refresh_session_controls()

func _session_controls_state() -> Dictionary:
	var tilt_host := _view_tilt_host()
	var cinema_visible := _cinema_scene_active() and not photo_active and not _one_seat_scene()
	return {"follow": view_follow.enabled, "follow_enabled": (not _cinema_scene_active() and not _cabin_picture_active()) or photo_active,
		"eye_switch": gaze_pinch.quick_switch and not (doodle and doodle.active), "eye_pointing": gaze_pinch.active(),
		"passthrough_visible": _active_background() != null and (_active_background().choice != "passthrough" or _vr_video_present()),
		"passthrough_supported": display.supports_passthrough(), "wrong_package": display.on_wrong_package(),
		"passthrough": passthrough_window.on() or (_vr_passthrough_active() if _vr_video_present() and not _person_passthrough() else display.applied_passthrough and not display.keep_scenery),
		"alpha": _person_passthrough(),
		"passthrough_mode": _passthrough_mode(), "passthrough_window": passthrough_window.on(),
		"passthrough_redraw": _window_passthrough_possible(),
		"cinema_visible": cinema_visible, "cinema_moving": _cinema_interaction_owns(),
		"cinema_seats": cinema_visible and cinema_environment == grand_cinema_environment,
		"cinema_seat_return": _cinema_seat_return(),
		"cinema_return_icon": beach_environment.return_icon() if _beach_active() else "seated",
		"cinema_return_tip": "Back to viewing spot" if _beach_active() else "Return to seat",
		"decorating": scene_decor != null and scene_decor.decorating,
		"scene_gaussian": scene_import != null and scene_import.is_gaussian(),
		"scene_can_walk": scene_import == null or scene_import.can_walk(),
		"scene_move": scene_import.stance() if scene_import != null and scene_import.movable() and not photo_active else "",
		"seat_posture": _seat_posture if _seated_in_scene() else "",
		"cinema_tilt": tilt_host.view_tilt_degrees if tilt_host else null,
		"attic_settings": _attic_settings_shortcut() or (_one_seat_scene() and not photo_active),
		"terrace_visible": _terrace_active() and not photo_active,
		"cinema_light_tip": _beach_time_tip() if _beach_active() else _terrace_time_tip() if _terrace_active() else _cinema_light_tip(),
		"cinema_lights": {"auto": "auto", "day": "on", "night": "off"}[_beach_time_mode()] if _beach_active() \
			else {"auto": "auto", "dusk": "on", "night": "off"}[_terrace_options().time] if _terrace_active() \
			else str(settings.get_value("appearance", "cinema_lights", "auto"))}

## Both seated rooms keep their settings one press away next to the scene picker.
func _attic_settings_shortcut() -> bool:
	return not photo_active and _seated_room() != null

func _beach_time_tip() -> String:
	return {"auto": "Auto: night while a film plays, day when it stops", "day": "Day", "night": "Night"}[_beach_time_mode()]

func _terrace_time_tip() -> String:
	return {"auto": "Auto: night falls while a film plays, dusk when it stops", "dusk": "Dusk", "night": "Nightfall"}[_terrace_options().time]

func _cinema_light_tip() -> String:
	return {"auto":"Auto lights: off while a film plays, on when it stops", "on":"Lights on", "off":"Lights off"}.get(str(settings.get_value("appearance", "cinema_lights", "auto")), "Auto lights: off while a film plays, on when it stops")

func _refresh_session_controls() -> void:
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, model_viewer_bar, pc_desktop]:
		if menu and menu.visible: menu.refresh_session_controls()
	if recent_menu:
		for window in recent_menu.web_browser.windows.values():
			if window.visible: window.effect_controls.refresh_session_controls()

func _on_session_control(operation: String) -> void:
	if _vr_passthrough_active(): return
	if operation in ["cinema_seats", "scene_settings", "scene_entry"]: _late.need("scenes")
	if operation == "toggle_eye_pointing":
		if gaze_pinch.quick_switch: _switch_gaze_pinch(not gaze_pinch.active(), false)
		return
	if operation == "cinema_seats":
		if not _can_choose_cinema_seat() or not scenery: return
		var direct: bool = not scenery_menu.visible
		if direct: scenery.open()
		if scenery_menu.visible:
			scenery_menu.show_seats(CinemaHalls.seating_plan(cinema_environment, settings, room_scene_locked or room_scene_changing), direct)
		return
	if operation == "cinema_lights_cycle":
		if not _cinema_scene_active() or _concert_active() or photo_active: return
		if _terrace_active():
			var hours := TerraceOptions.TIMES
			_on_setting_changed("terrace_time", hours[(hours.find(_terrace_options().time) + 1) % hours.size()])
			_refresh_session_controls(); return
		if _beach_active():
			var cycle := ["auto", "day", "night"]
			_on_setting_changed("beach_time_mode", cycle[(cycle.find(_beach_time_mode()) + 1) % cycle.size()])
			_refresh_session_controls(); return
		var modes := ["auto", "on", "off"]
		var current := modes.find(str(settings.get_value("appearance", "cinema_lights", "auto")))
		_on_setting_changed("cinema_lights", modes[(current + 1) % modes.size()])
		_refresh_session_controls(); return
	if operation.begins_with("seat_"):
		_choose_seat_posture(operation.trim_prefix("seat_"))
		return
	if operation == "decor_exit":
		if scene_decor: scene_decor.back()
		if playback_status_overlay: playback_status_overlay.refresh()
		_refresh_session_controls(); return
	if operation == "scene_settings" and (_attic_settings_shortcut() or (_one_seat_scene() and not photo_active)):
		if scenery and not scenery_menu.visible: scenery.open()
		if scenery_menu.visible: scenery_menu.show_adjust()
		return
	if operation.begins_with("scene_"):
		if scene_import == null or not scene_import.movable() or photo_active: return
		if operation == "scene_entry":
			# The scene menu owns the confirmation; it opens over whichever menu the row was on.
			if scenery and not scenery_menu.visible: scenery.open()
			if scenery_menu.visible: scenery_menu.ask_entry()
			return
		if operation == "scene_settings":
			if scenery and not scenery_menu.visible: scenery.open()
			if scenery_menu.visible: scenery_menu.show_adjust()
			return
		# Standing, sitting or lying stops where the viewer is; walking and flying hand the sticks to movement.
		scene_import.set_stance(operation.trim_prefix("scene_"))
		_cinema_request_interaction(scene_import.interaction)
		# Moving sends the controls away; say how the way of moving just chosen works.
		if playback_status_overlay: playback_status_overlay.refresh()
		_refresh_session_controls(); return
	if operation == "cinema_move_toggle":
		if not _cinema_scene_active() or photo_active: return
		# Walking the auditorium, the same button sits the viewer back down in their seat.
		if _cinema_seat_return() and cinema_environment.return_to_seat():
			_after_cinema_seating()
			if scenery_menu and scenery_menu.visible and scenery_menu.view == "seats": scenery_menu.dismiss()
		else:
			_cinema_request_interaction("watch" if _cinema_interaction_owns() else "move")
		_refresh_session_controls(); return
	if operation == "follow" and (_cinema_scene_active() or _cabin_picture_active()) and not photo_active: return
	if operation == "follow" and screen_edit_lock.locked() and video.cinema.active(video):
		screen_edit_lock.deny("", "screen_cinema"); return
	_menu_touched_ms = Time.get_ticks_msec()
	if operation in ["passthrough_mode_full", "passthrough_mode_window"]:
		# Choosing a mode only decides what the passthrough button does next.
		settings.set_value("passthrough", "mode", "window" if operation == "passthrough_mode_window" else "full")
		settings.save(settings_path)
	elif operation == "passthrough_redraw":
		if _window_passthrough_possible(): _begin_window_passthrough(true)
	elif operation == "temporary_passthrough" and passthrough_window.on():
		_end_window_passthrough()
	elif operation == "temporary_passthrough" and _passthrough_mode() == "window" and not temporary_passthrough \
			and _window_passthrough_possible():
		_begin_window_passthrough(false)
	elif operation == "temporary_passthrough":
		if _vr_video_present() and not _person_passthrough():
			_enter_vr_passthrough(); return
		if _person_passthrough() or not _active_background() or _active_background().choice == "passthrough" or not display.supports_passthrough(): return
		var previous := temporary_passthrough
		temporary_passthrough = not previous
		_update_background()
		if temporary_passthrough and not display.applied_passthrough:
			temporary_passthrough = previous
			_update_background()
	elif operation == "follow":
		_update_view_follow()
		var was_following: bool = view_follow.enabled
		view_follow.set_enabled(not view_follow.enabled)
		if view_follow.enabled and not photo_active and video and video.cinema.active(video): _set_cinema_mode(false)
		interface_move.cancel()
		_grab.clear()
		photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel(); stick_controls.suspend()
		var head: Variant = _head_pose()
		if head != null:
			for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu, model_viewer_bar, pc_desktop]:
				if menu == recent_menu and _library_is_attached(): continue
				if not menu: continue
				if menu == pc_desktop and pc_desktop.state == "select": continue
				if menu.space_locked(): continue
				var world: Variant = menu.global_transform if menu.visible else interface_move.placement(_menu_key(menu), InterfaceMove.menu_head(head, was_following))
				if world == null: continue
				if not view_follow.enabled: world.basis = InterfaceMove.level_menu(world.basis)
				if menu.visible:
					menu.global_transform = world
					menu.set_layout_viewer(head, view_follow.enabled, false)
				interface_move.placements[_menu_key(menu)] = InterfaceMove.menu_head(head, view_follow.enabled).affine_inverse() * world
				if menu.visible: view_follow.capture(_menu_key(menu), head, world)
		if not view_follow.enabled and recent_menu is LibraryMenu and recent_menu.playback_controls_pose is Transform3D:
			recent_menu.playback_controls_pose.basis = InterfaceMove.level_menu(recent_menu.playback_controls_pose.basis)
		if view_follow.enabled and head != null:
			var surface := _viewer()
			if _flat_followable(surface) and not surface.local_uri.is_empty():
				var local: Vector3 = head.affine_inverse() * (surface.global_transform * surface.flat_pose).origin
				if local.z < -0.1 and absf(local.x / local.z) < 1.0 and absf(local.y / local.z) < 0.9:
					_capture_follow_screen(surface, head)
				else:
					_place_screen(true)
		_update_floating_windows(head)
		Log.record("view_follow_changed", {"enabled": view_follow.enabled})
	_refresh_session_controls()

func _vr_video_present() -> bool:
	return not photo_active and video != null and video.geometry != Geometry.Geometry.FLAT and video.has_active_presentation()

func _passthrough_mode() -> String:
	return "window" if str(settings.get_value("passthrough", "mode", "full")) == "window" else "full"

## Window passthrough needs a playing video to draw on; elsewhere the button stays full passthrough.
func _window_passthrough_possible() -> bool:
	return _window_target() != null

## What the window is drawn on: the playing video, or, anywhere else the button shows (library,
## scene menu, browser, photos, puzzles), a sphere round the viewer.
func _window_target() -> Node3D:
	if not display.supports_passthrough() or _person_passthrough() or _vr_passthrough_active(): return null
	if not photo_active and not (puzzle_game and puzzle_game.active) and video != null \
		and video.has_active_presentation() and video.panel != null: return video
	if not is_instance_valid(_window_view):
		_window_view = PassthroughWindow.FreeView.new()
		add_child(_window_view)
	return _window_view

func _load_passthrough_windows() -> void:
	for kind in ["plane", "sphere", "free"]:
		if not settings.has_section_key("passthrough", "window_" + kind): continue
		var known: Variant = settings.get_value("passthrough", "window_" + kind)
		if known is Rect2 and known.has_area(): passthrough_window.saved[kind] = known

func _begin_window_passthrough(redraw: bool) -> void:
	var target := _window_target()
	if target == null: return
	if target == _window_view:
		var head: Variant = _head_pose()
		if head is Transform3D: _window_view.place(head)
	passthrough_window.begin(target, redraw)
	if passthrough_window.drawing():
		for hand in ControllerBindings.HANDS: _cancel_pointer(hand)
		interface_move.cancel(); _grab.clear(); _video_control_tap.clear()
		stick_controls.suspend(); immersive_sticks.suspend()
	# Over a video the whole view is the canvas and its menus step aside; elsewhere the menus stay
	# (the window is drawn round them, and the browser keeps its page).
	if passthrough_window.drawing() and target == video:
		for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
			if menu: menu.dismiss()
	Log.record("passthrough_window", {"stage": passthrough_window.stage, "kind": passthrough_window.kind, "redraw": redraw})
	_update_background()

func _end_window_passthrough() -> void:
	if not passthrough_window.on(): return
	passthrough_window.end()
	Log.record("passthrough_window", {"stage": "off"})
	_update_background()

func _finish_window_draw(hand: String) -> void:
	if not passthrough_window.release(hand, _head_pose()): return
	settings.set_value("passthrough", "window_" + passthrough_window.kind, passthrough_window.rect)
	settings.save(settings_path)
	Log.record("passthrough_window", {"stage": "shown", "kind": passthrough_window.kind,
		"rect": [passthrough_window.rect.position.x, passthrough_window.rect.position.y, passthrough_window.rect.size.x, passthrough_window.rect.size.y]})
	stick_controls.suspend()
	if passthrough_window.kind != "free": _show_player_menu()

## Drawing owns both hands: the trigger draws, B cancels, everything else waits.
func _route_window_draw(action: String, hand: String) -> String:
	if action == "trigger_click" and controller_bindings.press(hand, action):
		var ray: Variant = _ray(hand)
		if ray != null: passthrough_window.press(hand, ray[0], ray[1])
	elif action == "by_button" and controller_bindings.press(hand, action):
		_cancel_window_draw()
	_controller_consumed[hand + "/" + action] = true
	return "routed.passthrough_window_draw"

## A pinch draws as the trigger does; the palm-up menu gesture stands in for B, which a bare hand lacks.
func _pointer_window_draw(action: String, hand: String) -> void:
	if action == "trigger_click":
		var ray: Variant = _ray(hand)
		if ray != null: passthrough_window.press(hand, ray[0], ray[1])
	elif action == "menu_button": _cancel_window_draw()

func _cancel_window_draw() -> void:
	var still := passthrough_window.cancel_draw()
	if not still: Log.record("passthrough_window", {"stage": "off", "cancelled": true})
	_update_background()
	if still and passthrough_window.kind != "free": _show_player_menu()

# --- ChromaKey's eyedropper ------------------------------------------------------------------

## A hand's ray points at the picture itself, to draw a window or to take its colour: nothing else may use it.
func _aiming_at_picture() -> bool:
	return passthrough_window.drawing() or key_picker.drawing()

func _begin_key_pick() -> void:
	if photo_active or video == null or key_picker.drawing() or not video.begin_key_pick(): return
	for hand in ControllerBindings.HANDS: _cancel_pointer(hand)
	interface_move.cancel(); _grab.clear(); _video_control_tap.clear()
	stick_controls.suspend(); immersive_sticks.suspend()
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
		if menu: menu.dismiss()
	key_picker.open(video)
	Log.record("key_color_pick", {"stage": "open", "geometry": video.geometry})

## [back]: the popup it was opened from comes up again.
func _end_key_pick(keep: bool, back: bool = true) -> void:
	if not key_picker.drawing(): return
	var taken: Color = key_picker.color
	key_picker.close()
	if video: video.end_key_pick(keep)
	Log.record("key_color_pick", {"stage": "taken", "color": taken.to_html(false), "similarity": video.chroma.similarity} if keep else {"stage": "cancelled"})
	stick_controls.suspend()
	if back:
		_show_player_menu()
		if player_menu and player_menu.visible: player_menu.open_modes()

func _route_key_pick(action: String, hand: String) -> String:
	if action in ["trigger_click", "by_button"] and controller_bindings.press(hand, action):
		_pointer_key_pick("menu_button" if action == "by_button" else action, hand)
	_controller_consumed[hand + "/" + action] = true
	return "routed.key_color_pick"

## As with a drawn window, the palm-up menu gesture stands in for B.
func _pointer_key_pick(action: String, hand: String) -> void:
	if action == "trigger_click":
		var ray: Variant = _ray(hand)
		if ray != null: key_picker.press(hand, ray[0], ray[1])
	elif action == "menu_button": _end_key_pick(false)

func _tick_key_pick() -> void:
	if not key_picker.drawing(): return
	if photo_active or not key_picker.still_for(video): _end_key_pick(false, false); return
	var rays := {}
	for hand in ControllerBindings.HANDS: rays[hand] = _ray(hand) if _input_focused() else null
	var head: Variant = _head_pose()
	var eye: Vector3 = (head as Transform3D).origin if head is Transform3D else Vector3.INF
	if _window_debug_aim != Vector3.ZERO and head is Transform3D:
		rays["right_hand"] = [eye + Vector3(0.15, -0.2, 0.0), _window_debug_aim.normalized()]
	var held: String = key_picker.draw_hand
	if not held.is_empty() and rays.get(held) != null: key_picker.drag(rays[held][0], rays[held][1])
	key_picker.read_due(self, eye)
	stick_controls.suspend(); immersive_sticks.suspend()
	match key_picker.settled():
		"taken": _end_key_pick(true); return
		"nothing": video.show_whole_key_pick()
	key_picker.draw_guide(self, rays, eye)

func _tick_window_passthrough() -> void:
	if not passthrough_window.on(): return
	if _window_target() != passthrough_window.surface or not passthrough_window.valid_for(passthrough_window.surface):
		_end_window_passthrough(); return
	if passthrough_window.drawing():
		var rays := {}
		for hand in ControllerBindings.HANDS: rays[hand] = _ray(hand) if _input_focused() else null
		var head: Variant = _head_pose()
		if _window_debug_aim != Vector3.ZERO and head is Transform3D:
			rays["right_hand"] = [(head as Transform3D).origin + Vector3(0.15, -0.2, 0.0), _window_debug_aim.normalized()]
		var held: String = passthrough_window.draw_hand
		if not held.is_empty() and rays.get(held) != null: passthrough_window.drag(rays[held][0], rays[held][1])
		passthrough_window.draw_guide(self, rays, (head as Transform3D).origin if head is Transform3D else Vector3.INF)
		stick_controls.suspend(); immersive_sticks.suspend()
	else:
		passthrough_window.draw_guide(self, {})

func _vr_passthrough_active() -> bool:
	return video != null and video.vr_passthrough.active()

func _sync_vr_media_entry() -> void:
	if not video or video.pip.reopening: return
	if vr_passthrough_menu and vr_passthrough_menu.visible and not _vr_passthrough_active():
		vr_passthrough_menu.dismiss()
	if _vr_passthrough_active(): return
	if not video.has_active_presentation():
		_vr_source_key = ""; _vr_source_immersive = false; return
	if video._waiting_first or video.media.frame_counter <= 0: return
	var immersive: bool = video.geometry != Geometry.Geometry.FLAT
	if immersive and (_vr_source_key != video.local_uri or not _vr_source_immersive):
		temporary_passthrough = false
	_vr_source_key = video.local_uri; _vr_source_immersive = immersive

func _clear_vr_passthrough_input() -> void:
	for hand in ControllerBindings.HANDS: _cancel_pointer(hand)
	interface_move.cancel(); _grab.clear(); _video_control_tap.clear()
	photo_hands.cancel(); photo_swipe.cancel(); memory_swipe.cancel()
	stick_controls.suspend(); immersive_sticks.suspend(); immersive_sticks.clear_feedback()
	_cancel_video_queue_wait()
	video.pip.cancel_interaction()

func _open_toolbox(kind: String, resume_camera := false, resume_video := false) -> void:
	if doodle and doodle.active: return
	for part in ["toolbox"] + ({"pc": ["scenery", "pc"], "ps5": ["scenery", "pc"], "doodle": ["scenes", "doodle"]}.get(kind, [])): _late.need(part)
	if kind in ["pc", "ps5"] and not toolbox.visible:
		if pc_desktop.active or recent_menu.pc_setup: return
		var recording: bool = not video.captures.recording.is_empty()
		pc_desktop.begin(platform_plugin, recording, recent_menu, kind == "ps5")
		return
	if kind == "doodle" and doodle and not toolbox.visible:
		_open_doodle()
		return
	if toolbox.visible or kind not in toolbox.TITLES: return
	var unavailable := ""
	if not video.captures.recording.is_empty(): unavailable = "Stop recording before using tools"
	elif not display.supports_passthrough() and not display.preview: unavailable = "Passthrough is unavailable"
	_toolbox_previous_passthrough = temporary_passthrough
	if unavailable.is_empty():
		if _has_open_media(): _close_current_media(false)
		if book and book.active: _close_book_quietly()
		_end_window_passthrough()
		temporary_passthrough = true
		_update_background()
		if not display.applied_passthrough and not display.preview: unavailable = "Passthrough is unavailable"
	_clear_vr_passthrough_input()
	for menu in [recent_menu,video_menu,photo_menu,music_menu,scenery_menu]:
		if menu: menu.dismiss()
	if mono_menu_capture: mono_menu_capture.stop()
	toolbox.camera_controller_hint = kind=="stereo" and _camera_has_controller()
	toolbox.modern = ui_prefs.modern()
	toolbox.begin(kind,platform_plugin,_head_pose(),unavailable,resume_camera,resume_video)

func _camera_has_controller() -> bool:
	if mouse_pointer.owning or _head_pointer_active() or pc_input_mode()!="controller": return false
	for hand in ControllerBindings.HANDS:
		if _controller_allowed(hand) and _controller_ray(hand)!=null: return true
	return false

func _open_doodle() -> void:
	var from_scene := scenery_menu != null and scenery_menu.visible
	if from_scene: scenery_menu.dismiss()
	if not video.captures.recording.is_empty():
		_blocked_drawing_from_scene = from_scene
		_toolbox_previous_passthrough = temporary_passthrough
		for menu in [recent_menu, video_menu, photo_menu, music_menu]:
			if menu: menu.dismiss()
		toolbox.begin("doodle", platform_plugin, _head_pose(), "Stop recording before using tools")
		return
	if _has_open_media(): _close_current_media(false)
	if book and book.active: _close_book_quietly()
	_end_window_passthrough()
	_clear_vr_passthrough_input()
	_suspend_cinema_move_stick()
	if _move_host(): _move_host().suspend()
	if scene_decor: scene_decor.set_decorating(false)
	if beach_environment:
		for hand in ControllerBindings.HANDS: beach_environment.cancel_for_hand_lock(hand)
	for menu in [recent_menu, video_menu, photo_menu, music_menu]:
		if menu: menu.dismiss()
	if mono_menu_capture: mono_menu_capture.stop()
	_update_background()
	_sync_background_audio()
	doodle.begin(from_scene)

func _tick_doodle(delta: float) -> void:
	adjustment_grid.hide()
	_sync_background_audio()
	if _background_save_after > 0 and Time.get_ticks_msec() >= _background_save_after: _save_background_preferences()
	_update_cinema_film_light(delta)
	_update_beach_time(delta)
	if beach_environment: beach_environment.set_surf(_beach_surf_audible())
	_update_hand_input(delta)
	if not doodle.active: return
	# A lost controller may never emit release. Only reconcile keys cancelled
	# by the router, never end a live stroke or grab with a polled value.
	for hand in ControllerBindings.HANDS:
		if controller_bindings.blocked[hand].is_empty() or not _controller_allowed(hand) or _controller_ray(hand) == null: continue
		var tracker := _hand_action_tracker(hand)
		if not tracker: continue
		for key in ["trigger_click", "grip_click", "ax_button", "primary_click"]:
			if not controller_bindings.blocked[hand].has(key): continue
			var down: Variant = tracker.get_input(key)
			if down is bool and not down: _on_controller_release(key, hand)
	doodle.tick(delta)
	stick_controls.suspend()
	immersive_sticks.suspend()
	_update_controller_feedback(delta)
	display.set_video_layer(video.video_layer_shown)
	_sync_display_policy()

func _release_tool_pointer(hand: String, cancelled := false) -> void:
	var ray: Variant = null if cancelled else _ray(hand)
	toolbox.release_pointer(hand,ray[0] if ray!=null else Vector3.ZERO,
		ray[1] if ray!=null else Vector3.ZERO,ray!=null)

func _tick_toolbox(delta: float) -> void:
	adjustment_grid.hide()
	_update_hand_input(delta)
	if not toolbox.visible: return
	if toolbox.kind=="stereo": toolbox.camera_controller_hint = _camera_has_controller()
	var tips := {}
	if toolbox.kind == "ruler" and _input_focused():
		for hand in ControllerBindings.HANDS:
			var tip: Variant = _prop_touch(hand)
			if tip == null:
				var pose: Variant = _move_pose(hand)
				if pose != null: tip = pose.origin - pose.basis.z * (.05 * XRServer.world_scale)
			if tip is Vector3 and tip.is_finite(): tips[hand] = tip
	toolbox.tick(_head_pose() if _input_focused() else null,tips)
	if not toolbox.visible: return
	for hand in ControllerBindings.HANDS: _update_menu_pointer(hand)
	stick_controls.suspend()
	immersive_sticks.suspend()
	_update_controller_feedback(delta)
	display.set_video_layer(video.video_layer_shown)
	_sync_display_policy()

func _toolbox_completed(result: Dictionary) -> void:
	temporary_passthrough = _toolbox_previous_passthrough
	_clear_vr_passthrough_input()
	_update_background()
	if _blocked_drawing_from_scene:
		_blocked_drawing_from_scene = false
		scenery.open()
		return
	if result.has("generated"):
		_open_model_viewer(result,[],"toolbox")
	elif result.has("photo"):
		var uri := str(result.photo.path)
		photo_active = true
		player_menu = photo_menu
		photo.set_layout_mode(0)
		_photo_open_hide_controls = false
		photo.open_image(uri,str(result.photo.name),result.get("entries",[]),MediaLocation.infer(uri),
			{"projection":"sphere" if result.panorama else "flat","layout":int(result.photo.get("layout",0 if result.panorama else 1))})
		photo.camera_review = result.get("camera_review",false)
		_show_player_menu()
	elif result.has("video"): _open_camera_clip(result)
	else: _show_full_library()

## Clips from the spatial camera play like any other video. Closing one returns to the camera.
func _open_camera_clip(result: Dictionary) -> void:
	var uri := str(result.video.path)
	var title := str(result.video.name)
	_external_video_uri = ""
	cast_session.local_selection()
	_cancel_video_queue_wait()
	video_queue_pages.cancel(); video_queue_pages.context = {}
	video_queue.clear()
	for item in result.get("entries",[]): video_queue.append({"uri":str(item.uri),"title":str(item.title),"kind":"video"})
	if not video_queue.any(func(row): return row.uri == uri): video_queue.push_front({"uri":uri,"title":title,"kind":"video"})
	_reset_video_shuffle()
	photo_active = false; player_menu = video_menu
	video.source_location = MediaLocation.infer(uri)
	video.loop_enabled = playback_mode == "repeat_one"
	video.requested_play = true
	video.cast_token = 0; video.cast_navigation = {}
	# A review starts at the beginning, wherever an earlier look ended.
	if not video.open_local(uri,title,0,true,false,"",{"location":video.source_location}):
		_open_toolbox("stereo",true,true)
		return
	_camera_clips = video_queue.map(func(row): return row.uri)
	_show_player_menu()

func _reviewing_clip() -> bool:
	return not photo_active and not video.local_uri.is_empty() and video.local_uri in _camera_clips

func _enter_vr_passthrough() -> void:
	var head: Variant = _head_pose()
	if head == null or not display.supports_passthrough() or not video.vr_passthrough.available():
		video.picker_error = video.vr_passthrough.UNAVAILABLE; video.changed.emit(); return
	var previous := temporary_passthrough
	_vr_source_key = video.local_uri; _vr_source_immersive = true
	temporary_passthrough = true
	_update_background()
	if not display.applied_passthrough or not video.vr_passthrough.begin(head):
		temporary_passthrough = previous; _update_background()
		video.picker_error = video.vr_passthrough.UNAVAILABLE; video.changed.emit(); return
	if video.picker_error == video.vr_passthrough.UNAVAILABLE: video.picker_error = ""
	_clear_vr_passthrough_input()
	for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
		if menu: menu.dismiss()
	if mono_menu_capture: mono_menu_capture.stop()
	vr_passthrough_menu.refresh()
	vr_passthrough_menu.visible = true
	_sync_vr_passthrough_menu()

func _sync_vr_passthrough_menu() -> void:
	var head: Variant = _head_pose()
	if head != null: vr_passthrough_menu.follow_head(head)
	vr_passthrough_menu.visible = true
	for hand in ControllerBindings.HANDS: _update_menu_pointer(hand)

func _leave_vr_passthrough() -> void:
	video.vr_passthrough.request_exit()

func _complete_vr_passthrough_exit() -> void:
	if not _vr_passthrough_active(): return
	temporary_passthrough = false
	vr_passthrough_menu.dismiss()
	video.vr_passthrough.finish(true)
	_clear_vr_passthrough_input()
	_update_background()
	_show_player_menu()

func _vr_passthrough_failed() -> void:
	temporary_passthrough = false
	video.picker_error = video.vr_passthrough.UNAVAILABLE
	vr_passthrough_menu.dismiss()
	_clear_vr_passthrough_input()
	_update_background()
	_show_player_menu()

func _save_background() -> void:
	if scenery: scenery.mark_builtins_seen([background.choice])
	settings.set_value("appearance", "background", background.choice)
	settings.set_value("appearance", "background_yaw", background.yaw)
	settings.set_value("appearance", "background_brightness", background.brightness)
	settings.save(settings_path)

func _on_custom_background_saved(path: String, title: String, orientation: int) -> void:
	settings.set_value("appearance", "custom_path", path)
	settings.set_value("appearance", "custom_title", title)
	settings.set_value("appearance", "custom_orientation", orientation)
	settings.set_value("appearance", "background", background.choice)
	settings.save(settings_path)

func _can_recenter_immersive() -> bool:
	return not photo_active and _has_open_media() and video.geometry != Geometry.Geometry.FLAT and _head_pose() != null

## Changing the mode or using its shortcut only realigns this video, leaving file adjustments intact.
func _recenter_immersive(include_roll: bool) -> void:
	adjustment_grid.hide()
	immersive_sticks.clear_feedback()
	interface_move.cancel()
	_grab.clear()
	stick_controls.suspend()
	video.danmaku.recenter()
	video.reset_video_view(false, include_roll)
	if video_menu and not video_menu.space_locked():
		interface_move.placements.erase(_menu_key(video_menu))
		view_follow.forget(_menu_key(video_menu))
		if video_menu.visible: _place_menu(video_menu, true)

func _recenter(restore_defaults: bool = true) -> void:
	_scene_pinch.cancel()
	adjustment_grid.hide()
	_model_viewer_eye_y = null
	# The first tracked frame also recentres menus. Let each room finish
	# its own entry sampling before accepting a recenter.
	var room_head: Variant = _head_pose() if christmas_cabin or cottage else null
	if room_head != null: room_head = _room_seat.level_head(room_head)
	if christmas_cabin and _cabin_aligned and room_head != null:
		_seat_forward_cm = 0
		_align_christmas_cabin(room_head)
		_sync_room_tilt(true)
	if cottage and cottage.aligned and room_head != null:
		_seat_forward_cm = 0
		var before: Basis = cottage.global_transform.basis
		cottage.align_to(room_head, 0., SeatPlacement.offset(_seat_posture))
		_sync_room_tilt(true)
		if cottage.visible:
			_log_attic_screen("recenter", _cottage_screen.yaw_left(before.inverse() * -cottage.global_transform.basis.z))
	if book and book.active: book.recenter()
	if video: video.danmaku.recenter()
	immersive_sticks.clear_feedback()
	if restore_defaults: _clear_controls_locks()
	if _cinema_scene_active():
		interface_move.cancel(); _grab.clear(); stick_controls.suspend()
		_suspend_cinema_move_stick()
		cinema_environment.recenter_view(); _sync_cinema_screen(); _reposition_cinema_menus()
		if recent_menu is LibraryMenu and recent_menu.web_browser.active():
			for host in recent_menu.web_browser.windows.values(): host.recenter()
		if not photo_active: return
	interface_move.cancel()
	stick_controls.suspend()
	if restore_defaults:
		interface_move.placements.erase(&"video")
		view_follow.forget(&"video")
		# Only an explicit save locks a baseline. Otherwise recenter uses the latest
		# live dimensions and mode, including legacy settings restored on startup.
		if video and not _cottage_picture_active() and not _cabin_picture_active() and not photo_active and not portrait_screen.active and video.geometry == Geometry.Geometry.FLAT and not screen_edit_lock.locked() and settings.has_section_key("screen", "default_view"):
			var defaults := _flat_video_defaults()
			var cinema_saved := _cinema_default()
			_set_cinema_mode(cinema_saved.enabled)
			video.set_screen_distance(defaults.x)
			video.set_screen_scale(defaults.y)
			video.screen_preset = cinema_saved.preset
			video.cinema.height = cinema_saved.height
			video._apply_geometry()
		for menu in [recent_menu, video_menu, photo_menu, music_menu, scenery_menu]:
			if menu:
				interface_move.placements.erase(_menu_key(menu))
				view_follow.forget(_menu_key(menu))
		if recent_menu is LibraryMenu: recent_menu.playback_controls_pose = null
	_grab.clear()
	photo_hands.cancel()
	photo_swipe.cancel(); memory_swipe.cancel()
	if not _viewer().local_uri.is_empty():
		var reset_photo: bool = restore_defaults and photo_active and photo.geometry == Geometry.Geometry.FLAT and photo.gallery.mode in [0, 1, 4] and not photo.portrait_requested
		var reset_video: bool = restore_defaults and not photo_active and video.geometry == Geometry.Geometry.FLAT
		_place_screen(reset_photo or reset_video)
		if reset_video: _save_screen()
		if reset_photo:
			var head: Variant = _head_pose()
			if head != null:
				var pose: Transform3D = photo.global_transform * photo.flat_pose
				interface_move.placements[&"photo"] = head.affine_inverse() * pose
				view_follow.capture(&"photo", head, pose)
		if _viewer().geometry != Geometry.Geometry.FLAT:
			_viewer().reset_view(photo_active or (restore_defaults and not video.recenter_with_head))
	if photo_active:
		photo.gallery.recenter(false)
		if photo.inspect: photo._place_detail()
	for menu in [recent_menu, player_menu]:
		if menu and menu.visible:
			_place_menu(menu, restore_defaults)
	Log.record("recenter_requested")
	if recent_menu is LibraryMenu and recent_menu.web_browser.active():
		for host in recent_menu.web_browser.windows.values(): host.recenter()

func request_capabilities() -> void:
	if platform_plugin:
		last_request = platform_plugin.request_capabilities()
		Log.record("capability_probe_requested", {"request_id": last_request})

func _on_capabilities_ready(request_id: int, json_report: String) -> void:
	if request_id != last_request:
		return
	var parsed: Variant = JSON.parse_string(json_report)
	if parsed is Dictionary:
		android_report = parsed
		_update_background()
		if player_menu and player_menu.visible: player_menu.refresh()
		if recent_menu and recent_menu.visible and recent_menu.section == recent_menu.Section.SETTINGS: recent_menu.refresh()
		Log.record("capability_probe_completed", {"request_id": request_id})
	else:
		Log.record("capability_probe_invalid", {"request_id": request_id})
	_save_report()

func _on_android_lifecycle(event: String) -> void:
	if favorites and event in ["pause", "resume"]: favorites.focus_changed(event == "resume", Time.get_ticks_msec())
	Log.record("android_lifecycle", {"event": event})
	if event == "resume":
		request_capabilities()
	elif event == "pause":
		_release_external()
		if video: video.checkpoint_playback()

## Periodic only while debug tooling is active or the diagnostics panel shows; otherwise a
## queued state change is written once the minimum gap has passed.
func _on_report_timer() -> void:
	var now := Time.get_ticks_msec()
	if (OS.is_debug_build() and now < _report_tooling_until) or (status_label and status_label.visible):
		_save_report()
	elif _report_due_ms >= 0 and now >= _report_due_ms:
		_report_due_ms = -1
		# video.changed also fires on frame delivery. Compare only when the
		# timer expires, outside the per-frame path and live diagnostics.
		var current := _report_playback()
		if PlaybackDiagnostics.report_due(_reported_playback, current, now - _report_saved_ms):
			# Keep transitions, interactive diagnostics and the PC privacy override synchronous.
			_passive_concert_report = not current.is_empty() and current == _reported_playback and _concert_active()
			var start := Time.get_ticks_usec() if OS.is_debug_build() and _passive_concert_report else -1
			_save_report()
			_passive_concert_report = false
			if start >= 0 and _report_encoder:
				_report_encoder.capture_us = Time.get_ticks_usec() - start

func _report_playback() -> Array:
	if photo_active or Privacy.mode != Privacy.ALL: return []
	return PlaybackDiagnostics.playing_state(video, str(background.choice) if background else "")

func _queue_report() -> void:
	if _report_due_ms < 0: _report_due_ms = _report_saved_ms + REPORT_MIN_GAP_MS

# Never let an older refresh replace the local file after a clear or an explicit report.
func _cancel_capability_refresh() -> void:
	if _report_encoder: _join_report_encoder()
	if not _queued_capability_refresh: return
	_queued_capability_refresh = false
	if is_instance_valid(platform_plugin): platform_plugin.cancel_capability_refresh()

func _join_report_encoder() -> void:
	get_tree().process_frame.disconnect(_finish_concert_report)
	_report_encoder.finish()
	_report_encoder = null

func _finish_concert_report() -> void:
	if not _report_encoder or not _report_encoder.ready(): return
	var done := _report_encoder
	_join_report_encoder()
	if Privacy.mode != Privacy.ALL or _reported_playback != _report_playback() or not _concert_active(): return
	if not PlatformMethods.supports(platform_plugin, "queue_capability_refresh"): return
	var start := Time.get_ticks_usec() if OS.is_debug_build() else 0
	var queued: int = platform_plugin.queue_capability_refresh(done.text)
	# 0 = retry synchronously. Negative means storage was disabled.
	_queued_capability_refresh = queued > 0
	if queued == 0: _write_capability_report(done.text)
	if OS.is_debug_build():
		var send_us := Time.get_ticks_usec() - start
		set_meta(&"concert_refresh", {"queued": _queued_capability_refresh, "us": done.capture_us + send_us,
			"capture_us": done.capture_us, "encode_us": done.encode_us, "send_us": send_us})

func _save_report() -> void:
	_cancel_capability_refresh()
	_report_due_ms = -1
	_report_saved_ms = Time.get_ticks_msec()
	_reported_playback = _report_playback()
	if Privacy.mode != Privacy.ALL: return
	var report := {
		"schema_version": 1,
		"app_version": ProjectSettings.get_setting("application/config/version"),
		"engine": Engine.get_version_info(),
		"captured_unix_seconds": Time.get_unix_time_from_system(),
		"xr": display.capabilities(),
		"menu_composition": menu_composition.snapshot() if menu_composition else {},
		"mono_menu_composition": mono_menu_capture.snapshot() if mono_menu_capture else {},
		"app_render_fps": Engine.get_frames_per_second(),
		"android": android_report,
		"stage": "MP04_shared_MPV_RVM_display_development",
		"video_implemented": true,
		"video_device_validation": "pending",
		"media": video.media.snapshot() if video else {},
		"video_layout": video.layout_snapshot() if video else {},
		"active_media": "image" if photo_active else "video",
		"hand_input": _hand_input_report(),
		"controller_input": _controller_input_report(),
		"hand_gestures": hand_gestures.snapshot(),
		"hand_trial": hand_trial.snapshot(),
		"gaze_pinch": gaze_pinch.snapshot(),
		"input_visuals": input_visuals.snapshot() if input_visuals else {},
		"background": background.choice if background else "",
		"photo": photo.snapshot() if photo else {},
		"rvm_implemented": true,
		"rvm_benchmark": rvm_report,
		"rvm_video_integrated": true,
		"mpv_rvm_device_validation": "pending",
		"controlled_decode": controlled_report,
	}
	if _passive_concert_report and is_inside_tree() and PlatformMethods.supports(platform_plugin, "queue_capability_refresh") \
			and PlatformMethods.supports(platform_plugin, "cancel_capability_refresh"):
		var job := PlaybackDiagnostics.RefreshEncoder.new()
		if job.start(report):
			_report_encoder = job
			get_tree().process_frame.connect(_finish_concert_report)
	if not _report_encoder: _write_capability_report(JSON.stringify(report, "\t"))
	_update_status()

func _write_capability_report(encoded: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://diagnostics"))
	var file := FileAccess.open("user://diagnostics/capabilities_latest.json", FileAccess.WRITE)
	if file:
		file.store_string(encoded)
	if platform_plugin:
		var saved_path: String = platform_plugin.save_capability_report(encoded)
		if saved_path.begins_with("ERROR:"):
			Log.record("capability_report_save_failed", {"reason": saved_path})

func _update_status() -> void:
	if not status_label:
		return
	var mode := "Passthrough" if display.applied_passthrough else "Opaque"
	var detail := "Desktop preview" if display.preview else display.session_state
	status_label.position.y = 2.45
	status_label.visible = OS.get_cmdline_user_args().has("--show-diagnostics")
	calibration_board.visible = status_label.visible and not (video and video.panel and video.panel.visible)
	if not status_label.visible:
		return
	status_label.text = "Thru3D Media Player - MPV\n%s | %s\nLeft Menu / Tab: player menu\nPoint with a controller and press trigger to select\nX / O: open file   A / Space: play,pause   Grip: move interfaces\nLeft click / P: projection   Right click: reset view\nLeft stick: seek, volume   Right stick: seek, zoom   Arrows: seek 10s   L: playback mode\nB / R: recenter   Trigger / T: Alpha,background\nV: fixture" % [mode, detail]
	if video:
		status_label.text += "\n%s | %s | %s | %s\n%s | RVM %s" % [video.display_name.left(42), video.media.state, "SBS" if video.stereo_sbs else "2D", video.layout_snapshot().geometry, "Alpha on" if video.alpha_enabled else ("Preparing Alpha" if video.alpha_requested else "Normal playback"), video.profile]
		status_label.text += "\n" + rvm_status
		status_label.text += "\n" + controlled_status
		status_label.text += "\n%.1f / %.1f s | %s | %s" % [video.control.observed_position_ms / 1000.0, video.control.duration_ms / 1000.0, video.control.snapshot().state, PLAYBACK_NAMES[playback_mode]]
		status_label.text += "\nAudio: %s | %.0f%% | %s\nL up/down: volume | L left/right: track" % [str(video.media.playback.get("details", {}).get("audio_track_id", "none")), video.audio_volume, "muted" if video.audio_muted else "on"]
		status_label.text += "\nSubtitles: %s | C: track" % ("off" if video.subtitles.requested_track == 0 else str(video.subtitles.requested_track))
		status_label.text += "\nEyes: %s | E: swap" % ("R/L" if video.swap_eyes else "L/R")
		if not video.picker_error.is_empty():
			status_label.text += "\n" + video.picker_error
		if not video.media.error.is_empty():
			status_label.text += "\n" + video.media.error
	if not display.error_code.is_empty():
		status_label.text += "\n" + display.error_code


func _on_playback_adjustment(key: String, value: Variant) -> void:
	if key == "grip_rotation": _set_grip_rotation(value); return
	if key in ["cabin_screen_distance", "cabin_screen_reset"]:
		if _cabin_picture_active(): _change_cabin_screen(key, value)
		return
	if key in ["chroma_similarity", "chroma_smoothness", "chroma_despill"]:
		if not photo_active and video: video.preview_chroma_parameter(key, float(value))
		return
	if screen_edit_lock.guard(key): return
	if key == "depth_position_default":
		video.set_depth_position(value); return
	if key == "depth_foreground_default":
		video.set_depth_foreground(value); return
	if key == "depth_foreground":
		if value is Dictionary:
			if str(value.get("source_uri", "")) != video.local_uri: return
			value = value.get("value")
		if not photo_active and video.cast_allows(key): video.set_depth_foreground(value)
		return
	if key == "depth_position":
		if value is Dictionary:
			if str(value.get("source_uri", "")) != video.local_uri: return
			value = value.get("value")
		if not photo_active and video.cast_allows(key): video.set_depth_position(value)
		return
	if key == "danmaku_transparency":
		# Saved with the other playback adjustments when the drag ends.
		if not photo_active and video: video.danmaku.setting(key, value, settings)
		return
	if not photo_active and video and not video.cast_allows(key): return
	if Video.PictureMemory.is_adjustment(key):
		if not photo_active and video and _picture_controls_current(): video.preview_picture(key, value)
		return
	if key in ["video_aspect_preset", "video_aspect_factor"]:
		if not photo_active and video and video.set_video_aspect(key, value): _sync_cinema_screen()
		return
	if key == "bar_transparency":
		_set_bar_transparency(float(value)); return
	if key == "portrait_distance":
		if photo_active or not portrait_screen.active or not is_finite(float(value)): return
		_push_screen(clampf(float(value), video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y) - _surface_distance(video))
		return
	if key == "portrait_scale":
		if photo_active or not portrait_screen.active or not is_finite(float(value)): return
		video.set_screen_scale(float(value) / 100.0)
		return
	if key == "cinema_picture_size":
		# The cinema screen itself stays fixed; this only scales the picture on it.
		_set_cinema_picture_size(float(value) / 100.0)
		return
	if _free_picture_adjustment(key, value): return
	if key == "screen_rotation" and _cabin_picture_active():
		if video.cast_allows(key) and not video.pip.blocked(): _set_cabin_screen_rotation(float(value))
		return
	if key == "screen_curve":
		if photo_active or video.geometry != Geometry.Geometry.FLAT: return
		if _cinema_video_locked() or _cottage_picture_active(): _set_cinema_curve(float(value), false)
		else: video.set_screen_curve(float(value))
		return
	if _cinema_video_locked() and key.begins_with("screen_") and not (key == "screen_rotation" and _free_picture_turns()): return
	if key.begins_with("narration_"):
		video.narration.set_option(key, value)
		return
	if key == "stereo_size":
		if not photo_active: video.set_stereo_size(float(value))
		return
	if key in ["stereo_horizontal", "stereo_vertical"]:
		if not photo_active: video.set_stereo_alignment(key, float(value), true)
		return
	if key == "space_lock_distance":
		if photo_active: return
		video.set_space_lock_distance(float(value))
		settings.set_value("video", "space_lock_distance", video.space_lock.radius); settings.save(settings_path)
		return
	if key == "stereo_focus":
		if photo_active: return
		video.set_stereo_focus(float(value))
		settings.set_value("video", "stereo_focus_distance", video.stereo_focus)
		settings.save(settings_path)
		return
	elif key in ImmersiveAdjustments.KEYS:
		if not photo_active: video.set_immersive_adjustment(key, float(value) / 100.0)
		return
	elif key == "immersive_reset":
		if not photo_active:
			video.reset_immersive_adjustments(controller_bindings.grip_stereo_axis); immersive_sticks.suspend(); stick_controls.suspend()
			immersive_sticks.clear_feedback()
		return
	elif key == "stereo_reset":
		if not photo_active: video.reset_stereo_alignment()
		return
	elif key == "screen_cinema":
		if photo_active or video.geometry != Geometry.Geometry.FLAT: return
		_set_cinema_mode(bool(value))
		_save_screen()
		return
	elif key == "screen_push_grows":
		if not photo_active: _set_screen_push_grows(bool(value))
		return
	elif key == "screen_preset":
		_apply_screen_preset(str(value))
		return
	elif key == "screen_eye_level":
		if photo_active or not video.cinema.active(video) or not is_finite(float(value)): return
		var head: Variant = _head_pose()
		if head is Transform3D:
			video.cinema.set_eye_level(video, head, float(value))
			_save_screen()
		return
	elif key == "screen_set_default":
		_save_flat_video_defaults(bool(value))
		return
	elif key == "screen_distance":
		if photo_active or video.geometry != Geometry.Geometry.FLAT or not is_finite(float(value)): return
		if _cottage_screen.attached and _cottage_picture_active():
			var pose := _cottage_screen.local_pose
			pose.origin.z = _cottage_screen.SEAT.z - float(value)
			video.set_flat_world_pose(cottage.room.global_transform * pose)
			_sync_cinema_screen()
			return
		_push_screen(clampf(float(value), video.DISTANCE_LIMITS.x, video.DISTANCE_LIMITS.y) - _surface_distance(video))
		return
	elif key == "screen_scale":
		if photo_active or video.geometry != Geometry.Geometry.FLAT or not is_finite(float(value)): return
		var unit := _cottage_screen.last_scale / _cottage_screen.factor if _cottage_screen.attached and _cottage_picture_active() else 1.
		video.set_screen_scale(float(value) / 100.0 * unit)
		return
	elif key == "picture_mirror":
		if not photo_active and value is Vector2i: video.set_picture_mirror(value)
		return
	elif key == "screen_rotation":
		if photo_active: return
		video.set_screen_rotation(float(value))
		video.stage_file_rotation()
		return
	elif key == "playback_speed":
		if photo_active: return
		video.set_playback_speed(float(value))
		return
	elif key in [SkipRange.INTRO, SkipRange.OUTRO]:
		if not photo_active and video.skip_range.available(): video.skip_range.set_length(key, float(value))
		return
	elif key == "alpha_fps":
		_apply_alpha_fps(value)
		return
	elif key in ["ambient_range", "ambient_brightness"]:
		if not is_finite(float(value)): return
		screen_style.change(settings,"video",key,float(value))
		settings.save(settings_path)
		return
	elif key in ["alpha_feather", "alpha_shrink"]:
		_apply_alpha_edge(key, value)
		return
	elif key == "subtitle_transparency":
		if not is_finite(float(value)): return
		video.subtitle_transparency = float(value)
	elif key == "subtitle_size":
		if not is_finite(float(value)): return
		video.subtitle_size = clampf(float(value) / 100.0, 0.5, 2.0)
	elif key == "audio_delay":
		if value is Dictionary and str(value.source_uri) == video.local_uri and str(value.get("audio_key", "")) == video.audio_timing_key(): video.set_audio_delay(float(value.value))
		return
	elif key == "secondary_subtitle_delay":
		if value is Dictionary and str(value.source_uri) == video.local_uri and str(value.get("subtitle_key", "")) == video.dual_subtitles.timing_key:
			video.dual_subtitles.set_delay(float(value.value))
		return
	elif key == "subtitle_delay":
		if value is Dictionary and str(value.source_uri) == video.local_uri and str(value.get("subtitle_key", video.subtitle_timing_key())) == video.subtitle_timing_key():
			video.set_subtitle_delay(float(value.value))
		return
	elif key == "subtitle_flat_position":
		if not is_finite(float(value)): return
		video.subtitle_flat_position = clampf(float(value) / 100.0, 0.0, 1.0)
	elif key == "subtitle_pop_out":
		video.subtitle_pop_out = video.SubtitleDepth.pop_out(value)
	elif key == "subtitle_distance":
		video.subtitle_distance = float(value)
	elif key in ["subtitle_horizontal_position", "subtitle_vertical_position"]:
		video.set(key, float(value))
	elif key == "subtitle_position":
		video.subtitle_position = float(value)

func _save_subtitle_centers() -> void:
	video.SubtitleDepth.save_centers(settings, video.subtitle_horizontal_center, video.subtitle_vertical_center)
	video.SubtitleDepth.save_follow(settings, video.subtitle_follow_horizontal_offset, video.subtitle_follow_vertical_offset)

func _picture_controls_current() -> bool:
	return not player_menu.editing_picture() or player_menu.picture_controls_open_id == video.picture_open_id

func _on_player_adjustment_committed() -> void:
	if player_menu.editing_picture(): _commit_picture_adjustment()
	else: _save_playback_adjustments()

func _commit_picture_adjustment() -> void:
	if _picture_controls_current(): video.commit_picture()

func _save_playback_adjustments() -> void:
	video.commit_stereo_view()
	video.commit_chroma_key()
	_save_skip_range()
	settings.set_value("video", "playback_speed", video.preferred_playback_speed)
	settings.set_value("video", "depth_position", video.depth_position)
	settings.set_value("video", "depth_foreground", video.depth_foreground)
	_remember_current_screen()
	if not _cinema_video_locked() and not portrait_screen.active: _set_screen_preference("curve_degrees", video.screen_curve)
	settings.set_value("subtitles", "size", video.subtitle_size)
	settings.set_value("subtitles", "style", video.subtitle_style)
	settings.set_value("subtitles", "transparency", video.subtitle_transparency)
	settings.set_value("subtitles", "pgs_tint", video.subtitle_pgs_tint)
	settings.set_value("subtitles", "line", video.subtitle_line)
	settings.set_value("subtitles", "flat_position", video.subtitle_flat_position)
	settings.set_value("subtitles", "distance", video.subtitle_distance)
	_save_subtitle_centers()
	settings.set_value("subtitles", "direction", video.subtitle_direction)
	settings.save(settings_path)

func _fps_sample() -> Dictionary:
	if not video or photo_active or not video.panel or not video.panel.visible: return {}
	var details: Dictionary = video.media.playback.get("details", {})
	return {"frames": video.presented_frames(), "target": _alpha_fps() if video.alpha_enabled else 0,
		"interpolation_caption": interpolation_feedback.caption() if video.picture_quality and video.picture_interpolation else "",
		"active": video.media.state == "playing", "path": "L" if video.video_layer_shown else "E:" + video.layer_block_reason(),
		# Timing counters for the second line: decoder drops, VO drops, late frames, A/V offset, cache wait.
		"decoder_drops": str(details.get("decoder_frame_drop_count", "")).to_int(),
		"vo_drops": str(details.get("vo_frame_drop_count", "")).to_int(),
		"vo_late": str(details.get("vo_delayed_frame_count", "")).to_int(),
		"avsync": str(details.get("avsync_seconds", "")), "cache": str(details.get("paused_for_cache", "")) in ["yes", "true"]}

func _playback_status_sample() -> Dictionary:
	var now := Time.get_ticks_msec()
	var enabled: bool = video != null and video.picture_quality and video.picture_interpolation and not photo_active
	if enabled: video.follow_menu(_active_menu() != null, now)
	if enabled and now >= _next_interpolation_sample:
		interpolation_feedback.update(video.interpolation_sample(now), now)
		_next_interpolation_sample = now + 150
	elif not enabled and _next_interpolation_sample != 0:
		interpolation_feedback.update({}, now)
		_next_interpolation_sample = 0
	var status := _playback_status_caption()
	var previewing: bool = enabled and interpolation_feedback.preview_pending()
	var stopped: bool = video != null and not photo_active and video.upscale_stopped()
	var permanent := fps_overlay != null and fps_overlay.visible
	var can_show: bool = (previewing or stopped) and bool(settings.get_value("ui", "show_status_info", true)) and _input_focused() \
		and video.requested_play and video.media.state == "playing" and _active_menu() == null and _seek_overlay_sample().is_empty()
	var lines := PackedStringArray()
	if previewing: lines.append(interpolation_feedback.preview(now, can_show and not permanent, permanent))
	# The constant FPS readout names interpolation only, so this one shows beneath it.
	if upscale_notice.due(stopped, video.picture_open_id if video else -1, now, can_show): lines.append(I18n.t("Super resolution stopped"))
	lines.append(str(status.get("caption", "")))
	var caption := "\n".join(Array(lines).filter(func(line): return not line.is_empty()))
	if caption.is_empty(): return status
	status["caption"] = caption
	status["fps_visible"] = permanent
	return status

func _playback_status_caption() -> Dictionary:
	if Time.get_ticks_msec() < quick_media_move.until and _input_focused():
		return {"caption":quick_media_move.caption, "fps_visible":fps_overlay != null and fps_overlay.visible}
	var lock_caption := screen_edit_lock.caption()
	if not lock_caption.is_empty():
		return {"caption": I18n.t(lock_caption), "fps_visible": fps_overlay != null and fps_overlay.visible}
	var decor_caption: Array = scene_decor.caption() if scene_decor and _input_focused() else []
	if not decor_caption.is_empty():
		return {"caption": "\n".join(PackedStringArray(decor_caption.map(func(line): return I18n.t(str(line))))), "fps_visible": fps_overlay != null and fps_overlay.visible}
	var move_caption := _scene_move_caption()
	if not move_caption.is_empty():
		return {"caption": move_caption, "fps_visible": fps_overlay != null and fps_overlay.visible}
	if speed_hold.active():
		return {"caption": "▶▶  " + SpeedHold.label(speed_hold.rate), "fps_visible": fps_overlay != null and fps_overlay.visible}
	var backwards: String = video.reverse.caption() if video and not photo_active else ""
	if not backwards.is_empty():
		return {"caption": backwards, "fps_visible": fps_overlay != null and fps_overlay.visible}
	var skipped: String = video.skip_range.caption(Time.get_ticks_msec()) if video and not photo_active else ""
	if not skipped.is_empty():
		return {"caption": I18n.t(skipped), "fps_visible": fps_overlay != null and fps_overlay.visible}
	if Time.get_ticks_msec() < _space_lock_hint_until and video and not photo_active:
		return {"caption": I18n.t("Space lock") + "  " + I18n.t("On" if video.space_lock.enabled else "Off"), "fps_visible": fps_overlay != null and fps_overlay.visible}
	if not _bookmark_hint.is_empty() and Time.get_ticks_msec() < _bookmark_hint.until and video and not photo_active \
		and _input_focused() and not _active_menu() and _bookmark_hint.scope == video.bookmark_scope():
		return {"caption": _bookmark_hint.caption, "fps_visible": fps_overlay != null and fps_overlay.visible}
	if video and not photo_active:
		var audio_caption: String = video.audio_recovery_caption()
		if not audio_caption.is_empty():
			return {"caption": audio_caption, "fps_visible": fps_overlay != null and fps_overlay.visible}
	# Hide only the passive HUD; loading, subtitle and narration state stay live.
	if not bool(settings.get_value("ui", "show_status_info", true)): return {}
	if photo_active and photo and not (photo_menu and photo_menu.visible):
		var warmup: String = photo.portrait_warmup_caption()
		if not warmup.is_empty():
			return {"caption": I18n.t(warmup), "fps_visible": fps_overlay != null and fps_overlay.visible}
	if _cinema_scene_active() and _cinema_video_locked() and video and video.geometry == Geometry.Geometry.FLAT \
		and _input_focused() and Time.get_ticks_msec() < _cinema_gesture_hint_until:
		return {"caption": I18n.t(_cinema_gesture_hint), "fps_visible": fps_overlay != null and fps_overlay.visible}
	if not video or photo_active or (video_menu and video_menu.visible) or not _seek_overlay_sample().is_empty(): return {}
	return {"caption": I18n.t("Loading next video…") if not _video_queue_wait.is_empty() else video.hud_caption(), "fps_visible": fps_overlay != null and fps_overlay.visible}

## Use the current input source for the short hint after switching movement mode.
func _scene_move_caption() -> String:
	var imported: bool = scene_import != null and scene_import.movable()
	var searching: bool = imported and scene_import.motion.mode == "walk" and not scene_import.motion.prepared
	if not searching and Time.get_ticks_msec() >= _scene_move_hint_until: return ""
	if not _cinema_interaction_owns() or _cinema_input_blocked() or _scene_pinch.aiming or _scene_pinch.stick != Vector2.ZERO: return ""
	var hands := _hand_ray("left_hand") or _hand_ray("right_hand")
	if not imported and not hands: return ""
	var mode: String = scene_import.motion.mode if imported else "walk"
	var lines := [I18n.t("Teleport" if mode == "walk" and imported and scene_import.is_gaussian() else {"walk": "Free movement", "fly": "Fly"}[mode])]
	if searching: lines.append(I18n.t("Finding the floor…"))
	elif hands:
		lines.append(I18n.t("Hold a pinch to aim · Release to teleport" if mode == "walk" else "Hold a pinch · Push or pull to fly · Move sideways to turn"))
	elif mode == "walk": lines.append(I18n.t("Push either stick forward to aim, release to land · Sideways to turn"))
	elif mode == "fly": lines.append(I18n.t("Push either stick forward or back to fly where you look · Sideways to turn"))
	lines.append(I18n.t("Quick pinch opens the menu" if hands else "Trigger opens the menu"))
	return "\n".join(lines)

func _video_loading_caption() -> String:
	if not _video_queue_wait.is_empty(): return I18n.t("Loading next video…")
	var caption: String = video.loading_caption()
	# A first 2D to 3D start compiles the model while the film already plays flat: the bar says why 3D waits.
	if caption.is_empty() and video.depth_requested and not video.depth_enabled and video.model_cold() 			and str(video.media.playback.get("depth_error", "")).is_empty():
		return I18n.t("First use: preparing the model")
	return caption

func _stick_seek_sample() -> Dictionary:
	if not video or photo_active: return {}
	var details: Dictionary = video.media.playback.get("details", {})
	return {"active": video.cast_allows("seek") and video.media.accepts(video.media.session_id) and video.picker_error.is_empty() and details.get("seekable", "yes") != "no",
		"uri": video.local_uri, "session": video.media.session_id, "sequence": video.control.sequence,
		"position_ms": video.control.display_position_ms(), "duration_ms": video.control.duration_ms}

func _begin_stick_seek(hand: String, input: String, step: int, id: String = "") -> void:
	var sample := _stick_seek_sample()
	# Read once per gesture: the per-frame sample only tracks the session and its position.
	if not sample.is_empty():
		sample.merge({"push": video.scrub_push(), "live": video.scrub_live(),
			"external": not _debug_sticks.has(hand) and external_input.stick(hand) != Vector2.ZERO})
	seek_feedback.begin(sample, hand, input, step, id)
	_submit_stick_seek()

## The release uses the viewer's seek precision. Held steps are keyframe scrubs, one at a
## time, so a slow source shows fewer of them instead of queueing; on a live source the push
## is one too, so a precise seek's decode cannot hold the picture back while the stick is held.
func _submit_stick_seek() -> void:
	if not video or seek_feedback.phase not in ["preview", "waiting"]: return
	var precise: bool = SeekStep.precise(seek_feedback.step_ms)
	var exact: bool = SeekPolicy.normalize(video.seek_mode) == SeekPolicy.EXACT or video.bookmark_loop.active or precise
	if seek_feedback.wants_submit(video.control.pending or video.control.in_flight > 0, exact):
		var scrub: bool = seek_feedback.phase == "preview" and not video.bookmark_loop.active and not precise and (seek_feedback.requests > 0 or seek_feedback.live)
		# Install the expected sequence before seek_absolute emits synchronous changed events.
		seek_feedback.submitted(video.control.sequence + 1, scrub)
		# A forward gesture lands on the keyframe after its target in speed mode: rounding back
		# left a 3 s step on 8K VR (keyframes ~5 s apart) where it started.
		if not video.seek_absolute(seek_feedback.target_ms, SeekPolicy.SPEED if scrub else (SeekPolicy.EXACT if precise else ""), false, seek_feedback.step_ms > 0): seek_feedback.clear()
	else:
		seek_feedback.settle()
	_update_seek_feedback(0.0)

func _update_seek_feedback(delta: float) -> void:
	seek_feedback.sync(_stick_seek_sample(), delta)
	if video: video.set_scrub_hold(seek_feedback.phase == "preview")
	if seek_overlay: seek_overlay.refresh()

func _on_stick_seek_presented(request: int, position_ms: int) -> void:
	seek_feedback.presented(request, position_ms)
	_update_seek_feedback(0.0)

func _seek_overlay_sample() -> Dictionary:
	if not bool(settings.get_value("ui", "stick_seek_overlay", true)): return {}
	var sample := seek_feedback.snapshot()
	if sample.is_empty() or photo_active or not _input_focused() or (video_menu and video_menu.visible): return {}
	if _active_menu() != null or video == null: return {}
	sample["caption"] = video.loading_caption() if sample.phase == "waiting" else ""
	if video.geometry == Geometry.Geometry.FLAT and video.panel and xr_camera:
		var bottom: Vector3 = video.panel.to_global(Vector3(0, -video._flat.size.y * 0.5 - 0.10, 0))
		sample["flat_anchor"] = xr_camera.to_local(bottom)
	if xr_camera and video.caption and video.caption.visible and not video.caption.text.is_empty():
		var anchor: Vector3 = video.caption.global_position if video.geometry == Geometry.Geometry.FLAT else video.projected_subtitles.plane_pose.origin
		var point := xr_camera.to_local(anchor)
		if point.z < -0.1: sample["subtitle_y"] = point.y * SeekOverlay.DEPTH / -point.z
	return sample

## Alpha source frame rate (RVM runs once per presented frame); MPV follows it live.
## Alpha mask edge (percent): feather and shrink, saved with the other video settings.
func _alpha_edge_value(key: String) -> float:
	var fallback: float = AlphaEdge.FEATHER_DEFAULT if key == "alpha_feather" else AlphaEdge.SHRINK_DEFAULT
	var value := float(settings.get_value("video", key, fallback))
	return clampf(value, 0.0, 100.0) if is_finite(value) else fallback

## A frame between two finished masks mixes them (on by default) or keeps the earlier one.
func _alpha_mask_blend() -> bool:
	return bool(settings.get_value("video", "alpha_mask_blend", true))

func _apply_alpha_edge(key: String, value: Variant) -> void:
	if not is_finite(float(value)): return
	settings.set_value("video", key, clampf(roundf(float(value)), 0.0, 100.0))
	if video: video.set_alpha_edge(_alpha_edge_value("alpha_feather"), _alpha_edge_value("alpha_shrink"))

## Headsets whose passthrough cameras are black and white keep the scene behind Alpha passthrough.
## The QIYU Dream Pro (iQIYI-A7-P / A7-B, memory variants) is one too; any VR700 runtime keeps it.
static func _alpha_keep_background_default(model: String) -> bool:
	var name := model.to_lower().replace(" ", "").replace("-", "").replace("_", "")
	return name in ["quest2", "oculusquest2", "metaquest2", "neo3", "piconeo3", "piconeo3link", "piconeo3pro", "piconeo3proeye", "iqiyia7p", "iqiyia7b"]

func _alpha_keep_background() -> bool:
	if settings.has_section_key("alpha", "keep_background"):
		return bool(settings.get_value("alpha", "keep_background"))
	if QiyuController.vr700: return true
	var model := str(android_report.get("model", ""))
	return _alpha_keep_background_default(OS.get_model_name() if model.is_empty() else model)

## The model size and Alpha rate a headset starts with until the user picks one. (The size stays out of the
## header: tools check that its quoted sizes there are exactly the RVM profiles.)
const LOW_END_ALPHA_PROFILE := "256x256"
func _alpha_profile_default() -> String:
	return LOW_END_ALPHA_PROFILE if low_end_gpu else video.AUTOMATIC_PROFILE

func _alpha_fps_default() -> int:
	if not low_end_gpu: return ALPHA_FPS_MODERN
	return LOW_END_ALPHA_FPS if _matte_backend() != MatteBackend.CPU else ALPHA_FPS_DEFAULT

func _alpha_profile() -> String:
	var value := str(settings.get_value("alpha", "profile", _alpha_profile_default()))
	return value if value in video.ALPHA_PROFILES else _alpha_profile_default()

func _alpha_fps() -> int:
	return clampi(int(settings.get_value("video", "alpha_fps", _alpha_fps_default())), ALPHA_FPS_LIMITS.x, ALPHA_FPS_LIMITS.y)

## While AI passthrough runs, a frame rate held under 45 for 3 s lowers the Alpha rate a step for
## this session only: RVM shares the GPU with the frames, and on Adreno 650 it starved them
## (drifting controllers). Not saved; the chosen rate returns when Alpha stops. Only for an XR2 Gen 1 class
## GPU that mattes on the GPU (user, 2026-12-09). Elsewhere it lowered the rate within seconds of every start
## and won nothing: a PICO Space Pro stayed at 28 fps through 20, 15 and 10 (log the eye buffers fill
## its GPU), and with the eye-buffer cut-out the picture waits for its mask, so the video fell to 10 fps too.
## With the model on the CPU (matte_backend.gd) fewer masks free no GPU time either. The first seconds of a
## session, when the model starts and frames hitch, do not count.
const ALPHA_GUARD_FPS := 45.0
const ALPHA_GUARD_GRACE := 5.0
var _alpha_guard_age := 0.0
const ALPHA_GUARD_SECONDS := 3.0
const ALPHA_GUARD_STEPS := [20, 15, 10]
var _alpha_guard_rate := 0
var _alpha_guard_slow := 0.0
func _guard_alpha_rate(delta: float) -> void:
	if not video or not platform_plugin or not PlatformMethods.supports(platform_plugin, "set_mpv_alpha_fps"): return
	var active: bool = low_end_gpu and _matte_backend() != MatteBackend.CPU and video.alpha_enabled and video.has_active_presentation()
	if not active:
		if _alpha_guard_rate > 0:
			_alpha_guard_rate = 0
			platform_plugin.set_mpv_alpha_fps(_alpha_fps())
		_alpha_guard_slow = 0.0
		_alpha_guard_age = 0.0
		return
	_alpha_guard_age += delta
	if _alpha_guard_age < ALPHA_GUARD_GRACE: return
	_alpha_guard_slow = _alpha_guard_slow + delta if Engine.get_frames_per_second() < ALPHA_GUARD_FPS else 0.0
	if _alpha_guard_slow < ALPHA_GUARD_SECONDS: return
	_alpha_guard_slow = 0.0
	var current := _alpha_guard_rate if _alpha_guard_rate > 0 else _alpha_fps()
	for step in ALPHA_GUARD_STEPS:
		if step < current:
			_alpha_guard_rate = step
			platform_plugin.set_mpv_alpha_fps(step)
			DiagnosticLog.record("alpha_rate_lowered", {"fps": Engine.get_frames_per_second(), "alpha_fps": step})
			return

func _apply_alpha_fps(value: Variant) -> void:
	if not is_finite(float(value)): return
	settings.set_value("video", "alpha_fps", clampi(roundi(float(value)), ALPHA_FPS_LIMITS.x, ALPHA_FPS_LIMITS.y))
	if PlatformMethods.supports(platform_plugin, "set_mpv_alpha_fps"):
		platform_plugin.set_mpv_alpha_fps(_alpha_fps())

var seek_policy_probe_result: Dictionary = {}
var pip_probe_result: Dictionary = {}

## Debug: the remapped fisheye picture as diagnostics/fisheye_readback.png (top row first).
func _save_fisheye_readback() -> void:
	var data: PackedByteArray = platform_plugin.take_fisheye_readback()
	if data.size() <= 8: Log.record("fisheye_readback", {"saved": false}); return
	var width := data.decode_u32(0); var height := data.decode_u32(4)
	var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, data.slice(8))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://diagnostics"))
	image.save_png("user://diagnostics/fisheye_readback.png")
	Log.record("fisheye_readback", {"saved": true, "size": [width, height]})

## Debug scene_nodes: nodes it hid, with their visibility before.
var _debug_hidden := {}

func _on_display_debug_command(_id: int, payload: String) -> void:
	_late.finish()
	var command: Variant = JSON.parse_string(payload)
	if not command is Dictionary: return
	if OS.is_debug_build():
		var first := Time.get_ticks_msec() >= _report_tooling_until
		_report_tooling_until = Time.get_ticks_msec() + REPORT_TOOLING_MS
		if first: _save_report()
	var operation := str(command.get("operation", ""))
	if operation == "web_browser_ui" and OS.is_debug_build():
		match str(command.get("step", "")):
			"open":
				_show_full_library()
				recent_menu._activate(recent_menu.NAV_BASE + recent_menu.Section.WEB)
				recent_menu.web_browser.open(str(command.get("url", "")))
			"window_state":
				var entries: Array = []
				for item in recent_menu.web_browser.windows.values():
					var page: Dictionary = item.page_layout()
					var effect: Variant = null
					if item.surface.layer and item.surface.layer.effects:
						effect = JSON.parse_string(str(item.surface.layer.effects.status(item.surface.layer.id)))
					entries.append({"id": item.window_id, "visible": item.visible, "mode": item.mode, "cinema": item.on_screen(),
						"toolbar_shown": item.toolbar_shown, "chrome_hidden": item.chrome_hidden(),
						"focused": item.is_focused(), "video_focused": item.is_video_focused(), "selecting": item.selecting,
						"beta_button_enabled": item._buttons.any(func(b): return b.target == recent_menu.web_browser.BASE + 18 and b.enabled),
						"size": [page.size.x, page.size.y], "position": [page.pose.origin.x, page.pose.origin.y, page.pose.origin.z],
						"scale": item.global_basis.get_scale().x, "surface_status": item.surface.status,
						"effects": effect, "depth_enabled": item.depth.enabled, "matte_enabled": item.depth.matte,
						"effect_state": item.depth.state, "effect_error": item.depth.error})
				var file := FileAccess.open("user://diagnostics/browser_windows.json", FileAccess.WRITE)
				if file: file.store_string(JSON.stringify({"request": command.get("request_key", ""), "windows": entries,
					"active": recent_menu.web_browser.active(), "opened": recent_menu.web_browser.opened,
					"beta_available": recent_menu.web_browser.beta_available(recent_menu.web_browser.data),
					"media_ready": recent_menu.web_browser.beta_media_ready(recent_menu.web_browser.data),
					"handoff_error": recent_menu.web_browser.handoff_error.get("message", ""),
					"web_vr": {"running": WebVr.running, "shown": web_vr.shown, "native": WebVr.status()},
					"handoff": recent_menu.web_browser.handoff,
					"waiting_pause": recent_menu.web_browser.handoff_waiting_pause, "resolver_pending": recent_menu.web_video.pending,
					"pause_token": recent_menu.web_browser.handoff_context.get("pause_token", 0)}))
			"web_vr":
				# "leave", "" for the real controllers, or web_vr.gd's scripted right hand.
				if str(command.get("url", "")) == "leave": _on_controller_button("menu_button", "left_hand"); _on_controller_release("menu_button", "left_hand")
				else: web_vr.scripted = PackedFloat32Array(Array(str(command.get("url", "")).split(",", false)).map(func(part): return float(part)))
			"handoff": recent_menu.web_browser.action(recent_menu.web_browser.BASE + 6)
			"close": recent_menu.web_browser.close(); recent_menu.refresh()
			"click":
				if recent_menu.web_browser.active():
					var browser: RefCounted = recent_menu.web_browser
					var host: Node = browser.windows.get(browser.focused_window)
					var layout: Dictionary = host.page_layout()
					var point := Vector3((clampf(float(command.get("x", 0.5)), 0, 1) - 0.5) * layout.size.x,
						(0.5 - clampf(float(command.get("y", 0.5)), 0, 1)) * layout.size.y, 0.2)
					var origin: Vector3 = layout.pose * point
					var direction: Vector3 = -layout.pose.basis.z
					# A real controller's tracking update must not cancel the diagnostic ray between down/up.
					var owner := "diagnostic_browser"
					var pressed: bool = browser.input_host().press_pointer(owner, origin, direction, true)
					await get_tree().create_timer(0.12).timeout
					var held: bool = browser.owns_pointer(owner, "trigger_click")
					browser.input_host().release_pointer(owner, origin, direction, true)
					var file := FileAccess.open("user://diagnostics/browser_click_" + str(command.request_key) + ".json", FileAccess.WRITE)
					if file: file.store_string(JSON.stringify({"request": command.request_key, "pressed": pressed, "held": held,
						"released": not browser.owns_pointer(owner, "trigger_click")}))
			"focus":
				# "x,y,w,h" in page UV, "video" for focus video, or empty to leave focus; the real drag's selection rules apply.
				var browser: RefCounted = recent_menu.web_browser
				if browser.active() and browser.windows.has(browser.focused_window):
					var host: Node = browser.windows[browser.focused_window]
					var Focus := preload("res://scripts/web_browser_focus.gd")
					var parts := str(command.get("url", "")).split(",")
					browser.focus_regions.erase(host.focus_tab())
					if parts[0] == "video": host.toggle_video_focus()
					elif parts.size() == 4:
						var corner := Vector2(float(parts[0]), float(parts[1]))
						var region: Rect2 = Focus.selection(corner, corner + Vector2(float(parts[2]), float(parts[3])), host.page_size)
						if Focus.valid(region): browser.focus_regions[host.focus_tab()] = region
					host.refresh(); browser.effects_changed.emit()
			"effect":
				var browser: RefCounted = recent_menu.web_browser
				var target := int(command.get("target", 0))
				if browser.active() and browser.windows.has(browser.focused_window) and target in [browser.BASE+16, browser.BASE+21, browser.BASE+25, browser.BASE+34]:
					browser.windows[browser.focused_window]._activate(target)
			"key": recent_menu.web_browser.action(int(command.get("target", 0)))
			"scroll":
				if recent_menu.web_browser.active(): recent_menu.stick_scroll(clampf(float(command.get("scroll", -1)), -1, 1), 0.1)
	elif operation == "seek_policy_ui" and OS.is_debug_build():
		var probe := preload("res://scripts/seek_policy_device_probe.gd").new()
		seek_policy_probe_result = probe.run(self, str(command.step), str(command.get("marker_id", "")))
		seek_policy_probe_result.request_key = str(command.request_key)
		video._write_debug_report()
	elif operation in ["display_quality", "supersampling", "sharpness"]:
		_on_setting_changed(operation, command.get("value", 0))
	elif operation == "diagnostic_log_save" and OS.is_debug_build():
		# Device probes: Settings' "Save log", written to Download/Thru3D/logs as a user's would be.
		_on_setting_changed("diagnostic_log", "save")
	elif operation in ["restart_app", "quit_app"]:
		_finish_app(operation == "restart_app")
	elif operation == "cloud_accounts":
		_show_recent_menu()
		recent_menu.section = recent_menu.Section.CLOUD
		recent_menu.account_panel.open("cloud", true)
	elif operation == "cloud_page_probe" and OS.is_debug_build():
		var probe := preload("res://scripts/cloud_page_probe.gd").new()
		add_child(probe)
		probe.start(platform_plugin)
	elif operation == "media_library_ui" and OS.is_debug_build():
		var probe := preload("res://scripts/media_server_device_probe.gd").new()
		add_child(probe)
		probe.start(self, command)
	elif operation == "display_menu":
		_show_recent_menu()
		recent_menu._leave_settings_page()
		recent_menu.section = recent_menu.Section.SETTINGS
		recent_menu.tab = recent_menu.DISPLAY_TAB
		recent_menu.refresh()
	elif operation == "player_menu":
		_show_player_menu()
	elif operation == "comic" and OS.is_debug_build():
		_comic_probe.run(self, command)
	elif operation == "photo_open" and OS.is_debug_build():
		# Photo performance probes: the folder's images in name order, starting at [name].
		var folder := str(command.get("folder", ""))
		var entries: Array = []
		for name in DirAccess.get_files_at(folder):
			if ImageInfo.is_image(name, name):
				entries.append({"uri": "file://" + folder.path_join(name), "title": name, "kind": "image"})
		entries.sort_custom(func(a, b): return str(a.title) < str(b.title))
		video.close_video()
		photo_active = true
		player_menu = photo_menu
		photo.layer_enabled = bool(command.get("layer", true))
		photo.open_image("file://" + folder.path_join(str(command.get("name", ""))), str(command.get("name", "")), entries)
		# Debug layout for this session only; the saved layout changes only through the menu.
		if int(command.get("layout", -1)) >= 0: photo.set_layout_mode(int(command.layout))
	elif operation == "book" and OS.is_debug_build():
		_late.need("book")
		# Reading-mode probes: open a book, turn, show controls, or script the wand over the pages
		# ("aim": [page widths from the spine, page heights from the centre], "press", "ms").
		if command.has("uri"): _open_book(str(command.uri), str(command.get("title", MediaUri.filename(str(command.uri)))))
		if command.has("turn"): book.turn(int(command.turn))
		if command.has("page"): book.go_to(int(command.page))
		if command.has("font"): book.set_font(int(command.font))
		if command.has("paper"): book.set_paper(int(command.paper))
		if command.has("single"): book.set_single(bool(command.single))
		if command.has("night"): book.set_night(bool(command.night))
		if command.has("light"): book.set_light(int(command.light))
		if command.has("warmth"): book.set_warmth(int(command.warmth))
		if command.has("spacing"): book.set_spacing(int(command.spacing))
		if command.has("paragraph"): book.set_paragraph(int(command.paragraph))
		if command.has("measure"): book.set_measure(int(command.measure))
		if command.has("auto_step"): book.set_auto_step(int(command.auto_step))
		if command.has("auto"): book.set_auto(bool(command.auto))
		if command.has("font_choice"): book.set_font_choice(str(command.font_choice))
		if command.has("read_speed"): book.narration.set_speed(int(command.read_speed))
		if command.has("read"): book.set_reading_aloud(bool(command.read))
		if command.has("turns") and command.turns is Dictionary:
			for way in command.turns: book.set_turn(str(way), bool(command.turns[way]))
		if command.has("section"): book.bar.section = str(command.section)
		if command.has("layer_order"): book.layers.debug_order(int(command.layer_order))
		if bool(command.get("mark", false)): book.toggle_mark()
		if command.has("search"):
			book.bar.open("search"); book.bar.editor.cancel(); book.bar.query = str(command.search); book.bar._run_search()
		# Device screenshots: the ring opens straight ahead, not where a controller on the desk points.
		if bool(command.get("bar_front", false)): book.wand.visible = false
		if command.has("bar"):
			if str(command.bar) == "hide": book.bar.dismiss()
			else: book.bar.open(str(command.bar))
		if command.has("leaf_sharp"): book.model.set_sharp(bool(command.leaf_sharp))
		if command.has("ray"):
			var ray_at: Array = command.ray
			_book_debug_ray = {"on": str(command.get("on", "book")), "at": Vector2(float(ray_at[0]), float(ray_at[1])),
				"until": Time.get_ticks_msec() + clampi(int(command.get("ms", 6000)), 0, 30000)}
		if command.has("trigger"):
			# The real button path, as a controller press: "down", "up", or "click" (down then up).
			# Marked external so an idle controller on the desk does not count as hands owning the input.
			var how := str(command.trigger)
			var action := str(command.get("button", "trigger_click"))
			_external_press = true
			if how in ["down", "click"]: _on_controller_button(action, "right_hand")
			if how in ["up", "click"]: _on_controller_release(action, "right_hand")
			_external_press = false
		if command.has("aim"):
			_book_probe = {"aim": Vector2(float(command.aim[0]), float(command.aim[1])), "press": bool(command.get("press", false)),
				"until": Time.get_ticks_msec() + clampi(int(command.get("ms", 3000)), 0, 20000)}
		print("BOOK_PROBE ", JSON.stringify({"active": book.active, "pages": book.count, "page": book.page, "message": book.message,
			"font": book.font, "single": book.single, "bar": book.bar.visible, "status": book.status_text(), "layers": book.layers.describe(), "marks": book.marks.size(), "bar_mode": book.bar.mode,
			"paper": book.paper, "night": book.night(), "light": book.light, "warmth": book.warmth, "spacing": book.spacing,
			"paragraph": book.paragraph, "measure": book.measure, "turns": book.turns, "auto": book.auto, "auto_step": book.auto_step,
			"reading": {"on": book.narration.on, "page": book.narration.cursor, "block": book.narration.index, "blocks": book.narration.blocks.size(),
				"voice": book.narration.voice(), "supported": book.narration.supported(), "speech": book.narration.speech_state},
			"fonts": {"variant": book.variant(), "choice": book.font_choice(), "laid": book._laid_font.get_file(),
				"state": book.fonts.state_of(book.font_choice()) if not book.font_choice().is_empty() else ""}}))
	elif operation == "archive_open" and OS.is_debug_build():
		# Comic archive/PDF probes: open the container (uri), later its [page]th image as the library does.
		var archives = recent_menu.archives
		if command.has("uri"):
			recent_menu.show(); archives.open({"uri": str(command.uri), "title": str(command.get("title", MediaUri.filename(str(command.uri))))})
		var pages: Array = archives.image_queue()
		var page := int(command.get("page", -1))
		if page >= 0 and page < pages.size():
			_on_library_chosen(str(pages[page].uri), str(pages[page].get("title", "")))
			if int(command.get("layout", -1)) >= 0: photo.set_layout_mode(int(command.layout))
		print("ARCHIVE_PROBE ", JSON.stringify({"pages": pages.size(), "opened": page >= 0 and page < pages.size(), "message": archives.message}))
	elif operation == "layer_flip" and OS.is_debug_build() and video.video_layer:
		video.video_layer.debug_image_layout = int(command.get("value", -2))
	elif operation == "alpha_blend_probe" and OS.is_debug_build():
		video.alpha_probe = int(command.get("value", 0))
		video._alpha_probe_uploaded = false
	elif operation == "passthrough_window" and OS.is_debug_build():
		# Unattended checks: {"rect": [x, y, w, h]} shows that window (panel-local metres, or yaw/pitch
		# radians on a sphere); {"draw": true} starts drawing; {"off": true} ends it.
		# {"aim": [x, y, z]} points a stand-in right-hand ray from the head while drawing.
		var aim: Array = command.get("aim", [])
		_window_debug_aim = Vector3(float(aim[0]), float(aim[1]), float(aim[2])) if aim.size() == 3 else Vector3.ZERO
		if command.get("off", false): _end_window_passthrough()
		elif _window_passthrough_possible():
			var values: Array = command.get("rect", [])
			if values.size() == 4: passthrough_window.saved[PassthroughWindow.kind_of(_window_target())] = Rect2(float(values[0]), float(values[1]), float(values[2]), float(values[3]))
			_begin_window_passthrough(bool(command.get("draw", false)))
		print("PASSTHROUGH_WINDOW ", JSON.stringify({"stage": passthrough_window.stage, "kind": passthrough_window.kind,
			"rect": [passthrough_window.rect.position.x, passthrough_window.rect.position.y, passthrough_window.rect.size.x, passthrough_window.rect.size.y],
			"applied": display.applied_passthrough, "keep_scenery": display.keep_scenery,
			"mask": video.video_layer.window_mask_applied if video.video_layer else false, "alpha_blend": video.video_layer.alpha_blend if video.video_layer else false}))
	elif operation == "key_color_pick" and OS.is_debug_build():
		# Unattended checks: {"open": true}, then {"hold": [x, y, z]} holds a stand-in right-hand trigger with
		# its ray that way from the head, {"release": true} lets go, {"cancel": true} is B.
		var toward: Array = command.get("hold", [])
		if command.get("open", false): _begin_key_pick()
		if toward.size() == 3 and key_picker.drawing():
			_window_debug_aim = Vector3(float(toward[0]), float(toward[1]), float(toward[2]))
			var from: Variant = _head_pose()
			if from is Transform3D: key_picker.press("right_hand", (from as Transform3D).origin + Vector3(0.15, -0.2, 0.0), _window_debug_aim.normalized())
		if command.get("release", false): key_picker.release("right_hand", null)
		if command.get("release", false) or command.get("cancel", false): _window_debug_aim = Vector3.ZERO
		if command.get("cancel", false): _end_key_pick(false)
		print("KEY_COLOR_PICK ", JSON.stringify({"open": key_picker.drawing(), "found": key_picker.found, "color": key_picker.color.to_html(false), "key": video.chroma.snapshot()}))
	elif operation == "layer_order" and OS.is_debug_build() and video.video_layer and video.video_layer._provider:
		video.video_layer._provider.debug_order = int(command.get("value", 0))
	elif operation == "scene_nodes" and OS.is_debug_build():
		# GPU breakdown of the scene around playback: record what is drawn, or hide/restore nodes by path.
		for path in command.get("hide", []):
			var hidden := get_node_or_null(NodePath(str(path)))
			if hidden is Node3D:
				if not _debug_hidden.has(hidden): _debug_hidden[hidden] = hidden.visible
				hidden.visible = false
		if command.get("restore", false):
			for hidden in _debug_hidden:
				if is_instance_valid(hidden): hidden.visible = _debug_hidden[hidden]
			_debug_hidden.clear()
		if command.get("list", false):
			var head := xr_camera.global_position if xr_camera else Vector3.ZERO
			var rows := []
			for found in get_tree().root.find_children("*", "GeometryInstance3D", true, false):
				var item := found as GeometryInstance3D
				if not item.is_visible_in_tree(): continue
				var material: Material = item.material_override
				if material == null and item is MeshInstance3D and item.mesh and item.mesh.get_surface_count() > 0: material = item.get_active_material(0)
				var shader := ""
				if material is ShaderMaterial and material.shader: shader = material.shader.resource_path.get_file() if not material.shader.resource_path.is_empty() else material.shader.resource_name
				elif material: shader = material.get_class()
				var size := item.get_aabb().size * item.global_transform.basis.get_scale()
				rows.append({"path": str(item.get_path()), "class": item.get_class(), "shader": shader, "size": [snappedf(size.x, 0.01), snappedf(size.y, 0.01), snappedf(size.z, 0.01)],
					"distance": snappedf(item.global_position.distance_to(head), 0.01), "transparency": item.transparency, "cast_shadow": item.cast_shadow})
			for start in range(0, rows.size(), 12): Log.record("scene_nodes", {"part": start / 12, "nodes": rows.slice(start, start + 12)})
			Log.record("scene_nodes_info", {"visible": rows.size(), "hidden_by_debug": _debug_hidden.size(),
				"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				"objects": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
				"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)})
	elif operation == "hide_menus" and OS.is_debug_build():
		# Device captures of the scene itself (layers, subtitles) without menus in front.
		recent_menu.dismiss(); player_menu.dismiss(); photo_menu.dismiss()
	elif operation == "menu_layers" and OS.is_debug_build() and menu_composition:
		menu_composition.set_active(bool(command.get("enabled", false)))
	elif operation == "menu_layer_filter" and OS.is_debug_build() and menu_composition:
		# value = supersampling + 10 * sharpening (0 off, 1 normal, 2 quality each).
		var code := int(command.get("value", 1))
		menu_composition.set_filter(code % 10, code / 10 % 10)
	elif operation == "perf_tune" and OS.is_debug_build():
		# Device A/B of frame pacing and idle cost; nothing is saved to user settings.
		if OS.has_feature("gaussian_bench") and command.has("ignore_hands"):
			_bench_ignore_hands = bool(command.ignore_hands)
		if bool(command.get("quiet", false)):
			var ready := true
			if background.choice == "christmas_cabin": ready = christmas_cabin != null and christmas_cabin.visible and _cabin_aligned
			elif background.choice == "magic_cottage": ready = cottage != null and cottage.visible and cottage.aligned
			var music_on: bool = christmas_cabin != null and christmas_cabin.has_node("Carol") and not christmas_cabin.get_node("Carol").stream_paused
			print("VP_IDLE_SCENE scene=%s ready=%s menu=%s music=%s video=%s" % [background.choice, ready, recent_menu.visible, music_on, video != null and not video.local_uri.is_empty()])
		if command.has("matte_model"):
			# Debug: which matting model runs, as the settings row does it.
			_on_setting_changed(MatteModel.KEY, str(command.matte_model))
			print("VP_MATTE_MODEL %s" % MatteModel.load_value(settings))
		if command.has("matte_backend"):
			# Debug: where the matting model runs, as the settings row does it.
			_on_setting_changed(MatteBackend.KEY, str(command.matte_backend))
			print("VP_MATTE_BACKEND %s chosen=%s" % [_matte_backend(), settings.has_section_key("alpha", MatteBackend.KEY)])
		if command.has("depth_model"):
			# Debug: which depth model runs, as the settings row does it.
			_on_setting_changed(DepthModel.KEY, str(command.depth_model))
			print("VP_DEPTH_MODEL %s cold=%s" % [DepthModel.load_value(settings), video.model_cold()])
		if command.has("depth_backend"):
			# The one exception: where the depth model runs, switched and saved exactly as the settings do it.
			_on_setting_changed(DepthBackend.KEY, str(command.depth_backend))
			print("VP_DEPTH_BACKEND %s cold=%s caption=%s" % [_depth_backend(), video.model_cold(), _video_loading_caption()])
		if video and command.has("portrait_enhanced"):
			video.portrait.enhanced = bool(command.portrait_enhanced)
			video._sync_portrait()
		if video and command.has("portrait_auto"):
			video.portrait.automatic = bool(command.portrait_auto)
			video.portrait.reset(); video._sync_portrait()
		if command.has("keepalive_ms") and menu_composition: menu_composition.keepalive_ms = int(command.keepalive_ms)
		if command.has("refresh_rate"): display.set_debug_refresh(float(command.refresh_rate))
		if video and command.has("perspective_zoom"):
			video.picture_perspective = bool(command.perspective_zoom)
		if video and command.has("view_zoom") and video.geometry == video.Geometry.Geometry.HALF_EQUIRECT:
			# Match the stick's pose without writing a diagnostic zoom to file memory.
			video.view_zoom = clampf(float(command.view_zoom), 0.0, video.ZOOM_LIMITS.y)
			video._center_on_view()
		if command.has("max_fps"): Engine.max_fps = int(command.max_fps)
		if command.has("fisheye_ppd") and video: video.debug_fisheye_density = float(command.fisheye_ppd)
		if command.has("fisheye_readback") and PlatformMethods.supports(platform_plugin, "request_fisheye_readback"):
			platform_plugin.request_fisheye_readback(int(command.fisheye_readback))
		if bool(command.get("fisheye_readback_save", false)) and PlatformMethods.supports(platform_plugin, "take_fisheye_readback"):
			_save_fisheye_readback()
		if command.has("perf_level"): display.debug_performance_level = str(command.perf_level); display.apply_performance_levels()
		if command.has("backdrop_last"): display.set_backdrop_last(bool(command.backdrop_last))
		if command.has("render_fraction"): display.set_render_fraction(float(command.render_fraction))
		if command.has("backdrop_hidden"): display.set_backdrop_hidden(bool(command.backdrop_hidden))
		if command.has("foveation"): display.set_foveation(int(command.foveation))
		if command.get("concert_probe") is Dictionary:
			load("res://scripts/environments/galaxy_concert/probe.gd").run(self,command.concert_probe)
		if command.has("cinema_probe") and cinema_environment: cinema_environment.set_debug_shader_probe(int(command.cinema_probe))
		if command.has("beach_probe") and beach_environment and beach_environment.beach: beach_environment.beach.debug_probe(command.beach_probe)
		if command.has("beach_probe") and beach_environment and command.beach_probe.has("seat"): beach_environment._sit(str(command.beach_probe.seat))
		if command.has("hold_controls"): _debug_hold_controls = bool(command.hold_controls)
		# Reverse playback without a hand: toggle is the bar's button, hold and release are the key's.
		if video and command.has("reverse"):
			var asked := str(command.reverse)
			var why: String = video.reverse.reason()
			var done: bool = video.reverse.toggle() if asked == "toggle" else video.reverse.start(true) if asked == "hold" else false
			if asked == "release": video.reverse.release(); done = true
			print("VP_REVERSE %s done=%s active=%s playing=%s at=%d state=%s why=%s" % [asked, done, video.reversing, video.requested_play,
				video.reverse.position_ms if video.reversing else video.control.observed_position_ms, video.platform.mpv_reverse_state(video.media.session_id), why])
		# First-use scene warm-up: forget which scenes warmed, or time every material group on its own.
		if command.has("shader_warm_reset") and shader_warmup: shader_warmup.forget_all()
		if command.has("shader_warm_probe") and shader_warmup: shader_warmup.probe = bool(command.shader_warm_probe)
		# Space lock without walking: offset (head-local metres) puts the anchor where a step would leave it.
		if video and command.get("space_lock_probe") is Dictionary:
			var probe: Dictionary = command.space_lock_probe
			if probe.has("enabled"): video.set_space_lock(bool(probe.enabled))
			if probe.has("radius"): video.space_lock.radius = video.SpaceLock.clamp_radius(float(probe.radius))
			if probe.get("offset") is Array and video.view_camera:
				var head: Transform3D = video.view_camera.global_transform
				var offset: Array = probe.offset
				video.space_lock.anchor = head.origin + head.basis * Vector3(float(offset[0]), float(offset[1]), float(offset[2]))
			Log.record("space_lock_probe", {"enabled": video.space_lock.enabled, "radius": video.space_lock.radius,
				"anchor": str(video.space_lock.anchor), "head": str(video.view_camera.global_position if video.view_camera else Vector3.ZERO)})
		# Picture quality mode and its grade for this run only (the copy joins at the next reopen).
		if video and command.has("picture_quality"): video.set_picture_quality(bool(command.picture_quality))
		if video and command.has("picture_sharpness"): video.picture_sharpness = float(command.picture_sharpness)
		if video and command.has("picture_upscale"): video.picture_upscale = int(command.picture_upscale)
		if video and command.has("picture_denoise"): video.picture_denoise = int(command.picture_denoise)
		if video and command.has("picture_interpolation"): video.picture_interpolation = bool(command.picture_interpolation)
		if video and command.has("picture_interpolation_limit"): video.picture_interpolation_limit = bool(command.picture_interpolation_limit)
		if video and command.has("picture_anime4k"): video.picture_anime4k = bool(command.picture_anime4k)
		if video and command.has("picture_anime4k_mode"): video.picture_anime4k_mode = int(command.picture_anime4k_mode)
		if video and command.has("picture_anime4k_tier"): video.picture_anime4k_tier = int(command.picture_anime4k_tier)
		if video and command.has("picture_mono"): video.picture_mono = bool(command.picture_mono)
		if video and command.has("picture_mono_style"): video.picture_mono_style = int(command.picture_mono_style)
		if video and command.has("picture_mono_grain"): video.picture_mono_grain = int(command.picture_mono_grain)
		if video and command.get("grade") is Dictionary:
			for key in command.grade: video.color_grade.adjust(str(key), command.grade[key])
			video.color_grade.apply(video.material)
		if command.has("relight"): _on_setting_changed("passthrough_relight", bool(command.relight))
		if command.has("atmosphere") and atmosphere: atmosphere.command("image" if photo_active else "global", "theme", str(command.atmosphere))
		for key in ["ambient_range", "ambient_brightness"]:
			if command.has(key): _on_playback_adjustment(key, float(command[key]))
		if command.has("menu_target") and player_menu: player_menu._activate(int(command.menu_target))
		if command.has("relight_parts") and passthrough_relight: passthrough_relight.debug_parts.merge(command.relight_parts, true)
		if command.has("relight_look") and passthrough_relight: passthrough_relight.debug_look = command.relight_look
		if command.get("relight_tune") is Dictionary and passthrough_relight: passthrough_relight.tune(command.relight_tune)
		if command.has("relight_state") and passthrough_relight: DiagnosticLog.record("passthrough_relight_state", passthrough_relight.snapshot())
		if command.has("film_light_interval") and cinema_film_light and int(command.film_light_interval) in [-1,0,33,80]:
			cinema_film_light.debug_interval_ms = int(command.film_light_interval)
		if command.has("film_light_state") and cinema_film_light: DiagnosticLog.record("cinema_film_light_state", cinema_film_light.snapshot())
		if command.has("relief_foveation"): display.debug_relief_foveation = int(command.relief_foveation); display._apply_foveation()
		# Eye-buffer video cost: the plain-playback fast path on or off (on by default).
		if video and command.has("plain_fast_path"): video.material.set_shader_parameter("plain_fast_path", bool(command.plain_fast_path))
		if command.has("plain_shader"): preload("res://scripts/pair_texture_binding.gd").plain_shader_enabled = bool(command.plain_shader)
		if command.has("depth_shader"): preload("res://scripts/pair_texture_binding.gd").depth_shader_enabled = bool(command.depth_shader)
		if video and command.has("plain_footprint_taps"): video.material.set_shader_parameter("plain_footprint_taps", int(command.plain_footprint_taps))
		if command.has("color_levels"): preload("res://scripts/mpv_video_display.gd").debug_color_levels = int(command.color_levels)
		if command.has("render_scale") and display.xr != null and "render_target_size_multiplier" in display.xr:
			display.xr.render_target_size_multiplier = float(command.render_scale)
		if video and video.video_layer:
			if command.has("latch_lead_us"): video.video_layer.latch_lead_ns = int(command.latch_lead_us) * 1000
			if command.has("cadence"): video.video_layer.set_cadence_enabled(bool(command.cadence))
		# Measure the user's path: debug commands otherwise keep the periodic debug reports running.
		if bool(command.get("quiet", false)):
			_report_tooling_until = -1
			if video: video.set_deferred("_debug_request", 0)
	elif operation == "scene_import" and OS.is_debug_build():
		# Experimental user-scene import bench; loaded on demand so normal runs never touch it.
		var importer := get_node_or_null("SceneImportDebug")
		if importer == null:
			importer = (load("res://scripts/scene_import/scene_import_debug.gd") as GDScript).new()
			importer.name = "SceneImportDebug"
			add_child(importer)
		importer.run(self, command)
	elif operation == "perf_sample" and OS.is_debug_build():
		var sampler := preload("res://scripts/perf_sample_probe.gd").new()
		add_child(sampler)
		sampler.start(str(command.get("label", "sample")).validate_filename(), float(command.get("seconds", 10.0)))
	elif operation == "menu_layer_holes" and OS.is_debug_build() and menu_composition:
		menu_composition.set_debug_holes(bool(command.get("enabled", true)))
	elif operation == "stick" and OS.is_debug_build():
		# Hold one stick at (x, y) for ms milliseconds; then it returns to center.
		var hand := "left_hand" if str(command.get("hand", "right")) == "left" else "right_hand"
		_debug_sticks[hand] = [Vector2(float(command.get("x", 0.0)), float(command.get("y", 0.0))), Time.get_ticks_msec() + clampi(int(command.get("ms", 100)), 16, 10000)]
	elif operation == "library_open" and OS.is_debug_build():
		# Device probes: open a file exactly as choosing it in the library does (layout from the
		# name, saved per-file settings, history), unlike "open", which drives the player directly.
		var uri := str(command.get("uri", ""))
		if not uri.is_empty(): _on_library_chosen(uri, str(command.get("title", MediaUri.filename(uri))))
	elif operation == "menu_action" and OS.is_debug_build():
		# Device probes: a player-menu action by name, as its button would send it.
		if str(command.get("target", "")) == "capture_cancel": capture_overlay._activate(capture_overlay.CANCEL)
		else: _on_menu_action(str(command.get("target", "")))
	elif operation == "cast_status" and OS.is_debug_build():
		# An explicit whitelist keeps sender identities, PINs and media offers out of device reports.
		var report := {"request": str(command.get("request_key", ""))}
		var receiver: Dictionary = cast_session.snapshot()
		for key in ["enabled", "airplay_state", "miracast_supported", "miracast_state"]:
			report[key] = receiver.get(key)
		report["dlna_error"] = str(receiver.get("error", ""))
		var mirror: Dictionary = airplay_session.status if is_instance_valid(airplay_session) else {}
		for key in ["active", "protocol", "frames", "submitted_frames", "video_inputs", "width", "height", "target_width", "target_height", "audio_bytes", "muted", "foreground", "error", "audio_error"]:
			report[key] = mirror.get(key)
		report["miracast_error"] = str(receiver.get("miracast_error", ""))
		DirAccess.make_dir_recursive_absolute("user://diagnostics")
		var file := FileAccess.open("user://diagnostics/cast_status.json", FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(report))
	elif operation == "co_watch" and OS.is_debug_build() and co_watch != null:
		# Room tests on an unworn headset: an action, then the room as the menu sees it, with
		# where each avatar is in the scene's frame and where the viewer's head is.
		if command.get("action") is Dictionary:
			co_watch.command(command.action)
		var report: Dictionary = co_watch.snapshot()
		report["request"] = str(command.get("request_key", ""))
		report["background"] = background.choice
		report["locked"] = room_scene_locked
		report["placed"] = co_watch._placed
		var frame: Variant = co_watch.frame()
		if frame is Transform3D:
			report["head"] = var_to_str((frame as Transform3D).affine_inverse() * xr_camera.global_position)
		report["avatars"] = co_watch.debug_avatars()
		report["voice_detail"] = co_watch.voice.report()
		report["share"] = co_watch.share.report()
		DirAccess.make_dir_recursive_absolute("user://diagnostics")
		var file := FileAccess.open("user://diagnostics/co_watch.json", FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(report))
	elif operation == "pip_probe" and OS.is_debug_build():
		pip_probe_result = preload("res://scripts/video_pip_device_probe.gd").new().run(self, command)
	elif operation == "menu_nav" and OS.is_debug_build():
		_debug_menu_nav(str(command.get("target", "")))
	elif operation == "menu_bench" and OS.is_debug_build():
		if str(command.get("profile", "")) == "library_path_tree":
			var probe := preload("res://scripts/library_path_device_probe.gd").new()
			add_child(probe)
			probe.run(self, str(command.get("request_key", "")))
			return
		var bench := preload("res://scripts/menu_bench_probe.gd").new()
		add_child(bench)
		bench.start(self, str(command.get("profile", "run")).validate_filename())
	elif operation == "photo_depth" and OS.is_debug_build() and photo_active:
		photo.set_depth(bool(command.get("enabled", false)))
	elif operation == "photo_menu_status" and OS.is_debug_build() and photo_active:
		# The status line and the 3D busy ring as the photo menu would draw them now (metacam cannot see the menu layer).
		photo_menu._state = photo.snapshot()
		print("VP_PHOTO_MENU status=%s busy=%s cold=%s" % [photo_menu._photo_status(), photo_menu._depth_preparing(), photo_menu._state.get("depth_cold", false)])
	elif operation == "photo_inspect" and OS.is_debug_build() and photo_active:
		# Magnifier probes: open/close it and place its crop (picture UV, top-first).
		if bool(command.get("enabled", true)) != photo.inspect: photo.toggle_inspect()
		if photo.inspect and command.has("x"):
			photo.crop_center = Vector2(float(command.x), float(command.get("y", 0.5)))
			photo._update_inspect()
	elif operation == "photo_portrait" and OS.is_debug_build() and photo_active:
		photo.set_portrait(bool(command.get("enabled", true)))
	elif operation == "photo_step" and OS.is_debug_build() and photo_active:
		photo.navigate(1 if float(command.get("value", 1.0)) >= 0.0 else -1)

## Debug navigation for device menu probes: "section:N", "tab:N", "scroll:F", "click:TEXT" (first
## button whose labels contain TEXT) or "list" (logs the visible button labels).
func _debug_menu_nav(target: String) -> void:
	if not recent_menu.visible: _show_recent_menu()
	var parts := target.split(":", true, 1)
	var argument := parts[1] if parts.size() > 1 else ""
	var buttons: Array = []
	for button in recent_menu._buttons:
		if not is_instance_valid(button.node): continue
		var texts := PackedStringArray()
		for label in button.node.find_children("*", "Label3D", true, false):
			if not label.text.is_empty(): texts.append(label.text)
		buttons.append({"target": button.target, "text": " ".join(texts)})
	match parts[0]:
		"section": recent_menu._activate(recent_menu.NAV_BASE + int(argument))
		"tab": recent_menu._activate(recent_menu.TAB_BASE + int(argument))
		"scroll":
			recent_menu.scroll = float(argument); recent_menu.refresh()
		"click":
			for button in buttons:
				if argument in button.text:
					recent_menu._activate(button.target); break
		# Icon-only buttons (the cloud "+" and similar) have no text to match.
		"target": recent_menu._activate(int(argument))
		"list": print("MENU_NAV ", JSON.stringify(buttons.map(func(b): return b.text).filter(func(t): return not t.is_empty())))
		"targets": print("MENU_NAV ", JSON.stringify(buttons.map(func(b): return [b.target, b.text])))

var _finishing_app := false
func _on_app_action(operation: String, menu: Node3D) -> void:
	# Let the executing state reach the compositor before saving and closing media.
	await get_tree().process_frame
	await get_tree().process_frame
	if not _finish_app(operation == "restart_app") and is_instance_valid(menu): menu.app_actions.failed()

## Only Settings writes the startup choice, even if the footer has already selected that mode.
func _switch_gaze_pinch(on: bool, remember: bool) -> void:
	if doodle and doodle.active: return
	if not gaze_pinch.offered(): return
	if gaze_pinch.choose(on, remember): _clear_hand_feedback()
	if remember and bool(settings.get_value("ui", "eye_pointing", true)) != on:
		settings.set_value("ui", "eye_pointing", on)
		settings.save(settings_path)
	if recent_menu and recent_menu.controls_page.active(): recent_menu._draw()
	_refresh_session_controls()

## `trial` makes this restart, and no other launch, try the runtime's hand interaction (hand_trial.gd).
func _finish_app(restart: bool, trial: bool = false) -> bool:
	if _finishing_app: return true
	if puzzle_game and puzzle_game.active:
		puzzle_game.show_panel(true)
		if not puzzle_game.save_now(): return false
	if photo and _gallery_save_after > 0: _save_photo_adjustments()
	_save_playback_adjustments()
	if settings.save(settings_path) != OK: return false
	_finishing_app = true
	video.close_video()
	photo.close_image()
	DiagnosticLog.record("app_restart" if restart else "app_close")
	if PlatformMethods.supports(platform_plugin, "finish_app"):
		if restart and trial: hand_trial.arm()
		platform_plugin.finish_app(restart)
	else:
		if restart: OS.set_restart_on_exit(true)
		get_tree().quit()
	return true

var _focus_in_deferred := false

func _notification(what: int) -> void:
	# Godot sends FOCUS_IN from the render thread's event queue before the EGL context is current
	# again: a menu rebuilt here would get GPU buffers 0 and crash the next draw.
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and not _focus_in_deferred:
		_deferred_focus_in.call_deferred(); return
	var usage := preload("res://scripts/session_usage.gd")
	if what == NOTIFICATION_APPLICATION_PAUSED: usage.suspend("paused", true)
	elif what == NOTIFICATION_APPLICATION_RESUMED: usage.suspend("paused", false)
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT: usage.suspend("focus", true)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN: usage.suspend("focus", false)
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]: ChineseInput.close("", true)
	elif what in [NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN] and I18n.choice == "auto":
		var previous_language := I18n.language
		I18n.use("auto"); ChineseInput.configure(ChineseInput.selected)
		if previous_language != I18n.language:
			for menu in [recent_menu, player_menu, photo_menu, music_menu]:
				if is_instance_valid(menu) and menu.visible: menu.refresh()
	if puzzle_game and puzzle_game.active and what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		puzzle_game.show_panel(true)
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		preload("res://scripts/translation_service.gd").flush(true)
		if is_instance_valid(recent_menu):
			recent_menu.checkpoint_browse()
			if recent_menu is LibraryMenu: recent_menu.thumbnail_prefetch.cancel()
		if photo: photo.autoplay.reset()
		if photo_menu: photo_menu.online.cancel()
		_background_app_paused = true
		if _concert_active():
			concert_environment.sound_available = false
			concert_environment._model.sound.silence()
		_sync_login_window()
		if is_instance_valid(doodle) and doodle.active:
			doodle.suspend()
			doodle.store.flush()
		if background_audio: _sync_background_audio()
		if background_audio:
			background_audio.save_settings(settings); _save_background_preferences()
	elif what in [NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN]:
		_background_app_paused = false
		if background_audio: _sync_background_audio()
	if favorites and what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_RESUMED]:
		favorites.focus_changed(what == NOTIFICATION_APPLICATION_RESUMED, Time.get_ticks_msec())
	if what == NOTIFICATION_APPLICATION_PAUSED and _audio_save_after > 0: _save_audio_preferences()
	if what == NOTIFICATION_APPLICATION_PAUSED and video: video.checkpoint_playback()
	if what == NOTIFICATION_APPLICATION_PAUSED and photo and _gallery_save_after > 0:
		_save_photo_adjustments()

func _deferred_focus_in() -> void:
	_focus_in_deferred = true; _notification(NOTIFICATION_APPLICATION_FOCUS_IN); _focus_in_deferred = false

## A voice download moved on: wherever its card is open it is drawn again, and what waited for it starts.
func _tick_narration_models() -> void:
	var news: String = video.narration.poll_models()
	if news.is_empty(): return
	video.changed.emit()
	if news == video.narration.Models.READING and photo and photo.comic.enabled: photo.comic.configure()
	if recent_menu and recent_menu.visible and not recent_menu.has_pointer_capture() and (recent_menu.voice_manager.opened or recent_menu.settings_page == "voices"): recent_menu.refresh()
	if photo_menu and photo_menu.visible and not photo_menu.has_pointer_capture(): photo_menu.refresh()
	if book and book.visible and book.bar.visible: book.bar.refresh()

func _photo_menu_state() -> Dictionary:
	var state: Dictionary = photo.snapshot() if photo else {}
	state["camera_review"] = photo != null and photo.camera_review
	state["grip_rotation"] = bool(settings.get_value("ui", "grip_rotation", false))
	state["screen_rotation"] = photo.screen_rotation if photo else 0.0
	# Keep per-frame depth telemetry in the diagnostic snapshot.
	state.erase("animation_depth")
	state["alpha_keep_background"] = _alpha_keep_background()
	if photo and video:
		video.narration.voice_manager_snapshot() # Refresh the shared saved-voice catalogue.
		state.merge(photo.comic.preferences.snapshot(video.narration.snapshot().get("narration_personal_voices", [])))
		state.merge(photo.comic.translation.snapshot())
		state.narration_models = video.narration.model_cards()
		state.merge({"comic_enabled": photo.comic.enabled, "comic_supported": photo.comic.available(), "comic_state": photo.comic.state, "comic_voiceless": photo.comic.voiceless(), "comic_speech": photo.comic.speech_state, "comic_ready_audio": photo.comic.ready_audio, "comic_readable": photo.comic.readable_count(), "comic_candidates": photo.comic.candidate_count()})
	if background_audio: state.merge(background_audio.snapshot())
	if scenery and photo:
		state.merge(scenery.current_image_state(photo.background_source()), true)
	if photo and ui_prefs.modern(): state["bar_shortcuts"] = {"rotate": photo.can_rotate_image() and not photo.inspect}
	return state

func _sync_background_audio() -> void:
	if background_audio:
		var has_video: bool = video != null and not video.local_uri.is_empty() and video.media.state not in ["closed", "failed"]
		if puzzle_game and puzzle_game.active and puzzle_game.session!=null: has_video=false
		if (pc_desktop and pc_desktop.active) or web_vr.shown: has_video = true
		var focused := _input_focused() and not _background_app_paused
		background_audio.set_context(has_video, focused)
		if is_instance_valid(christmas_cabin):
			var available: bool = background_audio.allows_scene_music() and not photo_active and not (book and book.active)
			if available and recent_menu is LibraryMenu and recent_menu.web_browser.opened: available = false
			christmas_cabin.sync_music(available, focused)
		background_audio.set_speech_gain(1.0 - photo.comic.preferences.duck / 100.0 if photo and photo_active and photo.comic.speech_state == "speaking" else 1.0)

func _on_background_audio_changed() -> void:
	if is_instance_valid(doodle) and doodle.active: doodle.refresh_music()
	if is_instance_valid(music_menu) and music_menu.is_inside_tree(): music_menu.refresh_values()
	if is_instance_valid(video_menu) and video_menu.is_inside_tree() and video_menu.visible and not video_menu.has_pointer_capture(): video_menu.refresh_values()
	if is_instance_valid(photo_menu) and photo_menu.is_inside_tree() and photo_menu.visible and not photo_menu.has_pointer_capture(): photo_menu.refresh_values()
	if is_instance_valid(recent_menu) and recent_menu.is_inside_tree() and recent_menu.visible: recent_menu.refresh_background_audio()
	if book and book.bar.visible and book.bar.music_quick: book.bar.music_quick.redraw(background_audio.snapshot())

func _on_background_preferences_changed() -> void:
	background_audio.save_settings(settings)
	_background_save_after = Time.get_ticks_msec() + 350

func _save_background_preferences() -> void:
	_background_save_after = 0
	settings.save(settings_path)

func _begin_pip_image(window: Node3D) -> void:
	_pip_image_target = weakref(window)
	if not Engine.has_singleton("QuestPlayer"):
		if not _pip_image_dialog:
			_pip_image_dialog = FileDialog.new(); _pip_image_dialog.use_native_dialog = true
			_pip_image_dialog.access = FileDialog.ACCESS_FILESYSTEM; _pip_image_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			_pip_image_dialog.filters = PackedStringArray([",".join(ImageInfo.EXTENSIONS.map(func(ext): return "*."+ext))+";Images"])
			_pip_image_dialog.file_selected.connect(func(path): _on_pip_image_selected(path, path.get_file()))
			_pip_image_dialog.canceled.connect(_on_pip_image_cancelled)
			add_child(_pip_image_dialog)
		_pip_image_dialog.popup_centered_ratio(0.8); return
	_show_full_library()
	recent_menu.begin_image_picker()

## The reader asked for a picture under the words: the library's image picker, then back to the book.
var _book_picture_pick := false

func _begin_book_picture() -> void:
	if not book or not book.active or not recent_menu is LibraryMenu: return
	book.bar.dismiss()
	_book_picture_pick = true
	_show_full_library()
	recent_menu.begin_image_picker()

func _end_book_picture(uri: String) -> void:
	_book_picture_pick = false
	if recent_menu.visible: recent_menu.dismiss()
	if not book or not book.active: return
	if not uri.is_empty(): book.choose_picture(uri)
	book.bar.section = "look"; book.bar.open("settings")

func _on_pip_image_selected(uri: String, title: String) -> void:
	if _book_picture_pick: _end_book_picture(uri); return
	var window: Node3D = _pip_image_target.get_ref() if _pip_image_target else null
	_pip_image_target = null
	if is_instance_valid(window) and video and not photo_active: video.pip.load_image(window, uri, recent_menu.selected_pdf.duplicate(), title)
	_show_player_menu()

func _on_pip_image_cancelled() -> void:
	if _book_picture_pick: _end_book_picture(""); return
	_pip_image_target = null
	_show_player_menu()

func _begin_subtitle_browse() -> void:
	if _subtitle_browse_session > 0 or not video or not recent_menu is LibraryMenu: return
	_subtitle_browse_session = video.media.session_id
	_subtitle_browse_secondary = video.dual_subtitles.editing_secondary
	var location: Variant = settings.get_value("subtitles", "browse_location", {})
	_show_full_library()
	recent_menu.begin_subtitle_picker(location if location is Dictionary else {}, video.subtitle_picker_filename())

func _on_subtitle_selected(uri: String, _title: String, location: Dictionary) -> void:
	var id := _subtitle_browse_session
	if id <= 0: return
	_subtitle_browse_session = 0
	settings.set_value("subtitles", "browse_location", location); settings.save(settings_path)
	if video and id == video.media.session_id and (not _subtitle_browse_secondary or video.dual_subtitles.enabled): video.select_subtitle_uri(uri, false, _subtitle_browse_secondary)
	_return_from_subtitle_picker()

func _on_subtitle_picker_cancelled() -> void:
	if _subtitle_browse_session <= 0: return
	_subtitle_browse_session = 0
	_return_from_subtitle_picker()

func _return_from_subtitle_picker() -> void:
	_show_player_menu()
	if player_menu:
		player_menu.section = 0; player_menu._subtitle_open = true; player_menu.refresh()

func _begin_audio_import(destination: String) -> void:
	if _audio_import_pending: return
	_audio_import_pending = true; _audio_import_playlist = destination
	if not Engine.has_singleton("QuestPlayer"):
		if not _audio_file_dialog:
			_audio_file_dialog = FileDialog.new(); _audio_file_dialog.use_native_dialog = true
			_audio_file_dialog.access = FileDialog.ACCESS_FILESYSTEM; _audio_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
			_audio_file_dialog.filters = PackedStringArray([",".join(BackgroundAudio.Catalog.DESKTOP_EXTENSIONS.map(func(ext): return "*." + ext)) + ";Audio"])
			_audio_file_dialog.files_selected.connect(func(paths):
				var files: Array = []
				for path in paths: files.append({"uri": path, "title": str(path).get_file()})
				_on_audio_import_selected(files))
			_audio_file_dialog.canceled.connect(_on_audio_import_cancelled)
			add_child(_audio_file_dialog)
		_audio_file_dialog.popup_centered_ratio(0.7)
		return
	music_menu.dismiss(); _show_full_library()
	recent_menu.begin_audio_import()

func _on_audio_import_selected(files: Array) -> void:
	if not _audio_import_pending: return
	var destination := _audio_import_playlist
	_audio_import_pending = false; _audio_import_playlist = ""
	background_audio.import_tracks(files, destination)
	_show_music_menu(false, true)

func _on_audio_import_cancelled() -> void:
	if not _audio_import_pending: return
	_audio_import_pending = false; _audio_import_playlist = ""
	_show_music_menu(false, true)

func _show_music_management(from_photo: bool, from_video: bool = false) -> void:
	_show_music_menu(from_photo)
	_music_return_video = from_video
	if music_menu:
		music_menu.compact = false; music_menu.refresh(); _place_menu(music_menu)

func _show_music_menu(mini: bool = false, restore: bool = false) -> void:
	if not music_menu: return
	if not restore:
		_music_return_photo = mini and photo_active
		_music_return_video = false
		_music_return_book = false
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	if photo: photo.gallery.cancel_all()
	if recent_menu: recent_menu.dismiss()
	if player_menu: player_menu.dismiss()
	if restore: music_menu.visible = true; music_menu.refresh()
	else: music_menu.open(mini)
	_place_menu(music_menu); _menu_touched_ms = Time.get_ticks_msec()

func _choose_directory_playlist(files: Array) -> void:
	if files.is_empty(): return
	recent_menu.visible = false
	stick_controls.suspend()
	music_menu.choose_directory_destination(files)
	_place_menu(music_menu)

func _import_directory_music(destination: String, files: Array) -> void:
	recent_menu.directory_music.cancel_selection()
	_close_music_menu()
	background_audio.import_tracks(files, destination, true)

## The full music player opened from the reading ring; closing it goes back to the book.
func _show_book_music() -> void:
	book.bar.dismiss()
	_show_music_management(false)
	_music_return_book = true

func _close_music_menu() -> void:
	if music_menu and not music_menu.directory_files.is_empty():
		music_menu.dismiss()
		stick_controls.suspend()
		recent_menu.visible = true; recent_menu.refresh(); _place_menu(recent_menu)
		return
	if music_menu: music_menu.dismiss()
	stick_controls.suspend()
	if doodle and doodle.active and doodle.music_open:
		doodle.return_from_music(); return
	if puzzle_game and puzzle_game.active and puzzle_game.music_open:
		puzzle_game.return_from_music(); return
	if _music_return_book and book and book.active:
		_music_return_book = false; book.bar.open(); return
	if (_music_return_photo and photo_active) or (_music_return_video and not photo_active and _has_open_media()): _show_player_menu()
	else: _show_full_library()

func _favorite_target() -> Dictionary:
	# The open book is what the favourite star means while it is read.
	if book and book.active and not book.uri.is_empty():
		return {"uri": book.uri, "title": book.title, "kind": "book", "location": MediaLocation.infer(book.uri)}
	var viewer := _viewer()
	if viewer == null or viewer.local_uri.is_empty(): return {}
	if photo_active and photo.archive_mode:
		var container := MediaLocation.clean(photo.archive_entry.get("location", {}))
		if photo.archive_entry.get("kind") == "book" or preload("res://scripts/pdf_pages.gd").komga(photo.archive_origin):
			return {"uri":photo.archive_origin,"title":photo.archive_entry.title,"kind":"book","location":container}
		if container.is_empty(): return {}
		return {"uri":MediaLocation.folder_uri(container), "title":MediaLocation.folder_title(container), "kind":"folder", "location":container}
	var location: Dictionary = viewer.source_location if not viewer.source_location.is_empty() else MediaLocation.infer(viewer.local_uri)
	return {"uri":viewer.local_uri, "title":viewer.display_name, "kind":"image" if photo_active else "video", "location":location}

func _favorite_state() -> Dictionary:
	var target := _favorite_target()
	var enabled := not target.is_empty()
	if photo_active and photo and not (book and book.active): enabled = enabled and not photo.loading and (photo.gallery.mode in [0, 1, 4] or photo.gallery.wrapping() or photo.gallery.focus >= 0)
	return {"enabled": enabled, "selected": favorites.contains(target.uri) if enabled else false, "locked": favorites.locked}

func _toggle_favorite() -> void:
	if not (book and book.active) and not photo_active and video and video.cast_token > 0: return
	if not _favorite_state().enabled: return
	if favorites.locked:
		_show_recent_menu(); recent_menu.collections.open_password("unlock", _toggle_favorite); return
	var target := _favorite_target()
	var shelf := {}
	var reading := {}
	if target.kind == "book" and recent_menu is LibraryMenu:
		var selected: Dictionary = recent_menu.collections.selected_entry
		if selected.get("uri") == target.uri and str(target.uri).begins_with("medialib://"):
			shelf = preload("res://scripts/komga_favorites.gd").metadata(selected.get("shelf",selected))
			if not recent_menu.collections.selected_location.is_empty(): target.location = recent_menu.collections.selected_location
		if photo_active and photo.archive_mode:
			reading = {"mode":"magazine" if photo.magazine.active() else "single","rtl":photo.magazine.right_to_left}
			if photo.gallery.wrapping(): reading.wrap = photo.wrap.state().kind
	if not favorites.toggle(target.uri, target.title, target.kind, target.location, shelf, reading):
		recent_menu.status = favorites.last_error
		if player_menu: player_menu.show_favorite_feedback(favorites.last_error)
		if book and book.active: book.tell(favorites.last_error)

## A song playing from a folder goes into, or out of, the favourites, where the Music filter lists it.
func _toggle_song_favorite(uri: String, title: String) -> void:
	if favorites.locked:
		_show_recent_menu(); recent_menu.collections.open_password("unlock", _toggle_song_favorite.bind(uri, title)); return
	if not favorites.toggle(uri, title, "audio", MediaLocation.infer(uri)): recent_menu.status = favorites.last_error
	if music_menu and music_menu.visible: music_menu.refresh()

func _on_favorites_changed() -> void:
	if _migrating_favorites: return
	_import_legacy_history()
	_save_protected_progress()
	if recent_menu and recent_menu.visible: recent_menu.refresh()
	for menu in [video_menu, photo_menu]:
		if menu and menu.visible and not menu.has_pointer_capture(): menu.refresh()

func _save_protected_progress() -> void:
	if video and favorites.protected and not favorites.locked and video.recent_files.pending_favorite_clear.is_empty():
		favorites.remember_video_progress(video.recent_files.entries.values())

func _on_favorites_lock_changed() -> void:
	if not favorites.locked or not recent_menu is LibraryMenu: return
	# Only the favorites UI and its saved navigation can expose the list.
	recent_menu.server_browser.shelf.stars.locked()
	# Next/previous must not walk the locked list. Keep the current decoder
	# running, and leave a queue built from an ordinary folder alone.
	if video_queue.any(func(row): return row.get("metadata", {}).get("from_favorites", false)):
		_cancel_video_queue_wait()
		video_queue_pages.context.clear()
		video_queue.clear()
		_reset_video_shuffle()
	if recent_menu._playback_context.get("home_tab", 0) == 1:
		recent_menu._playback_context.clear()
	if recent_menu.section == LibraryMenu.Section.RECENT and recent_menu.collections.home_tab == 1:
		recent_menu._cancel_covers()
		recent_menu.refresh()

## The book's own per-file store, once the reader exists.
func _book_memories() -> Array:
	_late.need("book")
	return [book.mark_memory] if book else []

func _video_file_memories() -> Array:
	var stores := [video.mode_memory, video.picture_memory, video.track_memory, video.subtitle_layout_memory,
		video.subtitle_timing, video.subtitle_encoding, video.audio_timing, video.whisper_memory,
		video.narration.memory, video.listening.memory]
	if video.get("chroma_memory") != null: stores.append(video.chroma_memory)
	if video.get("skip_range") != null: stores.append(video.skip_range.memory)
	if video.get("film_sound") != null: stores.append(video.film_sound.memory)
	return stores

func _import_legacy_history() -> void:
	if _migrating_favorites or not favorites.protected or favorites.locked or not video: return
	_migrating_favorites = true
	if not video.recent_files.import_legacy(favorites):
		favorites.last_error = "Privacy cleanup failed"
		if recent_menu: recent_menu.status = favorites.last_error
	_migrating_favorites = false

func _clear_private_history(network_only: bool) -> void:
	_cancel_capability_refresh()
	if recent_menu:
		if not recent_menu.clear_browse_history(network_only): _privacy_cleanup_failed(); return
	elif not directory_browse_memory.clear_history(network_only):
		_privacy_cleanup_failed(); return
	var keys := []
	var private_uris := []
	for entry in video.recent_files.list_recent():
		if network_only and Privacy.is_local(str(entry.uri)): continue
		keys.append(Video.ModeMemory.key_for(entry.uri)); video.recent_files.forget(entry.uri)
	if favorites and not favorites.locked:
		for entry in favorites.list_records():
			if not network_only or not Privacy.is_local(str(entry.uri)): private_uris.append(str(entry.uri))
		if not favorites.clear_recent_records(private_uris) or not favorites.clear_video_progress(network_only):
			_privacy_cleanup_failed(); return
	else:
		if network_only: video.recent_files.skip_legacy_network = true
		if favorites and video.recent_files.pending_favorite_clear != "all":
			video.recent_files.pending_favorite_clear = "network" if network_only else "all"
	video.danmaku.api.forget_searches(network_only)
	if not network_only: video.recent_files.clear_all()
	if not video.recent_files.purge_keys(keys): _privacy_cleanup_failed(); return
	if not network_only or not Privacy.is_local(video.local_uri):
		if not video.local_uri.is_empty(): video.recent_files.suppressed[Video.ModeMemory.key_for(video.local_uri)] = true
	# The book on show must not write itself back into the history at its next page.
	_late.need("book")
	if book: book.forget_history(network_only)
	if recent_menu:
		recent_menu._cancel_covers()
		recent_menu.thumbnail_prefetch.clear_diagnostics()
	# Preview pictures stay, of films and of pictures: they are no list of what was opened (the user, 2027-01-02).
	for name in ["events.jsonl", "events.1.jsonl", "capabilities_latest.json"]:
		var path: String = "user://diagnostics/" + name
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	if PlatformMethods.supports(platform_plugin, "clear_photo_cache"): platform_plugin.clear_photo_cache()
	if PlatformMethods.supports(platform_plugin, "clear_playback_private_data"): platform_plugin.clear_playback_private_data()
	video.recent_files.undo.clear()

func _clear_file_settings(network_only: bool) -> void:
	# Commit a held preview first, so a later pointer release cannot restore deleted settings.
	video.commit_stereo_view()
	_late.need("book")
	if not network_only or not Privacy.is_local(video.local_uri): video.discard_file_settings()
	video.clear_last_picture(network_only)
	for memory in _video_file_memories() + [photo.mode_memory, photo.grade_memory, photo.mirror_memory, atmosphere.memory, book.mark_memory]:
		if favorites and favorites.locked: memory.skip_legacy_settings(network_only)
		if not memory.purge_scope(network_only): _privacy_cleanup_failed(); return
	if not ThumbnailCache.clear_chosen(network_only): _privacy_cleanup_failed(); return
	video.danmaku.api.forget(network_only)
	# Recognized live-subtitle text belongs to per-file settings, not history.
	if PlatformMethods.supports(platform_plugin, "clear_listening_cache") and not platform_plugin.clear_listening_cache(network_only):
		_privacy_cleanup_failed(); return
	if favorites and not favorites.locked and not favorites.clear_private_records(network_only, true): _privacy_cleanup_failed()
	if photo_active:
		photo.restore_color_grade()
		photo.restore_picture_mirror()
		photo._apply_geometry()
		photo.changed.emit()
	# The open book shows what is left of its bookmarks.
	if book and book.active: book.reload_marks()

func _privacy_cleanup_failed() -> void:
	if recent_menu: recent_menu.status = I18n.t("Privacy cleanup failed")

func _sync_server_report_interval() -> void:
	if PlatformMethods.supports(platform_plugin, "set_media_server_report_interval"):
		platform_plugin.set_media_server_report_interval(ServerPlayback.load_interval(settings))

func _sync_native_privacy() -> void:
	if recent_menu and Privacy.mode != Privacy.ALL:
		recent_menu.thumbnail_prefetch.clear_diagnostics()
	# Before the privacy mode: setting it saves a pending crash report to Download.
	_sync_crash_report_save()
	if PlatformMethods.supports(platform_plugin, "set_playback_privacy"):
		platform_plugin.set_playback_privacy(Privacy.mode, false)

## Settings > Diagnostic log: whether a crash also lands in Download/Thru3D/logs (on by default).
func _sync_crash_report_save() -> void:
	var enabled := bool(settings.get_value("privacy", "crash_report_save", true))
	diagnostic_state["crash_save"] = enabled
	if PlatformMethods.supports(platform_plugin, "set_crash_report_save"):
		platform_plugin.set_crash_report_save(enabled)

func _show_online_panoramas() -> void:
	if not preload("res://scripts/online_panorama_panel.gd").AVAILABLE: return
	_grab = {}; interface_move.cancel(); stick_controls.suspend()
	photo_hands.cancel(); memory_swipe.cancel()
	if photo.inspect: _close_photo_inspect(false)
	if book and book.active: _close_book_quietly()
	if recent_menu: recent_menu.dismiss()
	if player_menu: player_menu.dismiss()
	if not photo_active: video.close_video()
	photo_active = true; player_menu = photo_menu
	photo_menu.online.platform = platform_plugin
	_show_player_menu()
	photo_menu.online.open()

func _open_online_panorama(item: Dictionary, spherical: bool) -> void:
	var uri := str(item.get("uri",""))
	if not uri.begins_with("file://"): return
	_grab = {}; stick_controls.suspend(); photo_hands.cancel(); memory_swipe.cancel()
	video.close_video(); photo_active = true; player_menu = photo_menu
	if photo.archive_mode: photo.close_image()
	photo.set_layout_mode(0)
	var location := MediaLocation.infer(uri)
	location["online_source"] = str(item.get("source",""))
	location["website"] = str(item.get("website",""))
	photo.open_image(uri,str(item.get("title","")),[],location,{"projection":"sphere" if spherical else "flat","layout":0})
	_show_player_menu()

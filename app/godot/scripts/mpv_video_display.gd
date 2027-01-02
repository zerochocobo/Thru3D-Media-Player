extends "res://scripts/media_surface.gd"
const FrameTimer := preload("res://scripts/frame_section_timer.gd")
var source_location := {}
## A video another app handed over as a file of its own (content://), not a link: nothing to time on the network.
var _external_file_uri := ""
const MediaUri := preload("res://scripts/media_uri.gd")
const StreamProjection := preload("res://scripts/stream_projection.gd")
var _stream_projection := {}
var _stream_mesh: ArrayMesh
# The fifth projection tile is a UV layout for a full sphere. Keep geometry
# 3 for the existing 360 controls, and keep the authored web mesh separate.
const YOUTUBE_EAC := 4
var youtube_eac := false
var _eac_mesh: ArrayMesh
var _eac_layout := Vector3i.ZERO

signal changed
signal thumbnail_ready(uri: String)
signal playback_failed
signal playback_completed
var _completed_end := ""
signal seek_presented(request_id: int, position_ms: int)

const PlatformMethods := preload("res://scripts/platform_methods.gd")
const TimelinePoints := preload("res://scripts/timeline_points.gd")
const I18n := preload("res://scripts/i18n.gd")
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const Loading := preload("res://scripts/media_loading.gd")
var _loading_status := {}
var _loading_poll_ms := 0
var _loading_started_ms := 0
var _buffering_started_ms := 0
var _loading_bytes := -1
var _loading_progress_ms := 0 # Last poll that saw new bytes during this wait; 0 = none yet.
const State := preload("res://scripts/mpv_media_state.gd")
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
var portrait := preload("res://scripts/video_portrait.gd").new()
var _portrait_auto_explicit := false
const PlaybackControl := preload("res://scripts/playback_control.gd")
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const SeekStep := preload("res://scripts/seek_step.gd")
const OpenRefusal := preload("res://scripts/open_refusal.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const AudioRecovery := preload("res://scripts/audio_track_recovery.gd")
const DiscTitles := preload("res://scripts/disc_titles.gd")
var disc := DiscTitles.new()
const DiscMenu := preload("res://scripts/disc_menu.gd")
var disc_menu := DiscMenu.new()
var seek_mode := SeekPolicy.SPEED
var bookmark_seek_mode := SeekPolicy.GLOBAL
var _last_seek_mode := SeekPolicy.SPEED
const Log := preload("res://scripts/diagnostic_log.gd")
const PixelProbe := preload("res://scripts/mpv_pixel_probe.gd")
const SubtitleState := preload("res://scripts/mpv_subtitle_state.gd")
const BitmapSubtitles := preload("res://scripts/bitmap_subtitles.gd")
const AlphaEdge := preload("res://scripts/alpha_edge.gd")
var bitmap_subtitles := BitmapSubtitles.new()
const ModeMemory := preload("res://scripts/file_mode_memory.gd")
const ChromaMemory := preload("res://scripts/file_chroma_key_memory.gd")
const PictureMemory := preload("res://scripts/file_picture_memory.gd")
const TrackMemory := preload("res://scripts/file_track_memory.gd")
const SubtitleTiming := preload("res://scripts/file_subtitle_timing.gd")
const SubtitleEncoding := preload("res://scripts/file_subtitle_encoding.gd")
const StereoView := preload("res://scripts/stereo_view.gd")
var viewing_eye := 0 # 0 binocular; 1/2 duplicate the logical left/right view after eye swap.
var stereo_horizontal := 0.0
var stereo_vertical := 0.0
const VR180Alignment := preload("res://scripts/vr180_alignment.gd")
var auto_vertical := false
var _alignment_probe: VR180Alignment
var stereo_size := 0
## Stereo focus: each eye's sphere centred on that eye, its radius where the viewed depth's two
## pictures meet. Off keeps the shared sphere; automatic follows the depth at the centre of the view.
enum Focus { OFF, AUTO, MANUAL }
var stereo_focus_mode := Focus.OFF
var stereo_focus := 1.5 # the manual distance, metres
const FOCUS_LIMITS := Vector2(0.3, 50.0)
const StereoAutofocus := preload("res://scripts/stereo_autofocus.gd")
var autofocus := StereoAutofocus.new()
## Immersive captions follow the view, just in front of the automatic focus depth, instead of
## resting in the video at subtitle_distance.
var subtitle_follow_view := false
const SubtitleFollow := preload("res://scripts/subtitle_follow.gd")
var subtitle_follow := SubtitleFollow.new()
## The current video's depth can be measured (while something asks for it).
var autofocus_measures := false
var _stereo_view_dirty := false
## The last deliberate flat-picture turn. Wrist tilt, immersive roll and forced scene
## placement change the displayed angle without changing this file preference.
var file_rotation := 0.0
var _immersive_view_dirty := false
## The preference lasts for this run. A one-shot shortcut only changes the current pose.
var recenter_with_head := false
var _head_centered_projection := Geometry.Geometry.FLAT
var centered_with_head: bool:
	get: return geometry != Geometry.Geometry.FLAT and _head_centered_projection == geometry
var _mode_user_changed := false # Late USB identity must not replace this open's manual choices.
var _mode_memory_cleared := false # Automatic frames must not resurrect explicitly cleared settings.
const RecentFiles := preload("res://scripts/recent_files.gd")
const BookmarkStore := preload("res://scripts/bookmark_store.gd")
var bookmark_store := BookmarkStore.new()
var _bookmark_metadata: Dictionary = {}
var _episode := {} # which episode of a media server is playing, for shown_title()
var _bookmark_media_id := ""
var _bookmark_scope_sequence := 0
var _bookmark_cache_revision := -1
var _bookmark_rows: Array = []
var _timeline_points: Array = []
var _point_source := preload("res://scripts/timeline_point_source.gd").new()
const EpisodeLabel := preload("res://scripts/episode_label.gd")
var bookmark_last_added: Dictionary = {}
var bookmark_loop := preload("res://scripts/bookmark_loop.gd").new(self)
var skip_range := preload("res://scripts/skip_range.gd").new(self)
const Naming := preload("res://scripts/media_naming.gd")
const LayoutMatch := preload("res://scripts/video_layout_match.gd")
signal layout_match_changed
var match_filename := true
var match_frames := true
var match_ratio := false
var _layout_match: LayoutMatch
var _match_signature := ""
var _match_status := ""
var _match_excluded := false
const AUTOMATIC_PROFILE := "320x320"
const PROFILES := ["320x320", "384x216", "512x288", "384x384", "512x512", "256x144", "256x256"]

var cinema := preload("res://scripts/cinema_placement.gd").new()
const ScreenPresets := preload("res://scripts/screen_presets.gd")
var screen_preset := ""
const VideoAspect := preload("res://scripts/video_aspect.gd")
const BlackBars := preload("res://scripts/video_black_bars.gd")
var black_bars := BlackBars.new()
var trim_blocked := false
var _trim := Vector4.ZERO
var _upright_base := Vector2(1.9, 1.07) # The unturned picture at 100 %; `_screen_base` follows its turn.
var _trim_layout := Vector4i.ZERO
var _trim_overlay: MeshInstance3D
var video_aspect_preset := "original"
var video_aspect_factor := 1.0
var _video_aspect_dirty := false
## Until the app exits: the ratio stays with the viewer across videos instead of each file's own.
var video_aspect_locked := false
var media := State.new()
var _spatial_video := false # Source type survives seek/effect session generations.
var _yvr_openxr := PlatformMethods.yvr_openxr()
var spatial_layer_frames := 0
var spatial_layer_us := 0
const SpatialMetadata := preload("res://scripts/spatial_video_metadata.gd")
var _spatial_metadata: Dictionary = {}
var spatial_auto_disparity := true
var control := PlaybackControl.new()
var frame_step := preload("res://scripts/frame_step.gd").new(self)
var reverse := preload("res://scripts/reverse_playback.gd").new(self)
var reversing: bool:
	get: return reverse.active
var server_playback := preload("res://scripts/media_server_playback.gd").new()
var platform: Object
var alpha_encoding := 1
var alpha_enabled := false
var alpha_requested := false
## Global opening policy; changing it does not interrupt the current presentation.
var auto_passthrough_from_filename := true
var _auto_passthrough_on_open := true
## Keep a suppressed packed-mask preference intact until the user changes the mask/layout.
var _suppressed_packed_mask := false
## Native underlay holes erase the virtual scenery; cutouts over scenery use the existing shader path.
var alpha_over_scenery := false
var _cinema_alpha_overlay := false
const SCENE_VR_CUTOUT_PRIORITY := 1 # scene materials keep 0; menus start at 9
var _scene_overlay: RefCounted
var _surface_front_only := false
## Optional physical ground for screen-down captions; ordinary media has none.
var subtitle_ground_provider: Callable
const SurfaceFacing := preload("res://scripts/surface_facing.gd")
## Alpha mask edge from the player settings (AlphaEdge.bounds): shader uniform and compositor mask alike.
var alpha_edge := Vector2(0.0, 1.0)
## Realtime 2D->3D: a depth model drives per-eye parallax on mono sources (never with Alpha or SBS).
var depth_requested := false
var auto_depth := false # This file's conversion choice, retained while changing its projection.
const Auto3D := preload("res://scripts/video_auto_3d.gd")
var default_auto_depth := false # Seeds normal opens and eligible ephemeral casts.
var _default_depth_pending := false # Wait for decoded dimensions even with a known flat layout.
var depth_sweep := true # DepthSweep: a switch by hand sweeps the 3D picture in.
var _depth_manual := false # Only an explicit per-file On can bypass the automatic size limit.
const LastMode := preload("res://scripts/video_mode_default.gd")
signal last_mode_changed(mode: Dictionary)
signal reuse_last_mode_changed(enabled: bool)
var reuse_last_mode := false
var last_mode := {}
var depth_enabled := false
# Release hold: even a saved preference or direct caller cannot enable protection.
var depth_text_protection := false:
	set(_enabled):
		depth_text_protection = false
var cast_token := 0
var cast_capability_cache := {}
var cast_navigation := {}
const CastCapabilities := preload("res://scripts/cast_capabilities.gd")

## A film larger than the 8192x4320 GPU slots: only PICO Space Pro's HEVC decoder takes one (native
## quest::source_dimensions_supported). The layer shows it whole. AI passthrough, 2D to 3D, picture quality mode
## and reverse playback work on copies made for the smaller size, so they stay off for it (user, 2026-12-29).
var _oversized_uri := ""

func oversized_source() -> bool: return not local_uri.is_empty() and local_uri == _oversized_uri

static func exceeds_slots(width: int, height: int) -> bool:
	return width > 8192 or height > 8192 or width * height > 8192 * 4320

## The first picture names the film's size, after a session may have opened with an effect from the file's
## memory or name. The saved choices stay as they are: they are for a size this film may be replaced with.
func _follow_oversized(claimed: Dictionary) -> void:
	if bool(claimed.get("insv", false)) or not exceeds_slots(int(claimed.get("source_width", claimed.width)), int(claimed.get("source_height", claimed.height))): return
	if not oversized_source():
		_oversized_uri = local_uri
		Log.record("oversized_source", {"width": int(claimed.get("source_width", claimed.width)), "height": int(claimed.get("source_height", claimed.height)),
			"layer": _layer_session, "alpha": alpha_requested, "depth": depth_requested, "quality": picture_quality})
	if _drop_oversized_effects(): _request_revision(-1, "", false, true)

## True when a session with one of them has to be made again without it.
func _drop_oversized_effects() -> bool:
	var working := alpha_requested or depth_requested
	alpha_requested = false; depth_requested = false; auto_depth = false; _default_depth_pending = false
	return working

func cast_allows(operation: String) -> bool:
	return cast_token == 0 or CastCapabilities.allows(CastCapabilities.capabilities(self), operation)

func capture_cast_view() -> Dictionary:
	var result := {"mirror_horizontal": mirror_horizontal, "mirror_vertical": mirror_vertical, "_depth_manual": _depth_manual}
	for key in ImmersiveAdjustments.KEYS: result[key] = get(key)
	for key in VideoAspect.FIELDS: result[key] = get(key)
	for key in ["geometry", "youtube_eac", "stereo_sbs", "top_bottom", "stereo_half", "swap_eyes", "fisheye_fov", "depth_requested", "auto_depth", "depth_strength", "alpha_requested", "profile", "base_screen_rotation", "wrist_tilt", "viewing_eye", "stereo_horizontal", "stereo_vertical", "stereo_size", "loop_enabled", "audio_track_id", "audio_delay", "subtitle_delay"]:
		result[key] = get(key)
	result.tracks = _capture_track_choices()
	return result

func restore_cast_view(value: Dictionary) -> void:
	for key in value:
		if key != "tracks": set(key, value[key])
	_layout_pending = null; _capture_layout_pending = false; _default_depth_pending = false
	_queue_track_restore(value.get("tracks", {}))
	subtitles.set_delay(subtitle_delay)
	_audio_delay_pending = true; _subtitle_delay_pending = true
	_apply_geometry(); _request_revision()

func open_cast(uri: String, title: String, token: int, start_ms: int, playing: bool = true) -> bool:
	if vr_passthrough.active(): return false
	cast_token = token
	youtube_eac = false
	cast_capability_cache = {}
	cast_navigation = {}
	geometry = Geometry.Geometry.FLAT; stereo_sbs = false; top_bottom = false; stereo_half = false
	swap_eyes = false; alpha_requested = false; depth_requested = false; auto_depth = false
	depth_strength = preferred_depth_strength; loop_enabled = false; requested_play = playing
	_layer_return_uri = ""; _eye_buffer_only = true
	var opened := open_local(uri, title, start_ms, false)
	_default_depth_pending = opened and default_auto_depth
	if _default_depth_pending and _stream_projection.is_empty(): _layout_pending = {} # Resolve actual stereo/VR metadata before conversion.
	# Ephemeral URLs have no durable media identity. Never reuse unrelated cached file settings.
	_subtitle_auto_pending = subtitle_auto_load
	return opened

const DEPTH_STRENGTHS := [0.5, 1.0, 1.5, 2.0]
const PORTRAIT_STRENGTHS := [0.5, 0.75, 1.0]
const DepthStrength := preload("res://scripts/depth_strength.gd")
## Eye-width fraction of the full parallax at strength 1, and the near value kept on the screen
## plane (nearer content comes out of the screen). 100% is the former 50% of PTMediaServer's 0.035
## (user choice, 2026-10-30); the default 50% is therefore the former 25%.
const DEPTH_SHIFT := 0.0175
const DEPTH_CONVERGENCE := 0.35
const DepthPosition := preload("res://scripts/depth_position.gd")
var depth_position := 0.0
const DepthForeground := preload("res://scripts/depth_foreground.gd")
var depth_foreground := 0.0
var _depth_view_sent := []
## Debug A/B (perf_tune color_levels): -1 automatic, otherwise the reductions asked for (0..4).
static var debug_color_levels := -1
var _color_levels_sent := ""
var _portrait_depth_sent := ""
var _debug_portrait_shots: Array[Dictionary] = []
const DepthEyes := preload("res://scripts/depth_eyes.gd")
var _depth_eyes_seen := DepthEyes.DEFAULT
var depth_strength := DepthStrength.VIDEO_DEFAULT
var preferred_depth_strength := DepthStrength.VIDEO_DEFAULT # Global choice; diagnostic opens cannot replace it.
## Pick the clone-voice track (an extra M4A beside the video) whenever a video has one.
var prefer_clone_voice := false
## A six-tile SBS mask, selected by the user or a known fisheye filename convention.
## The mask is in the frame; showing it does not run RVM.
var packed_file := false
var packed_alpha := false
## What the file name left open; filled from the first frame's shape, then cleared.
var _layout_pending: Variant = null
## Frame-sequential 3D (FS3D): the eyes alternate frame by frame in one ordinary track. The backend
## pairs them into full side by side, so everything else sees a left-right picture (layout 1).
var frame_sequential := false
var _frame_sequential_declined := false # the viewer turned it off for this file: its tag and name no longer decide
var _frame_sequential_refused := "" # the file whose frames could not be paired
var _multiview_uri := "" # the file whose decoder returns two views; kept in its mode record
var _multiview_reopened := "" # the file opened again so that the layer shows both of its decoder views
var _frame_sequential_pending := false # a switch is queued behind the frame being bound
var _layout_basename := ""
var _rvm_alpha := false # the bound pair carries an inferred Alpha
var _clone_applied := false
## Snapshot at open so a changed global preference never switches the current movie.
var track_preferences: Dictionary = {}
var _track_order := {"audio": [], "subtitle": [], "script": ""}
var _preferred_audio := 0 # The track a language preference started, as opposed to one the user picked.
var _title_audio := false # The next reopen is another title of the disc, with tracks of its own.
var loop_enabled := false
var requested_play := true:
	get:
		return requested_play and not (vr_passthrough != null and vr_passthrough.active())
	set(value):
		if value and vr_passthrough != null and vr_passthrough.active(): return
		requested_play = value
var audio_track_id := -1
var audio_volume := 100.0
signal audio_options_changed(volume: float, muted: bool)
var audio_muted := false
const WhisperMemory := preload("res://scripts/file_whisper_memory.gd")
var whisper_memory := WhisperMemory.new()
var film_sound := preload("res://scripts/film_sound.gd").new()
var audio_whisper := 0
var file_volume_step := 0
var _file_audio_touched := false
var _file_audio_resume := false
const SystemVolume := preload("res://scripts/system_video_volume.gd")
var system_volume := SystemVolume.new(self)
var _whisper_command := 0
var _whisper_remember := false
var _whisper_restore_pending := false
var _whisper_restore_remember := false
var whisper_error := ""
var subtitles := SubtitleState.new()
var dual_subtitles := preload("res://scripts/dual_subtitles.gd").new(self)
var _subtitle_load_secondary := false
const NarrationSettings := preload("res://scripts/narration_settings.gd")
var narration := NarrationSettings.new(self)
var listening := preload("res://scripts/live_interpretation.gd").new(self)
var subtitle_auto_load := true
var _subtitle_auto_pending := false
var playback_speed := 1.0
## Global choice survives file switches, including streams that temporarily require 1x.
var preferred_playback_speed := 1.0
var _cast_speed_pending := false
## Text subtitles: on the flat screen near its lower edge; in immersive modes floating at
## a video-local plane at [subtitle_distance], projected from each physical XR eye.
const SubtitleStyle := preload("res://scripts/subtitle_style.gd")
var subtitle_size := 1.0:
	set(value): subtitle_size = SubtitleStyle.size_ratio(value)
var subtitle_style := SubtitleStyle.DEFAULT:
	set(value): subtitle_style = SubtitleStyle.normalize(value)
var subtitle_transparency := 0.0:
	set(value):
		subtitle_transparency = SubtitleStyle.transparency(value)
		if is_inside_tree(): _poll_subtitles()
var subtitle_pgs_tint := SubtitleStyle.PGS_DEFAULT:
	set(value):
		subtitle_pgs_tint = SubtitleStyle.normalize_pgs(value)
		if is_inside_tree(): _poll_subtitles() # Paused cues change color immediately too.
var subtitle_line := 0:
	set(value): subtitle_line = SubtitleStyle.normalize_line(value)
var subtitle_flat_position := 0.0:
	set(value): subtitle_flat_position = clampf(value, 0.0, 1.0) if is_finite(value) else 0.0
var _subtitle_surface: MeshInstance3D
var _subtitle_mesh: ArrayMesh
var _subtitle_mesh_key := Vector4.ZERO
var _subtitle_mesh_source: Mesh
var _subtitle_patch: QuadMesh
var _subtitle_material: ShaderMaterial
var caption: Label3D
const DepthSubtitles := preload("res://scripts/depth_subtitles.gd")
var _depth_subtitles: Node3D
var subtitle_below_screen := false
var subtitle_backdrop := false
# Older versions stored this per file. Keep their records accessible for privacy cleanup.
var subtitle_layout_memory := preload("res://scripts/file_subtitle_layout_memory.gd").new()
const ColorGrade := preload("res://scripts/color_grade.gd")
var color_grade := ColorGrade.new()
const SubtitleDepth := preload("res://scripts/subtitle_depth.gd")
var subtitle_eye := 0:
	set(value): subtitle_eye = SubtitleDepth.eye(value)
var subtitle_pop_out := SubtitleDepth.DEFAULT_POP_OUT:
	set(value): subtitle_pop_out = SubtitleDepth.pop_out(value)
var subtitle_distance := 5.0:
	set(value):
		subtitle_distance = SubtitleDepth.distance(value)
var subtitle_horizontal_center := Vector2.ZERO
var subtitle_vertical_center := Vector2.ZERO
## Following captions' offsets from the view centre, for lines and for columns.
var subtitle_follow_horizontal_offset := SubtitleDepth.follow_default(false)
var subtitle_follow_vertical_offset := SubtitleDepth.follow_default(true)
var subtitle_horizontal_position: float:
	get: return subtitle_center().x
	set(value): _set_subtitle_center(0, value)
var subtitle_vertical_position: float:
	get: return subtitle_center().y
	set(value): _set_subtitle_center(1, value)
# Compatibility input for legacy settings and diagnostic probes only.
var subtitle_position := SubtitleDepth.DEFAULT_POSITION:
	set(value):
		subtitle_position = SubtitleDepth.position(value)
		subtitle_horizontal_center = Vector2(0, subtitle_position)
		subtitle_vertical_center = Vector2(subtitle_position, 0)
var subtitle_direction := 0:
	set(value):
		subtitle_direction = clampi(value, 0, 1)
const ProjectedSubtitles := preload("res://scripts/projected_subtitles.gd")
var projected_subtitles: Node
const CAPTION_DROP := 0.244 # radians below the line of sight (14 degrees)
var _subtitle_poll_ms := 0
var _caption_picture := [-1, 0.0] # session and shape last told to the player; see _sync_caption_picture
var _subtitle_received_ms := 0
var mode_memory := ModeMemory.new()
var chroma_memory := ChromaMemory.new()
var chroma := preload("res://scripts/video_chroma_key.gd").new()
var _chroma_picture := false
var _chroma_failed := false
var _chroma_session := 0
var _chroma_stamp := []
const CHROMA_FALLBACK_SIZE := Vector2i(4096, 4096)
var _chroma_picture_cap := Vector2i.ZERO # set once the runtime refused a larger picture this session
var picture_memory := PictureMemory.new()
## The factory look: a video without its own settings (or the reused last ones) starts here; no global default is saved.
var picture_defaults := picture_memory.load_defaults(ConfigFile.new())
var picture_source := "default"
var picture_open_id := 0
## Browser handoffs share a look across sites, never a URL or an individual file record.
class PictureReuse:
	var section: String
	var enabled := false
	var picture := {}
	var network := false

	func _init(name: String) -> void:
		section = name

	func store(settings: ConfigFile) -> void:
		settings.set_value(section, "reuse_last_picture", enabled)
		if not picture.is_empty():
			settings.set_value(section, "last_picture", {"picture": picture.duplicate(true), "network": network})
		elif settings.has_section_key(section, "last_picture"):
			settings.erase_section_key(section, "last_picture")

signal picture_reuse_changed(preference: PictureReuse)
signal chroma_start_changed(style: Dictionary)
var _video_reuse := PictureReuse.new("video")
var _web_reuse := PictureReuse.new("web")
var _picture_reuse: PictureReuse:
	get: return _web_reuse if _web_handoff else _video_reuse
var reuse_last_picture: bool:
	get: return _picture_reuse.enabled
var _picture_committed := {}
var _picture_eligible := false
var _picture_pending := true
var _picture_edited := false
var captures := preload("res://scripts/video_capture.gd").new(self)
var _capture_layout_pending := false
var _capture_preference_exists := false
var track_memory := TrackMemory.new()
var subtitle_search := preload("res://scripts/subtitle_search.gd").new(self)
const AudioTiming := preload("res://scripts/file_audio_timing.gd")
var audio_timing := AudioTiming.new()
var audio_delay := 0.0
var _audio_delay_pending := false
## The delay the native session last took: a new session starts from zero.
var _audio_delay_applied := [0, 0.0]
var _audio_timing_key := ""
var subtitle_timing := SubtitleTiming.new()
var subtitle_encoding := SubtitleEncoding.new()
var _encoding_pending: Dictionary = {}
var _encoding_result: Dictionary = {}
var _encoding_attempts: Dictionary = {}
var _encoding_choices: Dictionary = {}
var subtitle_delay := 0.0
var _subtitle_delay_pending := false
var _subtitle_timing_key := ""
var subtitle_files: Array[String] = []
var subtitle_files_revision := 0
var subtitle_files_state := "idle"
var subtitle_file_error := ""
var subtitle_file_loading := ""
var _subtitle_file_sequence := 0
var _subtitle_list_request := 0
var _subtitle_load_request := 0
var _subtitle_loaded_track := 0
var _subtitle_load_restore := false
var _subtitle_restore_attempted := false
var _picture_subtitle_session := -1
var _subtitle_files_session := 0
var _track_restore: Dictionary = {}
var _track_choices: Dictionary = {}
var _remember_file := false
var recent_files := RecentFiles.new()
## Settings: when off, nothing new is recorded and videos start from the beginning.
var history_enabled := true
var _web_handoff := false
var danmaku := preload("res://scripts/bilibili_danmaku.gd").new()
## What the network source delivers while this video plays (network_stats.gd).
var network := preload("res://scripts/network_stats.gd").new()
## Reading ahead is stopped for a speed test (pause_for_speed_test).
var _read_hold := false
var _history_started := false
var _file_permission_persisted := false
var _history_save_ms := 0
var _access_request := 0
var _access_pending: Dictionary = {}
var _audio_pending := false
var _audio_recovery := AudioRecovery.new()
var local_uri := ""
var display_name := ""
## Progress, not a failure: shown as a loading caption while the document grant is checked.
const CHECKING_ACCESS := "Checking file access..."
var picker_error := ""
var _picker_request := 0
var profile := AUTOMATIC_PROFILE # ROI default: one square input for full-eye and zoom windows
## Alpha model sizes offered in the settings: square inputs, as the ROI windows are.
const ALPHA_PROFILES := ["256x256", "320x320", "384x384", "512x512"]
## The Alpha model size chosen in the settings; every file opens with it.
var default_profile := AUTOMATIC_PROFILE
## A newly chosen size still compiling while Alpha plays: the session switches once it is ready.
var _profile_pending := ""
var _binding := Binding.new()
var mode_transition := preload("res://scripts/video_mode_transition.gd").new(self)
var vr_passthrough := preload("res://scripts/vr_passthrough_view.gd").new(self)
var pip := preload("res://scripts/video_pip.gd").new(self)
var _pending_pair: Dictionary = {}
var _pending_revision: Dictionary = {}
var _mode_recorded: Array = []
var _fixture := -1
var _recover := false
var _recover_ms := 0
var _open_start_ms := 0
const FORMAT_RECOVERY_STEPS_MS: Array[int] = [1000, 4000]
const FORMAT_RECOVERY_NEAR_MS := 8000
var _format_recovery: Array = ["", 0, 0] # uri, reopen position, attempts at that spot
## A jump whose bytes never came (the server dropped the range request, ) reopens once at
## its target on a fresh connection; the same target starving again is reported.
var _read_stall_recovery: Array = ["", -1] # uri, reopen position
## A file that was already on screen and then waited out a switch or jump without a picture, though
## its bytes were there (four flat/stereo switches in 3.4 s, the last session never bound
## a frame): one fresh open at the same spot before the error is shown.
var _output_recovery: Array = ["", -1] # uri, reopen position
## That one reopen does not wait for the full timeout; the error after it still does.
const OUTPUT_RESCUE_MS := 12000
## The reopen itself is on its way: it gets the same twelve seconds once its data is there.
var _output_rescue_wait := false
var _shown_uri := ""
## Seconds buffered at the wanted spot below which an output wait with no bytes is the source's fault.
const READ_STALL_CACHE_SECONDS := 1.0
var _waiting_first := false
var parked := false
var exact_start := false # opens made while set begin at their very position, not the keyframe before it
const StallWatch := preload("res://scripts/playback_stall_watch.gd")
var _stall_watch := StallWatch.new()
## Files whose hardware decoder froze twice at the same spot in this run (4 frames of a 720p
## H.264 clip, then sound only, at every reopen). They decode in software until the app is restarted.
const SOFTWARE_RETRY_PIXELS := 1920 * 1088 # a software decoder keeps pace up to here on every headset
const SOFTWARE_FILES_KEPT := 32
## The headset's sound output stopped taking samples (known on Quest 3 after hours of
## uptime, until the headset restarts): mpv's clock follows the sound, so every film with sound froze where it
## opened. Such a file is opened again with a silent output, until the user opens it anew.
const SILENT_NOTICE := "The headset's sound output has stopped. Playing without sound · restart the headset to get it back"
const SILENT_NOTICE_MS := 12000
## A sound clock that moved less than this while the picture stood still stood still too. In one case, where only
## the picture froze, moved seconds.
const STILL_SOUND_US := 500000.0
var _silent_uri := ""
## Where the silent reopen started; the picture playing on from there proves the sound was what held it. -1 once proved.
var _silent_from_ms := -1
## A file that froze without sound as well: not this fault.
var _silent_failed_uri := ""
## Proved once in this run: the next film does not wait for a second freeze.
var _sound_stopped := false
var _silent_notice_until := 0
## [session, position, sound clock, when] where the playback clock last moved; a pause or sleep there does not count.
var _still_since := [0, "", "", 0]
var _software_files: Array[String] = []
## An AVI carries no display times, and some hardware decoders then hold every picture back (GX9T2AZP: PICO 4 Ultra,
## 720x480 H.264, 15 s of nothing with the film in the buffer). With data waiting this long there is no picture to come.
const UNTIMED_PICTURE_MS := 5000
var _untimed_from_ms := 0
## [session, position_ms, first seen ms] of a standstill that is a starving read, not a stuck player.
var _starved_stall := [0, 0, 0]
var _opening_deadline_ms := 0
var _output_deadline_ms := 0
var _buffering_deadline_ms := 0
var _timeout_tick_ms := 0
const OPEN_TIMEOUT_MS := 60000
## The session whose server answered the opening request with 503 and was asked again (native
## BusyServerRetry). that server takes up to 30 s to say so; the second request gets its own minute.
var _busy_session := 0
const OUTPUT_TIMEOUT_MS := 30000
## A gap this long between two frames is the headset asleep, not a slow frame.
const SUSPENSION_GAP_MS := 3000
## For a clock that stands still, a gap this long already means the app was not running.
const STALL_GAP_MS := 1000
## Longest cold Alpha compile seen in reports is about 5 minutes (iQIYI A091).
const ALPHA_MODEL_WAIT_MS := 360000
var _thumbnail_busy := false
var _cover_request := 0
var _cover_checked := false
## A layer copy pins nothing, so pairs keep presenting while it runs.
var _layer_thumbnail_busy := false
var _thumbnail_sequence := 0
var _thumbnail_result: Dictionary = {}
var _library_cover := ""
var _freeze_sequence := 0
var _freeze_request := 0
## The pending seek's frame capture failed: it goes ahead without a held picture.
var _freeze_skipped := false
var _seek_trace: Array[Dictionary] = []
var _open_trace: Array[Dictionary] = []
var _debug_seek_delay_until_ms := 0
var _debug_request := 0
var _debug_commands: Array = []
var _debug_pairs: Array = []
var _debug_status: Dictionary = {}
var _debug_pixels: Dictionary = {}
var _debug_benchmark := false
var _debug_next_report_us := 0
var _pixel_request := 0
var _pixel_request_key := ""
var _pixel_busy := false
const VideoLayer := preload("res://scripts/video_layer.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
const PairInterpolation := preload("res://scripts/pair_interpolation.gd")
## Normal playback on the compositor video layer (user setting; the runtime must support it).
var layer_enabled := true
var video_layer: VideoLayer
var _layer_session := false # the native session decodes into the layer surface
## This session was opened on the layer surface; it may report the file incompatible before any frame.
var _layer_requested := false
var _network_interleave_compat := false
var _network_interleave_next := false
var _keep_interleave_during_close := false
## The session that reads a starving film in playing order (US8Z8X66). Whatever goes wrong with it, the film is opened
## the way it was before; the plugin does not offer the view again until one has played for a minute.
var _starved_view_session := 0
var _eye_buffer_only := false # the next open stays on the eye-buffer path (one-shot)
## A cast source (AirPlay, DLNA) never decodes into the layer surface. Where the runtime shows layers it
## decodes RGBA frames and each is copied into the picture layer (_frame_picture_wanted), as 2D->3D's pair
## is, instead of being drawn into the eye buffers. Runtimes without layers (QIYU) keep the decoder image.
var _cast_frame_copy := false
func _cast_frame_copy_allowed(layer: bool) -> bool:
	return cast_token > 0 and not layer and layer_enabled and video_layer != null and video_layer.available() \
		and not video_layer.video_requires_eye_buffer(geometry) \
		and PlatformMethods.supports(platform, "set_mpv_rgba_frames") and PlatformMethods.supports(platform, "copy_layer_texture")
## This file left the layer for a shader effect: back on the layer once the effect is off again.
var _layer_return_uri := ""
## This file cannot use the layer (Dolby Vision Profile 5, software decode): no automatic return.
var _layer_blocked_uri := ""
## HDR to SDR (global setting). The layer shows the decoder's HDR10/HLG picture as it is: PICO's
## compositor shows it washed out (user report, 2026-11-13), so On has MPV map it to SDR.
## Empty: the headset's default (HdrToSdr.default_mode), known once the layer binds.
const HdrToSdr := preload("res://scripts/hdr_to_sdr.gd")
var hdr_to_sdr := ""
## _layer_blocked_uri set only for the HDR conversion: turning it off returns the file to the layer.
var _hdr_blocked_uri := ""
var _layer_generation := 0 # video_layer.generation the layer session's surface belongs to
## A seek on the layer: its surface keeps the last frame, so it stays shown until the target arrives.
var _layer_seek_hold := false
var _layer_surface_size := Vector2(VideoLayer.SURFACE_SIZE, VideoLayer.SURFACE_SIZE)
## A held seek stick shows each landed frame still; playback resumes with the release.
var _scrub_hold := false
var _stick_hold := false
var _tune_hold := false
var _hole_material: ShaderMaterial
var _alignment_border: ShaderMaterial
const ScreenEdge := preload("res://scripts/screen_edge_mask.gd")
var _screen_edge := Vector4.ZERO
var _feather_strength := 1.0
var _screen_over_passthrough := false
var _uploaded_screen_edge := Vector4.ZERO
var _screen_halo_alpha := 0.0
var _uploaded_halo_alpha := 0.0
var _screen_mask_failed := false
var _mask_generation := -1
var video_layer_shown := false # Main picture only. PiP can be submitted independently.
## Source rotation the layer quad turns (a rotated file on the decoder surface keeps its coded orientation).
var layer_rotation := 0
var mirror_horizontal := false
var mirror_vertical := false
## Immersive subtitles as a quad layer over the video: the caption canvas is copied into its own
## picture swapchain whenever it redraws, instead of a blended patch drawn into both eye buffers.
var _subtitle_on_layer := false
var _subtitle_layer_version := -1 # canvas version in the swapchain, -1 none
var _subtitle_layer_generation := -1
var _subtitle_layer_failed := false
var _subtitle_copy_after := -1 # frames_drawn after which a redrawn canvas has rendered
var _subtitle_texture: ImageTexture
const FlatSubtitleCanvas := preload("res://scripts/flat_subtitle_canvas.gd")
const FadedCaption := preload("res://scripts/faded_caption.gd")
var _flat_subtitle_canvas: Node
var _faded_caption: MeshInstance3D
var _flat_subtitle_layer_version := -1
var _flat_subtitle_on_layer := false
## Debug prototype of Alpha plan B (compositor alpha blending): 0 off, 1 a test mask over what lies
## beneath (passthrough), 2 the same over a test backdrop layer, so a capture shows the blend.
var alpha_probe := 0
## Alpha on the layer: Alpha keeps the decoder surface layer and RVM's mask becomes a compositor mask
## layer beneath it. The platform allows it (read once); see _layer_alpha() for the runtime's part.
var _layer_alpha_allowed := false
## Off the mask layer, Alpha draws its own compositor picture (LayerAlphaPolicy.picture) rather than the eye buffers.
var _alpha_picture_allowed := false
## This session's decoder fans its frames out for Alpha (opened with Alpha on the layer): only such a
## session can turn Alpha on in place. Any other layer session reopens with Alpha instead.
var _layer_alpha_host := false
var _revision_refused_logged := false
var _alpha_probe_uploaded := false
## Flat-screen PGS cues: the bitmap in the subtitle swapchain, padded to a size bucket so a new cue
## rarely recreates it, shown as a quad (or a cylinder section on a curved screen) over the video.
var _bitmap_layer_texture: ImageTexture # the cue texture last copied
var _bitmap_layer_size := Vector2i.ZERO
var _picture_token := -1 # the 2D->3D pair last copied into the picture layer
## Frames to copy the held pair again: a strength change re-warps it in place, asynchronously.
var _picture_refresh := 0
## Profile 5 and software decode: MPV's RGBA frames shown on the picture layer this frame.
var _frame_picture := false
## The picture layer could not take this file's frames (swapchain size, copy): eye buffers until the next open.
var _frame_picture_failed := false
## Fisheye has no compositor layer shape. The plugin remaps each new frame to equirect once (at the
## video rate) straight into the equirect picture layer, instead of the lens being sampled into both
## eye buffers at every display refresh: the compositor then holds 120 Hz and an even cadence.
var _fisheye_picture := false
var _processed_picture := false
var _fisheye_failed := false
## Session whose remapped picture is on the layer (0: none yet, the eye buffers show the frame).
var _fisheye_session := 0
var _fisheye_parameters := PackedFloat32Array()
var _fisheye_generation := -1
## Picture density of the remapped views. The eye buffers resolved about 16 pixels per degree on
## Quest 3 (1680 px over ~100 degrees); sampling the 8K lens at full size cost twice the pixels for
## detail the eye-buffer path never showed, and made the remap the frame's bottleneck.
const FISHEYE_PIXELS_PER_DEGREE := VideoLayer.FISHEYE_PIXELS_PER_DEGREE
## The density in use (main.gd): Quest 3 has the detail to show, and the time to draw, nearly all an 8K lens
## holds (about 21 pixels a degree; it kept 72 of 72 frames at 22, 2026-12-28). PICO's newer ones were not measured.
const FISHEYE_FINE_PIXELS_PER_DEGREE := 20.0
var fisheye_density := FISHEYE_PIXELS_PER_DEGREE
## Debug A/B only (0 = fisheye_density).
var debug_fisheye_density := 0.0
## Passthrough needs the frame rate more than its last detail. 8K60 on Quest 3, 2026-12-28: AI at 16 kept 72 headset
## frames, never under 70, with 19 masks a second, at 20 it had 69, down to 55, and 15; a film's own mask 68 against 62.
func _lens_density() -> float:
	return debug_fisheye_density if debug_fisheye_density > 0.0 else FISHEYE_PIXELS_PER_DEGREE if alpha_requested or packed_mask_on() else fisheye_density
## The remap rides on the app's frames. A source too heavy for the fast panel (8K60 AV1 at 115 Mbit/s
## kept Quest 3 near 80 of 120 frames) moves this session to the slower rates: once, never back.
const FISHEYE_SLOW_RATIO := 0.9
const FISHEYE_SLOW_SECONDS := 5
## A decoder that rejects or cannot allocate the source falls back to CPU decoding,
## a few frames a second at 4K and above. Name it once per file instead of a silent stutter.
const SOFTWARE_DECODE_NOTICE_PIXELS := 6000000
const SOFTWARE_DECODE_NOTICE_MS := 8000
## An Insta360 original this headset plays as the camera's small preview beside it.
const INSTA360_PREVIEW_NOTICE := "Playing the camera's low-resolution preview: the original cannot be played directly here"
const INSTA360_LENS_NOTICE := "Playing the camera's low-resolution preview: the other lens's file is missing from this folder"
var _insta360_named := false
var _insta360_notice_uri := ""
var _insta360_notice := ""
var _insta360_notice_until := 0
## Hold an Insta360 recording still by the camera's recorded attitude (native/mpv/insv).
var insta360_steady := true
var _software_notice_uri := ""
var _software_notice_until := 0
const WEB_DECODER_RETRIES := 5
const WEB_DECODER_RETRY_MS := 2000
var _decoder_retry_uri := ""
var _decoder_retries := 0
var _decoder_retry_at := 0
var fisheye_overloaded := false
## Any layer playback the headset cannot hold above 90 Hz (see XrDisplay.refresh_slow): this file keeps
## the 90 Hz cap while its picture quality mode stays as it is. Reopens of the file keep the decision.
var refresh_overloaded := false
var _refresh_overloaded_key := ""
var _refresh_slow_seconds := 0
var _refresh_slow_menu := false
var _refresh_checked_ms := 0
var _fisheye_overloaded_uri := ""
var _fisheye_slow_seconds := 0
var _fisheye_checked_ms := 0
## Super resolution the headset cannot carry: a 60 fps 1080 x 1920 file enlarged to 1728 x 3840 held PICO 4
## at 12-25 of 72 frames a second (log 2026-11-26), which users see as a flashing picture. After
## UPSCALE_SLOW_SECONDS in a row below UPSCALE_SLOW_RATIO of the refresh rate while it enlarges, this file
## shows at its own size; choosing a level again tries once more. Reopens of the same file keep the decision.
const UPSCALE_SLOW_RATIO := 0.75
const UPSCALE_SLOW_SECONDS := 4
var upscale_overloaded := false
var _upscale_overloaded_uri := ""
var _upscale_slow_seconds := 0
var _upscale_checked_ms := 0

func _init() -> void:
	add_child(danmaku)

## What a first 2D to 3D or AI passthrough draws in the eye buffers, for the shader warm-up: the plain pair shader and
## the full one. On a fresh install they compiled after the tap and stopped the picture for seconds (2026-12-23).
func shader_samples() -> Node3D:
	var samples := Node3D.new()
	samples.name = "PlaybackShaderSamples"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.02, 0.02)
	for alpha in [false, true]:
		var sample := MeshInstance3D.new()
		sample.name = "AlphaVideo" if alpha else "PlainVideo"
		sample.mesh = quad
		var look := ShaderMaterial.new()
		look.shader = Binding.PAIR_SHADER
		look.set_shader_parameter("plain_fast_path", true)
		look.set_shader_parameter("sharpness", 0.0)
		look.set_shader_parameter("alpha_enabled", alpha)
		look.shader = Binding._draw_shader(look, Binding.PAIR_SHADER)
		sample.material_override = look
		samples.add_child(sample)
	return samples

func _ready() -> void:
	danmaku.status_changed.connect(changed.emit)
	mode_memory.load_saved()
	chroma_memory.load_saved()
	picture_memory.load_saved()
	track_memory.load_saved()
	subtitle_layout_memory.load_saved()
	skip_range.memory.load_saved()
	subtitle_timing.load_saved()
	subtitle_encoding.load_saved()
	audio_timing.load_saved()
	whisper_memory.load_saved()
	film_sound.memory.load_saved()
	narration.memory.load_saved()
	listening.memory.load_saved()
	recent_files.load_saved()
	initialize_surface(load("res://shaders/video_rvm_pair.gdshader"))
	# Plain playback in the eye buffers (all of it on QIYU; in-scene screens, PICO's shape path, 2D->3D's
	# stereo pair off the layer elsewhere) draws with the generated plain shader: 8K VR180 cost a third less
	# GPU on Quest 3 (2026-11-26). It draws what the full path draws; perf_tune plain_fast_path=false for A/B.
	material.set_shader_parameter("plain_fast_path", true)
	color_grade.apply(material)
	caption = Label3D.new()
	caption.name = "Subtitles"
	caption.font_size = 40
	caption.pixel_size = 0.0015
	caption.outline_size = 8
	caption.no_depth_test = true
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	caption.width = 700
	caption.visible = false
	add_child(caption)
	projected_subtitles = ProjectedSubtitles.new()
	add_child(projected_subtitles)
	_subtitle_surface = MeshInstance3D.new()
	_subtitle_material = ShaderMaterial.new()
	_subtitle_material.shader = preload("res://shaders/subtitle_surface.gdshader")
	_subtitle_material.render_priority = 1
	_subtitle_surface.material_override = _subtitle_material
	_subtitle_surface.visible = false
	add_child(_subtitle_surface)
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		platform = Engine.get_singleton("QuestPlayer")
		_layer_alpha_allowed = PlatformMethods.supports(platform, "video_layer_alpha") and bool(platform.video_layer_alpha())
		_alpha_picture_allowed = PlatformMethods.supports(platform, "video_alpha_picture") and bool(platform.video_alpha_picture())
		if PlatformMethods.supports(platform, "set_mpv_alpha_edge"): platform.set_mpv_alpha_edge(alpha_edge.x, alpha_edge.y)
		platform.connect("local_video_selected", _on_selected)
		platform.connect("local_video_access", _on_local_access)
		platform.connect("mpv_pair_available", _on_pair)
		platform.connect("mpv_state", _on_state)
		if platform.has_signal("mpv_subtitle_files"):
			platform.connect("mpv_subtitle_files", _on_subtitle_files)
		platform.connect("mpv_error", _on_error)
		platform.connect("mpv_detach", _on_detach)
		platform.connect("mpv_released", _on_released)
		platform.connect("mpv_debug_command", _on_debug_command)
		platform.connect("mpv_pixel_mask", _on_pixel_mask)
		platform.connect("mpv_frozen_pair", _on_frozen_pair)
		if platform.has_signal("rvm_warmup"):
			platform.connect("rvm_warmup", _on_rvm_warmup)
		if platform.has_signal("mpv_source_diagnostic"):
			platform.connect("mpv_source_diagnostic", _on_source_diagnostic)
		if PlatformMethods.supports(platform, "bind_video_layer"):
			video_layer = VideoLayer.new(platform)
	_hole_material = ShaderMaterial.new()
	_hole_material.shader = preload("res://shaders/video_layer_hole.gdshader")
	_hole_material.render_priority = -128
	_alignment_border = ShaderMaterial.new()
	_alignment_border.shader = preload("res://shaders/video_layer_border.gdshader")
	_alignment_border.render_priority = -127
	# First photo use should not queue behind unrelated video-model cold compilation.
	_apply_geometry()
	_sync_surface_facing()

# First use of an Alpha profile compiles/tunes GPU kernels; start it before playback.
var rvm_warmup := {}
func _warm_rvm() -> void:
	if local_uri.is_empty(): return
	# JNISingleton.has_method() does not see Java plugin methods; test doubles never set this singleton.
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		Engine.get_singleton("QuestPlayer").warm_rvm(profile)

## The RVM model changed: warm it and reopen an Alpha session so it takes effect now.
## First usable displayed source frame, for every stable library URI. No second video decoder.
var _thumb_after_ms := -1          # media position to try; -1: already cached/not wanted
var _thumb_tries := 0

static func _thumbnail_source(uri: String) -> bool:
	return not ModeMemory.key_for(uri).is_empty()

var _cover_deadline := 0

func _wants_embedded_cover() -> bool:
	return display_name.get_extension().to_lower() in ["mkv", "mk3d"] or local_uri.get_slice("?", 0).get_extension().to_lower() in ["mkv", "mk3d"]

func _cancel_embedded_cover() -> void:
	if _cover_request > 0 and PlatformMethods.supports(platform, "cancel_embedded_cover"):
		platform.cancel_embedded_cover(_cover_request)
	_cover_request = 0

## The playing file's resolution and frame rate, once, for the library's list rows (media_facts.gd).
var _facts_uri := ""
func _maybe_record_facts() -> void:
	if _facts_uri == local_uri or local_uri.is_empty() or cast_token > 0 or _web_handoff or local_uri.begins_with("airplayvideo://") 		or media.state != "playing" or not media.accepts(media.session_id) or media.last_pair.is_empty():
		return
	var facts := Thumbnails.Facts.from_playback(media.playback.get("details", {}), media.format)
	if int(facts.width) <= 0 or float(facts.fps) <= 0.0: return
	_facts_uri = local_uri
	Thumbnails.Facts.remember(local_uri, facts)

## A frame is on show and nothing else is reading it.
func preview_ready() -> bool: return _thumbnail_frame_ready()

func _thumbnail_frame_ready() -> bool:
	return not (_thumbnail_busy or _layer_thumbnail_busy or _pixel_busy or _waiting_first or not _pending_revision.is_empty() \
		or media.state not in ["playing", "paused", "ended"] or media.last_pair.is_empty() \
		or not (video_layer_shown if _binding.layer else _binding.material != null))

## Why the picture on show cannot become this film's preview in the library: "" when it can.
func preview_needs() -> String:
	if local_uri.begins_with("medialib://"): return "This video's poster comes from its server"
	if local_uri.is_empty() or cast_token > 0 or _web_handoff or disc.menu_session or not _thumbnail_source(local_uri): return "Unavailable for this video"
	if Thumbnails.Chosen.allowed(local_uri): return ""
	return "Per-file settings are turned off" if Thumbnails.Chosen.Privacy.file_settings != Thumbnails.Chosen.Privacy.ALL else "Unavailable for this video"

## Returns what to tell the user.
func choose_preview() -> String:
	var uri := local_uri
	var copied: Array = await _preview_image(media.last_pair.duplicate(true))
	if uri != local_uri: return ""
	if not Thumbnails.choose(uri, copied[0]): return "Could not set the preview picture"
	thumbnail_ready.emit(uri)
	return "Preview picture set"

func restore_preview() -> String:
	if not Thumbnails.unchoose(local_uri): return "Could not set the preview picture"
	# With none of its own left the film gets one from what plays now.
	if _thumb_after_ms < 0 and not Thumbnails.has(local_uri): _thumb_tries = 0; _thumb_after_ms = 0
	thumbnail_ready.emit(local_uri)
	return "Automatic preview restored"

## The frame on show as a list picture: the left eye, the middle of a VR film. Returns [Image or null, failure].
func _preview_image(pair: Dictionary) -> Array:
	if _binding.layer:
		_layer_thumbnail_busy = true
		var copied: Array = await _layer_thumbnail(pair)
		_layer_thumbnail_busy = false
		return copied
	if not platform.pin_mpv_pair(int(pair.session_id), int(pair.slot_token)): return [null, "pin"]
	_thumbnail_busy = true
	# Own wrappers/ExternalTexture, so a close cannot detach/rebind our readback source.
	var binding := Binding.new()
	var target := ShaderMaterial.new()
	if not binding.bind(target, pair):
		platform.release_mpv_pair_pin(int(pair.session_id), int(pair.slot_token))
		_thumbnail_busy = false
		return [null, "bind"]
	var stereo := bool(pair.get("stereo_sbs", false)) or binding.warped
	var tb := stereo and bool(pair.get("top_bottom", false))
	var full := Vector2(Binding.warp_size(pair)) if binding.warped else Vector2(pair.width, pair.height)
	var eye := Vector2(full.x * (0.5 if stereo and not tb else 1.0), full.y * (0.5 if tb else 1.0))
	var scale: Array = pair.get("color_uv_scale", [1.0, 1.0])
	var image: Image = await Thumbnails.capture(self, binding.color_texture(), str(binding.ticket.get("color_target", "")) == "external",
		stereo, Thumbnails.crop_for(geometry, eye), Vector2(float(scale[0]), float(scale[1])), tb)
	binding.unbind()
	platform.release_mpv_pair_pin(int(pair.session_id), int(pair.slot_token))
	_thumbnail_busy = false
	return [image, ""]

func _maybe_capture_thumbnail() -> void:
	if cast_token > 0: return
	if _thumb_after_ms < 0 or not _thumbnail_frame_ready(): return
	if not _cover_checked:
		_cover_checked = true
		if _wants_embedded_cover() and PlatformMethods.supports(platform, "request_embedded_cover"):
			_cover_request = platform.request_embedded_cover(local_uri)
			_cover_deadline = Time.get_ticks_msec() + 4500
	if _cover_request > 0:
		var state: String = platform.embedded_cover_state(_cover_request)
		if state == "pending" and Time.get_ticks_msec() < _cover_deadline: return
		if state == "ready":
			var bytes: PackedByteArray = platform.take_embedded_cover(_cover_request)
			_cover_request = 0
			var cover := preload("res://scripts/raw_image.gd").decode(bytes)
			if cover != null and Thumbnails.store(local_uri, cover):
				_thumb_after_ms = -1
				_thumbnail_result = {"state": "stored", "source": "embedded_cover", "width": cover.get_width(), "height": cover.get_height()}
				thumbnail_ready.emit(local_uri)
				return
		else: _cancel_embedded_cover()
	if int(media.last_pair.get("pts_us", 0)) / 1000 < _thumb_after_ms:
		return
	var uri := local_uri
	var sequence := _thumbnail_sequence
	var cache_generation := Thumbnails.generation
	var pair := media.last_pair.duplicate(true)
	var layer := _binding.layer
	var after := _thumb_after_ms
	_thumb_after_ms = -1
	var copied: Array = await _preview_image(pair)
	var image: Image = copied[0]
	var failure := str(copied[1])
	if failure == "pin": _thumb_after_ms = after
	if failure in ["pin", "bind"]: return
	if sequence != _thumbnail_sequence or uri != local_uri or cache_generation != Thumbnails.generation: return
	if not image or image.is_empty():
		_thumbnail_result = {"state": "capture_failed", "layer": layer, "reason": failure}
		# A runtime whose layer surface cannot be copied fails every time: stop after a few tries.
		_thumb_tries += int(layer)
		_thumb_after_ms = int(pair.pts_us) / 1000 + 2000 if _thumb_tries < 3 else -1
		return
	# A fade or a black opening says nothing about the video: try again a little later.
	var small := image.duplicate() as Image
	small.resize(16, 9, Image.INTERPOLATE_BILINEAR)
	var light := 0.0
	for y in 9:
		for x in 16:
			light += small.get_pixel(x, y).get_luminance()
	_thumb_tries += 1
	if light / 144.0 < 0.06 and _thumb_tries < 3:
		_thumb_after_ms = int(pair.pts_us) / 1000 + 2000
		return
	var stored := Thumbnails.store(uri, image)
	_thumbnail_result = {"state": "stored" if stored else "store_failed", "pts_us": int(pair.pts_us),
		"width": image.get_width(), "height": image.get_height(), "source_epoch": int(pair.source_epoch)}
	if stored: thumbnail_ready.emit(uri)
	_write_debug_report()

## A layer session's picture is only on the decoder surface: the platform copies its last buffer
## once, cropped like Thumbnails.capture (left eye, crop_for). Returns [Image or null, failure].
func _layer_thumbnail(pair: Dictionary, whole := false, sample_crop := Vector4(0, 0, 1, 1), sample_size := Vector2i.ZERO) -> Array:
	var stereo := bool(pair.get("stereo_sbs", false))
	var tb := stereo and bool(pair.get("top_bottom", false))
	var crop := Thumbnails.crop_for(geometry, Vector2(float(pair.width) * (0.5 if stereo and not tb else 1.0), float(pair.height) * (0.5 if tb else 1.0)))
	# Eye UV to frame UV: the left eye is the left half, or the top one.
	if tb:
		crop.y *= 0.5; crop.w *= 0.5
	elif stereo:
		crop.x *= 0.5; crop.z *= 0.5
	if whole: crop = sample_crop
	var size := sample_size if whole else Thumbnails.SIZE
	var request: int = platform.request_mpv_layer_thumbnail(int(pair.session_id), int(pair.width), int(pair.height),
		int(pair.get("surface_rotation_degrees", 0)), PackedFloat32Array([crop.x, crop.y, crop.z, crop.w]), size.x, size.y, whole)
	if request <= 0: return [null, "not_requested"]
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var state: String = platform.get_mpv_layer_thumbnail_state(request)
		if state == "pending": continue
		if state != "ready": return [null, state]
		var pixels: PackedByteArray = platform.take_mpv_layer_thumbnail(request)
		if pixels.size() != size.x * size.y * 4: return [null, "size"]
		return [Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels), ""]
	return [null, "timeout"]

## Profiles compiling right now (any model), from the warmup reports.
var warming := {}

## Alpha on [value] starts at once; a cold profile first compiles for ~40 s per model.
func profile_ready(value: String) -> bool:
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		return bool(Engine.get_singleton("QuestPlayer").rvm_profile_ready(value))
	return true

## The settings chose a new Alpha model size. Its first use compiles for ~40 s: warm it now, with or
## without a video, and keep a playing Alpha session on its current size until the new one is ready.
func select_profile(value: String) -> void:
	if not value in ALPHA_PROFILES: return
	default_profile = value
	_profile_pending = ""
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		Engine.get_singleton("QuestPlayer").warm_rvm(value)
	if not alpha_requested or local_uri.is_empty():
		profile = value
	elif profile_ready(value):
		set_profile(value)
	else:
		_profile_pending = value
	changed.emit()

func reload_rvm() -> void:
	_warm_rvm()
	if alpha_requested:
		_request_revision()

## Any session, including one already replaced: a stalled source is reported after its owner moved on.
func _on_source_diagnostic(id: int, payload: String) -> void:
	var report: Variant = JSON.parse_string(payload)
	if report is Dictionary: Log.record("mpv_source_diagnostic", PlaybackErrors.clean_source_diagnostic(report, id))

func _on_rvm_warmup(payload: String) -> void:
	var result: Variant = JSON.parse_string(payload)
	if result is Dictionary:
		rvm_warmup = result
		var key := str(result.get("profile_key", ""))
		if str(result.get("state", "")) == "warming":
			warming[key] = true
		else:
			warming.erase(key)
		if key == _profile_pending and str(result.get("state", "")) in ["ready", "cached"]:
			_profile_pending = ""
			if alpha_requested and not local_uri.is_empty(): set_profile(key)
			else: profile = key
		DiagnosticLog.record("rvm_warmup", result)
		changed.emit()

func pick_file() -> void:
	cancel_pending_open()
	picker_error = ""
	if platform:
		_picker_request = platform.pick_local_video()
		if _picker_request <= 0:
			picker_error = "File picker unavailable"
	else:
		picker_error = "Quest local playback required"
	changed.emit()

func _on_selected(payload: String) -> void:
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary or _picker_request <= 0 or result.get("picker_request", -1) != _picker_request:
		return
	if result.get("state") == "selected":
		_picker_request = 0
		requested_play = true
		var uri := str(result.uri)
		if open_local(uri, str(result.get("display_name", "Local video")), _resume(uri), true, false, "", {"basename": result.get("display_name", "")}):
			_file_permission_persisted = bool(result.get("persisted_permission", false))
	elif result.get("state") == "error":
		_picker_request = 0
		picker_error = str(result.get("error", "Local file unavailable"))
	elif result.get("state") == "cancelled":
		_picker_request = 0
		picker_error = ""
	elif result.get("state") == "checking":
		picker_error = CHECKING_ACCESS
	changed.emit()
	if result.get("state") == "error": playback_failed.emit()

func cancel_pending_open() -> void:
	var picker := _picker_request
	_picker_request = 0
	if picker > 0 and platform:
		platform.cancel_local_video_pick(picker)
	var previous := _access_request
	_access_request = 0
	_access_pending = {}
	if previous > 0 and platform:
		platform.cancel_local_video_access(previous)

# Library selection: MediaStore content URIs are readable through the media permission;
# network URIs (smb://, DLNA http) have no document grant to check.
func open_library(uri: String, title: String, metadata: Dictionary = {}, from_start: bool = false) -> bool:
	if vr_passthrough.active(): return false
	cast_token = 0
	var cover := str(metadata.get("cover", recent_files.lookup(uri).get("cover", "")))
	var opened := false
	if metadata.get("web_handoff", false) and (uri.begins_with("https://") or uri.begins_with("http://") or uri.begins_with("webvideo://capture/")):
		requested_play = true
		opened = open_local(uri, title, 0 if from_start else clampi(int(metadata.get("start_ms", 0)), 0, 604800000), true, false, "", metadata)
	elif uri.begins_with("medialib://") and not metadata.is_empty():
		requested_play = true
		var start: int = int(metadata.get("start_ms", -1))
		opened = open_local(uri, title, 0 if from_start else (_resume(uri) if start < 0 else start), true, false, str(metadata.get("basename", "")), metadata)
	elif not recent_files.lookup(uri).is_empty():
		opened = open_recent(uri, from_start, metadata)
	else:
		requested_play = true
		opened = open_local(uri, title, 0 if from_start else _resume(uri), true, false, "", metadata)
	if opened and RecentFiles.valid_cover(cover): _library_cover = cover
	return opened

func open_recent(uri: String, from_start: bool = false, metadata: Dictionary = {}) -> bool:
	if vr_passthrough.active(): return false
	var entry := recent_files.lookup(uri)
	if entry.is_empty() or not platform:
		return false
	if not uri.begins_with("content://"):
		requested_play = true
		return open_local(uri, str(entry.title), 0 if from_start else _resume(uri), true, false, "", metadata)
	cancel_pending_open()
	_access_pending = {"uri": uri, "title": str(entry.title), "start_ms": 0 if from_start else _resume(uri), "metadata": metadata.duplicate(true)}
	_access_request = platform.request_local_video_access(uri)
	if _access_request <= 0:
		_access_pending = {}
		picker_error = "File access check busy or unavailable"
		changed.emit()
		playback_failed.emit()
		return false
	picker_error = CHECKING_ACCESS
	changed.emit()
	return true

func _on_local_access(id: int, payload: String) -> void:
	if id != _access_request or _access_pending.is_empty():
		return
	var parser := JSON.new()
	if parser.parse(payload) != OK or not parser.data is Dictionary:
		return
	var result: Dictionary = parser.data
	if result.get("uri") != _access_pending.uri:
		return
	var pending := _access_pending.duplicate(true)
	_access_pending = {}
	_access_request = 0
	if result.get("state") != "readable" or not result.get("persisted_permission") is bool:
		picker_error = str(result.get("error", "File unavailable; select it again"))
		changed.emit()
		playback_failed.emit()
		return
	requested_play = true
	var metadata: Dictionary = pending.get("metadata", {}).duplicate(true)
	if not str(result.get("display_name", "")).is_empty(): metadata.basename = result.display_name
	if open_local(str(pending.uri), str(pending.title), int(pending.start_ms), true, false, "", metadata):
		_file_permission_persisted = result.persisted_permission

func play_calibration_clip() -> void:
	_fixture = (_fixture + 1) % 3
	var filename: String = ["mp03_frame_identity", "c03_sbs_grid", "mp06_audio_clock"][_fixture]
	var source := FileAccess.open("res://media/%s.mp4" % filename, FileAccess.READ)
	if not source:
		picker_error = "Calibration video unavailable"
		changed.emit()
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://fixtures"))
	var path := "user://fixtures/%s.mp4" % filename
	var target := FileAccess.open(path, FileAccess.WRITE)
	if not target:
		return
	while source.get_position() < source.get_length():
		target.store_buffer(source.get_buffer(65536))
	target.close()
	source.close()
	stereo_sbs = true
	geometry = Geometry.Geometry.FLAT
	requested_play = true
	open_local("file://" + ProjectSettings.globalize_path(path), filename, 0, false)

func open_local(uri: String, title: String, start_ms: int = 0, restore_mode: bool = true, alpha: bool = false, basename: String = "", metadata: Dictionary = {}) -> bool:
	if vr_passthrough.active() and not pip.reopening: return false
	_completed_end = ""
	var network_interleave := _network_interleave_next
	_network_interleave_next = false
	source_location = preload("res://scripts/media_location.gd").clean(metadata.get("location", {}))
	if source_location.is_empty(): source_location = preload("res://scripts/media_location.gd").infer(uri)
	recent_files.suppressed.erase(ModeMemory.key_for(uri))
	_open_trace = [{"stage": "requested", "time_ms": Time.get_ticks_msec(), "start_ms": start_ms}]
	_open_start_ms = maxi(0, start_ms)
	if not platform or not platform.mpv_supported():
		picker_error = "MPV playback backend unavailable"
		changed.emit()
		playback_failed.emit()
		return false
	cancel_pending_open()
	_keep_interleave_during_close = network_interleave
	close_video()
	_keep_interleave_during_close = false
	# After the old session is gone too: it was asked whether its film had been seen to the end.
	skip_range.begin(uri, source_location, metadata, restore_mode, cast_token == 0 and not bool(metadata.get("web_handoff", false)))
	if restore_mode:
		start_ms = skip_range.opening(start_ms, int(metadata.get("duration_ms", recent_files.lookup(uri).get("duration_ms", 0))))
		_open_start_ms = maxi(0, start_ms)
	# After the old session is gone: closing it ends its own measurement.
	if metadata.has("external_scheme"): _external_file_uri = uri if metadata.external_scheme == "content" else ""
	network.begin("" if uri == _external_file_uri else uri, source_location)
	if not pip.reopening:
		file_rotation = 0.0
		screen_rotation = 0.0
		cinema.free_rotation = 0.0
	if not pip.reopening and not _aspect_lock_applies():
		video_aspect_preset = "original"
		video_aspect_factor = 1.0
	_web_handoff = bool(metadata.get("web_handoff", false))
	if _web_handoff and not str(metadata.get("bilibili_cid", "")).is_empty():
		danmaku.open(platform, str(metadata.bilibili_cid))
	if not mode_transition.reopening: _decoder_retry_uri = ""
	if restore_mode: youtube_eac = false
	_stream_projection = StreamProjection.read(platform, uri)
	_stream_mesh = StreamProjection.mesh(_stream_projection)
	_capture_layout_pending = restore_mode
	_layout_basename = basename if not basename.is_empty() else (title if not title.is_empty() else MediaUri.filename(uri))
	var web_fullscreen := bool(metadata.get("web_fullscreen", false))
	if web_fullscreen: _layout_basename = "" # Page titles can describe a different video.
	_insta360_named = Naming.insta360(uri) or Naming.insta360(_layout_basename)
	var stated := Naming.from_metadata(_layout_basename, metadata, match_filename)
	var saved := _matching_memory(mode_memory.lookup(uri), stated)
	# Play (Beta) can resolve another video or quality at the same page URL.
	# Only reuse deliberate choices and legacy records whose origin is unknown.
	if _web_handoff and saved.has("auto_match"): saved = {}
	if not pip.reopening:
		_match_excluded = not restore_mode or not _stream_projection.is_empty() or uri.begins_with("airplayvideo://")
		_match_signature = _matching_key() if restore_mode and saved.is_empty() else str(saved.get("auto_match", ""))
	_capture_preference_exists = not saved.is_empty()
	# Alpha-packed and Alpha-wanted files say so in their names (PTMediaServer / DeoVR markers).
	if stated.get("server_stereo", false): _match_excluded = true
	if uri.begins_with("medialib://"): stated.erase("alpha")
	# A transient transport marker is not a recognized video format.
	var unmarked := stated.is_empty()
	if uri.begins_with("externalvideo://") or metadata.get("external_temporary", false): stated.external_unknown = true
	# Internal reopens retain the live mask choice, including renamed packed sources.
	if not pip.reopening:
		_auto_passthrough_on_open = auto_passthrough_from_filename or alpha
		_suppressed_packed_mask = false
		packed_file = bool(stated.get("packed", false))
		packed_alpha = packed_file and (alpha or restore_mode)
		_suppress_packed_autostart()
	_layout_pending = null
	if restore_mode:
		_depth_manual = false
		portrait.automatic = false
		_portrait_auto_explicit = false
		portrait.enhanced = false
		portrait.strength = 1.0
		# Ignore legacy per-file model choices: every file uses the size chosen in the settings.
		profile = default_profile
		depth_strength = preferred_depth_strength
		frame_sequential = false
		_frame_sequential_declined = false
		_frame_sequential_refused = ""
		if not saved.is_empty():
			# The user's own choice for this file wins over its name and shape.
			_restore_saved_mode(saved)
			# A plain 2D record from before the player could pair frames is not a choice against it.
			if not saved.has("frame_sequential") and stated.get("frame_sequential", false) and not stereo_sbs \
				and geometry == Geometry.Geometry.FLAT:
				frame_sequential = true
				stereo_sbs = true; top_bottom = false; stereo_half = false
				swap_eyes = bool(stated.get("swap", false))
		elif not web_fullscreen and not mode_lock.is_empty() and not stated.has("geometry") and not stated.has("stereo"):
			geometry = int(mode_lock.geometry)
			youtube_eac = bool(mode_lock.get("youtube_eac", false))
			stereo_sbs = int(mode_lock.layout) != 0
			top_bottom = int(mode_lock.layout) in [2, 4]
			stereo_half = int(mode_lock.layout) in [3, 4]
			fisheye_fov = int(mode_lock.fisheye_fov)
			swap_eyes = false
		elif not web_fullscreen and reuse_last_mode and not last_mode.is_empty() and unmarked:
			geometry = int(last_mode.geometry)
			youtube_eac = bool(last_mode.get("youtube_eac", false))
			stereo_sbs = int(last_mode.layout) != 0
			top_bottom = int(last_mode.layout) in [2, 4]
			stereo_half = int(last_mode.layout) in [3, 4]
			fisheye_fov = int(last_mode.fisheye_fov)
			swap_eyes = bool(last_mode.swap_eyes)
			# Resolve the fallback against the first frame before starting any 2D conversion.
			_layout_pending = stated.duplicate()
			_layout_pending.last_mode = last_mode.duplicate()
		else:
			geometry = int(stated.get("geometry", Geometry.Geometry.FLAT))
			youtube_eac = bool(stated.get("youtube_eac", false))
			stereo_sbs = bool(stated.get("stereo", geometry in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.FISHEYE]))
			top_bottom = stereo_sbs and bool(stated.get("top_bottom", false))
			stereo_half = stereo_sbs and bool(stated.get("stereo_half", false))
			fisheye_fov = int(stated.get("fisheye_fov", 180))
			swap_eyes = bool(stated.get("swap", false))
			frame_sequential = stereo_sbs and not top_bottom and bool(stated.get("frame_sequential", false))
			if not stated.has("geometry") or not stated.has("stereo") or (geometry in [Geometry.Geometry.FLAT, Geometry.Geometry.FISHEYE] and not stated.has("stereo_half")):
				_layout_pending = stated
		if saved.is_empty():
			_default_depth_pending = default_auto_depth and geometry == Geometry.Geometry.FLAT and not stereo_sbs
			depth_requested = false
		auto_depth = depth_requested
	if not _stream_projection.is_empty():
		youtube_eac = false
		_layout_pending = null
		if web_fullscreen or not restore_mode or saved.is_empty() or StreamProjection.changed_eyes(uri, _stream_projection, saved):
			geometry = int(_stream_projection.geometry)
			stereo_sbs = StreamProjection.stereo(_stream_projection)
			top_bottom = int(_stream_projection.stereo_mode) == 1
			swap_eyes = int(_stream_projection.stereo_mode) == 4
			stereo_half = false; depth_requested = false; auto_depth = false; _default_depth_pending = false
			frame_sequential = false
	if web_fullscreen: _capture_layout_pending = false
	# Manual Alpha is never restored from memory; filename opt-in follows the opening policy.
	alpha_requested = (alpha or (restore_mode and _auto_passthrough_on_open and bool(stated.get("alpha", false)))) and not packed_file
	_cancel_embedded_cover()
	_cover_checked = false
	_thumb_tries = 0
	_thumbnail_result = {}
	_thumb_after_ms = -1
	# A server cover (DLNA albumArt, media servers) is the library picture: no frame is needed.
	var server_cover := str(metadata.get("cover", recent_files.lookup(uri).get("cover", "")))
	if not _web_handoff and _thumbnail_source(uri) and not Thumbnails.has_played_picture(uri) and not RecentFiles.valid_cover(server_cover):
		_thumb_after_ms = 0
	local_uri = uri
	if not pip.reopening:
		_stall_watch.forget()
		_open_picture(uri, restore_mode and cast_token == 0 and not metadata.get("external_temporary", false),
			OS.is_debug_build() and bool(metadata.get("picture_diagnostic", false)))
		var chroma_eligible: bool = restore_mode and cast_token == 0 and not _web_handoff and not bool(metadata.get("external_temporary", false)) \
			and not bool(metadata.get("web_fullscreen", false)) and _stream_projection.is_empty() and not alpha
		chroma.apply_saved(chroma_memory.lookup(uri) if chroma_eligible else {})
		if chroma.wanted():
			chroma.suspended_session = {"valid": true, "uri": uri, "alpha_requested": alpha_requested,
				"depth_requested": depth_requested, "auto_depth": auto_depth, "packed_alpha": packed_alpha}
			alpha_requested = false; depth_requested = false; auto_depth = false; packed_alpha = false
	if oversized_source(): _drop_oversized_effects()
	server_playback.begin(uri)
	preload("res://scripts/local_media_library.gd").set_playing(platform, true)
	_file_audio_touched = false
	_restore_file_audio(whisper_memory.lookup(uri) if restore_mode else {})
	film_sound.begin(uri, restore_mode)
	_whisper_command = 0
	_whisper_remember = false
	_whisper_restore_remember = false
	whisper_error = ""
	_network_interleave_compat = network_interleave
	_warm_rvm()
	display_name = title
	_episode = EpisodeLabel.playing(_episode, uri, metadata)
	_bookmark_metadata = metadata.duplicate(true)
	_bookmark_metadata.erase("web_fullscreen") # This invocation's trigger is not a per-file preference.
	_bookmark_metadata.erase("web_handoff_exact_start")
	if not basename.is_empty(): _bookmark_metadata.basename = basename
	if str(_bookmark_metadata.get("basename", "")).is_empty():
		if uri.begins_with("file://") or uri.begins_with("smb://") or uri.begins_with("cloud://"):
			_bookmark_metadata.basename = MediaUri.filename(uri)
		elif uri.begins_with("content://"):
			_bookmark_metadata.basename = title
	if uri.begins_with("file://"):
		var source := FileAccess.open(MediaUri.decode_path(uri.trim_prefix("file://")), FileAccess.READ)
		if source: _bookmark_metadata.size = source.get_length()
	if danmaku.cid.is_empty() and cast_token == 0 and not disc.menu_session:
		danmaku.open_api(self)
	_bookmark_resolve()
	_request_timeline_points(uri)
	# Only explicit per-file choices and internal reopens can start conversion before the first frame.
	depth_requested = auto_depth and _layout_pending == null and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested and not chroma.wanted()
	if depth_requested and OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		Engine.get_singleton("QuestPlayer").warm_depth()
	# A paused web handoff can resume between distant HLS keyframes.
	_last_seek_mode = SeekPolicy.EXACT if exact_start or skip_range.skipping_opening() or _web_handoff and start_ms > 0 and metadata.get("web_handoff_exact_start", false) else SeekPolicy.normalize(seek_mode)
	# The cover comes from a displayed frame (never a second decoder). The layer has none to read, so a
	# layer session leaves it to the next eye-buffer session (Alpha, 3D, effects) instead of switching.
	# A disc menu draws its buttons over the eye-buffer picture; it is not a detour to return from.
	var disc_menu_open := disc.menu_requested(uri)
	var software := uri in _software_files and PlatformMethods.supports(platform, "set_mpv_software_decode")
	if restore_mode: _silent_uri = ""; _silent_failed_uri = "" # the sound may be back: try it again
	if PlatformMethods.supports(platform, "set_mpv_silent_output"):
		platform.set_mpv_silent_output(uri == _silent_uri)
	if software: _layer_blocked_uri = uri # software frames cannot enter the layer's decoder surface
	var layer := _layer_wanted() and not _eye_buffer_only and uri != _layer_blocked_uri and not disc_menu_open \
		and (geometry != Geometry.Geometry.FISHEYE or alpha_requested) # only Alpha's layer copy unrolls a lens
	_layer_alpha_host = layer and alpha_requested and _layer_alpha()
	# Opened in the eye buffers only for a setting of the moment (colour grade, 3D, Alpha): go to the
	# layer once that setting is undone, as a session moved off the layer does.
	if not layer and not _eye_buffer_only and not disc_menu_open and uri != _layer_blocked_uri and layer_enabled \
		and video_layer != null and video_layer.available():
		_layer_return_uri = uri
	_eye_buffer_only = false
	_cast_frame_copy = _cast_frame_copy_allowed(layer)
	if PlatformMethods.supports(platform, "set_mpv_rgba_frames"): platform.set_mpv_rgba_frames(_cast_frame_copy)
	_layer_session = false
	_frame_picture_failed = false
	_fisheye_failed = false
	_fisheye_session = 0
	_chroma_picture = false
	_chroma_failed = false
	_chroma_session = 0
	_chroma_stamp.clear()
	_chroma_picture_cap = Vector2i.ZERO
	# Reopens of the same file (loop, seeks, mode changes) keep the decision: no retry, no switches.
	if uri != _fisheye_overloaded_uri: fisheye_overloaded = false
	_fisheye_slow_seconds = 0
	if uri != _upscale_overloaded_uri: upscale_overloaded = false
	_upscale_slow_seconds = 0
	_layer_seek_hold = false
	if layer: _layer_generation = video_layer.generation
	_layer_requested = layer
	if PlatformMethods.supports(platform, "set_mpv_video_layer"):
		platform.set_mpv_video_layer(layer)
	if PlatformMethods.supports(platform, "set_mpv_interleave_compat"):
		platform.set_mpv_interleave_compat(network_interleave)
	if PlatformMethods.supports(platform, "set_mpv_software_decode"):
		platform.set_mpv_software_decode(software)
	_frame_sequential_pending = false
	if frame_sequential and (not _frame_sequential_possible() or not stereo_sbs or top_bottom or alpha_requested):
		frame_sequential = false
	if PlatformMethods.supports(platform, "set_mpv_frame_sequential"):
		platform.set_mpv_frame_sequential(frame_sequential)
	if PlatformMethods.supports(platform, "set_mpv_insv_steady"): platform.set_mpv_insv_steady(insta360_steady)
	# Remembered from an earlier run: the layer session then draws both decoder views from its first frame.
	if bool(mode_memory.lookup(uri).get("multiview", false)) and PlatformMethods.supports(platform, "set_mpv_multiview"):
		platform.set_mpv_multiview(uri)
	disc.before_open(platform, uri, not restore_mode, restore_mode and recent_files.lookup(uri).is_empty())
	disc_menu.reset()
	_quality_requested = layer and _quality_wanted(uri)
	if PlatformMethods.supports(platform, "set_layer_picture_quality"): platform.set_layer_picture_quality(_quality_requested)
	_copy_picture = PackedFloat32Array(); _copy_focus = []
	_sync_copy_picture()
	_sync_layer_lens(true)
	var id: int = platform.open_mpv_video(uri, maxi(start_ms, 0), stereo_sbs, profile, alpha_requested, true, depth_requested,
		stereo_sbs and top_bottom, _last_seek_mode == SeekPolicy.EXACT)
	media.begin(id)
	_layer_surface_size = Vector2(VideoLayer.SURFACE_SIZE, VideoLayer.SURFACE_SIZE)
	if id > 0:
		chroma.bind_session(uri, id)
	else:
		chroma.abort_and_restore(panel, _binding, material)
	narration.reset_source(uri)
	listening.reset_source(uri, restore_mode)
	playback_speed = 1.0
	var opening_speed := preferred_playback_speed if cast_allows("playback_speed") else 1.0
	if media.accepts(id) and PlatformMethods.supports(platform, "set_mpv_speed") and platform.set_mpv_speed(id, opening_speed):
		playback_speed = opening_speed
	_cast_speed_pending = cast_token > 0 and not is_equal_approx(preferred_playback_speed, 1.0) and not cast_allows("playback_speed")
	_open_trace.append({"stage": "dispatched", "time_ms": Time.get_ticks_msec(), "session_id": id})
	_remember_file = restore_mode and id > 0
	if restore_mode or cast_token > 0:
		_track_order = TrackLanguage.resolve(track_preferences, I18n.choice, OS.get_locale())
		_preferred_audio = 0; _title_audio = false
	_history_started = false
	_file_permission_persisted = false
	audio_track_id = -1
	_audio_recovery = AudioRecovery.new()
	_audio_timing_key = ""
	audio_delay = 0.0
	_audio_delay_pending = true
	_clone_applied = false
	subtitles.select(0)
	subtitles.clear(true)
	_subtitle_auto_pending = subtitle_auto_load and restore_mode
	_reset_subtitle_files()
	_subtitle_timing_key = ""
	_queue_track_restore(track_memory.lookup(uri) if restore_mode else {})
	subtitle_delay = float(subtitle_timing.lookup(uri).get("delay_seconds", 0.0)) if restore_mode else 0.0
	subtitles.set_delay(subtitle_delay)
	_subtitle_delay_pending = true
	_apply_subtitle_delay()
	bitmap_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false
	# An internal decoder change (e.g. AI passthrough) must not recapture the
	# space lock at the viewer's current head position.
	if not (pip.reopening and space_locked_view() and geometry == _applied_geometry):
		reset_view(false) # Face the new video ahead while keeping its own saved adjustments.
	_audio_pending = id > 0
	if id <= 0:
		picker_error = OpenRefusal.message(uri)
		if not OpenRefusal.address_problem(uri).is_empty():
			Log.record("open_address_refused", OpenRefusal.record(uri, {"restore": restore_mode, "cast": cast_token > 0}))
	else:
		_waiting_first = true
		_opening_deadline_ms = Time.get_ticks_msec() + OPEN_TIMEOUT_MS
		_loading_started_ms = Time.get_ticks_msec()
		_loading_status = {"remote": Loading.remote(uri), "phase": "connecting"}
		_loading_poll_ms = 0
		_loading_bytes = -1
		_loading_progress_ms = 0
		_set_backend_playing(id, false)
		picker_error = ""
	changed.emit()
	if id <= 0 and not mode_transition.active(): playback_failed.emit()
	return id > 0

func _unbind() -> void:
	if _depth_subtitles: _depth_subtitles.suspend()
	var previous: Dictionary = _binding.unbind()
	if platform and not previous.is_empty():
		if int(previous.get("frozen_frame_id", 0)) > 0:
			platform.release_mpv_frozen_frame(int(previous.frozen_frame_id))
		else:
			platform.detach_mpv_pair(int(previous.session_id), int(previous.slot_token))
	alpha_enabled = false
	_rvm_alpha = false
	depth_enabled = false
	panel.visible = false
	if caption:
		caption.visible = false

## Another player shows this film now: its decoder goes (a second 8K one costs this app its place in
## memory), the file and every choice stay for unpark().
func park() -> void:
	if parked or not platform or media.session_id <= 0: return
	parked = true
	_update_layer()
	# The window tells the server of its own viewing; coming back starts another.
	server_playback.poll(self, true)
	server_playback.finish(platform)
	reverse.drop()
	platform.close_mpv_video(media.session_id)

## [depth]: 2D to 3D as it was switched meanwhile, or null.
func unpark(position_ms: int, playing: bool, depth: Variant = null) -> void:
	if not parked: return
	var layer := _layer_session or _layer_requested
	if depth != null and depth != depth_requested and set_depth(depth): layer = not depth_requested
	parked = false
	exact_start = true
	_reopen_at(position_ms, layer, "unpark", false)
	exact_start = false
	requested_play = playing
	changed.emit()

func close_video() -> void:
	if not pip.reopening: _clear_layout_match()
	parked = false
	if pip.reopening: danmaku.park(local_uri)
	else: danmaku.close()
	network.finish()
	_read_hold = false # the hold belongs to the session that is closing
	_cast_speed_pending = false
	_default_depth_pending = false
	_remember_last_mode()
	server_playback.poll(self, true)
	server_playback.finish(platform, pip.reopening or mode_transition.reopening or _keep_interleave_during_close)
	preload("res://scripts/local_media_library.gd").set_playing(platform, false)
	if not pip.reopening: vr_passthrough.finish(false)
	if not mode_transition.reopening: mode_transition.cancel()
	if not pip.reopening: portrait.reset()
	# Decoder reopens retain the same video; an actual close or file switch cancels its export.
	if not pip.reopening: captures.cancel_export(local_uri)
	if not pip.reopening: pip.clear()
	else: pip.cancel_interaction()
	captures.stop()
	if not _keep_interleave_during_close and PlatformMethods.supports(platform, "set_mpv_interleave_compat"):
		platform.set_mpv_interleave_compat(false)
	_network_interleave_compat = false
	_network_interleave_next = false
	commit_stereo_view()
	commit_chroma_key()
	viewing_eye = 0
	if not pip.reopening:
		mirror_horizontal = false
		mirror_vertical = false
	stereo_horizontal = 0.0
	stereo_vertical = 0.0
	auto_vertical = false
	_alignment_probe = null
	stereo_size = 0
	for key in ImmersiveAdjustments.KEYS: set(key, 0.0)
	_spatial_video = false
	_spatial_metadata.clear()
	spatial_auto_disparity = true
	_apply_stereo_view()
	media.format.erase("spatial_video")
	_bookmark_scope_sequence += 1
	bookmark_loop.reset()
	_bookmark_media_id = ""
	_bookmark_metadata.clear()
	_point_source.cancel()
	_bookmark_rows.clear()
	_timeline_points = []
	_bookmark_cache_revision = -1
	_cancel_embedded_cover()
	_thumbnail_sequence += 1
	_library_cover = ""
	_record_history(true)
	reverse.drop()
	cancel_pending_open()
	if mode_memory.dirty:
		mode_memory.save()
	if chroma_memory.dirty:
		chroma_memory.save()
	if picture_memory.dirty:
		picture_memory.save()
	if track_memory.dirty:
		track_memory.save()
	if subtitle_timing.dirty:
		subtitle_timing.save()
	if subtitle_encoding.dirty: subtitle_encoding.save()
	if audio_timing.dirty: audio_timing.save()
	if whisper_memory.dirty: whisper_memory.save()
	if film_sound.memory.dirty: film_sound.memory.save()
	if narration.memory.dirty: narration.memory.save()
	if listening.memory.dirty: listening.memory.save()
	if recent_files.dirty:
		recent_files.save()
	if not pip.reopening:
		chroma.reset_and_restore(panel, _binding, material)
	else:
		chroma.detach_eye_buffer(panel, _binding, material)
		chroma.active = false
	_chroma_picture = false
	_chroma_failed = false
	_chroma_session = 0
	_chroma_stamp.clear()
	_chroma_picture_cap = Vector2i.ZERO
	if _pair_frame >= 0: _stop_pair_interpolation()
	_frame_picture = false
	_unbind()
	_layer_session = false
	_layer_requested = false # this close must not reopen the file again
	_layer_return_uri = ""
	media.playback.erase("network_interleave_retry")
	_layer_seek_hold = false
	_update_layer()
	_picture_token = -1
	if PlatformMethods.supports(platform, "destroy_layer_image"):
		platform.destroy_layer_image(VideoLayer.PICTURE_SLOT)
		platform.destroy_layer_image(VideoLayer.SUBTITLE_SLOT)
		_subtitle_layer_version = -1; _bitmap_layer_texture = null; _bitmap_layer_size = Vector2i.ZERO
		_flat_subtitle_layer_version = -1
		_subtitle_layer_failed = false
		if video_layer:
			video_layer.invalidate()
			video_layer.picture_size = Vector2.ZERO
	if platform and media.session_id > 0:
		platform.close_mpv_video(media.session_id)
	media.close()
	_stream_projection = {}; _stream_mesh = null
	_eac_mesh = null
	material.set_shader_parameter("projection_mesh", false)
	material.set_shader_parameter("projection_uv_packed", false)
	narration.reset_source()
	listening.reset_source()
	_pending_pair = {}
	_pending_revision = {}
	_freeze_request = 0
	_freeze_skipped = false
	_debug_seek_delay_until_ms = 0
	_waiting_first = false
	_audio_pending = false
	_opening_deadline_ms = 0
	_whisper_command = 0; _whisper_remember = false; _whisper_restore_pending = false
	_whisper_restore_remember = false
	audio_whisper = 0; file_volume_step = 0; whisper_error = ""
	_file_audio_resume = false
	_output_deadline_ms = 0
	_buffering_deadline_ms = 0
	_track_restore.clear()
	_track_choices.clear()
	_reset_subtitle_files()
	control.close()
	_remember_file = false
	if not pip.reopening:
		black_bars.restore()
		_trim_layout = Vector4i.ZERO
	else:
		# A same-film decoder/layer change keeps the verified frame, including
		# protected captions. Recheck it on the first real frame of the new session.
		black_bars.cancel()
		black_bars.seek()
	if _trim_overlay: _trim_overlay.visible = false
	if not pip.reopening:
		_picture_eligible = false
		_picture_pending = true
		_picture_edited = false
	_web_handoff = false
	_mode_user_changed = false
	_mode_memory_cleared = false
	subtitles.clear(true)
	dual_subtitles.reset()
	bitmap_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false
	changed.emit()

func checkpoint_playback() -> void:
	commit_stereo_view()
	_record_history(true)

func clear_history() -> void:
	if recent_files.clear_all() and not recent_files.save():
		Log.record("recent_file_save_failed", {"error": recent_files.last_error})
	_history_started = false

## A file that comes with its own position, whatever the history says: {"uri", "position_ms"}.
var resume_override := {}

func _resume(uri: String) -> int:
	if resume_override.get("uri", "") == uri: return int(resume_override.position_ms)
	return recent_files.resume_position(uri) if history_enabled else 0

func discard_file_settings() -> void:
	file_rotation = 0.0
	cinema.free_rotation = 0.0
	if geometry == Geometry.Geometry.FLAT: screen_rotation = 0.0
	if chroma.wanted():
		chroma.abort_and_restore(panel, _binding, material)
		chroma.suspended_session.clear()
		chroma.user_changed = true
		_chroma_picture = false; _chroma_session = 0; _chroma_stamp.clear(); _picture_token = -1
		_sync_portrait()
		_update_layer()
	_restore_default_picture()
	if not _aspect_lock_applies():
		video_aspect_preset = "original"
		video_aspect_factor = 1.0
	_video_aspect_dirty = false
	_mode_user_changed = true
	black_bars.restore()
	skip_range.discard()
	_apply_geometry()
	_encoding_choices.clear()
	# A late successful conversion may remain active, but cannot undo an explicit clear.
	if not _encoding_pending.is_empty(): _encoding_pending.persist = false
	listening.set_option("listening_enabled", false)
	commit_stereo_view()
	_mode_memory_cleared = true
	_whisper_remember = false
	_whisper_restore_remember = false

func _record_history(force: bool = false) -> void:
	# Browser handoffs need their live page/session to reopen. Keep per-file settings independent.
	if _web_handoff: return
	if recent_files.suppressed.has(ModeMemory.key_for(local_uri)) and (not force or not _history_started): return
	# An extra title of a Blu-ray disc keeps the main title's resume position.
	if not history_enabled or not _remember_file or disc.extra() or not media.accepts(media.session_id) or media.last_pair.is_empty() \
		or not media.last_pair.get("source_pts_verified", false) or not panel.visible:
		return
	var pair: Dictionary = media.last_pair
	if int(pair.get("session_id", 0)) != media.session_id or int(pair.get("generation", 0)) != media.generation:
		return
	if not _history_started:
		if not recent_files.opened(local_uri, display_name, _file_permission_persisted):
			return
		recent_files.set_location(local_uri, source_location if not source_location.is_empty() else preload("res://scripts/media_location.gd").infer(local_uri))
		_history_started = true
		recent_files.set_cover(local_uri, _library_cover)
		force = true
	var now := Time.get_ticks_msec()
	if not force and now < _history_save_ms:
		return
	var position_ms := clampi(int(float(pair.pts_us) / 1000.0), 0, 2147483647)
	_history_save_ms = now + 5000
	if not recent_files.save_progress(local_uri, position_ms, control.duration_ms, media.state == "ended" or skip_range.over(position_ms), force):
		Log.record("recent_file_save_failed", {"error": recent_files.last_error})

func _request_revision(position_ms: int = -1, mode: String = "", source_reset: bool = false, initial_layout: bool = false,
		forward_keyframe: bool = false) -> void:
	if position_ms >= 0: captures.stop()
	if not platform or not media.accepts(media.session_id):
		return
	if reverse.active:
		var shown: int = reverse.leave()
		if position_ms < 0:
			# The film itself was left elsewhere: whatever changes, it goes on from the picture on show.
			control.seek_absolute(shown)
			position_ms = control.target_ms; mode = SeekPolicy.EXACT
	_pending_revision = {"stereo": stereo_sbs, "alpha": alpha_requested, "profile": profile, "position_ms": position_ms,
		"depth": depth_requested and not alpha_requested and not stereo_sbs, "top_bottom": stereo_sbs and top_bottom,
		"seek_mode": SeekPolicy.normalize(seek_mode if mode.is_empty() else mode)}
	_pending_revision.forward_keyframe = forward_keyframe and position_ms >= 0 and _pending_revision.seek_mode == SeekPolicy.SPEED
	if position_ms >= 0 and black_bars.automatic and not black_bars.manual:
		black_bars.seek()
	if source_reset: _pending_revision.source_reset = true
	if initial_layout: _pending_revision.initial_layout = true
	# Exported diagnostics: mode switches only, not the seeks that share this path.
	var wanted := [_pending_revision.alpha, _pending_revision.depth, _pending_revision.stereo]
	if wanted != _mode_recorded:
		_mode_recorded = wanted
		DiagnosticLog.record("video_mode_requested", {"alpha": wanted[0], "depth": wanted[1], "stereo": wanted[2], "session_id": media.session_id, "position_ms": position_ms})
	_set_backend_playing(media.session_id, false)
	_waiting_first = true
	_output_deadline_ms = Time.get_ticks_msec() + OUTPUT_TIMEOUT_MS
	_loading_started_ms = Time.get_ticks_msec(); _loading_poll_ms = 0; _loading_progress_ms = 0
	subtitles.clear()
	dual_subtitles.state.clear()
	bitmap_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false
	if caption:
		caption.visible = false
	if position_ms >= 0: _seek_event("requested")
	_try_revision()

func _start_seek_freeze() -> bool:
	if _layer_session: return false # the layer surface keeps its frame until the new one
	if _freeze_skipped:
		_freeze_skipped = false
		return false
	# Capture exactly once before seek/flush; rapid requests share this frame.
	if _freeze_request == 0 and not _binding.ticket.is_empty() and not _is_frozen():
		var capable := Engine.has_singleton("QuestPlayer") or platform.has_method("freeze_mpv_pair")
		if capable:
			_freeze_sequence += 1
			_freeze_request = _freeze_sequence
			if platform.freeze_mpv_pair(media.session_id, int(_binding.ticket.slot_token), _freeze_request): return true
			_freeze_request = 0
			_freeze_failed("Frame capture request rejected")
	return false

func _is_frozen() -> bool:
	return int(_binding.ticket.get("frozen_frame_id", 0)) > 0

## The pixels of the surface the video layer shows. A seek keeps the surface but starts a session that has not
## reported it yet: the nominal size would be a rectangle outside a smaller surface, which hides the layer.
func layer_surface_size() -> Vector2:
	var reported := Vector2(float(media.playback.get("layer_surface_width", 0.0)), float(media.playback.get("layer_surface_height", 0.0)))
	if reported.x > 0.0 and reported.y > 0.0: _layer_surface_size = reported
	return _layer_surface_size

## The displayed picture outlives its decoder session during a seek. Include
## the time spent copying it, but never report a hold after a failed capture.
func holding_seek_picture() -> bool:
	if not _waiting_first or not media.accepts(media.session_id): return false
	return _layer_seek_hold or _is_frozen() or (not _binding.ticket.is_empty() and int(_pending_revision.get("position_ms", -1)) >= 0)

func _seek_event(stage: String) -> void:
	_seek_trace.append({"stage": stage, "time_ms": Time.get_ticks_msec(), "visible": panel != null and panel.visible,
		"frozen": _is_frozen(), "capture_pending": _freeze_request > 0,
		"session_id": media.session_id, "target_ms": control.target_ms,
		"displayed_pts_us": int(_binding.ticket.get("pts_us", -1)),
		"freeze_copy_us": int(_binding.ticket.get("freeze_copy_us", 0))})
	if _seek_trace.size() > 64: _seek_trace.pop_front()
	_write_debug_report()

## The held picture only covers the gap until the new frame. Without it the seek still goes
## ahead: cancelling it left the viewer at the old position with a playback failure shown.
func _freeze_failed(reason: String) -> void:
	DiagnosticLog.record("mpv_seek_freeze_failed", {"reason": reason, "session_id": media.session_id,
		"ticket_session": int(_binding.ticket.get("session_id", 0)), "slot_token": int(_binding.ticket.get("slot_token", 0)),
		"frame_id": int(_binding.ticket.get("frame_id", 0)), "playing": requested_play, "target_ms": control.target_ms})
	_seek_event("capture_failed")

func _seek_unfrozen(reason: String) -> void:
	_freeze_request = 0
	_freeze_skipped = true
	_freeze_failed(reason)
	_try_revision()

func _on_frozen_pair(id: int, payload: String) -> void:
	var report: Variant = JSON.parse_string(payload)
	if not report is Dictionary: return
	if vr_passthrough.frozen(id, report): return
	if mode_transition.frozen(id, report): return
	var pair: Dictionary = report.get("pair", {})
	if id != media.session_id or int(report.get("request_id", 0)) != _freeze_request \
			or _pending_revision.is_empty() or int(_pending_revision.position_ms) < 0:
		if int(pair.get("frozen_frame_id", 0)) > 0:
			platform.release_mpv_frozen_frame(int(pair.frozen_frame_id))
		if int(report.get("request_id", 0)) == _freeze_request: _freeze_request = 0
		return
	if report.get("state") != "ready":
		_seek_unfrozen(str(report.get("error", "Frame capture failed")))
		return
	# Preserve visibility, shader parameters and effect state during replacement.
	var previous := _binding.unbind()
	if not _binding.bind(material, pair):
		_binding.bind(material, previous)
		_sync_portrait()
		platform.release_mpv_frozen_frame(int(pair.frozen_frame_id))
		_seek_unfrozen("Frozen video frame could not be bound")
		return
	platform.detach_mpv_pair(int(previous.session_id), int(previous.slot_token))
	_sync_portrait()
	_freeze_request = 0
	_seek_event("frozen")
	_try_revision()

func _try_revision() -> void:
	if _pending_revision.is_empty() or _freeze_request > 0 or _pixel_busy or _thumbnail_busy:
		return
	var source_reset: bool = _pending_revision.get("source_reset", false)
	var initial_layout: bool = _pending_revision.get("initial_layout", false)
	if mode_transition.capturing() or (not source_reset and mode_transition.active() and mode_transition.stage == "preparing" and _waiting_first): return
	if not source_reset and not initial_layout and int(_pending_revision.position_ms) < 0 and mode_transition.guard_revision(): return
	if int(_pending_revision.position_ms) >= 0 and not mode_transition.active() and _start_seek_freeze(): return
	if int(_pending_revision.position_ms) >= 0 and Time.get_ticks_msec() < _debug_seek_delay_until_ms:
		return
	var request := _pending_revision
	# A lens film plays off the layer until Alpha's copy unrolls it there: at once, not by way of the eye buffers.
	var to_lens: bool = not _layer_session and not _layer_requested and bool(request.alpha) and geometry == Geometry.Geometry.FISHEYE \
		and local_uri != _layer_blocked_uri and captures.recording.is_empty() and not disc.menu_session and _layer_wanted()
	# Asked for while the player is still setting the film up: a layer opened without the effect would take the request
	# and then show the plain picture for good. The first report says whether there is a layer, and where the film started.
	if media.frame_counter == 0 and not media.playback.has("layer_active") and (to_lens or (_layer_requested \
		and not _layer_session and ((bool(request.alpha) and not _layer_alpha_host) or bool(request.depth)))): return
	if _layer_session and ((bool(request.alpha) and not _layer_alpha()) or bool(request.depth)):
		_pending_revision = {}
		_reopen_on_eye_buffer(int(request.position_ms), "revision_effect", not initial_layout)
		return
	if _layer_session and bool(request.alpha) and not _layer_alpha_host:
		# Alpha on a layer session opened without it: its decoder has no frame fan-out for the model.
		_pending_revision = {}
		_reopen_at(int(request.position_ms), true, "revision_alpha_host")
		return
	if to_lens:
		_pending_revision = {}
		_reopen_at(int(request.position_ms), true, "revision_lens")
		return
	var id: int = platform.revise_mpv_video(media.session_id, request.stereo, request.alpha, request.profile, request.position_ms,
		request.depth, request.top_bottom, request.seek_mode == SeekPolicy.EXACT, bool(request.get("forward_keyframe", false)))
	if id <= 0:
		if OS.is_debug_build() and not _revision_refused_logged:
			_revision_refused_logged = true
			DiagnosticLog.record("mpv_revision_refused", {"request": request, "layer_session": _layer_session})
		return
	# A second seek can replace the target before its first frame arrives.
	_layer_seek_hold = _layer_session and int(request.position_ms) >= 0 and (media.frame_counter > 0 or _layer_seek_hold)
	if int(request.position_ms) < 0 or not (_is_frozen() or _layer_seek_hold): _unbind()
	_pending_pair = {}
	_pending_revision = {}
	var held_format := media.format.duplicate()
	_track_choices = _capture_track_choices()
	var previous_session := media.session_id
	media.begin(id)
	if chroma.wanted() and chroma.bound_uri == local_uri:
		chroma.bind_session(local_uri, id)
	listening.processing_revised(previous_session, id)
	mode_transition.preparing()
	if _is_frozen() or _layer_seek_hold: media.format = held_format
	_set_backend_playing(id, false)
	if int(request.position_ms) >= 0:
		_last_seek_mode = request.seek_mode
		control.take_pending()
		_debug_seek_delay_until_ms = 0
		_seek_event("seek_started")
	changed.emit()

## Alpha as the user sees it: live RVM, or the mask packed in this file.
func alpha_wanted() -> bool:
	return alpha_requested or (packed_file and packed_alpha)

func chroma_wanted() -> bool:
	return chroma.wanted()

func chroma_active() -> bool:
	return chroma.is_active()

func chroma_recording_blocked() -> bool:
	return (_layer_session or _layer_requested) and not captures.recording.is_empty()

func chroma_available() -> bool:
	return not local_uri.is_empty() and media.accepts(media.session_id) and not is_spatial_video() \
		and cast_allows("alpha") and not chroma_recording_blocked()

func _chroma_can_remember() -> bool:
	return _remember_file and cast_token == 0 and not _web_handoff and ModeMemory.Privacy.settings_allowed(local_uri)

func _remember_chroma() -> void:
	if chroma.wanted() and chroma.keep_start(): chroma_start_changed.emit(chroma.start)
	if not _chroma_can_remember() or not chroma.wanted(): return
	if chroma_memory.remember(local_uri, chroma.snapshot()) and not chroma_memory.save():
		Log.record("file_chroma_save_failed", {"error": chroma_memory.last_error})

func _forget_chroma() -> void:
	if not _remember_file or local_uri.is_empty(): return
	if not chroma_memory.forget(local_uri):
		Log.record("file_chroma_save_failed", {"error": chroma_memory.last_error})

func _yield_chroma_to_other_mode() -> void:
	if not chroma.wanted(): return
	_forget_chroma()
	chroma.abort_and_restore(panel, _binding, material)
	chroma.suspended_session.clear()
	_chroma_picture = false; _chroma_session = 0; _chroma_stamp.clear(); _picture_token = -1

## ChromaKey keeps AI portrait passthrough and 2D to 3D off while on, so finding either back on means
## the 2D/3D transition that turning it on started failed and restored the previous mode
## (video_mode_transition._restore_mode, then _remember_mode): the switch to ChromaKey is undone with it.
func _drop_chroma_after_mode_rollback() -> void:
	var snap := chroma.suspended_session
	var packed := bool(snap.get("valid", false)) and str(snap.get("uri", "")) == local_uri and bool(snap.get("packed_alpha", false))
	DiagnosticLog.record("chroma_mode_rollback", {"session_id": media.session_id, "alpha": alpha_requested, "depth": depth_requested})
	_yield_chroma_to_other_mode()
	packed_alpha = packed and packed_file and packed_mask_available()
	_apply_packed()

func set_chroma_key(enabled: bool) -> bool:
	if enabled == chroma.wanted(): return true
	if enabled:
		if not chroma_available(): return false
		var saved := chroma_memory.lookup(local_uri) if _chroma_can_remember() else {}
		chroma.suspended_session = {"valid": true, "uri": local_uri, "alpha_requested": alpha_requested,
			"depth_requested": depth_requested, "auto_depth": auto_depth, "packed_alpha": packed_alpha}
		var need_backend_revise := alpha_requested or depth_requested or _binding.warped
		alpha_requested = false
		portrait.reset()
		depth_requested = false
		auto_depth = false
		packed_alpha = false
		_apply_packed()
		if material:
			material.set_shader_parameter("alpha_enabled", false)
			material.set_shader_parameter("depth_enabled", false)
		if not saved.is_empty(): chroma.apply_saved(saved)
		else:
			chroma.requested = true
			chroma.active = false
		chroma.user_changed = true
		chroma.bind_session(local_uri, media.session_id)
		_remember_chroma()
		_chroma_failed = false; _chroma_session = 0; _chroma_stamp.clear(); _picture_token = -1
		if _layer_session:
			_reopen_on_eye_buffer(-1, "chroma_key")
		elif need_backend_revise:
			_request_revision()
		else:
			_sync_portrait()
			_update_layer()
		changed.emit()
		return chroma.wanted() # false when the 2D/3D transition refused the switch and rolled back
	if chroma_recording_blocked(): return false
	_forget_chroma()
	var snap := chroma.suspended_session.duplicate()
	chroma.abort_and_restore(panel, _binding, material)
	chroma.suspended_session.clear()
	chroma.user_changed = true
	_chroma_picture = false; _chroma_session = 0; _chroma_stamp.clear(); _picture_token = -1
	if snap.get("valid", false) and str(snap.get("uri", "")) == local_uri:
		packed_alpha = bool(snap.get("packed_alpha", false)) and packed_file and packed_mask_available()
		alpha_requested = bool(snap.get("alpha_requested", false)) and not packed_file
		auto_depth = bool(snap.get("auto_depth", false))
		depth_requested = bool(snap.get("depth_requested", false)) and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested
		_apply_packed()
		if alpha_requested or depth_requested:
			_request_revision()
	_sync_portrait()
	_update_layer()
	changed.emit()
	return true

func set_chroma_preset(value: String) -> bool:
	if not chroma.wanted() or not chroma.set_preset(value): return false
	_chroma_stamp.clear()
	_remember_chroma()
	_sync_portrait()
	_update_layer()
	changed.emit()
	return true

# --- The eyedropper (key_color_picker.gd) -----------------------------------------------------

## The film shows whole while its backdrop is looked for.
func begin_key_pick() -> bool:
	if not chroma.is_active(): return false
	chroma.begin_pick()
	_redraw_key()
	return true

func try_key_pick(color: Color, spread: float) -> void:
	if not chroma.picking(): return
	chroma.try_pick(color, spread)
	_redraw_key()

func show_whole_key_pick() -> void:
	if not chroma.picking() or chroma.raw: return
	chroma.show_whole()
	_redraw_key()

func end_key_pick(keep: bool) -> void:
	if not chroma.picking(): return
	chroma.end_pick(keep)
	if keep: _remember_chroma()
	_redraw_key()
	changed.emit()

## Binds the eyedropper's material to the picture on show. release_key_pick lets go of it.
func share_key_pick(target: ShaderMaterial) -> bool:
	return chroma.share_pick(target, _binding)

func release_key_pick(target: ShaderMaterial) -> void:
	_binding.unshare(target)

func _redraw_key() -> void:
	_chroma_stamp.clear()
	_sync_portrait()
	_update_layer()

func preview_chroma_parameter(key: String, percent_value: float) -> bool:
	if not chroma.wanted() or not is_finite(percent_value): return false
	if not chroma.set_parameter(key, percent_value / 100.0): return false
	_chroma_stamp.clear()
	_sync_portrait()
	_update_layer()
	return true

func commit_chroma_key() -> void:
	if not chroma.dirty_preview: return
	chroma.dirty_preview = false
	_remember_chroma()

## The URI/effect preferences survive close for history; they are not playback state.
func has_active_presentation() -> bool:
	if local_uri.is_empty() or not media.accepts(media.session_id): return false
	return media.state != "ended" or (loop_enabled and requested_play) \
		or _waiting_first or not _pending_revision.is_empty()

func set_alpha_edge(feather: float, shrink: float) -> void:
	alpha_edge = AlphaEdge.bounds(feather, shrink)
	if material: material.set_shader_parameter("alpha_edge", alpha_edge)
	if PlatformMethods.supports(platform, "set_mpv_alpha_edge"): platform.set_mpv_alpha_edge(alpha_edge.x, alpha_edge.y)

## The video's own Alpha mask (official packed releases: the mask in the frame corners) is in use.
func packed_mask_on() -> bool:
	return packed_file and packed_alpha

## Projection and source mask packing are separate. Only full SBS packing is supported.
func packed_mask_available() -> bool:
	return not is_spatial_video() and geometry in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.FISHEYE] \
		and stereo_sbs and not top_bottom and not stereo_half

## Manual selection also covers 180 SBS files without a recognized filename marker.
## It changes the mask source, never the viewing projection.
func set_packed_mask(enabled: bool) -> void:
	if enabled and not packed_mask_available(): return
	if enabled and chroma.wanted(): _yield_chroma_to_other_mode()
	if enabled == packed_mask_on() and not _suppressed_packed_mask: return
	_suppressed_packed_mask = false
	packed_file = enabled
	packed_alpha = enabled
	if enabled and alpha_requested:
		alpha_requested = false
		_request_revision()
	_apply_packed()
	_remember_mode()
	changed.emit()

func set_alpha(enabled: bool) -> bool:
	if enabled and (not cast_allows("alpha") or oversized_source() and not packed_file): return false
	if enabled and chroma.wanted(): _yield_chroma_to_other_mode()
	if packed_file:
		_suppressed_packed_mask = false
		packed_alpha = enabled
		if not _auto_passthrough_on_open: _remember_mode()
		_apply_packed()
		changed.emit()
		return true
	alpha_requested = enabled
	portrait.reset()
	if enabled:
		depth_requested = false
	_remember_mode()
	_request_revision()
	changed.emit()
	return true

## Portrait Alpha controls local relief; ordinary mono conversion uses the depth model.
func toggle_depth() -> bool:
	return set_depth(is_zero_approx(portrait.strength) if portrait_requested() else not depth_requested)

func allows_wrist_tilt() -> bool:
	return super.allows_wrist_tilt() and not frame_sequential and not is_spatial_video() \
		and not depth_requested and not depth_enabled and not alpha_requested and not cinema.active(self)

func set_depth(enabled: bool) -> bool:
	_default_depth_pending = false
	if portrait_requested():
		var applied := set_depth_strength(1.0 if enabled else 0.0)
		_remember_mode()
		return applied
	if enabled and (not cast_allows("depth") or oversized_source()): return false
	if is_spatial_video(): return false
	if enabled and (stereo_sbs or geometry != Geometry.Geometry.FLAT):
		return false
	if enabled and chroma.wanted(): _yield_chroma_to_other_mode()
	if enabled != depth_requested:
		_unlock_mode()
		black_bars.seek()
	_depth_manual = enabled
	auto_depth = enabled
	depth_requested = enabled
	if enabled:
		alpha_requested = false
	if wrist_tilt != 0.0: _apply_geometry()
	_remember_mode()
	_request_revision()
	changed.emit()
	return true

## Flat QIYU playback and flat 2D->3D through the shader's own parallax (e.g. GPU depth on Adreno
## 650) minify the frame in the eye buffer: the bridge adds 2x
## reductions to each copied frame so the shader blends two small levels instead of many full-size texels.
## Only the plain and depth variants read them; Alpha's frames never get them.
func color_levels_wanted() -> int:
	if debug_color_levels >= 0: return debug_color_levels
	if geometry != Geometry.Geometry.FLAT or alpha_requested or chroma.wanted(): return 0
	if depth_requested: return 4 if depth_enabled and not _binding.warped else 0
	return 4 if QiyuController.runtime else 0

func _send_color_levels() -> void:
	if media.session_id <= 0 or not platform: return
	# JNISingleton.has_method() cannot see Java plugin methods. Only inspect host test doubles.
	if not Engine.has_singleton("QuestPlayer") and not platform.has_method("set_mpv_color_levels"): return
	var count := color_levels_wanted()
	var key := "%d:%d" % [media.session_id, count]
	if key != _color_levels_sent and platform.set_mpv_color_levels(media.session_id, count): _color_levels_sent = key

## The bridge renders the stereo pair: tell it the strength once per session and change.
func _send_depth_view() -> void:
	_depth_eyes_seen = DepthEyes.current
	if material:
		material.set_shader_parameter("depth_convergence", DepthPosition.convergence(depth_position))
		material.set_shader_parameter("depth_eyes", DepthEyes.shares(active_mirror().x != 0))
	if not depth_enabled or media.session_id <= 0 or not platform:
		return
	# JNISingleton.has_method() cannot see Java plugin methods. Only inspect host test doubles.
	if not Engine.has_singleton("QuestPlayer") and not platform.has_method("set_mpv_depth_view"): return
	var strength := depth_strength if depth_requested else 0.0
	var turns := depth_view_turns()
	# The renderer owns the full source in coded orientation. A turned view
	# changes the parallax axis, not the source coordinates of the four cuts.
	var trim := BlackBars.turned(BlackBars.mirrored(_trim, active_mirror()), int(media.last_pair.get("rotation_degrees", 0)))
	var eyes := DepthEyes.mode(active_mirror().x != 0)
	var key := [media.session_id, strength, depth_position, depth_foreground, turns, trim, eyes]
	if key == _depth_view_sent: return
	if Engine.has_singleton("QuestPlayer") or platform.has_method("set_mpv_depth_trim"):
		if not platform.set_mpv_depth_trim(media.session_id, trim.x, trim.y, trim.z, trim.w): return
	if Engine.has_singleton("QuestPlayer") or platform.has_method("set_mpv_depth_foreground"):
		platform.set_mpv_depth_foreground(media.session_id, DepthForeground.scale(depth_foreground))
	# Before the view: a held (paused) frame is redrawn once, with both.
	if Engine.has_singleton("QuestPlayer") or platform.has_method("set_mpv_depth_turns"):
		platform.set_mpv_depth_turns(media.session_id, turns)
	if PlatformMethods.supports(platform, "set_mpv_depth_eyes"): platform.set_mpv_depth_eyes(media.session_id, eyes)
	if platform.set_mpv_depth_view(media.session_id,
		DEPTH_SHIFT * strength, DepthPosition.convergence(depth_position)):
		_depth_view_sent = key
		# The plugin drains the held-pair redraw on the GL draw callback. A
		# copy taken earlier this frame still contains the old edge pixels.
		if not RenderingServer.frame_post_draw.is_connected(_depth_view_drawn):
			RenderingServer.frame_post_draw.connect(_depth_view_drawn, CONNECT_ONE_SHOT)

func _depth_view_drawn() -> void:
	_binding.warp_revision += 1

## 2D->3D separates the eyes along the world's horizontal (GitHub issue 18): a turned screen turns the
## parallax across the picture with it. In shown UV (after the mirror), one unit being the turned picture's
## width: (1, 0) unturned, (0, -1) a quarter turn clockwise. A single mirror axis (the eyes swap with the
## horizontal one) reverses the vertical part; both mirrors together are a half turn and keep it.
func depth_view_axis() -> Vector2:
	var radians := deg_to_rad(screen_rotation)
	var c := cos(radians)
	var s := sin(radians)
	var quarter := roundf(screen_rotation / 90.0)
	if is_equal_approx(screen_rotation, quarter * 90.0): # exact axes, no stray sliver of vertical parallax
		c = [1.0, 0.0, -1.0, 0.0][posmod(int(quarter), 4)]
		s = [0.0, 1.0, 0.0, -1.0][posmod(int(quarter), 4)]
	# depth_parallax operates in original UVs even on a cropped, tilted screen.
	var size := _flat.size if _flat and _flat.size.x > 0.0 and _flat.size.y > 0.0 else Vector2.ONE
	if _trim != Vector4.ZERO: size = _screen_base * screen_scale
	var length := size.x * c * c + size.y * s * s # the picture's extent along the world's horizontal
	var axis := Vector2(c * length / size.x, -s * length / size.y)
	var mirror := active_mirror()
	if mirror.x != mirror.y: axis.y = -axis.y
	return axis

## The bridge's stereo pair at the nearest quarter turn (clockwise, as photo_rotation): 0..3. In between
## (while the screen is dragged round) only the eye-buffer parallax follows the exact angle.
func depth_view_turns() -> int:
	var turns := posmod(roundi(screen_rotation / 90.0), 4)
	var mirror := active_mirror()
	if turns % 2 == 1 and mirror.x != mirror.y: turns = 4 - turns
	return turns

func set_depth_foreground(value: Variant) -> bool:
	depth_foreground = DepthForeground.normalize(value)
	_send_depth_view()
	_picture_refresh = 6
	changed.emit()
	return true

func set_depth_position(value: Variant) -> bool:
	depth_position = DepthPosition.normalize(value)
	if material: material.set_shader_parameter("depth_convergence", DepthPosition.convergence(depth_position))
	_send_depth_view()
	_picture_refresh = 6
	changed.emit()
	return true

func depth_ready() -> bool:
	return depth_enabled and not media.last_pair.is_empty() and media.last_pair.get("depth_ran", false)

## Depth compiled for this device: 3D starts at once (otherwise frames show flat until it is).
func depth_model_ready() -> bool:
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"):
		return bool(Engine.get_singleton("QuestPlayer").depth_ready())
	return true

## The depth model moved between the GPU and the CPU (depth_backend.gd): a playing 2D to 3D session reopens
## with it, and a GPU graph never compiled here starts compiling in the background.
func restart_depth_model() -> void:
	if OS.get_name() == "Android" and Engine.has_singleton("QuestPlayer"): Engine.get_singleton("QuestPlayer").warm_depth()
	if depth_requested and not alpha_requested and not stereo_sbs and not local_uri.is_empty(): _request_revision()

## The model a starting Alpha or 2D to 3D session waits for was never compiled on this install: the wait is
## the long first-use one, and the status line says so (user, 2026-12-08). Asked once per wait.
var _cold_wait := ""
var _cold := false
func model_cold() -> bool:
	var wait := ""
	if alpha_requested and not alpha_enabled: wait = "alpha:" + profile
	elif depth_requested and not depth_enabled and not portrait_requested(): wait = "depth"
	if wait != _cold_wait:
		_cold_wait = wait
		_cold = not wait.is_empty() and not (depth_model_ready() if wait == "depth" else profile_ready(profile))
	return _cold

func set_text_protection(enabled: bool) -> void:
	depth_text_protection = false
	if not depth_text_protection:
		media.last_pair["depth_text_regions"] = []
		if material: material.set_shader_parameter("depth_text_count", 0)
	_picture_refresh = 6
	changed.emit()

func cycle_depth_strength() -> void:
	if portrait_requested():
		set_depth_strength(PORTRAIT_STRENGTHS[(PORTRAIT_STRENGTHS.find(portrait.strength) + 1) % PORTRAIT_STRENGTHS.size()])
		_remember_mode()
		return
	if set_depth_strength(DEPTH_STRENGTHS[(DEPTH_STRENGTHS.find(depth_strength) + 1) % DEPTH_STRENGTHS.size()]):
		_remember_mode()

func set_depth_strength(value: float) -> bool:
	if portrait_requested():
		portrait.strength = DepthStrength.clamp_value(value)
		_sync_portrait()
		changed.emit()
		return true
	if is_spatial_video(): return false
	var strength := DepthStrength.clamp_value(value, DepthStrength.VIDEO_MAX)
	if strength > 0.0 and (stereo_sbs or geometry != 0 or local_uri.is_empty() or media.state == "closed"): return false
	_default_depth_pending = false
	if strength>0.0 and not is_equal_approx(strength,depth_strength): _mode_user_changed=true
	if strength > 0.0:
		depth_strength = strength
		if _remember_file and media.accepts(media.session_id): preferred_depth_strength = strength
	auto_depth = strength > 0.0
	material.set_shader_parameter("depth_shift", DEPTH_SHIFT * strength)
	if depth_requested != (strength > 0.0): set_depth(strength > 0.0)
	# Nonzero changes only update parallax; never revise/restart the processing session.
	_send_depth_view()
	_picture_refresh = 6
	changed.emit()
	return true

## The extra track titled "Clone voice" (see SidecarAudio.kt); 0 when this video has none.
func clone_voice_track() -> int:
	for track in media.playback.get("details", {}).get("audio_tracks", []):
		if track is Dictionary and bool(track.get("external", false)) and (str(track.get("title", "")) == "Clone voice" or str(track.get("title", "")).to_lower().ends_with(".si.mix.m4a")):
			return int(track.get("id", 0))
	return 0

func clone_voice_active() -> bool:
	var clone := clone_voice_track()
	return clone > 0 and str(media.playback.get("details", {}).get("audio_track_id", "")) == str(clone)

## Clone voice <-> the video's own audio. The choice carries over to the next video with a clone voice.
func toggle_clone_voice() -> bool:
	var clone := clone_voice_track()
	if clone <= 0:
		return false
	var active := clone_voice_active()
	if not select_audio_track(-1 if active else clone):
		return false
	prefer_clone_voice = not active
	return true

## Whether the cut-out is on the headset. Beside a compositor-layer video the mask is a layer of its own and
## the frames Godot claims carry no Alpha, so alpha_enabled stays false there for the whole playback.
var _mask_layer_shown := false
func alpha_shown() -> bool:
	return alpha_enabled or (alpha_requested and video_layer_shown and _mask_layer_shown)

func alpha_ready() -> bool:
	return alpha_enabled and not media.last_pair.is_empty() and media.last_pair.get("inference_ran", false)

func set_playback_speed(value: float, remember: bool = true) -> bool:
	if not is_equal_approx(value, 1.0) and not cast_allows("playback_speed"): return false
	if not is_finite(value) or value < 0.25 or value > 3.0 or not media.accepts(media.session_id): return false
	if not is_equal_approx(playback_speed, value): captures.stop()
	if not PlatformMethods.supports(platform, "set_mpv_speed") or not platform.set_mpv_speed(media.session_id, value): return false
	playback_speed = value
	if remember:
		preferred_playback_speed = value
		_cast_speed_pending = false
	changed.emit()
	return true

## One frame on or back, paused. A forward step needs no seek; frame_step.gd has the rest.
func step_frame(direction: int) -> bool:
	return frame_step.step(direction)

func next_source_frame() -> bool:
	if not PlatformMethods.supports(platform, "step_mpv_frame") or not platform.step_mpv_frame(media.session_id): return false
	captures.stop()
	bookmark_loop.manual_seek(control.observed_position_ms)
	skip_range.manual_seek()
	return true

func _set_backend_playing(id: int, playing: bool) -> void:
	if not platform: return
	if reverse.active:
		reverse.play(playing and not vr_passthrough.active())
		return
	_file_audio_resume = false
	if playing and not vr_passthrough.active():
		if _remember_file and local_uri.begins_with("usb://") and not _file_audio_touched and PlatformMethods.supports(platform, "mpv_file_audio_identity"):
			_register_audio_identity(platform.mpv_file_audio_identity(id))
		film_sound.send(platform, id)
		# Native processes the signed mix request before unpausing in the same command batch.
		if _whisper_restore_pending and PlatformMethods.supports(platform, "set_mpv_file_audio") and not _apply_file_audio():
			_file_audio_resume = true
			return
	platform.set_mpv_playing(id, playing and not vr_passthrough.active())

## From the beginning, or from the end of the opening where that is skipped.
func _start_over() -> void:
	var start: int = skip_range.start_ms()
	seek_absolute(start, SeekPolicy.EXACT if start > 0 else "")

func toggle_play() -> void:
	if not cast_allows("play"): return
	if vr_passthrough.active(): return
	if bool(narration.clone_state.get("opened", false)): return
	if media.state == "ended":
		requested_play = true
		_start_over()
		return
	requested_play = not requested_play
	if not requested_play:
		_record_history(true)
	if platform and media.accepts(media.session_id):
		_set_backend_playing(media.session_id, requested_play and not _waiting_first and not mode_transition.active() and not _scrub_hold)
	changed.emit()

## The seek stick jumps on its push, so a tap shows its picture at once; a longer hold seeks once more on
## release. Only Alpha (its model is rebuilt), narration and live interpretation (both restart) pay so much
## for that second seek that they keep the single one on release, as do a cast source and reverse play.
## The eye buffers capture a frame before every seek; that could fail and cancel the seek until the captured
## frame was counted instead of owned (62f47aa9: 200 seeks in a row on Quest 2, none lost).
func scrub_push() -> bool:
	if alpha_requested or cast_token > 0 or reverse.active: return false
	return not (NarrationSettings.FEATURE_ENABLED and narration.enabled) and not listening.enabled

## A held stick may also ask for a frame per step where a seek costs a local read and nothing
## else; a disc title seeks through its own container.
func scrub_live() -> bool:
	if not _layer_session or depth_requested or not scrub_push(): return false
	if not (ModeMemory.Privacy.is_local(local_uri) or local_uri.begins_with("smb://")): return false
	# disc.uri names every opened file; only a disc reports the title it plays.
	return disc.playing < 0 and not disc.menu_session and not MediaUri.filename(local_uri).to_lower().ends_with(".iso")

## Whether a loop's end held down with − or + shows every step on its way (bookmark_loop.gd).
func tune_live() -> bool:
	return scrub_live()

func set_scrub_hold(held: bool) -> void:
	_stick_hold = held
	_sync_scrub_hold()

## The same hold for a loop's end being moved by hand (bookmark_loop.gd): the picture stands on it.
func set_tune_hold(held: bool, resume: bool = true) -> void:
	_tune_hold = held
	_sync_scrub_hold(resume)

func _sync_scrub_hold(resume: bool = true) -> void:
	var held := _stick_hold or _tune_hold
	if held == _scrub_hold: return
	_scrub_hold = held
	# A request still in flight resumes playback itself when its frame arrives.
	if not held and resume and requested_play and platform and media.accepts(media.session_id) and not _waiting_first \
		and not mode_transition.active() and not control.pending and control.in_flight == 0:
		_set_backend_playing(media.session_id, true)

func pause_for_voice_clone() -> void:
	pause_playback()

func pause_playback() -> void:
	requested_play = false
	if platform and media.accepts(media.session_id): _set_backend_playing(media.session_id, false)
	changed.emit()

func _restore_file_audio(saved: Dictionary) -> void:
	audio_whisper = 1 if saved.get("enabled", false) else 0
	file_volume_step = int(saved.get("step", 0))
	_whisper_restore_pending = audio_whisper > 0 or file_volume_step != 0

func _register_audio_identity(identity: String) -> void:
	film_sound.identify(identity, _remember_file)
	var early := whisper_memory.lookup(local_uri)
	if not whisper_memory.register_usb_identity(local_uri, identity): return
	if _file_audio_touched:
		if not early.is_empty() and whisper_memory.remember(local_uri, early): whisper_memory.save()
	elif _remember_file:
		_restore_file_audio(whisper_memory.lookup(local_uri))

func _apply_file_audio() -> bool:
	return set_file_audio(file_volume_step, audio_whisper == 1, _whisper_restore_remember, false)

func set_file_audio(step: int, enhanced: bool, remember: bool = true, user_action: bool = true) -> bool:
	if absi(step) > WhisperMemory.LIMIT_STEP or not media.accepts(media.session_id) or not PlatformMethods.supports(platform, "set_mpv_file_audio"): return false
	# Release often repeats the last preview. Reuse its confirmation so that
	# closing immediately after a confirmed drag cannot lose the preference.
	if user_action and remember and _file_audio_touched and not _whisper_restore_pending and whisper_error.is_empty() \
			and file_volume_step == step and audio_whisper == int(enhanced):
		if _whisper_command > 0: _whisper_remember = true
		else: _save_file_audio()
		return true
	var command: int = platform.set_mpv_file_audio(media.session_id, step, enhanced)
	if command <= 0: return false
	if user_action: _file_audio_touched = true
	file_volume_step = step
	audio_whisper = int(enhanced)
	_whisper_command = command
	_whisper_remember = remember
	_whisper_restore_pending = false
	_whisper_restore_remember = false
	whisper_error = ""
	changed.emit()
	return true

func change_file_volume(delta: int) -> void:
	var step := clampi(file_volume_step + delta, -WhisperMemory.LIMIT_STEP, WhisperMemory.LIMIT_STEP)
	if step != file_volume_step: set_file_audio(step, audio_whisper == 1)

func set_sound_field(value: String) -> void:
	film_sound.choose(value, _remember_file)
	if media.accepts(media.session_id): film_sound.send(platform, media.session_id)
	changed.emit()

func _confirm_audio_whisper(details: Dictionary) -> void:
	if _whisper_command == 0:
		if (audio_whisper > 0 or file_volume_step > 0) and not str(details.get("whisper_error", "")).is_empty() and not _whisper_restore_pending:
			audio_whisper = 0
			file_volume_step = mini(file_volume_step, 0)
			whisper_error = str(details.whisper_error)
			changed.emit()
		return
	if int(details.get("whisper_serial", 0)) != _whisper_command: return
	_whisper_command = 0
	whisper_error = str(details.get("whisper_error", ""))
	audio_whisper = int(details.get("whisper_level", 0))
	file_volume_step = int(details.get("file_volume_step", 0))
	if _whisper_remember and whisper_error.is_empty(): _save_file_audio()
	_whisper_remember = false
	changed.emit()

func _save_file_audio() -> void:
	if _remember_file and not whisper_memory.store_mix(local_uri, audio_whisper == 1, file_volume_step):
		Log.record("file_whisper_save_failed", {"error": whisper_memory.last_error})

func set_audio_options(track_id: int, volume: float, muted: bool) -> bool:
	if track_id < -1 or not is_finite(volume) or volume < 0.0 or volume > 100.0 or not platform or not media.accepts(media.session_id):
		return false
	var system := system_volume.supported()
	if not system and volume == 0.0:
		volume = audio_volume if audio_volume > 0.0 else 100.0
		muted = true
	if not platform.set_mpv_audio(media.session_id, track_id, 100.0 if system else volume, false if system else muted):
		return false
	# A fresh audio clock (or video-only clock) gets the normal stall window.
	if track_id != audio_track_id: _stall_watch.reset()
	audio_track_id = track_id
	if not system:
		audio_volume = volume
		audio_muted = muted
		audio_options_changed.emit(audio_volume, audio_muted)
	_audio_pending = false
	_sync_audio_timing()
	changed.emit()
	return true

## An explicit menu choice wins over automatic dubbing, including before the first frame.
## Plays another title of the open Blu-ray disc from its start; the main title
## resumes where it was left.
func select_disc_title(playlist: int) -> bool:
	if local_uri.is_empty() or local_uri != disc.uri or (playlist == disc.playing and not disc.menu_session) or \
		not disc.titles.any(func(row): return int(row.playlist) == playlist):
		return false
	if not disc.extra(): _record_history(true)
	var position := 0
	if playlist == disc.main and history_enabled and _remember_file:
		position = maxi(0, int(recent_files.lookup(local_uri).get("position_ms", 0)))
	_open_disc_title(playlist, position)
	return true

func _open_disc_title(playlist: int, position_ms: int, disc_tracks: Dictionary = {}) -> void:
	disc.request(local_uri, playlist)
	_title_audio = true
	danmaku.close() # another title is another episode
	# A menu session ran in the eye buffers; a title may return to the compositor layer.
	_reopen_at(position_ms, true if disc.menu_session else (_layer_session or _layer_requested), "disc_title")
	# The disc menu's language choice replaces the menu session's own track state.
	_disc_tracks = {}
	for channel in ["audio", "subtitle"]:
		var choice := int(disc_tracks.get(channel + "_index", -1))
		if choice >= 0 or (channel == "subtitle" and choice == -2):
			_disc_tracks[channel] = choice
			_track_restore.erase(channel); _track_choices.erase(channel)
	if _disc_tracks.has("subtitle"): _subtitle_auto_pending = false
	_disc_tracks_deadline_ms = Time.get_ticks_msec() + 15000

## Selects the tracks a disc menu chose once listed: the N-th disc track of that type.
var _disc_tracks := {}
var _disc_tracks_deadline_ms := 0
func _apply_disc_tracks() -> void:
	if _disc_tracks.is_empty() or not media.accepts(media.session_id): return
	if Time.get_ticks_msec() > _disc_tracks_deadline_ms: _disc_tracks = {}; return
	for channel in _disc_tracks.keys():
		var choice := int(_disc_tracks[channel])
		if channel == "subtitle" and choice == -2:
			if set_subtitle_track(0, false): _disc_tracks.erase(channel)
			continue
		var disc_tracks := _raw_tracks(channel).filter(func(track): return not track.get("external", false))
		disc_tracks.sort_custom(func(a, b): return int(a.get("stream_index", 0)) < int(b.get("stream_index", 0)))
		if choice >= disc_tracks.size(): continue
		var id := int(disc_tracks[choice].id)
		if (set_audio_options(id, audio_volume, audio_muted) if channel == "audio" else set_subtitle_track(id, false)):
			_disc_tracks.erase(channel)

## Leaves a disc menu for the main title: where it was left, or from its start.
func play_disc_main(from_start: bool) -> bool:
	if not disc.menu_session or disc.main < 0: return false
	if not from_start: return select_disc_title(disc.main)
	_open_disc_title(disc.main, 0)
	return true

## The disc's own HDMV menu, decoded for the eye buffers so its button plane
## draws over the picture like a PGS cue.
func open_disc_menu() -> bool:
	if local_uri.is_empty() or local_uri != disc.uri or not disc.menu_available() or disc.menu_session: return false
	if not disc.extra(): _record_history(true)
	disc.request(local_uri, DiscTitles.MENU)
	danmaku.close()
	_reopen_at(0, false, "disc_menu")
	return true

func _poll_disc_menu(now_ms: int) -> void:
	if not disc.menu_session or not media.accepts(media.session_id): return
	if disc_menu.poll(platform, now_ms): changed.emit()
	var start := disc_menu.handoff(disc.playlists, now_ms)
	if not start.is_empty(): _open_disc_title(int(start.playlist), int(start.position_ms), start)

## Screen UV (0..1 from the top left) under a ray on the flat or curved screen, or null.
func screen_uv(origin: Vector3, direction: Vector3) -> Variant:
	var hit: Variant = screen_hit(origin, direction)
	if hit == null: return null
	return surface_uv(panel.to_local(hit))

## The menu's buttons occupy its plane's drawn area; elsewhere the screen keeps its usual input.
func disc_menu_uv(origin: Vector3, direction: Vector3) -> Variant:
	if not disc.menu_session or disc_menu.bitmap.is_empty() or geometry != Geometry.Geometry.FLAT: return null
	var uv: Variant = screen_uv(origin, direction)
	if uv == null: return null
	var b := disc_menu.bitmap
	var area := Rect2(float(b.x) / float(b.canvas_width), float(b.y) / float(b.canvas_height),
		float(b.width) / float(b.canvas_width), float(b.height) / float(b.canvas_height))
	return uv if area.has_point(uv) else null

func select_audio_track(track_id: int) -> bool:
	if not captures.recording.is_empty(): captures.stop()
	if not set_audio_options(track_id, audio_volume, audio_muted): return false
	_audio_recovery.manual(track_id)
	_clone_applied = true
	prefer_clone_voice = clone_voice_track() > 0 and track_id == clone_voice_track()
	_remember_track("audio", track_id)
	return true

## Keep the user's choice on disk. A decoder fallback belongs to this playback only.
func _check_audio_failure(details: Dictionary) -> void:
	if not media.accepts(media.session_id) or media.state == "ended": return
	var event := _audio_recovery.observe(details, audio_track_id, _audio_order(), _subtitle_language)
	if event.is_empty(): return
	var session := media.session_id
	if not captures.recording.is_empty(): captures.stop()
	var target := -1
	for candidate in event.choices:
		if set_audio_options(candidate, audio_volume, audio_muted):
			target = candidate
			break
		_audio_recovery.rejected(candidate)
	Log.record("audio_recovery", {"session_id": session, "track_id": event.track_id, "reason": event.reason,
		"target": target, "action": "switch" if target > 0 else ("disable" if target == 0 else "fail")})
	if media.session_id != session: return
	if target < 0:
		_on_error(session, JSON.stringify({"code": "MPV_AUDIO_UNAVAILABLE", "stage": "audio"}))
		if platform: platform.close_mpv_video(session)
		return
	_clone_applied = true
	_audio_recovery.notify(target > 0)

func audio_recovery_caption() -> String:
	if _waiting_first or not media.accepts(media.session_id) or media.state == "ended": return ""
	return _audio_recovery.caption(Time.get_ticks_msec())

## Raising the volume unmutes (a muted slider shows 0, so a silent step up would look ignored);
## lowering keeps mute.
func set_volume_level(value: float) -> bool:
	if system_volume.supported(): return system_volume.request(value)
	return set_audio_options(audio_track_id, clampf(value, 0, 100), value <= 0)

func change_volume(delta: float) -> bool:
	if system_volume.supported(): return system_volume.request(clampf(system_volume.level() + delta, 0.0, 100.0))
	return set_audio_options(audio_track_id, clampf(audio_volume + delta, 0.0, 100.0), audio_muted and delta <= 0.0)

func toggle_mute() -> bool:
	if system_volume.supported(): return system_volume.toggle_mute()
	return set_audio_options(audio_track_id, audio_volume, not audio_muted)

func cycle_audio_track(direction: int = 1) -> bool:
	var details: Dictionary = media.playback.get("details", {})
	var tracks: Array = details.get("audio_tracks", [])
	if tracks.is_empty():
		return false
	var choices: Array[int] = [0]
	for track in tracks:
		if track is Dictionary and int(track.get("id", 0)) > 0:
			choices.append(int(track.id))
	var current := int(details.get("audio_track_id", 0))
	var index := choices.find(current)
	return select_audio_track(choices[posmod(index + direction, choices.size())])

## Same endpoint as dragging the timeline to its end. The sender owns the next URL.
func skip_cast_to_end() -> bool:
	if cast_token <= 0 or control.duration_ms <= 0 or not cast_allows("seek") \
		or not platform or not media.accepts(media.session_id): return false
	# Resume through the normal seek handoff, without toggle_play's EOF restart.
	requested_play = true
	loop_enabled = false
	var accepted := seek_absolute(control.duration_ms)
	changed.emit()
	return accepted

## [forward_keyframe]: a skip forward in speed mode lands on the keyframe after the target,
## so a step shorter than the keyframe spacing still moves on.
func seek_absolute(position_ms: int, mode: String = "", loop_return: bool = false, forward_keyframe: bool = false) -> bool:
	if vr_passthrough.active(): return false
	if not cast_allows("seek"): return false
	if not platform or not media.accepts(media.session_id):
		return false
	if not loop_return: bookmark_loop.manual_seek(position_ms); skip_range.manual_seek()
	if bookmark_loop.active: mode = SeekPolicy.EXACT
	captures.stop()
	if reverse.active and not bookmark_loop.active: return reverse.seek(position_ms)
	control.seek_absolute(position_ms)
	server_playback.seek_serial += 1
	_request_revision(control.target_ms, mode, false, false, forward_keyframe)
	return true

## A server video opened away from its detail page asks the server for its chapters.
func _request_timeline_points(uri: String) -> void:
	if cast_token > 0: return
	if not _point_source.loaded.is_connected(_on_timeline_points): _point_source.loaded.connect(_on_timeline_points)
	if not _point_source.identified.is_connected(_on_episode_identified): _point_source.identified.connect(_on_episode_identified)
	_point_source.platform = platform
	_point_source.start(uri, _bookmark_metadata)

func _on_episode_identified(uri: String, detail: Dictionary) -> void:
	if uri != local_uri or cast_token > 0: return
	_episode = EpisodeLabel.playing(_episode, uri, detail)
	changed.emit()

## The name on the player: an episode of a media server with its show and number. display_name keeps
## the server's own title, which the history, the queue and the searches go by.
func shown_title() -> String:
	return display_name if _episode.get("uri", "") != local_uri else EpisodeLabel.full(_episode.merged({"title": display_name}, true))

func _on_timeline_points(uri: String, markers: Array) -> void:
	if uri != local_uri or cast_token > 0 or _bookmark_metadata.has("markers"): return
	_bookmark_metadata.markers = markers
	_timeline_points = TimelinePoints.from_metadata(_bookmark_metadata)

func _bookmark_resolve() -> void:
	if cast_token > 0:
		_bookmark_media_id = ""; _bookmark_cache_revision = -1; _timeline_points = []; return
	_timeline_points = TimelinePoints.from_metadata(_bookmark_metadata)
	_bookmark_media_id = bookmark_store.resolve(local_uri, str(_bookmark_metadata.get("basename", "")), _bookmark_metadata.get("size", -1))
	_bookmark_cache_revision = -1

## Each seek starts a session that has not reported yet; the film stays as seekable as it was. Without
## that the panel's buttons go out after every press, and the next press falls through them.
func bookmark_seekable() -> bool:
	return frame_step.seekable()

func bookmark_scope() -> String:
	return str(_bookmark_scope_sequence) + "|" + _bookmark_media_id

func bookmark_snapshot() -> Dictionary:
	if not bookmark_seekable() or _waiting_first or control.pending or control.in_flight > 0 \
		or not _pending_revision.is_empty() or _is_frozen() or not panel or not panel.visible: return {}
	var pair: Dictionary = _binding.ticket
	if not pair.get("source_pts_verified", false) or int(pair.get("session_id", -1)) != media.session_id \
		or int(pair.get("generation", -1)) != media.generation or int(pair.get("pts_us", -1)) < 0: return {}
	var time := int(pair.pts_us) / 1000
	if time >= control.duration_ms: return {}
	return {"scope": bookmark_scope(), "position_ms": time}

func bookmarks_snapshot() -> Dictionary:
	if _bookmark_cache_revision != bookmark_store.revision:
		_bookmark_rows = bookmark_store.list_markers(_bookmark_media_id)
		_bookmark_cache_revision = bookmark_store.revision
	var result := {"bookmark_scope": bookmark_scope(), "bookmarks": _bookmark_rows, "timeline_points": _timeline_points,
		"bookmark_revision": bookmark_store.revision, "bookmark_undo": _can_undo_bookmark(),
		"bookmark_ready": not bookmark_snapshot().is_empty(), "bookmark_seekable": bookmark_seekable(),
		"seek_mode": SeekPolicy.normalize(seek_mode), "bookmark_seek_mode": SeekPolicy.bookmark_override(bookmark_seek_mode),
		"bookmark_effective_seek_mode": SeekPolicy.effective(seek_mode, bookmark_seek_mode)}
	result.merge(bookmark_loop.snapshot())
	return result

func _can_undo_bookmark() -> bool:
	return bookmark_store.can_undo() and bookmark_store.undo.get("media_id", "") == _bookmark_media_id

func bookmark_action(operation: String, marker_id: String, scope: String) -> String:
	if cast_token > 0: return ""
	if scope != bookmark_scope(): return ""
	match operation:
		"add":
			var snapshot := bookmark_snapshot()
			if snapshot.is_empty(): return ""
			var item := bookmark_store.add(local_uri, str(_bookmark_metadata.get("basename", "")), _bookmark_metadata.get("size", -1), int(snapshot.position_ms))
			bookmark_last_added = item
			return "Bookmark added" if not item.is_empty() else bookmark_store.last_error
		"delete":
			return "Bookmark deleted" if bookmark_store.remove(_bookmark_media_id, marker_id) else "Bookmark save failed"
		"undo":
			if not _can_undo_bookmark(): return ""
			return "Bookmark restored" if bookmark_store.restore() else "Bookmark save failed"
		"seek":
			if not bookmark_seekable(): return ""
			if TimelinePoints.owns(marker_id):
				var point := TimelinePoints.find(_timeline_points, marker_id)
				if point.is_empty() or int(point.position_ms) >= control.duration_ms: return ""
				return "" if seek_absolute(int(point.position_ms), SeekPolicy.effective(seek_mode, bookmark_seek_mode)) else "Bookmark jump failed"
			for marker in bookmark_store.list_markers(_bookmark_media_id):
				if marker.id == marker_id and int(marker.position_ms) < control.duration_ms:
					return "" if seek_absolute(int(marker.position_ms), SeekPolicy.effective(seek_mode, bookmark_seek_mode)) else "Bookmark jump failed"
	return ""

func set_subtitle_track(track_id: int, remember: bool = true) -> bool:
	if track_id < -1 or not platform or not media.accepts(media.session_id):
		return false
	if not remember and not subtitle_encoding_ready(track_id):
		return false
	if track_id > 0 and not subtitle_tracks().any(func(t): return int(t.id) == track_id):
		return false
	if not platform.set_mpv_subtitle(media.session_id, track_id):
		return false
	if dual_subtitles.enabled:
		var track_is_text := subtitle_tracks().any(func(t): return int(t.id) == track_id and SubtitleState.text_codec(str(t.get("codec", ""))))
		if track_id == dual_subtitles.state.requested_track or not track_is_text: dual_subtitles.set_enabled(false)
	listening.subtitle_selected(track_id, remember)
	var track: Dictionary = {}
	for item in _raw_tracks("subtitle"):
		if int(item.get("id", 0)) == track_id: track = item; break
	var timing_key := SubtitleTiming.track_key(track)
	if not timing_key.is_empty() and timing_key != _subtitle_timing_key:
		var legacy := not remember and _subtitle_timing_key.is_empty() and _remember_file
		var seconds := subtitle_timing.for_track(local_uri, timing_key, legacy)
		# Older server tracks used metadata/ID before normalized files had a stable name.
		var saved_timing := subtitle_timing.lookup(local_uri)
		if track.has("encoding") and track.has("source_file") and not track.has("source_uri") and not saved_timing.get("tracks", {}).has(timing_key):
			var old_track := track.duplicate(true); old_track.erase("source_file")
			var old_key := SubtitleTiming.track_key(old_track)
			if saved_timing.get("tracks", {}).has(old_key):
				seconds = float(saved_timing.tracks[old_key])
				if _remember_file and subtitle_timing.remember_track(local_uri, timing_key, seconds): subtitle_timing.save()
		_subtitle_timing_key = timing_key
		if not set_subtitle_delay(seconds):
			subtitle_delay = seconds; subtitles.set_delay(seconds); _subtitle_delay_pending = true
		if legacy and not subtitle_timing.lookup(local_uri).is_empty() and not subtitle_timing.lookup(local_uri).has("tracks"):
			if subtitle_timing.remember_track(local_uri, timing_key, seconds): subtitle_timing.save()
		elif remember and _remember_file:
			if subtitle_timing.remember_track(local_uri, timing_key, seconds): subtitle_timing.save()
	elif timing_key.is_empty(): _subtitle_timing_key = ""
	subtitles.select(track_id)
	bitmap_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false
	if caption:
		caption.visible = false
	if projected_subtitles:
		projected_subtitles.clear(material)
	if remember:
		_subtitle_load_request = 0; _subtitle_loaded_track = 0; subtitle_file_loading = ""
		_remember_track("subtitle", track_id)
	if remember: _subtitle_auto_pending = false
	changed.emit()
	return true

func _reset_subtitle_files() -> void:
	subtitle_search.reset()
	_encoding_pending.clear(); _encoding_result.clear(); _encoding_attempts.clear(); _encoding_choices.clear()
	subtitle_files_revision += 1
	subtitle_files.clear(); subtitle_files_state = "idle"; subtitle_file_error = ""; subtitle_file_loading = ""
	_subtitle_list_request = 0; _subtitle_load_request = 0; _subtitle_loaded_track = 0
	_subtitle_restore_attempted = false; _subtitle_files_session = media.session_id

func subtitle_picker_filename() -> String:
	var name := str(_bookmark_metadata.get("basename", ""))
	if name.is_empty() and local_uri.get_slice("://", 0) in ["file", "smb", "cloud", "usb", "content"]:
		name = TrackMemory.SubtitleSources.filename(local_uri)
	return display_name if name.is_empty() else name

func subtitle_files_available() -> bool:
	if cast_token > 0: return false
	if not PlatformMethods.supports(platform, "list_mpv_subtitle_files") or not PlatformMethods.supports(platform, "load_mpv_subtitle_file"): return false
	return local_uri.begins_with("file://") or local_uri.begins_with("usb://") or local_uri.begins_with("smb://") or local_uri.begins_with("cloud://") \
		or local_uri.begins_with("medialib://") or (local_uri.begins_with("content://com.android.externalstorage.documents/tree/"))

func request_subtitle_files() -> void:
	if not subtitle_files_available() or not media.accepts(media.session_id) or _subtitle_list_request > 0: return
	_subtitle_file_sequence += 1; _subtitle_list_request = _subtitle_file_sequence
	_subtitle_files_session = media.session_id
	subtitle_files_state = "loading"; subtitle_file_error = ""
	if not platform.list_mpv_subtitle_files(media.session_id, _subtitle_list_request):
		_subtitle_list_request = 0; subtitle_files_state = "error"; subtitle_file_error = "Unable to list subtitle files"
	changed.emit()

## Picture subtitles are large: say that one cannot be shown before reading it.
func _picture_subtitle_refused(filename: String, restoring: bool, secondary: bool) -> bool:
	if not TrackMemory.SubtitleSources.picture(filename) or (geometry == Geometry.Geometry.FLAT and not secondary): return false
	if not restoring:
		subtitle_file_error = "Text subtitles required" if secondary else "For flat video only"
		changed.emit()
	return true

func select_subtitle_file(filename: String, restoring: bool = false, secondary: bool = false) -> bool:
	if not subtitle_files_available() or not TrackMemory.valid_file(filename) or not media.accepts(media.session_id) or _subtitle_load_request > 0: return false
	# A media server's text subtitles come with the film. Only its picture files are asked for.
	if local_uri.begins_with("medialib://") and not TrackMemory.SubtitleSources.picture(filename): return false
	if _picture_subtitle_refused(filename, restoring, secondary): return false
	_subtitle_file_sequence += 1; _subtitle_load_request = _subtitle_file_sequence
	_subtitle_files_session = media.session_id
	_subtitle_loaded_track = 0; _subtitle_load_restore = restoring; _subtitle_load_secondary = secondary
	subtitle_file_loading = filename; subtitle_file_error = ""
	if not restoring:
		_track_restore.erase(dual_subtitles.CHANNEL if secondary else "subtitle")
		if not secondary: _subtitle_auto_pending = false
	if not platform.load_mpv_subtitle_file(media.session_id, _subtitle_load_request, filename):
		_subtitle_load_request = 0; subtitle_file_loading = ""; subtitle_file_error = "Unable to load subtitle"
		changed.emit(); return false
	changed.emit(); return true

func select_subtitle_uri(uri: String, restoring: bool = false, secondary: bool = false) -> bool:
	if not TrackMemory.SubtitleSources.playable(uri) or not media.accepts(media.session_id) or _subtitle_load_request > 0 \
		or not PlatformMethods.supports(platform, "load_mpv_subtitle_uri"): return false
	if _picture_subtitle_refused(TrackMemory.SubtitleSources.filename(uri), restoring, secondary): return false
	_subtitle_file_sequence += 1; _subtitle_load_request = _subtitle_file_sequence
	_subtitle_files_session = media.session_id; _subtitle_loaded_track = 0; _subtitle_load_restore = restoring; _subtitle_load_secondary = secondary
	subtitle_file_loading = TrackMemory.SubtitleSources.filename(uri); subtitle_file_error = ""
	if not restoring:
		_track_restore.erase(dual_subtitles.CHANNEL if secondary else "subtitle")
		if not secondary: _subtitle_auto_pending = false
	if not platform.load_mpv_subtitle_uri(media.session_id, _subtitle_load_request, uri):
		_subtitle_load_request = 0; subtitle_file_loading = ""; subtitle_file_error = "Unable to load subtitle"
		changed.emit(); return false
	changed.emit(); return true

func _on_subtitle_files(id: int, payload: String) -> void:
	if id != media.session_id or not media.accepts(id): return
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary: return
	if result.get("operation") == "search":
		subtitle_search.receive(id, result)
		return
	var request := int(result.get("request", 0))
	if result.get("operation") == "encoding" and request > 0 and request == int(_encoding_pending.get("request", 0)):
		_encoding_result = result
		_finish_subtitle_encoding()
		changed.emit()
		return
	if result.get("operation") == "list" and request > 0 and request == _subtitle_list_request:
		_subtitle_list_request = 0
		subtitle_files_state = str(result.get("state", "error"))
		subtitle_file_error = str(result.get("error", ""))
		if subtitle_files_state == "ready":
			subtitle_files_revision += 1
			subtitle_files.clear()
			for filename in result.get("files", []):
				if TrackMemory.valid_file(filename) and not subtitle_files.has(filename): subtitle_files.append(filename)
	elif result.get("operation") == "load" and request > 0 and request == _subtitle_load_request:
		if result.get("state") == "ready":
			_subtitle_loaded_track = int(result.get("track_id", 0))
			_finish_subtitle_file()
		else:
			_subtitle_load_request = 0; subtitle_file_loading = ""; subtitle_file_error = "Unable to load subtitle"
			# Cloud discovery may still add this file after the optional reload failed.
			# Retain its identity; the attempted flag prevents repeated downloads.
	changed.emit()

func _finish_subtitle_file() -> void:
	if _subtitle_load_request <= 0 or _subtitle_loaded_track <= 0: return
	if not subtitle_tracks().any(func(track): return int(track.id) == _subtitle_loaded_track):
		# Pictures that arrive after the video turned out, or was made, not to be flat.
		if geometry != Geometry.Geometry.FLAT and _raw_tracks("subtitle").any(func(track): return int(track.get("id", 0)) == _subtitle_loaded_track):
			if not _subtitle_load_restore: subtitle_file_error = "For flat video only"
			_subtitle_load_request = 0; _subtitle_loaded_track = 0; subtitle_file_loading = ""
			changed.emit()
		return
	_restore_subtitle_encodings()
	if _encoding_pending.get("restoring", false): return
	var selected := _loaded_subtitle_language()
	var restore := _subtitle_load_restore
	var secondary := _subtitle_load_secondary
	_subtitle_load_request = 0; _subtitle_loaded_track = 0; subtitle_file_loading = ""
	var accepted: bool = dual_subtitles.select(selected, not restore) if secondary else set_subtitle_track(selected, not restore)
	if accepted:
		if restore:
			var channel: String = dual_subtitles.CHANNEL if secondary else "subtitle"
			_track_choices[channel] = TrackMemory.describe(selected, _raw_tracks("subtitle"))
			_track_restore.erase(channel)
			if not secondary: _subtitle_auto_pending = false
	else: subtitle_file_error = "Unable to load subtitle"

## One IDX can bring several languages. The load reports the first; take the remembered or the wanted one.
func _loaded_subtitle_language() -> int:
	var tracks := subtitle_tracks()
	var loaded: Dictionary = tracks.filter(func(track): return int(track.id) == _subtitle_loaded_track)[0]
	var same := tracks.filter(func(track): return track.get("external", false) and track.get("source_uri") == loaded.get("source_uri") and track.get("source_file") == loaded.get("source_file"))
	if same.size() < 2: return _subtitle_loaded_track
	var id := TrackMemory.UNRESOLVED
	if _subtitle_load_restore and _track_restore.has("subtitle"): id = TrackMemory.resolve(_track_restore.subtitle, same)
	if id <= 0: id = _preferred_subtitle(same)
	return id if id > 0 else _subtitle_loaded_track

func _preferred_subtitle(tracks: Array) -> int:
	var id := TrackLanguage.pick(tracks, _track_order.subtitle, _subtitle_language, _track_order.script)
	return id if id > 0 else _interface_subtitle(tracks)

func _interface_subtitle(tracks: Array) -> int:
	return TrackLanguage.pick(tracks, [I18n.language.get_slice("_", 0)], _subtitle_language, "zh_Hans" if I18n.language == "zh" else I18n.language)

## The core only names the SUP and IDX files beside the film. Chosen as the text files are.
func _auto_load_picture(stems: Array[String]) -> void:
	var details: Dictionary = media.playback.get("details", {})
	var names: Variant = details.get("picture_subtitles")
	if not names is Array or names.is_empty() or _picture_subtitle_session == media.session_id or not details.has("subtitle_tracks") \
		or geometry != Geometry.Geometry.FLAT or not details.get("pgs_supported", false): return
	var files := []
	for filename in names: files.append({"id": files.size() + 1, "title": str(filename)})
	var chosen := TrackLanguage.pick(files, _track_order.subtitle, _subtitle_language, _track_order.script)
	if chosen == 0 and (files.size() == 1 or stems.has(str(names[0]).get_basename().to_lower())): chosen = 1 # its own name comes first
	if chosen == 0: chosen = _interface_subtitle(files)
	if chosen > 0 and select_subtitle_file(files[chosen - 1].title, true): _picture_subtitle_session = media.session_id

func subtitle_timing_key() -> String: return _subtitle_timing_key

func subtitle_encoding_row(track_id: int = -1) -> Dictionary:
	if not PlatformMethods.supports(platform, "set_mpv_subtitle_encoding"): return {}
	for track in _raw_tracks("subtitle"):
		if int(track.get("id", 0)) == (subtitles.requested_track if track_id < 0 else track_id):
			return SubtitleEncoding.row(track, local_uri)
	return {}

func subtitle_encoding_ready(track_id: int) -> bool:
	if _encoding_pending.get("restoring", false) and int(_encoding_pending.get("track_id", 0)) == track_id: return false
	for track in _raw_tracks("subtitle"):
		if int(track.get("id", 0)) != track_id or not track.has("encoding"): continue
		var key := SubtitleTiming.track_key(track)
		var wanted := str(_encoding_choices.get(key, subtitle_encoding.for_track(local_uri, key) if _remember_file else "auto"))
		if wanted == str(track.encoding): return true
		# A failed restore can fall back to the existing track; an in-flight one must wait.
		return _encoding_attempts.get(key) == wanted and int(_encoding_pending.get("track_id", 0)) != track_id
	return true

func set_subtitle_encoding(value: Dictionary, restoring: bool = false) -> bool:
	if not _encoding_pending.is_empty() or not media.accepts(media.session_id) or not PlatformMethods.supports(platform, "set_mpv_subtitle_encoding"): return false
	if str(value.get("source_uri", "")) != local_uri or not SubtitleEncoding.valid_choice(value.get("encoding")): return false
	var id := int(value.get("track_id", 0))
	var tracks := _raw_tracks("subtitle").filter(func(track): return int(track.get("id", 0)) == id and track.has("encoding"))
	if tracks.is_empty() or SubtitleTiming.track_key(tracks[0]) != str(value.get("subtitle_key", "")): return false
	_subtitle_file_sequence += 1
	if not platform.set_mpv_subtitle_encoding(media.session_id, _subtitle_file_sequence, id, str(value.encoding)): return false
	_encoding_pending = value.duplicate(true)
	_encoding_pending.request = _subtitle_file_sequence
	_encoding_pending.restoring = restoring
	_encoding_pending.persist = not restoring and _remember_file and ModeMemory.Privacy.settings_allowed(local_uri)
	_encoding_attempts[value.subtitle_key] = value.encoding
	subtitle_file_error = ""
	changed.emit()
	return true

func _finish_subtitle_encoding() -> void:
	if _encoding_pending.is_empty() or _encoding_result.is_empty(): return
	var pending := _encoding_pending.duplicate(true)
	var result := _encoding_result.duplicate(true)
	var id := int(result.get("track_id", 0))
	if result.get("state") == "ready" and not _raw_tracks("subtitle").any(func(track): return int(track.get("id", 0)) == id): return
	_encoding_pending.clear(); _encoding_result.clear()
	if result.get("state") != "ready":
		subtitle_file_error = "Unable to change subtitle encoding"
		return
	_encoding_choices[pending.subtitle_key] = pending.encoding
	if _subtitle_loaded_track == int(pending.track_id): _subtitle_loaded_track = id
	if subtitles.requested_track == int(pending.track_id):
		set_subtitle_track(id, false)
		if _track_choices.has("subtitle"): _track_choices.subtitle = TrackMemory.describe(id, _raw_tracks("subtitle"))
	if dual_subtitles.state.requested_track == int(pending.track_id):
		dual_subtitles.select(id, false)
		if _track_choices.has(dual_subtitles.CHANNEL): _track_choices[dual_subtitles.CHANNEL] = TrackMemory.describe(id, _raw_tracks("subtitle"))
	if narration.source == int(pending.track_id): narration.source = id
	if pending.get("persist", false) and _remember_file and ModeMemory.Privacy.settings_allowed(local_uri):
		if subtitle_encoding.remember_track(local_uri, pending.subtitle_key, pending.encoding) and not subtitle_encoding.save():
			Log.record("file_subtitle_encoding_save_failed", {"error": subtitle_encoding.last_error})
	changed.emit()

func _restore_subtitle_encodings() -> void:
	_finish_subtitle_encoding()
	if not _encoding_pending.is_empty(): return
	for track in _raw_tracks("subtitle"):
		if not track.has("encoding") or not track.get("external", false): continue
		var key := SubtitleTiming.track_key(track)
		var encoding := str(_encoding_choices.get(key, subtitle_encoding.for_track(local_uri, key) if _remember_file else "auto"))
		if encoding == str(track.encoding) or _encoding_attempts.get(key) == encoding: continue
		if set_subtitle_encoding({"encoding": encoding, "source_uri": local_uri, "track_id": int(track.id), "subtitle_key": key}, true): return

func _raw_tracks(channel: String) -> Array:
	return media.playback.get("details", {}).get(("subtitle" if channel == dual_subtitles.CHANNEL else channel) + "_tracks", [])

func _remember_track(channel: String, id: int) -> void:
	_track_restore.erase(channel) # A manual choice cancels any delayed restore.
	var choice := TrackMemory.describe(id, _raw_tracks(channel))
	if choice.is_empty(): return
	_track_choices[channel] = choice
	if not _remember_file: return # Explicit diagnostic opens bypass per-file settings.
	var saved := track_memory.lookup(local_uri)
	saved[channel] = choice
	if track_memory.remember(local_uri, saved) and not track_memory.save():
		Log.record("file_track_save_failed", {"error": track_memory.last_error})

func _capture_track_choices() -> Dictionary:
	var choices := _track_choices.duplicate(true)
	choices.merge(_track_restore, true)
	for channel in TrackMemory.CHANNELS:
		if _track_restore.has(channel): continue
		# HDR conversion can reopen before the first track report is processed.
		# Only carry the startup defaults across if the user actually chose them.
		if channel == "audio" and audio_track_id == -1 and not _track_choices.has(channel): continue
		if channel == "subtitle" and subtitles.requested_track == 0 and not _track_choices.has(channel): continue
		if channel == dual_subtitles.CHANNEL and not dual_subtitles.enabled and not _track_choices.has(channel): continue
		var id: int = dual_subtitles.state.requested_track if channel == dual_subtitles.CHANNEL else (audio_track_id if channel == "audio" else subtitles.requested_track)
		var choice := TrackMemory.describe(id, _raw_tracks(channel))
		if not choice.is_empty(): choices[channel] = choice
	return choices

func _queue_track_restore(choices: Dictionary) -> void:
	dual_subtitles.reset()
	_track_restore = choices.duplicate(true)
	_subtitle_restore_attempted = false
	_track_choices = choices.duplicate(true)
	if choices.has("audio"): _clone_applied = true # Per-file choice takes priority over global dubbing.

func _restore_tracks() -> void:
	if not platform or not media.accepts(media.session_id): return
	subtitle_search.observe()
	if _subtitle_files_session != media.session_id:
		_subtitle_files_session = media.session_id
		_subtitle_list_request = 0; _subtitle_load_request = 0; _subtitle_loaded_track = 0; subtitle_file_loading = ""
		_subtitle_restore_attempted = false
		if subtitle_files_state == "loading": subtitle_files_state = "idle"
	_finish_subtitle_file()
	_restore_subtitle_encodings()
	_apply_subtitle_delay()
	for channel in _track_restore.keys():
		if channel == dual_subtitles.CHANNEL: continue
		var id := TrackMemory.resolve(_track_restore[channel], _raw_tracks(channel))
		if id == TrackMemory.UNRESOLVED:
			# A remembered arbitrary sibling must be loaded again before its MPV id can resolve.
			var filename := str(_track_restore[channel].get("file", ""))
			var uri := str(_track_restore[channel].get("uri", ""))
			if TrackMemory.SubtitleSources.stored(uri) and subtitle_search.state.get("busy") == "list": continue
			if geometry != Geometry.Geometry.FLAT and TrackMemory.SubtitleSources.picture(filename if uri.is_empty() else TrackMemory.SubtitleSources.filename(uri)): continue
			if channel == "subtitle" and (not filename.is_empty() or not uri.is_empty()) and not _subtitle_restore_attempted and media.playback.get("details", {}).has("subtitle_tracks"):
				_subtitle_restore_attempted = true
				if not uri.is_empty(): select_subtitle_uri(uri, true)
				else: select_subtitle_file(filename, true)
			continue # External tracks can arrive after FILE_LOADED.
		var accepted := set_audio_options(id, audio_volume, audio_muted) if channel == "audio" else set_subtitle_track(id, false)
		if accepted:
			_track_choices[channel] = TrackMemory.describe(id, _raw_tracks(channel))
			_track_restore.erase(channel)
			if channel == "subtitle":
				_subtitle_auto_pending = false
				subtitle_file_error = ""
	_prefer_audio_language()
	_auto_select_subtitle()
	dual_subtitles.restore()
	listening.try_auto_start()

func subtitle_selection_pending() -> bool:
	return not media.playback.get("details", {}).has("subtitle_tracks") or _subtitle_load_request > 0 \
		or not _encoding_pending.is_empty() or (_track_restore.has("subtitle") and subtitle_search.state.get("busy") == "list")

## Automatic audio only chooses on a disc: other files name their own default track. The report of
## a disc's titles also covers sources whose address does not end in ".iso". Its menu keeps its own sound.
func _automatic_audio() -> bool:
	return _track_order.get("automatic", false) and not disc.menu_session and (disc.playing >= 0 or skip_range.disc(local_uri))

func _audio_order() -> Array:
	if not _automatic_audio(): return _track_order.audio
	return TrackLanguage.disc_order(_raw_tracks("audio"), _track_order.reading, _subtitle_language)

## The default audio id remains eligible while tracks arrive, including after an internal reopen.
func _prefer_audio_language() -> void:
	if not (_remember_file or cast_token > 0) or audio_track_id != -1: return
	var languages := _audio_order()
	if languages.is_empty(): return
	if _clone_applied or _track_choices.has("audio") or _disc_tracks.has("audio"): return
	# A first state report may already include the refusal. Let recovery filter the programme
	# and disposition before applying the preferred language, instead of re-requesting the bad aid.
	var failure: Variant = media.playback.get("details", {}).get("audio_failure")
	if failure is Dictionary and not failure.is_empty(): return
	var tracks := _raw_tracks("audio")
	var automatic := _automatic_audio()
	if automatic: tracks = tracks.filter(func(track): return track.get("layout_supported", true))
	var audio := TrackLanguage.pick_audio(tracks, languages, _subtitle_language)
	if automatic:
		# Leave a disc alone when what it plays by itself is already the choice.
		var playing := int(media.playback.get("details", {}).get("audio_track_id", 0))
		if playing <= 0 and not _raw_tracks("audio").is_empty(): playing = int(_raw_tracks("audio")[0].get("id", 0))
		if audio == playing: return
	if audio > 0 and set_audio_options(audio, audio_volume, audio_muted):
		_preferred_audio = audio
		Log.record("track_language", {"channel": "audio", "session_id": media.session_id, "automatic": automatic})

func audio_timing_key() -> String: return _audio_timing_key

func _sync_audio_timing() -> void:
	if not media.accepts(media.session_id): return
	var key := str(audio_track_id).sha256_text()
	if audio_track_id > 0:
		var tracks := _raw_tracks("audio").filter(func(track): return int(track.get("id", 0)) == audio_track_id)
		if tracks.is_empty(): return
		key = AudioTiming.track_key(tracks[0])
	if key != _audio_timing_key:
		_audio_timing_key = key
		audio_delay = audio_timing.for_track(local_uri, key) if _remember_file else 0.0
		_audio_delay_pending = true
	if _audio_delay_pending: set_audio_delay(audio_delay)

func set_audio_delay(seconds: float) -> bool:
	if not is_finite(seconds) or not media.accepts(media.session_id) or not PlatformMethods.supports(platform, "set_mpv_audio_delay"): return false
	var value := AudioTiming.delay(seconds)
	if not platform.set_mpv_audio_delay(media.session_id, value): return false
	# MPV holds the picture while the sound covers the change: that wait is not a stalled clock.
	var before := float(_audio_delay_applied[1]) if int(_audio_delay_applied[0]) == media.session_id else 0.0
	_stall_watch.allow(int(absf(value - before) * 1000.0))
	_audio_delay_applied = [media.session_id, value]
	audio_delay = value; _audio_delay_pending = false
	changed.emit()
	return true

func commit_audio_delay(seconds: float, uri: String, key: String) -> bool:
	if not is_finite(seconds) or uri.is_empty() or key.is_empty(): return false
	if uri == local_uri and key == _audio_timing_key and not set_audio_delay(seconds): return false
	if not _remember_file: return true
	return audio_timing.remember_track(uri, key, seconds) and audio_timing.save()

func _apply_subtitle_delay() -> bool:
	if not _subtitle_delay_pending: return true
	if not platform or not media.accepts(media.session_id): return false
	if not PlatformMethods.supports(platform, "set_mpv_subtitle_delay"):
		_subtitle_delay_pending = not is_zero_approx(subtitle_delay)
		return not _subtitle_delay_pending
	if not platform.set_mpv_subtitle_delay(media.session_id, subtitle_delay): return false
	_subtitle_delay_pending = false
	return true

func set_subtitle_delay(seconds: float) -> bool:
	if not is_finite(seconds): return false
	var value := SubtitleTiming.delay(seconds)
	if is_equal_approx(value, subtitle_delay): return _apply_subtitle_delay()
	if not platform or not media.accepts(media.session_id) or not PlatformMethods.supports(platform, "set_mpv_subtitle_delay"):
		return false
	if not platform.set_mpv_subtitle_delay(media.session_id, value): return false
	subtitle_delay = value
	_subtitle_delay_pending = false
	subtitles.set_delay(value)
	bitmap_subtitles.clear(material)
	if caption: caption.visible = false
	if projected_subtitles: projected_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false
	_subtitle_poll_ms = 0
	changed.emit()
	return true

func commit_subtitle_delay(seconds: float, uri: String, key: String = "__current__") -> bool:
	if not is_finite(seconds) or uri.is_empty(): return false
	if key == "__current__": key = _subtitle_timing_key if uri == local_uri else ""
	# A release from a previous video's captured slider may save that video,
	# but must never shift whichever file has since opened.
	if uri == local_uri and key == _subtitle_timing_key and not set_subtitle_delay(seconds): return false
	if uri == local_uri and not key.is_empty() and key == dual_subtitles.timing_key and not dual_subtitles.set_delay(seconds): return false
	if not _remember_file: return true
	if not subtitle_timing.remember_track(uri, key, seconds): return false
	if not subtitle_timing.save():
		Log.record("file_subtitle_timing_save_failed", {"error": subtitle_timing.last_error})
		return false
	return true

func set_subtitle_auto_load(enabled: bool) -> void:
	subtitle_auto_load = enabled
	_subtitle_auto_pending = enabled and subtitles.requested_track == 0 and not _track_choices.has("subtitle")
	_auto_select_subtitle()
	changed.emit()

func _auto_select_subtitle() -> void:
	if not subtitle_auto_load or not _subtitle_auto_pending or _track_restore.has("subtitle"): return
	var target := "zh_Hans" if I18n.language == "zh" else I18n.language
	var tracks := subtitle_tracks()
	if (_remember_file or cast_token > 0) and not _track_order.subtitle.is_empty() and not _track_choices.has("subtitle"):
		var subtitle := TrackLanguage.pick(tracks, _track_order.subtitle, _subtitle_language, _track_order.script)
		if subtitle > 0:
			if set_subtitle_track(subtitle, false):
				_subtitle_auto_pending = false
				Log.record("track_language", {"channel": "subtitle", "session_id": media.session_id})
			return # Retry a rejected selection before considering unrelated sidecars.
	var stems: Array[String] = [_layout_basename.get_basename().to_lower()]
	# DLNA display titles can differ from the media filename; history keeps the original URI.
	if local_uri.begins_with("http://") or local_uri.begins_with("https://") or local_uri.begins_with("smb://") \
		or local_uri.begins_with("file://") or local_uri.begins_with("cloud://"):
		var original := _subtitle_filename(local_uri).get_basename()
		if not original.is_empty() and not stems.has(original): stems.append(original)
	# Without a preferred match, exact filenames win over the interface language.
	var extensions := ["srt", "ass", "ssa", "vtt", "smi", "sami", "sub", "ttml", "sbv"]
	for extension in extensions:
		for track in tracks:
			# Language labels such as "zh · SRT" are for display, not filename matching.
			var filename := _subtitle_filename(str(track.get("filename", "")))
			if filename.is_empty(): filename = str(track.get("title", "")).to_lower()
			if bool(track.get("external", false)) and stems.any(func(stem): return not stem.is_empty() and filename == stem + "." + extension):
				if set_subtitle_track(int(track.id), false): _subtitle_auto_pending = false
				return
	# Server captions often have a generic display name instead of the video basename.
	# A sole supported external caption needs no filename or language guess.
	var external := tracks.filter(func(track): return bool(track.get("external", false)))
	if external.size() == 1:
		if set_subtitle_track(int(external[0].id), false): _subtitle_auto_pending = false
		return
	# Unlabelled tracks stay available for manual selection. Prefer an explicit Chinese
	# script over generic zh, without treating Simplified and Traditional as equivalent.
	var selected := 0
	var best_rank := 0
	var best_format := extensions.size()
	for track in external:
		var language := _subtitle_language(track)
		var rank := 2 if language == target else (1 if language == "zh" and target.begins_with("zh_") else 0)
		var filename := _subtitle_filename(str(track.get("filename", "")))
		if filename.is_empty(): filename = str(track.get("title", "")).to_lower()
		var format := extensions.find(filename.get_extension())
		if format < 0:
			format = extensions.find({"subrip": "srt", "ass": "ass", "ssa": "ssa", "webvtt": "vtt", "sami": "smi"}.get(str(track.get("codec", "")), ""))
		if format < 0: format = extensions.size()
		if rank > best_rank or (rank > 0 and rank == best_rank and format < best_format):
			selected = int(track.id); best_rank = rank; best_format = format
	if selected == 0: _auto_load_picture(stems)
	elif set_subtitle_track(selected, false): _subtitle_auto_pending = false

static func _subtitle_filename(location: String) -> String:
	return MediaUri.filename(location).to_lower()

static func _subtitle_language(track: Dictionary) -> String:
	var declared := str(track.get("server_language", track.get("language", ""))).strip_edges().to_lower()
	var language := _subtitle_language_code(declared)
	if language.is_empty() and declared not in ["", "und", "unknown"]: return declared
	if not language.is_empty() and language != "zh": return language
	# DLNA resource language is also carried by its display label (e.g. "zh · SRT").
	var label := _subtitle_language_code(str(track.get("title", "")).get_slice("·", 0))
	if language.is_empty() or (language == "zh" and label in ["zh_Hans", "zh_Hant", "yue"]): language = label
	if not language.is_empty() and language != "zh": return language
	var filename := _subtitle_filename(str(track.get("filename", "")))
	if filename.is_empty(): filename = str(track.get("title", "")).to_lower()
	var name := filename.get_basename()
	for suffix in ["hans", "hant", "cn", "sg", "tw", "hk", "mo"]:
		name = name.replace("zh_" + suffix, "zh-" + suffix)
	for separator in ["_", " ", "[", "]", "(", ")"]: name = name.replace(separator, ".")
	var parts := name.split(".", false)
	parts.reverse()
	# Read suffix tags, not words elsewhere in a movie title.
	for part in parts.slice(0, 3):
		var hint := _subtitle_language_code(part)
		if hint.is_empty() or (language == "zh" and not hint.begins_with("zh")): continue
		if hint != "zh": return hint
		language = hint
	return language

static func _subtitle_language_code(value: String) -> String:
	var tag := value.strip_edges().to_lower().replace("_", "-")
	if tag in ["粤语", "粵語", "广东话", "廣東話", "zh-yue"] or tag.begins_with("zh-yue-"): return "yue"
	if tag.begins_with("zh-"):
		var parts := tag.split("-")
		if "hant" in parts or "cht" in parts: return "zh_Hant"
		if "hans" in parts or "chs" in parts: return "zh_Hans"
		return "zh_Hant" if "tw" in parts or "hk" in parts or "mo" in parts else ("zh_Hans" if "cn" in parts or "sg" in parts else "zh")
	if tag in ["chs", "hans", "简体", "简中", "简体中文", "簡體中文", "中文（简体）", "simplified chinese", "chinese (simplified)"]: return "zh_Hans"
	if tag in ["cht", "hant", "繁体", "繁中", "繁體", "繁体中文", "繁體中文", "中文（繁體）", "traditional chinese", "chinese (traditional)"]: return "zh_Hant"
	if tag in ["中文", "国语", "國語", "普通话", "普通話", "mandarin"]: return "zh"
	if tag in ["日本語", "日语", "日語"]: return "ja"
	if tag in ["韩语", "韓語", "한국어"]: return "ko"
	return TrackLanguage.canonical(tag)

func subtitle_tracks() -> Array[Dictionary]:
	var tracks: Array[Dictionary] = []
	var details: Dictionary = media.playback.get("details", {})
	for track in details.get("subtitle_tracks", []):
		if track is Dictionary and int(track.get("id", 0)) > 0 and SubtitleState.supported_codec(str(track.get("codec", "")),
			geometry == Geometry.Geometry.FLAT, bool(details.get("pgs_supported", false))):
			tracks.append(track)
	return tracks

func cycle_subtitle_track(direction: int = 1) -> bool:
	var choices: Array[int] = [0]
	for track in subtitle_tracks():
		choices.append(int(track.id))
	if choices.size() == 1:
		return false
	return set_subtitle_track(choices[posmod(choices.find(subtitles.requested_track) + direction, choices.size())])

func _poll_subtitles() -> void:
	if not caption:
		return
	var ready := platform != null and media.accepts(media.session_id) and not media.last_pair.is_empty() \
		and not _waiting_first and _pending_revision.is_empty() and panel.visible and not reverse.active
	if not ready:
		if _depth_subtitles: _depth_subtitles.suspend()
		caption.visible = false
		dual_subtitles.state.clear()
		projected_subtitles.clear(material)
		bitmap_subtitles.clear(material)
		if _subtitle_surface: _subtitle_surface.visible = false
		return
	var now := Time.get_ticks_msec()
	if now >= _subtitle_poll_ms and _sync_caption_picture():
		_subtitle_poll_ms = now + 50 # a caption laid out for the previous picture is not read
	elif now >= _subtitle_poll_ms:
		_subtitle_poll_ms = now + 50
		var payload: String = platform.get_mpv_subtitles(media.session_id, subtitles.sequence)
		var snapshot: Variant = JSON.parse_string(payload) if not payload.is_empty() else null
		if snapshot is Dictionary and subtitles.observe(snapshot, media.session_id, media.last_pair):
			_subtitle_received_ms = now
			dual_subtitles.observe(snapshot)
	if now - _subtitle_received_ms > 1000:
		subtitles.clear()
		dual_subtitles.state.clear()
	# Keep the selected track and MPV text queue alive for narration.
	if narration.hides_display():
		if _depth_subtitles: _depth_subtitles.suspend()
		caption.visible = false
		projected_subtitles.clear(material)
		bitmap_subtitles.clear(material)
		if _subtitle_surface: _subtitle_surface.visible = false
		return
	if disc.menu_session:
		# The menu's button plane takes the PGS overlay; a menu has no captions.
		if _depth_subtitles: _depth_subtitles.suspend()
		if geometry == Geometry.Geometry.FLAT and not disc_menu.bitmap.is_empty():
			bitmap_subtitles.apply(material, disc_menu.bitmap, -1, disc_menu.pixels)
		else:
			bitmap_subtitles.clear(material)
			if _subtitle_surface: _subtitle_surface.visible = false
		caption.visible = false
		return
	if not listening.active() and geometry == Geometry.Geometry.FLAT and not subtitles.bitmap.is_empty():
		var handle := int(subtitles.cue.get("mpv_source_handle", 0))
		var rgb := SubtitleStyle.pgs_rgb(subtitle_pgs_tint)
		var opacity := 1.0 - subtitle_transparency / 100.0
		var pixels := PackedByteArray()
		if bitmap_subtitles.needs_pixels(subtitles.bitmap, handle, rgb, opacity):
			if opacity < 1.0: pixels = platform.get_mpv_subtitle_bitmap_styled(media.session_id, int(subtitles.bitmap.version), rgb, opacity)
			elif rgb == 0xffffff: pixels = platform.get_mpv_subtitle_bitmap(media.session_id, int(subtitles.bitmap.version))
			else: pixels = platform.get_mpv_subtitle_bitmap_tinted(media.session_id, int(subtitles.bitmap.version), rgb)
		bitmap_subtitles.apply(material, subtitles.bitmap, handle, pixels, subtitle_size, subtitle_flat_position, rgb, opacity)
	else:
		bitmap_subtitles.clear(material)
		if _subtitle_surface: _subtitle_surface.visible = false
	var text := listening.text_at(listening.playback_position(control.display_position_ms() / 1000.0 - audio_delay)) if listening.active() else subtitles.text
	caption.text = dual_subtitles.compose(text, subtitle_line)
	caption.visible = not caption.text.is_empty()
	if caption.visible:
		_place_caption()
	else:
		projected_subtitles.clear(material)
	_sync_subtitle_surface()
	if chroma.is_active(): chroma.sync_subtitles(material)

func _place_caption() -> void:
	var appearance := SubtitleStyle.colors(subtitle_style)
	caption.modulate = appearance.text_color
	caption.outline_modulate = appearance.outline_color
	caption.modulate.a = 1.0 - subtitle_transparency / 100.0
	caption.outline_modulate.a = caption.modulate.a
	if geometry == Geometry.Geometry.FLAT:
		var pose := flat_subtitle_plane()
		var screen := _upright_subtitle_size()
		caption.font_size = roundi(40 * subtitle_size)
		caption.outline_size = SubtitleStyle.outline_size(appearance, subtitle_size)
		var pixel_size := 0.0016 * screen_scale
		caption.pixel_size = pixel_size
		var margin := minf(0.06 * screen_scale, screen.y * 0.1)
		# Include the actual multiline text height in the usable travel range.
		caption.width = screen.x * 0.9 / pixel_size
		var text_height := minf(screen.y - 2 * margin, caption.get_aabb().size.y)
		var bottom := -screen.y * 0.5 + margin
		var top := screen.y * 0.5 - margin - maxf(0.064 * subtitle_size * screen_scale, text_height)
		var y := lerpf(bottom, top, subtitle_flat_position)
		var anchor := pose * Vector3(0, y, 0.01)
		caption.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		caption.layers = 1 if effective_subtitle_eye() == 0 and not subtitle_backdrop else 0
		projected_subtitles.clear(material)
		caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		caption.global_transform = Transform3D(pose.basis, anchor)
		return
	# Anchor in the video's coordinates, like burned-in captions: head pose never changes it, unless
	# the captions follow the view. Direction/recenter/zoom move captions with the video; roll is
	# excluded by the independent surface.
	var anchor_basis := _subtitle_anchor()
	caption.layers = 0 # The live text patch is drawn only by the video's shader.
	var pose := subtitle_transform()
	var viewer_position := view_camera.global_position if view_camera and view_camera.is_inside_tree() else pose.origin
	projected_subtitles.update_patch(caption, material, anchor_basis, subtitle_shown_distance(), subtitle_direction == 1, subtitle_size, subtitle_style, pose, viewer_position, XRServer.world_scale, subtitle_backdrop)

func seek_relative(delta_ms: int) -> bool:
	if not cast_allows("seek"): return false
	if not platform or not media.accepts(media.session_id):
		return false
	captures.stop()
	if reverse.active: return reverse.seek(control.display_position_ms() + delta_ms)
	control.seek_relative(delta_ms)
	bookmark_loop.manual_seek(control.target_ms)
	skip_range.manual_seek()
	# A speed-mode skip forward lands on the keyframe after the target: rounding back to the one
	# before left a short step on 8K VR stuck where it started.
	_request_revision(control.target_ms, SeekPolicy.EXACT if bookmark_loop.active or SeekStep.precise(delta_ms) else "", false, false, delta_ms > 0)
	return true

## A decoded source type, retained until the file is closed.
func is_spatial_video() -> bool:
	return _spatial_video

func spatial_metadata() -> Dictionary:
	return _spatial_metadata.duplicate()

func _accept_spatial_metadata(frame: Dictionary) -> void:
	if not is_spatial_video() or not frame.has("spatial_metadata"): return
	_spatial_metadata = SpatialMetadata.normalize(frame.spatial_metadata)

func set_spatial_auto_disparity(enabled: bool) -> bool:
	if not is_spatial_video(): return false
	spatial_auto_disparity = enabled
	_apply_stereo_view()
	_remember_mode()
	changed.emit()
	return true

## One-shot angular-size match at a centred viewpoint, not metric scene reconstruction.
func spatial_fov_scale() -> float:
	if not is_spatial_video() or not _spatial_metadata.has("horizontal_fov_degrees"): return -1.0
	return capture_fov_scale(float(_spatial_metadata.horizontal_fov_degrees), SCALE_LIMITS)

func match_spatial_fov() -> bool:
	var scale := spatial_fov_scale()
	if scale <= 0.0: return false
	set_screen_curve(0.0)
	set_screen_scale(scale)
	changed.emit()
	return true

func mode_action_allowed(operation: String) -> bool:
	if not cast_allows(operation): return false
	if not is_spatial_video(): return true
	return operation not in ["stereo", "projection", "lock_mode", "depth", "depth_strength", "depth_position", "depth_foreground"] \
		and not operation.begins_with("stereo_") and not operation.begins_with("projection_") \
		and not operation.begins_with("fov_")

## Lock only projection/layout; generated 3D is remembered for the individual file.
func current_lock() -> Dictionary:
	var result := {"geometry": geometry, "layout": stereo_layout(), "depth": false, "fisheye_fov": fisheye_fov}
	if eac_active(): result.youtube_eac = true
	return result

## Locks the current mode, or unlocks when it is the locked one.
func toggle_mode_lock() -> void:
	if is_spatial_video() or frame_sequential: return # pairing belongs to the file, not to the files after it
	_layout_match = null
	if reuse_last_mode: set_reuse_last_mode(false)
	var current := current_lock()
	mode_lock = {} if mode_lock == current else current
	mode_lock_changed.emit(mode_lock.duplicate())
	changed.emit()

## A stored lock, checked; anything malformed leaves the player unlocked.
func load_mode_lock(value: Variant) -> void:
	mode_lock = {}
	if not value is Dictionary:
		return
	var numbers := ["geometry", "layout", "fisheye_fov"].all(func(k): return value.get(k) is int or value.get(k) is float)
	if not numbers or not value.get("depth") is bool or int(value.geometry) not in [0, 1, 2, 3] 		or int(value.layout) not in [0, 1, 2, 3, 4] or int(value.fisheye_fov) not in FISHEYE_FOVS:
		return
	mode_lock = {"geometry": int(value.geometry), "layout": int(value.layout), "depth": false,
		"fisheye_fov": int(value.fisheye_fov)}
	if mode_lock.geometry == Geometry.Geometry.EQUIRECT_360 and value.get("youtube_eac") == true:
		mode_lock.youtube_eac = true

func load_last_mode_preferences(settings: ConfigFile) -> void:
	match_filename = bool(settings.get_value("video", "match_filename", true))
	match_frames = bool(settings.get_value("video", "match_frames", true))
	match_ratio = bool(settings.get_value("video", "match_ratio", false))
	black_bars.automatic = settings.get_value("video", "black_bars", "off") == "auto"
	reuse_last_mode = bool(settings.get_value("video", "reuse_last_mode", false))
	last_mode = LastMode.clean(settings.get_value("video", "last_mode", {}))
	if reuse_last_mode: mode_lock = {}

func set_reuse_last_mode(enabled: bool) -> void:
	if reuse_last_mode == enabled: return
	reuse_last_mode = enabled
	if enabled:
		_unlock_mode()
		_remember_last_mode()
	reuse_last_mode_changed.emit(enabled)
	changed.emit()

func _remember_last_mode() -> void:
	if _layout_match != null or not reuse_last_mode or not _remember_file or not media.accepts(media.session_id) or media.frame_counter == 0 \
		or _layout_pending != null or cast_token > 0 or is_spatial_video() or frame_sequential: return
	var current := current_lock()
	current.swap_eyes = swap_eyes
	current = LastMode.clean(current)
	if current == last_mode: return
	last_mode = current
	last_mode_changed.emit(last_mode.duplicate())

func toggle_loop() -> void:
	loop_enabled = not loop_enabled
	changed.emit()

## 2D -> side by side -> top-bottom -> 2D.
func toggle_stereo() -> void:
	set_stereo_layout(0 if stereo_sbs and top_bottom else (2 if stereo_sbs else 1))

## 0 mono, 1 full SBS, 2 full TB, 3 half SBS, 4 half TB.
func set_stereo_layout(layout: int) -> void:
	if is_spatial_video(): return
	if layout < 0 or layout > 4 or (layout == stereo_layout() and not frame_sequential):
		return
	# Leaving frame-sequential: the file plays as the ordinary track it is, with the chosen layout.
	var paired := frame_sequential
	frame_sequential = false
	if paired: _frame_sequential_declined = true
	_unlock_mode()
	_layout_pending = null # A manual choice before the first frame survives detection.
	var repack := (layout != 0) != stereo_sbs or (layout in [2, 4]) != top_bottom
	stereo_sbs = layout != 0
	top_bottom = layout in [2, 4]
	stereo_half = layout in [3, 4]
	_clear_incompatible_packed_mask()
	var old_depth := depth_requested
	if stereo_sbs:
		depth_requested = false
	elif auto_depth and geometry == Geometry.Geometry.FLAT and not alpha_requested:
		depth_requested = true
		alpha_requested = false
	_remember_mode()
	if paired:
		_pending_revision = {} # the paired session is not revised: the file opens again
		_reopen_at(-1, true, "frame_sequential")
	elif repack or old_depth != depth_requested: _request_revision()
	_apply_geometry()
	changed.emit()

func _frame_sequential_possible() -> bool:
	return PlatformMethods.supports(platform, "set_mpv_frame_sequential") and not is_spatial_video() and cast_token == 0 \
		and not _web_handoff and _stream_projection.is_empty() and not local_uri.is_empty() and not local_uri.begins_with("airplayvideo://")

## The mode popup shows the choice for files that can be frame-sequential: a flat picture of at most
## 1920x1088 at 47 frames a second or more (48, 50, 60, 120), and whenever it is on.
func frame_sequential_offered() -> bool:
	if frame_sequential: return true
	if not _frame_sequential_possible() or geometry != Geometry.Geometry.FLAT or not media.accepts(media.session_id): return false
	if _frame_sequential_refused == local_uri: return true # shown unavailable, with the reason
	var fps := str(media.playback.get("details", {}).get("container_fps", ""))
	var width := int(media.format.get("width", 0)); var height := int(media.format.get("height", 0))
	return fps.is_valid_float() and float(fps) >= 47.0 and width >= 2 and width <= 1920 and height >= 2 and height <= 1088

func frame_sequential_refused() -> bool:
	return not local_uri.is_empty() and _frame_sequential_refused == local_uri

## Frame-sequential 3D on or off for this file; the decoder's pictures take another way, so the file reopens
## where it is. automatic: the file's own signal asked, not the viewer.
func set_frame_sequential(enabled: bool, automatic: bool = false) -> void:
	_frame_sequential_pending = false
	if enabled == frame_sequential: return
	if not enabled:
		auto_depth = false # plain 2D, as the 2D tile gives any other file
		set_stereo_layout(0)
		return
	if not _frame_sequential_possible() or frame_sequential_refused() or not media.accepts(media.session_id): return
	if automatic and (stereo_sbs or _frame_sequential_declined or geometry != Geometry.Geometry.FLAT): return
	if not automatic: _unlock_mode()
	_layout_pending = null
	frame_sequential = true
	_frame_sequential_declined = false
	geometry = Geometry.Geometry.FLAT
	stereo_sbs = true; top_bottom = false; stereo_half = false
	depth_requested = false
	alpha_requested = false
	_clear_incompatible_packed_mask()
	Log.record("frame_sequential", {"enabled": true, "automatic": automatic})
	_remember_mode(not automatic)
	_pending_revision = {}
	_reopen_at(-1, true, "frame_sequential")
	_apply_geometry()
	changed.emit()

## The backend's answer on the first picture of a frame-sequential open, and its finding on a file
## that opened as 2D ("al"/"ar": the file tags itself frame-sequential).
func _follow_frame_sequential() -> void:
	var mode := str(media.format.get("stereo_mode", ""))
	if frame_sequential:
		if media.frame_counter != 1 or mode == "sbsl": return
		# Not pairable (over 1920x1088 an eye, variable frame rate, no pairing in this build): plain 2D.
		Log.record("frame_sequential", {"enabled": false, "refused": true, "width": media.format.width, "height": media.format.height})
		frame_sequential = false
		_frame_sequential_refused = local_uri
		stereo_sbs = false; top_bottom = false; stereo_half = false
		depth_requested = auto_depth and geometry == Geometry.Geometry.FLAT and not alpha_requested
		_request_revision(-1, "", false, true)
		_apply_geometry()
		return
	if mode not in ["al", "ar"] or _frame_sequential_pending or _frame_sequential_declined or frame_sequential_refused() \
		or stereo_sbs or geometry != Geometry.Geometry.FLAT or not _remember_file or not _frame_sequential_possible(): return
	_frame_sequential_pending = true
	call_deferred("set_frame_sequential", true, true)

func stereo_layout() -> int:
	return 0 if not stereo_sbs else ((4 if top_bottom else 3) if stereo_half else (2 if top_bottom else 1))

func set_fisheye_fov(value: int) -> void:
	if is_spatial_video(): return
	if not value in FISHEYE_FOVS or value == fisheye_fov:
		return
	_unlock_mode()
	fisheye_fov = value
	_apply_geometry()
	_remember_mode()
	changed.emit()

func cycle_projection() -> void:
	set_projection((geometry + 1) % 4)

func eac_available() -> bool:
	return _stream_projection.is_empty() and not is_spatial_video() and not frame_sequential and cast_token == 0

func eac_active() -> bool:
	return youtube_eac and geometry == Geometry.Geometry.EQUIRECT_360 and _stream_projection.is_empty()

func _choose_projection(value: int) -> bool:
	if value < 0 or value > YOUTUBE_EAC or (value == YOUTUBE_EAC and not eac_available()): return false
	var eac := value == YOUTUBE_EAC
	if eac: value = Geometry.Geometry.EQUIRECT_360
	if value != geometry or eac != youtube_eac: _unlock_mode()
	youtube_eac = eac
	geometry = value
	if eac: _layout_pending = null
	return true

func set_projection(value: int) -> void:
	if vr_passthrough.active() or is_spatial_video() or not _choose_projection(value): return
	value = geometry
	if _layout_pending is Dictionary and _layout_pending.has("last_mode"): _layout_pending = null
	if _layout_pending is Dictionary: _layout_pending.geometry = value
	# Fisheye and 360 are independent of mono/SBS/TB. Preserve the chosen eye layout.
	var stereo := stereo_sbs if geometry in [Geometry.Geometry.FISHEYE, Geometry.Geometry.EQUIRECT_360] else geometry == Geometry.Geometry.HALF_EQUIRECT
	var revise := false
	if geometry != Geometry.Geometry.FLAT and stereo != stereo_sbs:
		stereo_sbs = stereo
		revise = true
	# 2D -> 3D applies only to the flat screen. Alpha keeps the source eye layout on every projection.
	if geometry != Geometry.Geometry.FLAT and depth_requested:
		depth_requested = false
		revise = true
	# Keep the source mask when switching between 180 and fisheye. Hidden modes stop it.
	_clear_incompatible_packed_mask()
	if geometry == Geometry.Geometry.FLAT and not stereo_sbs and auto_depth and not depth_requested and not alpha_requested:
		depth_requested = true
		revise = true
	if revise:
		_request_revision()
	_apply_geometry()
	_remember_mode()
	changed.emit()

func set_profile(value: String) -> void:
	if value == profile or not value in PROFILES:
		return
	profile = value
	_warm_rvm()
	_remember_mode()
	_request_revision()
	changed.emit()

## Quick switch (button / quick bar): only between compiled profiles. Cold ones are chosen in
## settings, which asks for a second press before starting a compile.
func cycle_profile() -> void:
	var start := PROFILES.find(profile)
	var next := profile
	for step in range(1, PROFILES.size()):
		var candidate: String = PROFILES[(start + step) % PROFILES.size()]
		if profile_ready(candidate):
			next = candidate
			break
	if next == profile:
		return
	profile = next
	_warm_rvm()
	_remember_mode()
	_request_revision()
	changed.emit()

func active_mirror() -> Vector2i:
	if disc.menu_session: return Vector2i.ZERO
	return Vector2i(int(mirror_horizontal), int(mirror_vertical))

func set_picture_mirror(axes: Vector2i) -> void:
	if local_uri.is_empty() or disc.menu_session: return
	if axes.clampi(0, 1) != axes or axes == active_mirror(): return
	mirror_horizontal = axes.x != 0
	mirror_vertical = axes.y != 0
	if geometry == Geometry.Geometry.FLAT and black_bars.automatic and not black_bars.manual:
		black_bars.reset_tracking(true)
		_apply_geometry()
	_apply_stereo_view()
	_sync_subtitle_surface()
	_sync_portrait()
	_remember_mode()
	changed.emit()

func toggle_eye_order() -> bool:
	if not stereo_sbs:
		return false
	swap_eyes = not swap_eyes
	_apply_geometry()
	_remember_mode()
	changed.emit()
	return true

func set_viewing_eye(value: int) -> bool:
	if not stereo_sbs or value not in [0, 1, 2]: return false
	viewing_eye = value
	_apply_stereo_view()
	_remember_mode()
	changed.emit()
	return true

func supports_stereo_size() -> bool:
	return stereo_sbs and viewing_eye == 0 and StereoView.supports_size(geometry)

func set_stereo_size(value: float) -> bool:
	if not supports_stereo_size() or space_locked_view() or not is_finite(value): return false
	stereo_size = roundi(clampf(value, StereoView.SIZE.x, StereoView.SIZE.y))
	_stereo_view_dirty = true
	_mode_user_changed = true
	_apply_stereo_focus()
	return true

func set_stereo_alignment(key: String, value: float, fine := false) -> bool:
	if not stereo_sbs or viewing_eye != 0 or not is_finite(value): return false
	if key not in ["stereo_horizontal", "stereo_vertical"]: return false
	if key == "stereo_vertical" and auto_vertical:
		auto_vertical = false
		_alignment_probe = null
	var span := StereoView.limits(key)
	var step := StereoView.FINE_STEP if fine and key == "stereo_horizontal" and StereoView.supports_size(geometry) else StereoView.step(key)
	set(key, clampf(snappedf(value, step), span.x, span.y))
	_stereo_view_dirty = true
	_mode_user_changed = true
	_apply_stereo_view()
	return true

func reset_stereo_alignment() -> void:
	auto_vertical = false
	_alignment_probe = null
	stereo_horizontal = 0.0
	stereo_vertical = 0.0
	_stereo_view_dirty = true
	_apply_stereo_view()
	commit_stereo_view()
	changed.emit()

func stage_file_rotation() -> void:
	if geometry != Geometry.Geometry.FLAT or not _remember_file: return
	file_rotation = base_screen_rotation
	_mode_user_changed = true
	_stereo_view_dirty = true

func commit_stereo_view() -> void:
	if not _stereo_view_dirty and not _immersive_view_dirty and not _video_aspect_dirty: return
	_stereo_view_dirty = false
	_immersive_view_dirty = false
	_video_aspect_dirty = false
	_remember_mode()

func set_video_aspect(key: String, value: Variant) -> bool:
	if geometry != Geometry.Geometry.FLAT or key not in VideoAspect.FIELDS or not VideoAspect.valid({key: value}) or not cast_allows(key): return false
	set(key, value)
	if key == "video_aspect_preset": video_aspect_factor = 1.0
	_video_aspect_dirty = true
	_mode_user_changed = true # Late source/USB identity cannot undo a preview awaiting release.
	_apply_geometry()
	return true

func _display_aspect(source_aspect: float) -> float:
	return VideoAspect.display_ratio(source_aspect, video_aspect_preset, video_aspect_factor)

func _screen_dimensions(aspect: float) -> Vector2:
	_upright_base = super(aspect)
	return screen_base_at(base_screen_rotation)

## The picture's own size at 100 % once turned. A quarter turn takes the size of a film stored in
## that shape, so a sideways recording and a true portrait film stand equally tall. In between the
## size follows the angle smoothly; a wrist tilt never changes it.
func screen_base_at(degrees: float) -> Vector2:
	if is_zero_approx(degrees): return _upright_base
	var side := sin(deg_to_rad(degrees))
	var turned := super._screen_dimensions(_upright_base.y / _upright_base.x)
	return _upright_base * lerpf(1.0, turned.y / _upright_base.x, side * side)

## A cast keeps its own display-only correction.
func _aspect_lock_applies() -> bool:
	return video_aspect_locked and cast_token == 0

func set_video_aspect_lock(locked: bool) -> void:
	if locked == video_aspect_locked: return
	video_aspect_locked = locked
	# Unlocking leaves the ratio on screen with the current file.
	if not locked and cast_token == 0 and geometry == Geometry.Geometry.FLAT:
		_video_aspect_dirty = true
		commit_stereo_view()
	changed.emit()

func set_immersive_adjustment(key: String, value: float) -> bool:
	if geometry == Geometry.Geometry.FLAT or key not in ImmersiveAdjustments.KEYS or not is_finite(value): return false
	if space_locked_view(): return false
	var span := ImmersiveAdjustments.limits(key)
	value = clampf(value, span.x, span.y)
	if is_equal_approx(float(get(key)), value): return true
	set(key, value)
	_immersive_view_dirty = true
	_mode_user_changed = true
	_center_on_view()
	return true

func zoom_view(amount: float) -> void:
	set_immersive_adjustment("view_zoom", view_zoom + amount * ImmersiveAdjustments.zoom_rate(view_zoom))

func _seat_materials() -> Array:
	var targets := [material, portrait.material, portrait.core, _hole_material, _alignment_border]
	var chroma_mat := chroma.material_or_null()
	if chroma_mat: targets.append(chroma_mat)
	return targets

func _reset_projection_view() -> void:
	# A shortcut can arrive after opening a movie but before its first frame builds the sphere.
	# Do not replace a pose already captured for this projection when the mesh catches up.
	if not centered_with_head: reset_view(false)

func reset_view(reset_adjustments: bool = true) -> void:
	reset_video_view(reset_adjustments, recenter_with_head)

func reset_video_view(reset_adjustments: bool, include_roll: bool) -> void:
	# Space lock suspends position and depth / zoom; recentering re-anchors without clearing them.
	if space_locked_view(): reset_adjustments = false
	var changed_adjustments := reset_adjustments and (view_zoom != 0.0 or view_horizontal != 0.0 or view_vertical != 0.0)
	_head_centered_projection = geometry if include_roll else Geometry.Geometry.FLAT
	_reset_view_pose(reset_adjustments, centered_with_head)
	if changed_adjustments:
		_immersive_view_dirty = true
		_mode_user_changed = true

## Reset only the four assigned axes. Keep the other stereo adjustment and vertical calibration.
func reset_immersive_adjustments(stereo_axis := "stereo_size") -> void:
	if geometry == Geometry.Geometry.FLAT: return
	for key in ImmersiveAdjustments.KEYS: set_immersive_adjustment(key, 0.0)
	if stereo_axis == "stereo_horizontal": stereo_horizontal = 0.0
	elif supports_stereo_size() and not space_locked_view(): stereo_size = 0
	_stereo_view_dirty = true
	_apply_stereo_view()
	commit_stereo_view()
	changed.emit()

func _apply_stereo_view() -> void:
	if _alignment_probe != null and (not supports_auto_vertical() or _alignment_probe.top_bottom != top_bottom):
		_alignment_probe = null
	if not material: return
	var mirror := Vector2(active_mirror())
	material.set_shader_parameter("mirror_axes", mirror)
	# Native stereo only: mono and generated 2D->3D never inherit these corrections.
	material.set_shader_parameter("swap_eyes", swap_eyes if stereo_sbs else false)
	material.set_shader_parameter("viewing_eye", viewing_eye if stereo_sbs else 0)
	# The video shader applies alignment after mapping into the original eye.
	material.set_shader_parameter("stereo_offset", _source_stereo_offset() if stereo_sbs else Vector2.ZERO)
	material.set_shader_parameter("depth_axis", depth_view_axis())
	_send_depth_view()
	_apply_stereo_focus()
	if _hole_material:
		# No extra full-surface pass during ordinary playback or mono viewing.
		_hole_material.next_pass = _alignment_border if stereo_sbs and viewing_eye == 0 and stereo_offset_uv() != Vector2.ZERO else null
		for target in [_hole_material, _alignment_border]:
			target.set_shader_parameter("mirror_axes", mirror)
			target.set_shader_parameter("stereo_sbs", stereo_sbs)
			target.set_shader_parameter("viewing_eye", viewing_eye if stereo_sbs else 0)
			target.set_shader_parameter("stereo_offset", stereo_offset_uv() if stereo_sbs else Vector2.ZERO)
			target.set_shader_parameter("video_geometry", geometry)

## Resolve metadata once. Ambiguous dimensions may start a bounded picture check.
func _complete_layout() -> void:
	if _restore_capture_layout(): return
	_complete_source_layout()

func _restore_capture_layout() -> bool:
	if not _capture_layout_pending: return false
	var details: Dictionary = media.playback.get("details", {})
	if not details.has("capture_mode"): return false
	_capture_layout_pending = false
	var exported: Variant = JSON.parse_string(str(media.playback.get("details", {}).get("capture_mode", "")))
	var capture_mode: Dictionary = preload("res://scripts/capture_mode.gd").clean(exported, true)
	if not capture_mode.is_empty() and not _capture_preference_exists and not _mode_user_changed:
		_layout_match = null
		_match_excluded = true
		youtube_eac = false
		geometry = int(capture_mode.geometry)
		stereo_sbs = bool(capture_mode.stereo_sbs)
		top_bottom = bool(capture_mode.top_bottom)
		stereo_half = bool(capture_mode.stereo_half)
		swap_eyes = bool(capture_mode.swap_eyes)
		fisheye_fov = int(capture_mode.fisheye_fov)
		_layout_pending = null
		_default_depth_pending = false
		depth_requested = false
		_request_revision()
		_apply_geometry()
		return true
	return false

func _complete_source_layout() -> void:
	if bool(media.format.get("spatial_video", false)): _spatial_video = true
	if is_spatial_video():
		_accept_spatial_metadata(media.format)
		_layout_match = null
		_layout_pending = null
		_default_depth_pending = false
		var revise := not stereo_sbs or top_bottom or depth_requested
		geometry = Geometry.Geometry.FLAT
		stereo_sbs = true
		top_bottom = false
		stereo_half = false
		depth_requested = false
		if revise: _request_revision()
		_apply_geometry()
		return
	if _layout_pending == null and not _default_depth_pending: return
	# Found in the file where the listed title did not say so (a media server's item).
	if bool(media.format.get("insv", false)) and _layout_pending is Dictionary and not _layout_pending.has("geometry"):
		_layout_pending = {"geometry": Geometry.Geometry.EQUIRECT_360, "stereo": false}
	var width := int(media.format.width)
	var height := int(media.format.height)
	var revise := false
	var reuse_decision := "none"
	if _layout_pending != null:
		var previous_stereo := stereo_sbs
		var previous_tb := top_bottom
		reuse_decision = _resolve_layout(width, height)
		revise = previous_stereo != stereo_sbs or previous_tb != top_bottom
	if _layout_match != null:
		if revise: _request_revision(-1, "", false, true)
		_apply_geometry()
		return # Defer default 2D conversion until the picture check finishes.
	_resolve_default_depth(width, height)
	var wanted := auto_depth and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested
	revise = revise or depth_requested != wanted
	depth_requested = wanted
	# This first decoded pair resolves startup preferences before it has been drawn.
	# Do not turn default conversion into a manual transition: a failed snapshot of
	# provisional 2D would otherwise roll back auto_depth and even remember Off.
	var initial_layout := media.frame_counter <= 1 and not _mode_user_changed
	# Record the decoded dimensions/preferences before a revision clears the old session.
	Log.record("auto_layout", {"geometry": geometry, "stereo_sbs": stereo_sbs, "swap_eyes": swap_eyes,
		"width": width, "height": height, "reuse_decision": reuse_decision, "default_auto_depth": default_auto_depth,
		"auto_depth": auto_depth, "depth_requested": depth_requested, "initial_layout": initial_layout})
	if revise: _request_revision(-1, "", false, initial_layout)
	_apply_geometry()

func _resolve_default_depth(width: int, height: int) -> void:
	if not _default_depth_pending: return
	_default_depth_pending = false
	var eligible := geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested \
		and Auto3D.fits_default(width, height) and not oversized_source()
	if chroma.wanted():
		chroma.suspended_session.auto_depth = eligible
		chroma.suspended_session.depth_requested = eligible
	else:
		auto_depth = eligible

func _resolve_layout(width: int, height: int) -> String:
	var stated: Dictionary = _layout_pending
	var reuse_decision := "none"
	if stated.has("last_mode"):
		var external_unknown := bool(stated.get("external_unknown", false))
		var previous: Dictionary = stated.last_mode
		var container_stereo := str(media.format.get("stereo_mode", "")).to_lower()
		var has_packing := container_stereo in ["sbsl", "sbsr", "sbs2l", "sbs2r", "side_by_side", "left_right", "right_left", "abl", "abr", "ab2l", "ab2r", "top_bottom", "bottom_top"]
		# An inherited flat mono mode would hide an unmarked 8K VR pair and may start depth
		# conversion. Leave the layout open for the normal detector. Locks and per-file choices
		# never enter this fallback.
		var flat_to_vr: bool = previous.geometry == Geometry.Geometry.FLAT and previous.layout == 0 \
			and width >= 7680 and Naming.vr180_shape(width, height)
		if has_packing or flat_to_vr:
			reuse_decision = "container" if has_packing else "vr180_8k"
			stated = {}
			fisheye_fov = 180
		else:
			reuse_decision = "applied"
			stated = LastMode.naming(previous)
		if external_unknown: stated.external_unknown = true
	var shape := LayoutMatch.candidate(stated, width, height, media.format)
	var chosen := Naming.complete(stated, width, height, media.format, _layout_basename if match_filename else "",
		match_ratio and shape != LayoutMatch.Shape.OTHER)
	_layout_pending = null
	if shape != LayoutMatch.Shape.OTHER and match_frames and not _match_excluded and not _mode_user_changed \
			and not alpha_requested and not chroma.wanted():
		var hint := match_ratio and match_filename and shape == LayoutMatch.Shape.TWO \
			and Naming.vr_series_hint(_layout_basename, width, height)
		_start_layout_match(shape, chosen, false, hint)
		_layout_match.extended_review = match_filename and Naming.vr_series_number(_layout_basename)
		chosen = LayoutMatch.layout(LayoutMatch.Result.VR180_SBS if hint else LayoutMatch.Result.FLAT)
	_set_layout_choice(chosen)
	youtube_eac = bool(stated.get("youtube_eac", false))
	return reuse_decision

func _set_layout_choice(chosen: Dictionary) -> void:
	swap_eyes = chosen.swap
	stereo_half = chosen.stereo_half
	geometry = int(chosen.geometry)
	stereo_sbs = chosen.stereo
	top_bottom = stereo_sbs and bool(chosen.top_bottom)

## Unmarked legacy records may be manual. Only invalidate choices we know
## came from automatic matching with different preferences.
func _matching_key() -> String:
	return "3:%d%d%d" % [int(match_filename), int(match_frames), int(match_ratio)]

func _matching_memory(saved: Dictionary, stated: Dictionary = {}) -> Dictionary:
	if not saved.has("auto_match"): return saved
	# Earlier versions automatically treated EAC as an ordinary video.
	if stated.get("youtube_eac", false) and not saved.has("youtube_eac"): return {}
	return {} if saved.auto_match != _matching_key() else saved

func _clear_layout_match() -> void:
	_layout_match = null
	_match_signature = ""
	_match_excluded = false
	_match_status = ""

func _retry_shape() -> int:
	if eac_active() or _match_excluded or not media.accepts(media.session_id) or media.last_pair.is_empty() \
			or is_spatial_video() or frame_sequential or cast_token != 0 or not _stream_projection.is_empty() \
			or _multiview_uri == local_uri or local_uri.is_empty() or disc.menu_session or alpha_requested \
			or chroma.wanted() or _binding.warped or vr_passthrough.active() or not mode_lock.is_empty():
		return LayoutMatch.Shape.OTHER
	return LayoutMatch.candidate({},
		int(media.format.get("width", 0)), int(media.format.get("height", 0)), media.format)

func layout_match_settings() -> Dictionary:
	return {"match_filename": match_filename, "match_frames": match_frames, "match_ratio": match_ratio}

func layout_match_control() -> String:
	if _layout_match != null and _layout_match.review_at < 0: return "Checking video frames"
	if _retry_shape() == LayoutMatch.Shape.OTHER: return ""
	return "No clear match" if _match_status == "No clear match" else "Recheck current video"

func retry_layout_match() -> void:
	var shape := _retry_shape()
	if shape != LayoutMatch.Shape.OTHER and (_layout_match == null or _layout_match.review_at >= 0):
		_start_layout_match(shape, {}, true)

func _start_layout_match(shape: int, fallback: Dictionary, manual: bool, series_hint := false) -> void:
	_layout_match = LayoutMatch.new()
	_layout_match.shape = shape
	_layout_match.fallback = fallback
	_layout_match.manual = manual
	_layout_match.series_hint = series_hint
	_match_status = ""
	layout_match_changed.emit()

## Read the full source, never the left-eye crop used for library covers.
func _layout_sample_size() -> Vector2i:
	return LayoutMatch.DETAIL_SIZE if _layout_match != null and _layout_match.wants_detail() else LayoutMatch.SIZE

func _layout_match_image(pair: Dictionary) -> Image:
	var hold := not _binding.layer
	if hold: _thumbnail_busy = true
	var image := await _sample_stereo_frame(pair, Vector4(0, 0, 1, 1), _layout_sample_size())
	if hold: _thumbnail_busy = false
	return image

## A single decoder frame, with both eyes in the same copy. Like CinemaFilmLight,
## pin our own binding so vertical alignment doesn't hold up _present_pending.
## Only the existing layout check above needs its usual presentation hold.
func _sample_stereo_frame(pair: Dictionary, crop: Vector4, size: Vector2i) -> Image:
	if _binding.layer:
		if not PlatformMethods.supports(platform, "request_mpv_layer_thumbnail"): return null
		_layer_thumbnail_busy = true
		var copied := await _layer_thumbnail(pair, true, crop, size)
		_layer_thumbnail_busy = false
		return copied[0]
	if _binding.material == null or _binding.warped or not platform.pin_mpv_pair(int(pair.session_id), int(pair.slot_token)): return null
	var binding := Binding.new()
	var image: Image
	if binding.bind(ShaderMaterial.new(), pair):
		var scale: Array = pair.get("color_uv_scale", [1.0, 1.0])
		image = await Thumbnails.capture(self, binding.color_texture(), str(binding.ticket.get("color_target", "")) == "external",
			false, crop, Vector2(float(scale[0]), float(scale[1])), false, size)
		binding.unbind()
	platform.release_mpv_pair_pin(int(pair.session_id), int(pair.slot_token))
	return image

func _tick_layout_match() -> void:
	var probe := _layout_match
	if probe == null or probe.busy: return
	if (not probe.manual and _mode_user_changed) or is_spatial_video() or frame_sequential \
			or cast_token != 0 or disc.menu_session or _multiview_uri == local_uri or _binding.warped \
			or alpha_requested or chroma.wanted() or not mode_lock.is_empty() or not _stream_projection.is_empty():
		_layout_match = null
		layout_match_changed.emit()
		return
	if _waiting_first or not _pending_revision.is_empty() or media.last_pair.is_empty() or _pixel_busy or _thumbnail_busy \
			or _layer_thumbnail_busy or media.state not in ["playing", "paused", "ended"]: return
	var pts := int(media.last_pair.get("pts_us", 0))
	if _binding.layer: pts = maxi(pts, control.observed_position_ms * 1000)
	if Time.get_ticks_msec() < probe.next_ms or pts == probe.last_pts: return
	var waiting := probe.review_at >= 0
	if not probe.ready(pts, not requested_play or media.state != "playing"): return
	if waiting: layout_match_changed.emit()
	probe.last_pts = pts
	probe.busy = true
	var session := media.session_id
	var image := await _layout_match_image(media.last_pair.duplicate(true))
	if probe != _layout_match: return
	var output := [LayoutMatch.Result.UNKNOWN]
	if image != null and session == media.session_id:
		var detail := image.get_size() == LayoutMatch.DETAIL_SIZE
		if detail: probe.details += 1
		var reviewing := probe.reviews > 0
		var task := WorkerThreadPool.add_task(func():
			output[0] = LayoutMatch.classify_detail(image, reviewing) if detail else LayoutMatch.classify(image, probe.shape))
		while not WorkerThreadPool.is_task_completed(task): await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
	probe.busy = false
	if probe != _layout_match or session != media.session_id or _waiting_first or not media.accepts(session) \
			or (not probe.manual and _mode_user_changed): return
	var paused := not requested_play or media.state == "ended"
	var result := probe.vote(output[0], paused)
	if result != LayoutMatch.Result.UNKNOWN or media.state == "ended" or probe.expired(paused):
		if probe.defer_result(result, paused):
			# While waiting, play normally and keep the manual recheck available.
			# Do not persist a title card as the film's layout.
			if not probe.series_hint or probe.saw_flat:
				_apply_match_choice(LayoutMatch.layout(LayoutMatch.Result.FLAT), false)
			layout_match_changed.emit()
			return
		_finish_layout_match(probe, probe.confirmed(result))

func _finish_layout_match(probe: LayoutMatch, result: int) -> void:
	if probe == null or probe != _layout_match: return
	_layout_match = null
	var known := result != LayoutMatch.Result.UNKNOWN
	var chosen := LayoutMatch.layout(result) if known else probe.unresolved_layout()
	_match_status = "" if known else "No clear match"
	Log.record("video_layout_match", {"result": LayoutMatch.Result.keys()[result], "samples": probe.samples,
		"detail_samples": probe.details, "review": probe.reviews, "retry": probe.manual})
	if not chosen.is_empty():
		if probe.manual:
			_mode_user_changed = false
			_match_signature = _matching_key()
		_apply_match_choice(chosen, known)
	layout_match_changed.emit()

func _apply_match_choice(chosen: Dictionary, remember: bool) -> void:
	var before := [stereo_sbs, top_bottom, depth_requested]
	_set_layout_choice(chosen)
	_resolve_default_depth(int(media.format.width), int(media.format.height))
	depth_requested = auto_depth and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested
	_apply_geometry()
	if remember: _remember_mode(false)
	if before != [stereo_sbs, top_bottom, depth_requested]: _request_revision(-1, "", false, true)
	changed.emit()

func _clear_incompatible_packed_mask() -> void:
	if packed_file and not packed_mask_available():
		_suppressed_packed_mask = false
		packed_file = false
		packed_alpha = false
		_apply_packed()

## The same source-space six-tile mask works with either 180 or fisheye projection.
func _apply_packed() -> void:
	var shown := _packed_mask_shown()
	material.set_shader_parameter("packed_alpha", shown)
	if shown:
		material.set_shader_parameter("packed_size", Vector2(Geometry.packed_dimensions(int(media.format.width), int(media.format.height))))
	alpha_enabled = _rvm_alpha or shown

func _restore_saved_mode(saved: Dictionary) -> void:
	black_bars.restore(saved.get("manual_trim"))
	file_rotation = ModeMemory.flat_rotation(saved)
	cinema.free_rotation = file_rotation
	screen_rotation = file_rotation if int(saved.geometry) == Geometry.Geometry.FLAT else 0.0
	mirror_horizontal = saved.get("mirror_horizontal") is bool and saved.mirror_horizontal
	mirror_vertical = saved.get("mirror_vertical") is bool and saved.mirror_vertical
	var aspect_preset: Variant = saved.get("video_aspect_preset", "original")
	var aspect_factor: Variant = saved.get("video_aspect_factor", 1.0)
	if not _aspect_lock_applies():
		video_aspect_preset = str(aspect_preset) if VideoAspect.valid({"video_aspect_preset": aspect_preset}) else "original"
		video_aspect_factor = float(aspect_factor) if VideoAspect.valid({"video_aspect_factor": aspect_factor}) else 1.0
	for key in ImmersiveAdjustments.KEYS: set(key, float(saved.get(key, 0.0)))
	geometry = int(saved.geometry)
	youtube_eac = geometry == Geometry.Geometry.EQUIRECT_360 and saved.get("youtube_eac") == true
	stereo_sbs = bool(saved.stereo_sbs)
	top_bottom = stereo_sbs and bool(saved.get("top_bottom", false))
	stereo_half = stereo_sbs and bool(saved.get("stereo_half", false))
	frame_sequential = stereo_sbs and not top_bottom and not stereo_half and bool(saved.get("frame_sequential", false))
	_frame_sequential_declined = saved.has("frame_sequential") and not frame_sequential
	fisheye_fov = int(saved.get("fisheye_fov", 180)) if int(saved.get("fisheye_fov", 180)) in FISHEYE_FOVS else 180
	swap_eyes = bool(saved.swap_eyes)
	viewing_eye = int(saved.get("viewing_eye", 0))
	stereo_horizontal = float(saved.get("stereo_horizontal", 0.0))
	stereo_vertical = float(saved.get("stereo_vertical", 0.0))
	auto_vertical = saved.get("auto_vertical") is bool and saved.auto_vertical
	_alignment_probe = null
	stereo_size = int(saved.get("stereo_size", 0))
	spatial_auto_disparity = bool(saved.get("spatial_auto_disparity", true))
	_portrait_auto_explicit = bool(saved.get("portrait_auto_explicit", false))
	portrait.automatic = _portrait_auto_explicit and bool(saved.get("portrait_auto", false))
	portrait.enhanced = bool(saved.get("portrait_enhanced", false))
	portrait.strength = float(saved.get("portrait_strength", 1.0))
	# Older records also saved automatic On as a per-file On. Check those against the
	# decoded size, even if the global default has since been turned off.
	var saved_on := bool(saved.get("depth_requested", false)) and not stereo_sbs
	_depth_manual = saved_on and bool(saved.get("depth_manual", false))
	_default_depth_pending = saved_on and not _depth_manual
	depth_requested = _depth_manual
	# Conversion On/Off is per file; legacy per-file strengths must not override the global choice.
	auto_depth = depth_requested
	# The user's own word on a built-in mask wins over the name (renamed official releases).
	if saved.has("packed_mask"):
		packed_file = bool(saved.packed_mask) and packed_mask_available()
		packed_alpha = packed_file
		_suppressed_packed_mask = false
		_suppress_packed_autostart()

func _suppress_packed_autostart() -> void:
	if packed_alpha and not _auto_passthrough_on_open:
		_suppressed_packed_mask = true
		packed_alpha = false

func _restore_usb_mode(identity: String) -> void:
	# USB connection URIs contain a random token. Android reports the stable
	# partition + path identity asynchronously, possibly after the first frame.
	if not local_uri.begins_with("usb://") or mode_memory.identity_aliases.get(local_uri, "") == identity: return
	_restore_usb_picture(identity)
	_restore_usb_chroma(identity)
	var early := mode_memory.lookup(local_uri)
	if not mode_memory.register_usb_identity(local_uri, identity) or not _remember_file: return
	var saved := _matching_memory(mode_memory.lookup(local_uri))
	if saved.is_empty(): saved = _matching_memory(early) # Migrate a reachable pre-fix record.
	if not saved.is_empty() and not _mode_user_changed and not _stereo_view_dirty:
		_layout_match = null
		_match_signature = str(saved.get("auto_match", ""))
		var backend := [stereo_sbs, top_bottom, depth_requested]
		_restore_saved_mode(saved)
		if chroma.wanted():
			chroma.suspended_session = {"valid": true, "uri": local_uri, "alpha_requested": alpha_requested,
				"depth_requested": depth_requested, "auto_depth": auto_depth, "packed_alpha": packed_alpha}
			alpha_requested = false; depth_requested = false; auto_depth = false; packed_alpha = false
		else:
			alpha_requested = alpha_requested and not packed_file
		if media.frame_counter > 0: _resolve_default_depth(int(media.format.width), int(media.format.height))
		if not chroma.wanted():
			depth_requested = auto_depth and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not alpha_requested
		_layout_pending = null
		if is_spatial_video(): _complete_layout()
		if backend != [stereo_sbs, top_bottom, depth_requested]: _request_revision()
		_apply_geometry()
		_send_depth_view()
		_picture_refresh = 6
	if not _default_depth_pending and (not saved.is_empty() or _mode_user_changed or _stereo_view_dirty or media.frame_counter > 0):
		_remember_mode(false)

func _restore_usb_chroma(identity: String) -> void:
	if chroma_memory.identity_aliases.get(local_uri, "") == identity: return
	if chroma.user_changed and _chroma_can_remember() and chroma_memory.relocate(local_uri, identity):
		if not chroma_memory.save(): Log.record("file_chroma_save_failed", {"error": chroma_memory.last_error})
	if not chroma_memory.register_usb_identity(local_uri, identity) or not _chroma_can_remember() or chroma.user_changed: return
	var saved := chroma_memory.lookup(local_uri)
	if saved.is_empty(): return
	chroma.suspended_session = {"valid": true, "uri": local_uri, "alpha_requested": alpha_requested,
		"depth_requested": depth_requested, "auto_depth": auto_depth, "packed_alpha": packed_alpha}
	var need_backend_revise := alpha_requested or depth_requested or _binding.warped
	alpha_requested = false; portrait.reset(); depth_requested = false; auto_depth = false; packed_alpha = false
	_apply_packed()
	chroma.apply_saved(saved)
	chroma.bind_session(local_uri, media.session_id)
	_chroma_failed = false; _chroma_session = 0; _chroma_stamp.clear(); _picture_token = -1
	if _layer_session: _reopen_on_eye_buffer(-1, "usb_chroma_key")
	elif need_backend_revise: _request_revision()
	else:
		_sync_portrait()
		_update_layer()
	changed.emit()

func _remember_mode(user_change: bool = true) -> void:
	if user_change:
		if _layout_match != null: layout_match_changed.emit()
		_layout_match = null
		_match_signature = ""
		_match_status = ""
	elif _layout_match != null:
		return # A transient frame must never become the next open's per-file choice.
	if chroma.wanted() and (alpha_requested or depth_requested): _drop_chroma_after_mode_rollback()
	if not _remember_file or not media.accepts(media.session_id):
		return
	if not user_change and _video_aspect_dirty: return
	_remember_last_mode()
	if not user_change and _mode_memory_cleared: return
	if user_change: _mode_memory_cleared = false
	_mode_user_changed = _mode_user_changed or user_change
	# A locked ratio belongs to the session; each file keeps the ratio it already had.
	var own_aspect := mode_memory.lookup(local_uri) if _aspect_lock_applies() else {}
	var chroma_snap := chroma.suspended_session if chroma.wanted() and chroma.suspended_session.get("valid", false) and str(chroma.suspended_session.get("uri", "")) == local_uri else {}
	var saved_depth := bool(chroma_snap.get("depth_requested", depth_requested)) if not chroma_snap.is_empty() else depth_requested
	var saved_packed := (packed_file and bool(chroma_snap.get("packed_alpha", false))) or _suppressed_packed_mask if not chroma_snap.is_empty() else (packed_mask_on() or _suppressed_packed_mask)
	var mode := {"geometry": geometry, "stereo_sbs": stereo_sbs, "swap_eyes": swap_eyes,
		"video_aspect_preset": own_aspect.get("video_aspect_preset", "original") if _aspect_lock_applies() else video_aspect_preset,
		"video_aspect_factor": own_aspect.get("video_aspect_factor", 1.0) if _aspect_lock_applies() else video_aspect_factor,
		"view_horizontal": view_horizontal, "view_vertical": view_vertical, "view_zoom": view_zoom,
		"portrait_auto": portrait.automatic, "portrait_auto_explicit": _portrait_auto_explicit,
		"portrait_strength": portrait.strength, "portrait_enhanced": portrait.enhanced,
		"viewing_eye": viewing_eye, "stereo_horizontal": stereo_horizontal, "stereo_vertical": stereo_vertical,
		"spatial_auto_disparity": spatial_auto_disparity,
		"alpha_requested": false, "profile": profile, "depth_requested": saved_depth,
		"top_bottom": stereo_sbs and top_bottom, "stereo_half": stereo_sbs and stereo_half, "fisheye_fov": fisheye_fov,
		"packed_mask": saved_packed}
	if not _match_signature.is_empty() and not _mode_user_changed: mode.auto_match = _match_signature
	if eac_active(): mode.youtube_eac = true
	if stereo_size != 0: mode.stereo_size = stereo_size
	if auto_vertical: mode.auto_vertical = true
	if StreamProjection.youtube_vr180(local_uri, _stream_projection):
		mode.web_mesh_stereo = StreamProjection.stereo(_stream_projection)
	if saved_depth and _depth_manual: mode.depth_manual = true
	# Written only once it was on or the viewer turned it off: other files keep their records as they were.
	if frame_sequential or _frame_sequential_declined: mode.frame_sequential = frame_sequential
	if _multiview_uri == local_uri or bool(mode_memory.lookup(local_uri).get("multiview", false)): mode.multiview = true
	if mirror_horizontal: mode.mirror_horizontal = true
	if mirror_vertical: mode.mirror_vertical = true
	if not is_zero_approx(file_rotation): mode.flat_rotation = file_rotation
	if black_bars.manual:
		var m := black_bars.saved
		mode.manual_trim = [m.x, m.y, m.z, m.w]
	if mode_memory.remember(local_uri, mode) and not mode_memory.save():
		Log.record("file_mode_save_failed", {"error": mode_memory.last_error})

func _on_pair(id: int, payload: String) -> void:
	var _ft := FrameTimer.start()
	_on_pair_now(id, payload)
	FrameTimer.stop("video.on_pair", _ft)

func _on_pair_now(id: int, payload: String) -> void:
	if not media.accepts(id):
		return
	var pair: Variant = JSON.parse_string(payload)
	if pair is Dictionary:
		_pending_pair = pair
		if OS.is_debug_build() and media.frame_counter < 2:
			DiagnosticLog.record("mpv_pair_offered", {"slot_token": pair.get("slot_token"), "frame_id": pair.get("frame_id"),
				"layer": pair.get("color_target") == "layer", "pending_revision": not _pending_revision.is_empty(),
				"pixel_busy": _pixel_busy, "thumbnail_busy": _thumbnail_busy})

func _present_pending() -> void:
	if vr_passthrough.active() and vr_passthrough.source_session == media.session_id: return
	if mode_transition.capturing(): return
	if _pixel_busy or _thumbnail_busy or _pending_pair.is_empty() \
			or (not _pending_revision.is_empty() and not mode_transition.active()):
		return
	var offered := _pending_pair
	_pending_pair = {}
	var claim_json: String = platform.claim_mpv_pair(media.session_id, int(offered.slot_token))
	# A newer offer may retire this token before Godot claims it. Empty is the bridge's
	# normal unavailable result, not malformed JSON to log on the XR thread.
	if claim_json.is_empty(): return
	var claimed: Variant = JSON.parse_string(claim_json)
	if not claimed is Dictionary:
		return
	_unbind()
	if not _binding.bind(material, claimed):
		platform.detach_mpv_pair(media.session_id, int(claimed.slot_token))
		picker_error = "Complete video frame could not be bound"
		changed.emit()
		return
	media.last_pair = claimed
	if _binding.layer: _layer_session = true
	# The decoder surface keeps a rotated source's coded orientation: the layer quad is turned.
	layer_rotation = int(claimed.get("surface_rotation_degrees", 0)) if _binding.layer else 0
	media.logical_session_id = int(claimed.logical_session_id)
	media.generation = int(claimed.generation)
	media.format_revision = int(claimed.format_revision)
	media.effect_revision = int(claimed.effect_revision)
	media.frame_counter += 1
	var par := float(claimed.get("pixel_aspect", 1.0))
	var known_spatial := _spatial_video
	_spatial_video = _spatial_video or bool(claimed.get("spatial_video", false))
	# Multi-layer HEVC on a two-view hardware decoder: the layer shows one view until the session is
	# made again with the layer copy, which the backend now knows this file needs. Once per file.
	if bool(claimed.get("multiview", false)) and _multiview_uri != local_uri and not local_uri.is_empty():
		_multiview_uri = local_uri
		if not bool(mode_memory.lookup(local_uri).get("multiview", false)): _remember_mode(false)
	if bool(claimed.get("multiview_reopen", false)) and _multiview_reopened != local_uri and not local_uri.is_empty():
		_multiview_reopened = local_uri
		Log.record("multiview_reopen", {})
		call_deferred("_reopen_at", -1, true, "multiview", false)
	_accept_spatial_metadata(claimed)
	media.format = {"width": int(claimed.width), "height": int(claimed.height),
		"spatial_video": _spatial_video,
		"spatial_metadata": spatial_metadata(),
		"pixel_aspect": par if is_finite(par) and par > 0.0 and par <= 16.0 else 1.0,
		"stereo_mode": str(claimed.get("stereo_mode", "")), "unapplied_rotation_degrees": 0,
		"source_rotation_degrees": int(claimed.get("source_rotation_degrees", claimed.get("surface_rotation_degrees", 0)))}
	if bool(claimed.get("insv", false)):
		media.format.merge({"insv": true, "insv_steady": bool(claimed.get("insv_steady", false)),
			"source_width": int(claimed.get("source_width", 0)), "source_height": int(claimed.get("source_height", 0))})
		if bool(claimed.get("insv_preview", false)) and _insta360_notice_uri != local_uri:
			_insta360_notice_uri = local_uri
			_insta360_notice = INSTA360_LENS_NOTICE if bool(claimed.get("insv_lens_missing", false)) else INSTA360_PREVIEW_NOTICE
			_insta360_notice_until = Time.get_ticks_msec() + SOFTWARE_DECODE_NOTICE_MS
	_accept_source_rotation(int(media.format.source_rotation_degrees))
	_rvm_alpha = bool(claimed.alpha_requested) and bool(claimed.inference_ran)
	depth_enabled = bool(claimed.get("depth_requested", false)) and bool(claimed.get("depth_ran", false))
	_apply_packed()
	material.set_shader_parameter("alpha_enabled", _rvm_alpha)
	material.set_shader_parameter("alpha_edge", alpha_edge) # a bind may have switched the shader
	var previous_portrait_distance := portrait.distance
	_apply_geometry()
	panel.visible = true
	if not platform.acknowledge_mpv_pair(media.session_id, int(claimed.slot_token)):
		_unbind()
		return
	mode_transition.target_ready(media.session_id)
	if _picture_pending:
		_picture_pending = false
		_remember_last_picture()
	if _waiting_first:
		if control.in_flight > 0: _seek_event("target_presented")
		_waiting_first = false
		_shown_uri = local_uri; _output_rescue_wait = false
		_opening_deadline_ms = 0
		_output_deadline_ms = 0
		var actual_position_ms := int(int(claimed.pts_us) / 1000)
		if control.in_flight > 0:
			var seek_request := control.in_flight
			if control.first_frame(actual_position_ms): seek_presented.emit(seek_request, actual_position_ms)
		else:
			control.observe(actual_position_ms, control.duration_ms)
		if not mode_transition.active(): _set_backend_playing(media.session_id, requested_play and not _scrub_hold)
	else:
		control.observe(int(int(claimed.pts_us) / 1000), control.duration_ms)
	frame_step.presented(int(claimed.pts_us))
	_follow_oversized(claimed)
	_follow_frame_sequential()
	if media.frame_counter == 1:
		_open_trace.append({"stage": "first_pair_bound", "time_ms": Time.get_ticks_msec(), "pts_us": int(claimed.pts_us)})
		_complete_layout()
		_remember_mode(false)
		Log.record("mpv_pair_bound", media.frame_identity())
	elif _spatial_video and not known_spatial:
		# The copy tells of the second view once it has drawn one, which can be after the first report: the film was
		# laid out flat by then and would show both eyes beside each other to the end.
		Log.record("spatial_video_late", {"frames": media.frame_counter, "stereo_sbs": stereo_sbs})
		_complete_source_layout()
		_remember_mode(false)
	_record_history()
	if OS.is_debug_build() and _debug_request > 0 and claimed.has("portrait_shot_id"):
		var shot := int(claimed.portrait_shot_id)
		if _debug_portrait_shots.is_empty() or _debug_portrait_shots.back().shot != shot or _debug_portrait_shots.back().generation != media.generation:
			_debug_portrait_shots.append({"shot": shot, "generation": media.generation, "pts_us": int(claimed.pts_us),
				"frame": int(claimed.frame_id), "reason": claimed.get("portrait_shot_reason", ""),
				"difference": claimed.get("portrait_shot_difference", 0.0), "correlation": claimed.get("portrait_shot_correlation", 1.0),
				"distance": portrait.distance, "previous_distance": previous_portrait_distance, "depth": claimed.get("portrait_depth", {})})
			if _debug_portrait_shots.size() > 64: _debug_portrait_shots.pop_front()
	if _debug_request > 0 and not _debug_benchmark and _debug_pairs.size() < 128:
		_debug_pairs.append(claimed.duplicate(true))
		_write_debug_report()
	changed.emit()

func _on_state(id: int, payload: String) -> void:
	if id != media.session_id or not media.error.is_empty():
		return
	var report: Variant = JSON.parse_string(payload)
	if not report is Dictionary:
		return
	if report.has("source_epoch_change"):
		var epoch: Variant = report.source_epoch_change
		if not epoch is Dictionary or int(epoch.get("previous", 0)) <= 0 or int(epoch.get("next", 0)) <= int(epoch.previous): return
		if int(report.get("session_id", 0)) != id or (media.generation > 0 and (int(report.get("generation", 0)) != media.generation \
			or int(report.get("logical_session_id", 0)) != media.logical_session_id)): return
		Log.record("mpv_source_epoch_change", {"session_id": id, "previous": epoch.previous, "next": epoch.next})
		if _pending_revision.is_empty(): _request_revision(-1, "", true)
		else:
			_pending_revision.source_reset = true
			_try_revision()
		return
	if report.get("audio_focus_change", "") == "loss":
		requested_play = false
	if reverse.active: reverse.amend(report)
	media.playback = report
	if not _web_handoff and report.get("sidecar_danmaku", false):
		danmaku.open_sidecar(platform)
	if media.frame_counter > 0: _restore_capture_layout()
	var subtitle_identity := str(report.get("subtitle_memory_id", ""))
	if not subtitle_identity.is_empty():
		_restore_usb_mode(subtitle_identity)
		skip_range.usb_identity(subtitle_identity)
	if track_memory.register_usb_identity(local_uri, subtitle_identity):
		subtitle_timing.register_usb_identity(local_uri, subtitle_identity)
		subtitle_encoding.register_usb_identity(local_uri, subtitle_identity)
		audio_timing.register_usb_identity(local_uri, subtitle_identity)
		var early_narration := narration.memory.lookup(local_uri)
		var early_listening := listening.memory.lookup(local_uri)
		listening.memory.register_usb_identity(local_uri, subtitle_identity)
		if not early_listening.is_empty() and listening.memory.remember(local_uri, early_listening): listening.memory.save()
		if _remember_file: listening.reset_source(); listening.reset_source(local_uri)
		narration.memory.register_usb_identity(local_uri, subtitle_identity)
		if not early_narration.is_empty() and narration.memory.remember(local_uri, early_narration): narration.memory.save()
		if _remember_file: narration.reset_source(); narration.reset_source(local_uri)
		_register_audio_identity(subtitle_identity)
		if _remember_file:
			_queue_track_restore(track_memory.lookup(local_uri))
			if _subtitle_timing_key.is_empty():
				subtitle_delay = float(subtitle_timing.lookup(local_uri).get("delay_seconds", 0.0)); subtitles.set_delay(subtitle_delay); _subtitle_delay_pending = true
	_layer_session = bool(report.get("layer_active", false))
	_accept_source_rotation(int(report.get("source_rotation_degrees", 0)))
	var details: Dictionary = report.get("details", {})
	_confirm_audio_whisper(details)
	if film_sound.observe(details): changed.emit()
	var size := str(details.get("file_size", ""))
	if not BookmarkStore.integer(_bookmark_metadata.get("size", -1), 1, 9007199254740991) and size.is_valid_int() and BookmarkStore.integer(int(size), 1, 9007199254740991):
		# Native metadata fills gaps for recent/SAF opens, without hashing or reading the video.
		_bookmark_metadata.size = int(size)
		_bookmark_resolve()
	if details.has("position_seconds"):
		var position_ms := int(float(details.position_seconds) * 1000)
		# MPV's time-pos may still be the requested time after a paused keyframe
		# seek. Keep the timeline and relative shortcuts on the displayed frame.
		var pair: Dictionary = media.last_pair
		if pair.get("source_pts_verified", false) and int(pair.get("session_id", -1)) == media.session_id:
			position_ms = int(int(pair.pts_us) / 1000)
		control.observe(position_ms, int(float(details.get("duration_seconds", "-1")) * 1000))
		media.decoder = str(details.get("codec", "")) + " / " + str(details.get("hwdec_current", ""))
		if _software_notice_uri != local_uri and software_decode_limited():
			_software_notice_uri = local_uri
			_software_notice_until = Time.get_ticks_msec() + SOFTWARE_DECODE_NOTICE_MS
		if _silent_from_ms >= 0 and silent_output() and absi(position_ms - _silent_from_ms) >= int(StallWatch.SAME_POSITION_S * 1000.0):
			_silent_from_ms = -1
			_sound_stopped = true
			_silent_notice_until = Time.get_ticks_msec() + SILENT_NOTICE_MS
			DiagnosticLog.record("sound_output_stopped", {"session_id": media.session_id, "position_ms": position_ms})
	# A rejected software frame can reach END_FILE before the next display frame.
	# Consume its Surface incompatibility before marking this session failed; the
	# bridge may already have queued mpv_error, which must belong to the retired id.
	if _recover_layer_output(): return
	media.state = str(report.get("state", "opening"))
	if _cast_speed_pending and cast_allows("playback_speed"):
		_cast_speed_pending = false
		set_playback_speed(preferred_playback_speed, false)
	_restore_tracks()
	if id == media.session_id: _check_audio_failure(details)
	if media.state == "ended":
		_record_history(true)
	if _debug_request > 0:
		_debug_status = report.duplicate(true)
		_write_debug_report()
	changed.emit()

func _on_error(id: int, payload: String) -> void:
	if id != media.session_id or (media.state == "failed" and not media.error.is_empty()):
		return
	var report: Variant = JSON.parse_string(payload)
	report = PlaybackErrors.clean(report) if report is Dictionary else {}
	if report.has("session_id") and int(report.session_id) != id: return
	if media.logical_session_id > 0 and (report.has("logical_session_id") or report.has("generation")):
		if int(report.get("logical_session_id", 0)) != media.logical_session_id or int(report.get("generation", 0)) != media.generation: return
	# A failed replacement gets one attempt to restore the previous mode under the preserved image.
	if str(report.get("code", "")) not in ["MPV_GL_CONTEXT_RECREATED", "MPV_AUDIO_UNAVAILABLE"] and mode_transition.recover(): return
	mode_transition.cancel()
	_cancel_embedded_cover()
	_thumbnail_sequence += 1
	var code := str(report.get("code", "")) if report is Dictionary else ""
	if code == "MPV_GL_CONTEXT_RECREATED": vr_passthrough.context_lost()
	if disc.menu_session and code != "MPV_GL_CONTEXT_RECREATED" and disc.main >= 0:
		# A menu the player cannot run (an HDMV stub in front of BD-J): return to the
		# main title where it was left and stop offering this disc's menu.
		Log.record("disc_menu_failed", {"code": code})
		disc.menu_kind = "unsupported"
		var resume := maxi(0, int(recent_files.lookup(local_uri).get("position_ms", 0))) if history_enabled and _remember_file else 0
		call_deferred("_open_disc_title", disc.main, resume)
		return
	var slow := network.shortfall()
	if not slow.is_empty(): report["speed"] = slow
	media.error = PlaybackErrors.message(report if report is Dictionary else {})
	media.error_report = report.duplicate(true) if report is Dictionary else {}
	media.state = "failed"
	_audio_pending = false
	_freeze_request = 0
	_pending_revision = {}
	_pending_pair = {}
	_waiting_first = false
	_opening_deadline_ms = 0
	_output_deadline_ms = 0
	_buffering_deadline_ms = 0
	# A failure while a seek is still on its way reopens at the seek target, not at the clock from
	# before it (a jump past a size change reopened back where the jump began).
	var seeking: bool = control.pending or control.in_flight > 0
	_recover_ms = control.target_ms if seeking else control.observed_position_ms
	control.reject()
	subtitles.clear()
	dual_subtitles.state.clear()
	_recover = code == "MPV_GL_CONTEXT_RECREATED"
	if not _recover and str(report.get("reason", "")) in ["source_format_changed", "source_frame_lost"] and (media.frame_counter > 0 or seeking):
		# A splice changed the picture size mid-file, or the decoder restarted there and dropped the
		# frames waiting for display: reopen just past it. Reopening at the same spot twice means
		# the cause is not behind the next keyframe, so the error stands. A jump that runs as a new
		# session (2D to 3D, Alpha) has shown nothing of its own yet when it lands on the other size.
		var again: bool = _format_recovery[0] == local_uri and absi(_recover_ms - int(_format_recovery[1])) < FORMAT_RECOVERY_NEAR_MS
		var attempt: int = int(_format_recovery[2]) + 1 if again else 1
		if attempt <= FORMAT_RECOVERY_STEPS_MS.size():
			# Reopening at a seek target starts the decoder at the size found there; only a spot reached by playing needs a step on.
			if not (seeking and attempt == 1): _recover_ms += FORMAT_RECOVERY_STEPS_MS[attempt - 1]
			_format_recovery = [local_uri, _recover_ms, attempt]
			_recover = true
			Log.record("source_format_reopen", {"session_id": id, "position_ms": _recover_ms, "attempt": attempt, "reason": report.get("reason", "")})
	if not _recover and code == "MPV_READ_STALL" and seeking:
		# The stuck read belongs to the old connection: one fresh open at the jump's target first.
		if _read_stall_recovery[0] != local_uri or absi(_recover_ms - int(_read_stall_recovery[1])) >= FORMAT_RECOVERY_NEAR_MS:
			_read_stall_recovery = [local_uri, _recover_ms]
			_recover = true
			Log.record("read_stall_reopen", {"session_id": id, "position_ms": _recover_ms})
	_output_rescue_wait = false
	if not _recover and code == "MPV_OUTPUT_TIMEOUT" and _shown_uri == local_uri and not local_uri.is_empty() 			and not bool(_loading_status.get("alpha_model_preparing", false)):
		if _output_recovery[0] != local_uri or absi(_recover_ms - int(_output_recovery[1])) >= FORMAT_RECOVERY_NEAR_MS:
			_output_recovery = [local_uri, _recover_ms]
			_recover = true; _output_rescue_wait = true
			Log.record("output_wait_reopen", {"session_id": id, "position_ms": _recover_ms})
			DiagnosticLog.record("output_wait_reopen", {"session_id": id, "position_ms": _recover_ms})
	if not _recover and _starved_view_session == id:
		if not seeking and media.frame_counter == 0 and _recover_ms <= 0: _recover_ms = _open_start_ms
		_recover = true
		Log.record("starved_view_given_up", {"session_id": id, "position_ms": _recover_ms, "code": code})
		DiagnosticLog.record("starved_view_given_up", {"session_id": id, "position_ms": _recover_ms, "code": code, "reason": str(report.get("reason", "")).left(40)})
	if _starved_view_session == id: _starved_view_session = 0
	if not _recover and media.frame_counter == 0 and _first_picture_in_software(report):
		_keep_in_software()
		if not seeking and _recover_ms <= 0: _recover_ms = _open_start_ms
		_recover = true
		Log.record("first_picture_software", {"session_id": id, "position_ms": _recover_ms})
		DiagnosticLog.record("first_picture_software", {"session_id": id, "format": str(media.playback.get("details", {}).get("file_format", "")).left(24)}.merged(_stall_reading()))
	if not _recover and _take_web_quality_fallback():
		# A failed open may have no native clock sample yet.
		if not seeking and media.frame_counter == 0 and _recover_ms <= 0: _recover_ms = _open_start_ms
		_recover = true
	if chroma.wanted():
		if _recover:
			# The reopen skips the saved lookup (pip.reopening) and keeps the suspended modes, so the key stays on.
			chroma.detach_eye_buffer(panel, _binding, material)
			chroma.active = false
		else:
			chroma.abort_and_restore(panel, _binding, material)
		_chroma_picture = false; _chroma_session = 0; _chroma_stamp.clear()
	_unbind()
	Log.record("mpv_error", {"session_id": id, "report": report})
	_write_debug_report()
	changed.emit()
	if not _recover: playback_failed.emit()

func _check_open_timeout(now_ms: int) -> void:
	if _opening_deadline_ms <= 0: return
	if not _waiting_first or media.state in ["closed", "failed"]:
		_opening_deadline_ms = 0
		return
	if now_ms < _opening_deadline_ms and not (_output_rescue_wait and _output_recovery[0] == local_uri
			and now_ms >= _opening_deadline_ms - (OPEN_TIMEOUT_MS - OUTPUT_RESCUE_MS) and _rescue_overdue(now_ms)): return
	var id: int = media.session_id
	_on_error(id, JSON.stringify({"code": "MPV_OPEN_TIMEOUT", "stage": "opening"}))
	if platform and id > 0: platform.close_mpv_video(id)

func _on_detach(id: int, _payload: String) -> void:
	if int(_binding.ticket.get("session_id", 0)) == id and not _is_frozen():
		_unbind()

## A sleeping headset stops the app's frames while the clock runs on: the time it was away is
## not time the player waited for a frame or for data, so the waits resume where they stood.
func _skip_suspension(now_ms: int) -> void:
	var away := now_ms - _timeout_tick_ms if _timeout_tick_ms > 0 else 0
	_timeout_tick_ms = now_ms
	if away >= STALL_GAP_MS:
		# Taking the headset off and on again reopened the film at once (56 times in 40 reports): the
		# hours asleep counted as a clock standing still.
		_stall_watch.slept(away)
		_still_since[3] = int(_still_since[3]) + away
		if int(_starved_stall[0]) > 0: _starved_stall[2] = int(_starved_stall[2]) + away
	if away < SUSPENSION_GAP_MS: return
	var waiting := false
	if _opening_deadline_ms > 0: _opening_deadline_ms += away; waiting = true
	if _output_deadline_ms > 0: _output_deadline_ms += away; waiting = true
	if _buffering_deadline_ms > 0: _buffering_deadline_ms += away; waiting = true
	if _untimed_from_ms > 0: _untimed_from_ms += away
	if waiting: Log.record("mpv_wait_suspended", {"session_id": media.session_id, "away_ms": away})

func _check_playback_timeout(now_ms: int) -> void:
	if not media.accepts(media.session_id):
		_output_deadline_ms = 0; _buffering_deadline_ms = 0
		return
	if not _waiting_first: _output_deadline_ms = 0
	var code := ""
	if _output_deadline_ms > 0 and now_ms >= _output_deadline_ms: code = "MPV_OUTPUT_TIMEOUT"
	# Bytes still on their way are not a stuck picture: a starving read keeps the full wait.
	elif _output_deadline_ms > 0 and now_ms >= _output_deadline_ms - (OUTPUT_TIMEOUT_MS - OUTPUT_RESCUE_MS) and _output_rescue_ready() 			and not _output_starving(_wait_timeout_reading(now_ms)): code = "MPV_OUTPUT_TIMEOUT"
	var buffering := requested_play and media.frame_counter > 0 and not _waiting_first \
		and str(media.playback.get("details", {}).get("paused_for_cache", "no")) == "yes"
	if (buffering or _output_deadline_ms > 0) and _report_refused_read(now_ms): return
	if _untimed_picture_missing(now_ms):
		_untimed_from_ms = 0
		var untimed: int = media.session_id
		var waited := _wait_timeout_reading(now_ms)
		_on_error(untimed, JSON.stringify({"code": "MPV_OUTPUT_TIMEOUT", "stage": "output", "reason": "output_timeout",
			"output_wait": {"cache_seconds": waited.cache_seconds, "paused_for_cache": false}}))
		if platform: platform.close_mpv_video(untimed)
		return
	if not buffering: _buffering_deadline_ms = 0
	elif _buffering_deadline_ms == 0: _buffering_deadline_ms = now_ms + OUTPUT_TIMEOUT_MS
	elif now_ms >= _buffering_deadline_ms: code = "MPV_BUFFER_TIMEOUT"
	if code.is_empty():
		_check_playback_stall(now_ms)
		return
	var id: int = media.session_id
	_refresh_loading_status()
	var reading := _wait_timeout_reading(now_ms)
	if code == "MPV_OUTPUT_TIMEOUT" and _read_stalled(reading): code = "MPV_READ_STALL"
	# 38 s without the drive answering, reported as a video output problem.
	elif code == "MPV_OUTPUT_TIMEOUT" and _cloud_unanswered(): code = "MPV_CLOUD_TIMEOUT"
	# Exported diagnostics: what the picture was still waiting for when the wait ran out.
	DiagnosticLog.record("mpv_wait_timeout", {"code": code, "session_id": id, "state": media.state, "frames": media.frame_counter,
		"waiting_first": _waiting_first, "requested_play": requested_play, "alpha": alpha_requested, "depth": depth_requested,
		"alpha_model_preparing": bool(_loading_status.get("alpha_model_preparing", false)),
		"pending_revision": not _pending_revision.is_empty(), "bound": not _binding.ticket.is_empty(), "layer": _binding.layer,
		"transition": mode_transition.stage, "seek_in_flight": control.in_flight > 0,
		"bound_session": int(_binding.ticket.get("session_id", 0)), "bound_frozen": _is_frozen(),
		"source_epoch": media.playback.get("last_source_epoch", 0), "epoch_floor": media.playback.get("epoch_floor", 0),
		"seek_render_failure_floor": media.playback.get("seek_render_failure_floor", 0),
		"seek_render_retries": media.playback.get("seek_render_retries", 0),
		"frame_path": _frame_path()}.merged(reading))
	_on_error(id, JSON.stringify({"code": code, "stage": "output" if code == "MPV_OUTPUT_TIMEOUT" else "resolving" if code == "MPV_CLOUD_TIMEOUT" else "reading",
		"read_wait": _read_wait(reading)}))
	if platform: platform.close_mpv_video(id)

## The picture waits for data its source keeps refusing (403 to every read after a jump, then
## "the media server stopped sending data" after 30 s). The player's proxy asks at growing intervals and
## hands over the refusal once those are used up; say that instead of waiting on.
func _report_refused_read(now_ms: int) -> bool:
	var refused: Variant = _loading_status.get("refused")
	if not refused is Dictionary or refused.is_empty(): return false
	var id: int = media.session_id
	DiagnosticLog.record("mpv_wait_timeout", {"code": "MPV_READ_REFUSED", "session_id": id, "state": media.state,
		"frames": media.frame_counter, "waiting_first": _waiting_first}.merged(_wait_timeout_reading(now_ms)))
	_on_error(id, JSON.stringify({"code": "MPV_READ_REFUSED", "stage": "reading"}.merged(refused)))
	if platform: platform.close_mpv_video(id)
	return true

## Where a frame for this session stopped (the source had one and none was bound):
## native counters, the bridge's captures and claims, and what kept an offered pair unclaimed.
func _frame_path() -> Dictionary:
	return {"published": media.playback.get("published", -1), "acquired": media.playback.get("acquired", -1),
		"released": media.playback.get("released", -1), "held_slots": media.playback.get("held_slots", -1),
		"stale_discarded": media.playback.get("stale_seek_frames_discarded", -1),
		"captured": media.playback.get("captured_frames", -1), "claims": media.playback.get("display_claims", -1),
		"copy_pending": media.playback.get("producer_copy_pending", false),
		"pair_offered": not _pending_pair.is_empty(), "thumbnail_busy": _thumbnail_busy, "pixel_busy": _pixel_busy,
		"freeze_request": _freeze_request, "transition_capturing": mode_transition.capturing(),
		"passthrough_hold": vr_passthrough.active() and vr_passthrough.source_session == media.session_id}

## A frozen picture's record: whether the decoder still returned frames (their count and times), mpv
## dropped them, or data was missing. Numbers and the codec profile only.
func _stall_reading() -> Dictionary:
	var details: Dictionary = media.playback.get("details", {})
	var stream: Variant = details.get("video_stream", {})
	var result := {"frames": media.frame_counter, "hwdec": str(details.get("hwdec_current", "")).left(32),
		"width": int(media.format.get("width", 0)), "height": int(media.format.get("height", 0)),
		"profile": str(stream.get("profile", "")).left(32) if stream is Dictionary else "", "frame_path": _frame_path()}
	for field in ["audio_pts_us", "video_pts_us", "decoder_frame_drop_count", "vo_frame_drop_count", "vo_delayed_frame_count",
			"estimated_frame_number", "cache_duration", "avsync_seconds"]:
		var value := str(details.get(field, ""))
		if value.is_valid_float(): result[field] = float(value)
	return result

## The cloud drive never produced an address to read: no player source exists yet, so nothing
## about the picture has been tried.
func _cloud_unanswered() -> bool:
	return local_uri.begins_with("cloud://") and _waiting_first and media.frame_counter == 0 		and str(_loading_status.get("phase", "")) == "connecting"

## A remote source that sent nothing for the whole wait and holds nothing at the wanted spot: the
## server stopped answering (a jump past the cache: no byte in 30 s, then a dropped
## connection). Data already buffered there (106 s) or an unknown cache stays an output failure.
## The reopened file has its data (or is on the headset) and nothing else is being prepared.
func _rescue_overdue(now_ms: int) -> bool:
	if bool(_loading_status.get("alpha_model_preparing", false)): return false
	if local_uri.get_slice(":", 0).to_lower() in ["file", "usb", "content"]: return true
	var reading := _wait_timeout_reading(now_ms)
	return reading.has("cache_seconds") and is_finite(float(reading.cache_seconds)) and float(reading.cache_seconds) >= READ_STALL_CACHE_SECONDS

func _output_rescue_ready() -> bool:
	if local_uri.is_empty() or _shown_uri != local_uri or bool(_loading_status.get("alpha_model_preparing", false)): return false
	var spot: int = control.target_ms if control.pending or control.in_flight > 0 else control.observed_position_ms
	return _output_recovery[0] != local_uri or absi(spot - int(_output_recovery[1])) >= FORMAT_RECOVERY_NEAR_MS

## Wider than _read_stalled: any source that is not on the headset itself (DLNA, cast and web addresses too).
func _output_starving(reading: Dictionary) -> bool:
	if local_uri.get_slice(":", 0).to_lower() in ["file", "usb", "content"] or not reading.has("cache_seconds"): return false
	var cached := float(reading.cache_seconds)
	return is_finite(cached) and cached < READ_STALL_CACHE_SECONDS

func _read_stalled(reading: Dictionary) -> bool:
	if not Loading.remote(local_uri) or bool(_loading_status.get("alpha_model_preparing", false)): return false
	if not reading.has("cache_seconds"): return false
	var cached := float(reading.cache_seconds)
	return is_finite(cached) and cached < READ_STALL_CACHE_SECONDS

## Timeout diagnostics: whether the bytes the picture needs were arriving. Numbers only.
func _wait_timeout_reading(now_ms: int) -> Dictionary:
	var details: Dictionary = media.playback.get("details", {})
	var reading := {"waited_ms": now_ms - _loading_started_ms,
		"progress_ago_ms": now_ms - _loading_progress_ms if _loading_progress_ms > 0 else -1,
		"loading_phase": str(_loading_status.get("phase", "")), "codec_known": not str(details.get("codec", "")).is_empty(),
		"paused_for_cache": str(details.get("paused_for_cache", "")), "status_sequence": details.get("snapshot_sequence", -1)}
	for field in [["bytes", "bytes"], ["bytes_per_second", "bytes_per_second"]]:
		if _loading_status.has(field[0]): reading[field[1]] = _loading_status[field[0]]
	for field in [["cache_duration", "cache_seconds"], ["cache_speed", "cache_bytes_per_second"], ["position_seconds", "position_seconds"]]:
		var value := str(details.get(field[0], ""))
		if value.is_valid_float(): reading[field[1]] = float(value)
	var origin: Variant = _loading_status.get("read", {})
	if origin is Dictionary and not origin.is_empty(): reading["read"] = origin
	return reading

## The loading status is only polled while a film opens or MPV says it buffers; a report of a wait
## that ended otherwise would describe the opening.
func _refresh_loading_status() -> void:
	if not PlatformMethods.supports(platform, "get_mpv_loading_status"): return
	var status: Variant = JSON.parse_string(platform.get_mpv_loading_status(media.session_id))
	if status is Dictionary: _loading_status = status

const READ_WAIT_COUNTS := ["origin_status", "origin_failures", "origin_requests", "origin_waiting", "origin_reading", "origin_idle_ms",
	"origin_request_age_ms", "origin_body_retries", "origin_timeout_retries", "origin_busy_waits", "proxy_failed", "proxy_failed_in_row", "proxy_failed_status"]

## What the source was doing when the data did not come (53ACATYW: 115 sent nothing for 30 s after a jump,
## and the report held the code alone): its last answer, how long it has been silent, and the failure the
## player's proxy still holds. Counts and fixed labels, never an address or a name.
func _read_wait(reading: Dictionary) -> Dictionary:
	var result := {}
	for field in ["cache_seconds", "bytes_per_second"]:
		if reading.has(field): result[field] = reading[field]
	var read: Variant = reading.get("read", {})
	if read is Dictionary:
		for field in READ_WAIT_COUNTS:
			if read.has(field): result[field] = read[field]
	var held: Variant = _loading_status.get("failure")
	if held is Dictionary:
		for field in ["reason", "source_code", "exception_type", "http_status"]:
			if not str(held.get(field, "")) in ["", "0"]: result["failure_" + field] = held[field]
		var cloud: Variant = held.get("cloud")
		if cloud is Dictionary:
			for field in ["provider", "step", "error", "provider_connections"]:
				if not str(cloud.get(field, "")).is_empty(): result["cloud_" + field] = str(cloud[field])
	return result

## Sound can keep playing while the picture and MPV's clock stand still (decoder or audio-clock
## stall). Reopen once at the shown position, keeping every choice, instead of freezing for good.
var _stall_decoding := [0, ""] # session, and how it decodes
## H33VXU98: an AVI can hold one picture for seconds, its frames empty chunks that say "no change". The picture's
## clock stands still, the sound goes on, and the next picture comes by itself; twice the film was called stuck
## and closed there. A hardware decoder that died looks the same, so this is for software decoding only.
const SOUND_MOVES_MS := 2000
## A film without sound has nothing to tell the two apart by: it gets this much longer.
const SILENT_HOLD_MS := 8000
var _sound_moved := [0, "", 0] # session, the sound's position, when it last changed
var _held_logged := [0, ""] # session, position
func _picture_held(details: Dictionary, now_ms: int) -> bool:
	var sound := str(details.get("audio_pts_us", ""))
	if _sound_moved[0] != media.session_id: _sound_moved = [media.session_id, sound, 0]
	elif _sound_moved[1] != sound: _sound_moved = [media.session_id, sound, now_ms]
	if str(details.get("hwdec_current", "")) != "no": return false
	var cached := str(details.get("cache_duration", ""))
	if cached.is_valid_float() and _output_starving({"cache_seconds": float(cached)}): return false
	if not sound.is_valid_float(): return now_ms - int(_still_since[3]) < SILENT_HOLD_MS
	return int(_sound_moved[2]) > 0 and now_ms - int(_sound_moved[2]) < SOUND_MOVES_MS

## Q4ZSKWGC: an 8192x4096 film at 60 a second gave its first pictures and no more, at every opening, and the log did
## not say what that decoder claims to manage. {video, decoder, over}; {} for software, or an older plugin.
const EARLY_PICTURES := 30 # it never got going, as against one that stopped after minutes of playing
var _stall_pictures := 0 # shown by the opening that froze first
func _stalled_decoder(details: Dictionary, early: bool) -> Dictionary:
	var stream: Variant = details.get("video_stream", {})
	if str(details.get("hwdec_current", "")) in ["", "no"] or not stream is Dictionary or not PlatformMethods.supports(platform, "stalled_decoder"): return {}
	var told: Variant = JSON.parse_string(str(platform.stalled_decoder(JSON.stringify(stream), early)))
	return told if told is Dictionary else {}

func _note_held_picture(at: String, now_ms: int) -> void:
	var spot := [media.session_id, at]
	if spot == _held_logged or now_ms - int(_still_since[3]) < StallWatch.TIMEOUT_MS: return
	_held_logged = spot
	Log.record("mpv_playback_stall", {"session_id": media.session_id, "position_ms": int(float(at) * 1000.0), "layer": _layer_session,
		"decoder": media.decoder, "verdict": "held"}.merged(_stall_reading()))

func _check_playback_stall(now_ms: int) -> void:
	# A static phone screen can legitimately stop producing frames. Its pipe cannot seek/reopen.
	if local_uri.begins_with("airplayvideo://"): return
	var details: Dictionary = media.playback.get("details", {})
	# A disc menu waits on a still picture by design.
	var active := requested_play and media.state == "playing" and media.frame_counter > 0 and not _waiting_first and not disc.menu_session \
		and _pending_revision.is_empty() and control.in_flight == 0 and not control.pending \
		and str(details.get("paused", "yes")) == "no" and str(details.get("paused_for_cache", "no")) != "yes" \
		and str(details.get("eof_reached", "no")) != "yes"
	# The hardware decoder was given up and software took over: that decoder gets the whole wait. S24JQ2WR: a
	# tenth of a second after three seconds without a hardware picture, the film was called stuck.
	var decoding := [media.session_id, str(details.get("hwdec_current", ""))]
	if decoding != _stall_decoding:
		if decoding[0] == _stall_decoding[0]: _stall_watch.reset()
		_stall_decoding = decoding
	var position := str(details.get("position_seconds", ""))
	if _still_since[1] != position or _still_since[0] != media.session_id:
		_still_since = [media.session_id, position, str(details.get("audio_pts_us", "")), now_ms]
	if not active: _still_since[3] = now_ms
	elif _picture_held(details, now_ms):
		_note_held_picture(position, now_ms)
		active = false
	var verdict := _stall_watch.observe(active, float(position) if position.is_valid_float() else NAN, now_ms)
	if verdict == StallWatch.NONE: return
	var at := int(float(position) * 1000.0)
	# A network source with nothing buffered is waiting for bytes (a drive sending 70 KB/s
	# for a 3 MB/s film). Reopening throws away what did arrive and "stuck" names the wrong cause:
	# give it the buffering wait at this spot, then say the data did not come.
	if _output_starving(_wait_timeout_reading(now_ms)):
		_stall_watch.forget()
		if _starved_stall[0] != media.session_id or _starved_stall[1] != at: _starved_stall = [media.session_id, at, now_ms]
		Log.record("mpv_playback_stall", {"session_id": media.session_id, "position_ms": at, "layer": _layer_session,
			"decoder": media.decoder, "verdict": "starving", "waited_ms": now_ms - int(_starved_stall[2])})
		if now_ms - int(_starved_stall[2]) < OUTPUT_TIMEOUT_MS: return
		_starved_stall = [0, 0, 0]
		var starved: int = media.session_id
		_refresh_loading_status()
		var starving := _wait_timeout_reading(now_ms)
		DiagnosticLog.record("mpv_wait_timeout", {"code": "MPV_BUFFER_TIMEOUT", "session_id": starved, "state": media.state,
			"frames": media.frame_counter, "waiting_first": _waiting_first}.merged(starving))
		_on_error(starved, JSON.stringify({"code": "MPV_BUFFER_TIMEOUT", "stage": "reading", "read_wait": _read_wait(starving)}))
		if platform: platform.close_mpv_video(starved)
		return
	if verdict == StallWatch.STUCK and _silent_from_ms >= 0 and local_uri == _silent_uri:
		_silent_failed_uri = _silent_uri # it froze without sound too: back to how it was opened
		_silent_uri = ""; _silent_from_ms = -1
	var silent := (verdict == StallWatch.STUCK or _sound_stopped) and _silent_retry_ready()
	var software := not silent and verdict == StallWatch.STUCK and _software_retry_ready()
	_stall_pictures = maxi(_stall_pictures, media.frame_counter) if verdict == StallWatch.STUCK else media.frame_counter
	var claim := _stalled_decoder(details, _stall_pictures < EARLY_PICTURES)
	Log.record("mpv_playback_stall", {"session_id": media.session_id, "position_ms": at, "layer": _layer_session, "claim": claim,
		"decoder": media.decoder, "verdict": "silent_retry" if silent else "software_retry" if software else verdict}.merged(_stall_reading()))
	if silent:
		call_deferred("_reopen_stalled_silent", media.session_id, at, _layer_session, audio_track_id)
		return
	if verdict == StallWatch.RECOVER:
		call_deferred("_reopen_stalled", media.session_id, at, _layer_session, audio_track_id)
		return
	# The same decoder froze at the same spot again. A small picture gets one try without it.
	if software:
		call_deferred("_reopen_stalled_in_software", media.session_id, at, audio_track_id)
		return
	# The reopen froze at the same spot again: stop instead of reopening every minute.
	var id: int = media.session_id
	var stuck := {"code": "MPV_PLAYBACK_STUCK", "stage": "output"}
	for part in ["video", "decoder"]:
		if claim.has(part): stuck[part] = claim[part]
	if claim.get("over", false): stuck.merge({"reason": "decoder_capacity_exceeded", "stage": "decoding"}, true)
	_on_error(id, JSON.stringify(stuck))
	if platform: platform.close_mpv_video(id)

func _reopen_stalled(id: int, at: int, layer: bool, track: int) -> void:
	if not media.accepts(id): return
	# An audio change can release the stopped clock in the same frame as the verdict.
	if track != audio_track_id:
		_stall_watch.forget()
		return
	_reopen_at(at, layer, "stall")

## Hardware decoding, a size software decoding can carry, and not tried for this file yet. Frame-sequential
## and spatial files need the decoder their open chose.
func _software_retry_ready() -> bool:
	if local_uri.is_empty() or local_uri in _software_files or not PlatformMethods.supports(platform, "set_mpv_software_decode"): return false
	if str(media.playback.get("details", {}).get("hwdec_current", "")) in ["", "no"]: return false
	if frame_sequential or bool(media.format.get("spatial_video", false)): return false
	var size: Dictionary = media.format
	if int(size.get("width", 0)) <= 0:
		# Nothing shown yet: the size the file states.
		var stream: Variant = media.playback.get("details", {}).get("video_stream", {})
		size = stream if stream is Dictionary else {}
	var pixels := int(str(size.get("width", 0))) * int(str(size.get("height", 0)))
	return pixels > 0 and pixels <= SOFTWARE_RETRY_PIXELS

## The hardware decoder gave no first picture although the film's data was there: the software decoder gets one try.
func _first_picture_in_software(report: Dictionary) -> bool:
	if str(report.get("reason", "")) != "output_timeout" and str(report.get("code", "")) != "MPV_OUTPUT_TIMEOUT": return false
	if bool(_loading_status.get("alpha_model_preparing", false)) or is_spatial_video() or not _software_retry_ready(): return false
	var wait: Variant = report.get("output_wait", {})
	if not wait is Dictionary or bool(wait.get("paused_for_cache", false)): return false
	return float(wait.get("cache_seconds", -1.0)) >= READ_STALL_CACHE_SECONDS

func _untimed_picture_missing(now_ms: int) -> bool:
	var details: Dictionary = media.playback.get("details", {})
	var cached := str(details.get("cache_duration", ""))
	if not _waiting_first or media.frame_counter > 0 or str(details.get("file_format", "")) != "avi" \
			or str(details.get("paused_for_cache", "no")) == "yes" or not cached.is_valid_float() or float(cached) < READ_STALL_CACHE_SECONDS \
			or bool(_loading_status.get("alpha_model_preparing", false)) or is_spatial_video() or not _software_retry_ready():
		_untimed_from_ms = 0
		return false
	if _untimed_from_ms == 0: _untimed_from_ms = now_ms
	return now_ms - _untimed_from_ms >= UNTIMED_PICTURE_MS

## Software decoding for this file until the app restarts; its frames cannot enter the layer's decoder surface.
func _keep_in_software() -> void:
	if _software_files.size() >= SOFTWARE_FILES_KEPT: _software_files.pop_front()
	_software_files.append(local_uri)
	_layer_blocked_uri = local_uri
	_layer_return_uri = ""

## Playing through the null output: the picture runs, nothing is heard.
func silent_output() -> bool:
	return str(media.playback.get("details", {}).get("audio_output", "")) == "null"

## The sound clock stood still with the picture, on a real output.
func _silent_retry_ready() -> bool:
	if local_uri.is_empty() or local_uri in [_silent_uri, _silent_failed_uri] or not PlatformMethods.supports(platform, "set_mpv_silent_output"): return false
	var details: Dictionary = media.playback.get("details", {})
	if str(details.get("audio_output", "")) in ["", "null"]: return false
	var before := str(_still_since[2]); var now := str(details.get("audio_pts_us", ""))
	return before.is_valid_float() and now.is_valid_float() and absf(float(now) - float(before)) < STILL_SOUND_US

func _reopen_stalled_silent(id: int, at: int, layer: bool, track: int) -> void:
	if not media.accepts(id): return
	if track != audio_track_id:
		_stall_watch.forget()
		return
	_silent_uri = local_uri
	_silent_from_ms = at
	_stall_watch.restarted(at / 1000.0)
	# Whether the headset takes any sound at all, for the diagnostic log.
	if PlatformMethods.supports(platform, "probe_sound_output"): platform.probe_sound_output(id)
	_reopen_at(at, layer, "stall_silent")

func _reopen_stalled_in_software(id: int, at: int, track: int) -> void:
	if not media.accepts(id): return
	if track != audio_track_id:
		_stall_watch.forget()
		return
	_keep_in_software()
	_stall_watch.restarted(at / 1000.0)
	_reopen_at(at, false, "stall_software")

func _on_released(id: int, _payload: String) -> void:
	if id == media.session_id and _recover:
		_recover = false
		call_deferred("_reopen_after_context_loss", local_uri, display_name, _recover_ms, _remember_file, id)
	_write_debug_report()

## Head-locked status while the control bar is hidden. Loading/preparation
## first; then live transcription/translation progress, which is long-lived
## and so is kept out of loading_caption (that one holds the bar open).
func hud_caption() -> String:
	var caption := loading_caption()
	if not caption.is_empty(): return caption
	if _software_notice_uri == local_uri and Time.get_ticks_msec() < _software_notice_until and software_decode_limited():
		return I18n.t("Hardware decoding unavailable for %s · playback may stutter") % ("%d×%d" % [int(media.format.width), int(media.format.height)])
	if Time.get_ticks_msec() < _silent_notice_until and silent_output(): return I18n.t(SILENT_NOTICE)
	if _insta360_notice_uri == local_uri and Time.get_ticks_msec() < _insta360_notice_until: return I18n.t(_insta360_notice)
	return listening.status_caption(listening.playback_position(control.display_position_ms() / 1000.0 - audio_delay))

func library_preview_idle() -> bool:
	if media.state in ["closed", "failed"]: return true
	return (not requested_play and media.state in ["paused", "ended"] and not _waiting_first
		and not mode_transition.active() and not _scrub_hold and not control.pending
		and control.in_flight <= 0 and _pending_revision.is_empty())

func loading_caption() -> String:
	var listening_caption: String = listening.preparation_caption()
	if not listening_caption.is_empty(): return listening_caption
	if picker_error == CHECKING_ACCESS: return I18n.t(CHECKING_ACCESS)
	if not media.accepts(media.session_id) or not media.error.is_empty(): return ""
	if NarrationSettings.FEATURE_ENABLED and narration.enabled:
		var report: Dictionary = media.playback.get("narration", {})
		var stage := NarrationSettings.display_status(report)
		if (requested_play or bool(report.get("preview", false))) and stage in ["verifying", "model_loading", "preparing", "preview_buffering", "subtitle_loading"]:
			var text := I18n.t(NarrationSettings.status_label(stage))
			var progress := NarrationSettings.progress_percent(report)
			return text + (" · %d%%" % progress if progress >= 0 else "")
	if NarrationSettings.FEATURE_ENABLED and requested_play and bool(media.playback.get("narration", {}).get("startup_hold", false)):
		return I18n.t("Preparing narration…")
	var buffering := requested_play and str(media.playback.get("details", {}).get("paused_for_cache", "no")) == "yes"
	# Scrub steps of a held stick each wait for a frame; they are not a loading state.
	if (not _waiting_first or _scrub_hold) and not buffering: return ""
	var status: Dictionary = _loading_status.duplicate()
	var since := _loading_started_ms
	if buffering and not _waiting_first: since = _buffering_started_ms if _buffering_started_ms > 0 else Time.get_ticks_msec() # 0 until the next poll
	status.elapsed_ms = Time.get_ticks_msec() - since
	if buffering and not _waiting_first: status.phase = "buffering"
	elif _waiting_first and status.get("phase", "") == "reading" and not buffering and not str(media.playback.get("details", {}).get("codec", "")).is_empty():
		status.phase = "preparing"
	if _waiting_first and bool(media.playback.get("server_busy", false)): status.phase = "busy"
	if _waiting_first and bool(status.get("alpha_model_preparing", false)):
		if status.has("matte_warmup"):
			var notice := preload("res://scripts/matte_model.gd").warmup_caption(str(status.matte_warmup))
			return I18n.t(notice if not notice.is_empty() else "Preparing portrait")
		return I18n.t("First use: preparing the model" if model_cold() else "Preparing the model")
	if not status.has("bytes_per_second"):
		var speed := str(media.playback.get("details", {}).get("cache_speed", ""))
		if speed.is_valid_float(): status.bytes_per_second = float(speed)
	return Loading.caption(status)

## What the player's own proxy says about a source read through it (cloud drives): "bytes", the
## count of what it has handed on so far (mpv's input rate there also counts data mpv already
## holds), "rate" in bytes per second, and "waiting" while a request to the source has no answer
## yet or a reader waits on a body that has stopped, and "source_bytes", the count of what the drive itself has sent where the cloud core keeps
## one; "requests", the proxy's request and jump counts, and "interleave", the MP4 interleave check's
## conclusion. Keys are missing where the proxy has no such counter; {} without a proxy.
func _network_origin() -> Dictionary:
	if not PlatformMethods.supports(platform, "get_mpv_loading_status"): return {}
	var json := JSON.new()
	if json.parse(str(platform.get_mpv_loading_status(media.session_id))) != OK or not json.data is Dictionary: return {}
	var result := {}
	var rate: Variant = json.data.get("bytes_per_second")
	var bytes: Variant = json.data.get("bytes")
	if (rate is int or rate is float) and (bytes is int or bytes is float):
		result["rate"] = float(rate); result["bytes"] = float(bytes)
	var read: Variant = json.data.get("read")
	if read is Dictionary and (read.get("origin_waiting") is int or read.get("origin_waiting") is float):
		# No answer yet, or an answer whose body has stopped while a reader waits on it.
		var reading: Variant = read.get("origin_reading")
		result["waiting"] = float(read.origin_waiting) > 0 or ((reading is int or reading is float) and float(reading) > 0)
	if read is Dictionary and (read.get("origin_received_bytes") is int or read.get("origin_received_bytes") is float):
		result["source_bytes"] = float(read.origin_received_bytes)
	# How mpv asks the proxy for the file: requests, jumps and how far back they reach (counts only).
	if read is Dictionary:
		var asked := {}
		for key in read:
			if str(key).begins_with("proxy_") and (read[key] is int or read[key] is float): asked[str(key).trim_prefix("proxy_")] = float(read[key])
		if not asked.is_empty(): result["requests"] = asked
	var interleave := str(media.playback.get("network_interleave_diagnostic", ""))
	if bool(media.playback.get("network_interleave_suspect", false)) and interleave.is_empty(): interleave = "suspect"
	if not interleave.is_empty(): result["interleave"] = interleave
	return result

## Pauses and stops reading ahead, so an internet speed test has the line to itself; reading
## resumes with playback.
func pause_for_speed_test() -> void:
	pause_playback()
	if not network.active() or not media.accepts(media.session_id) or not PlatformMethods.supports(platform, "set_mpv_read_hold"): return
	_read_hold = bool(platform.set_mpv_read_hold(media.session_id, true))

## The network source's readings once a second, and the end of a speed test's read hold.
func _poll_network(now_ms: int) -> void:
	if network.active() and media.accepts(media.session_id):
		var read_details: Variant = media.playback.get("details", {})
		# A film that played to its end and stays on its last frame is no longer being measured.
		var finished: bool = media.state == "ended"
		if finished: network.report(false)
		network.step(now_ms, read_details if read_details is Dictionary else {}, requested_play and not finished, control.duration_ms, platform, _network_origin)
	if _read_hold and requested_play:
		_read_hold = false
		if media.accepts(media.session_id) and PlatformMethods.supports(platform, "set_mpv_read_hold"): platform.set_mpv_read_hold(media.session_id, false)

func _poll_loading(now_ms: int) -> void:
	var buffering := requested_play and str(media.playback.get("details", {}).get("paused_for_cache", "no")) == "yes"
	if not buffering: _buffering_started_ms = 0
	elif _buffering_started_ms == 0: _buffering_started_ms = now_ms
	if not media.accepts(media.session_id) or (not _waiting_first and not buffering) or now_ms < _loading_poll_ms: return
	_loading_poll_ms = now_ms + 500
	var model_preparing := false
	if PlatformMethods.supports(platform, "get_mpv_loading_status"):
		var report: Variant = JSON.parse_string(platform.get_mpv_loading_status(media.session_id))
		if report is Dictionary:
			_loading_status = report
			model_preparing = bool(report.get("alpha_model_preparing", false))
	if model_preparing and _waiting_first:
		# A cold Alpha model compiles before the first frame: 40 s on Quest 3S, minutes on PICO Neo3.
		# The wait is not a stalled output; only a compile still running after the limit fails.
		var limit := _loading_started_ms + ALPHA_MODEL_WAIT_MS
		if _opening_deadline_ms > 0: _opening_deadline_ms = maxi(_opening_deadline_ms, mini(now_ms + OPEN_TIMEOUT_MS, limit))
		if _output_deadline_ms > 0: _output_deadline_ms = maxi(_output_deadline_ms, mini(now_ms + OUTPUT_TIMEOUT_MS, limit))
	if _waiting_first and bool(media.playback.get("server_busy", false)) and _busy_session != media.session_id:
		_busy_session = media.session_id
		if _opening_deadline_ms > 0: _opening_deadline_ms = now_ms + OPEN_TIMEOUT_MS
		DiagnosticLog.record("open_server_busy", {"session_id": media.session_id, "waited_ms": now_ms - _loading_started_ms})
	var bytes := int(_loading_status.get("bytes", -1))
	var progressing := bytes > 0 and bytes > _loading_bytes
	if not _loading_status.has("bytes"):
		var rate := str(media.playback.get("details", {}).get("cache_speed", ""))
		progressing = rate.is_valid_float() and float(rate) > 0
	_loading_bytes = bytes
	if progressing:
		_loading_progress_ms = now_ms
		if _opening_deadline_ms > 0: _opening_deadline_ms = now_ms + OPEN_TIMEOUT_MS
		if _output_deadline_ms > 0: _output_deadline_ms = now_ms + OUTPUT_TIMEOUT_MS
		if _buffering_deadline_ms > 0: _buffering_deadline_ms = now_ms + OUTPUT_TIMEOUT_MS

func _reopen_after_context_loss(uri: String, title: String, position_ms: int, remember_file: bool, expected_session: int = 0) -> void:
	if uri != local_uri or (expected_session > 0 and expected_session != media.session_id): return
	# Retain live user choices even if the last disk save failed.
	var persisted := _file_permission_persisted
	var mode_user_changed := _mode_user_changed
	var mode_memory_cleared := _mode_memory_cleared
	var eye := viewing_eye
	var alignment := Vector2(stereo_horizontal, stereo_vertical)
	var saved_auto_vertical := auto_vertical
	var saved_size := stereo_size
	var placement := Vector3(view_horizontal, view_vertical, view_zoom)
	var spatial := [_spatial_video, spatial_metadata(), spatial_auto_disparity]
	var tracks := _capture_track_choices()
	var narration_state := narration.capture_reopen()
	var encoding_state := _encoding_choices.duplicate()
	var listening_state := listening.capture_reopen()
	var timing := [_subtitle_timing_key, subtitle_delay]
	var whisper := audio_whisper
	var audio_step := file_volume_step
	var touched := _file_audio_touched
	var whisper_save := _whisper_remember or _whisper_restore_remember
	var auto_subtitle := _subtitle_auto_pending # An internal reopen keeps an unfinished automatic choice.
	pip.reopening = true
	var reopened := open_local(uri, title, position_ms, false, alpha_wanted(), "",
		{"web_handoff": _web_handoff, "bilibili_cid": danmaku.cid})
	pip.reopening = false
	if not reopened: pip.clear(); danmaku.close()
	if reopened:
		narration.restore_reopen(narration_state)
		_encoding_choices = encoding_state
		listening.restore_reopen(listening_state)
		_subtitle_auto_pending = auto_subtitle
		_queue_track_restore(tracks)
		_subtitle_timing_key = timing[0]; subtitle_delay = timing[1]; subtitles.set_delay(subtitle_delay); _subtitle_delay_pending = true
		_remember_file = remember_file
		_mode_user_changed = mode_user_changed
		_mode_memory_cleared = mode_memory_cleared
		audio_whisper = whisper; file_volume_step = audio_step; _file_audio_touched = touched
		_whisper_restore_pending = whisper > 0 or audio_step != 0 or whisper_save
		_whisper_restore_remember = whisper_save
		_file_permission_persisted = persisted
		viewing_eye = eye
		stereo_horizontal = alignment.x
		stereo_vertical = alignment.y
		auto_vertical = saved_auto_vertical
		stereo_size = saved_size
		_spatial_video = spatial[0]
		_spatial_metadata = spatial[1]
		spatial_auto_disparity = spatial[2]
		if is_spatial_video(): _complete_layout()
		view_horizontal = placement.x; view_vertical = placement.y; view_zoom = placement.z
		if geometry != Geometry.Geometry.FLAT: _center_on_view()
		_apply_stereo_view()

func _on_debug_command(id: int, payload: String) -> void:
	var command: Variant = JSON.parse_string(payload)
	if command is Dictionary and command.get("operation", "") in ["open", "seek"] and command.get("seek_mode", "") in [SeekPolicy.SPEED, SeekPolicy.EXACT]:
		seek_mode = command.seek_mode
	if not command is Dictionary:
		return
	var diagnostic_start: int = int(platform.debug_monotonic_us()) if command.has("diagnostic_emitted_us") else 0
	_debug_request = id
	if command.operation == "open":
		_debug_benchmark = bool(command.get("benchmark", false))
		loop_enabled = bool(command.get("loop", false)) # long thermal runs replay a short fixture
		_debug_next_report_us = 0
		if _debug_benchmark:
			geometry = int(command.get("projection", 0))
			top_bottom = bool(command.get("top_bottom", false))
		_debug_commands = []
		_debug_pairs = []
		_debug_portrait_shots.clear()
		stereo_sbs = bool(command.get("stereo", true))
		profile = str(command.profile)
		alpha_requested = bool(command.enabled)
		depth_requested = bool(command.get("depth", false))
		auto_depth = depth_requested
		requested_play = true
		layer_enabled = bool(command.get("layer", true))
		open_local(str(command.uri), str(command.title), maxi(int(command.position_ms), 0), false, alpha_requested, "", {"picture_diagnostic": true})
	elif command.operation == "alpha":
		set_alpha(bool(command.enabled))
	elif command.operation == "depth":
		command["accepted"] = set_depth_strength(float(command.strength)) if command.has("strength") else set_depth(bool(command.enabled))
	elif command.operation == "audio":
		command["accepted"] = set_audio_options(int(command.track_id), audio_volume, audio_muted)
	elif command.operation == "audio_delay":
		command["accepted"] = local_uri.get_base_dir().ends_with("/files/fixtures") and set_audio_delay(float(command.get("seconds", NAN)))
	elif command.operation == "narration":
		command["accepted"] = true
		for key in command.get("options", {}):
			if not narration.set_option("narration_" + str(key), command.options[key]): command.accepted = false
	elif command.operation == "narration_status":
		command["health"] = platform.save_narration_test_status(media.session_id, str(command.request_key))
	elif command.operation == "listening":
		# User-media diagnostics require explicit shell opt-in; never save preferences.
		command["accepted"] = local_uri.get_base_dir().ends_with("/files/fixtures") or bool(command.get("allow_user_media", false))
		if command.accepted:
			var tasks: RefCounted = get_parent().get("subtitle_tasks")
			for key in command.get("options", {}):
				var value: Variant = command.options[key]
				if key == "translation_legacy": preload("res://scripts/translation_work_gate.gd").legacy = bool(value)
				elif key == "subtitle_task": command.accepted = tasks != null and _debug_subtitle_task(tasks, bool(value)) and command.accepted
				elif not listening.set_option("listening_" + str(key), value): command.accepted = false
			command["listening"] = listening.report.duplicate(true)
			command["caption"] = caption.text
			command["translation"] = {"live": listening.translator.stats.duplicate(true), "legacy": preload("res://scripts/translation_work_gate.gd").legacy,
				"task": tasks.translator.stats.duplicate(true) if tasks else {}}
	elif command.operation == "subtitle":
		command["accepted"] = set_subtitle_track(int(command.track_id))
	elif command.operation == "playing":
		if requested_play != bool(command.enabled) or (bool(command.enabled) and media.state == "ended"):
			toggle_play()
	elif command.operation == "seek":
		_debug_seek_delay_until_ms = Time.get_ticks_msec() + clampi(int(command.get("hold_seek_ms", 0)), 0, 30000)
		seek_absolute(int(command.position_ms))
	elif command.operation == "hold_pixels":
		if _is_frozen() and not _pixel_busy:
			var held: Dictionary = _binding.ticket.duplicate(true)
			if _binding.warped: held.stereo_sbs = false
			var pinned: bool = platform.retain_mpv_frozen_frame(int(held.frozen_frame_id))
			if not pinned: return
			_pixel_busy = true
			_debug_pixels = await PixelProbe.capture(self, held, id)
			_debug_pixels["request_key"] = str(command.request_key)
			platform.release_mpv_frozen_frame(int(held.frozen_frame_id))
			_pixel_busy = false
	elif command.operation == "observe":
		pass
	elif command.operation == "stereo":
		if stereo_sbs != bool(command.enabled):
			toggle_stereo()
	elif command.operation == "focus":
		var metres := float(command.get("value", 0.0)) # 0 off, negative automatic
		if metres > 0.0: set_stereo_focus(metres)
		set_stereo_focus_mode(Focus.MANUAL if metres > 0.0 else (Focus.AUTO if metres < 0.0 else Focus.OFF))
	elif command.operation == "profile":
		profile = str(command.profile)
		_warm_rvm() # as set_profile: a cold profile starts its background compile
		_request_revision()
	elif command.operation == "close":
		close_video()
		# A test's `layer false` ends with the test: the user's next video takes the layer again, and the
		# picture panel its mode (it shows the colour page alone while the layer is off).
		layer_enabled = true
	elif command.operation == "pixels":
		_debug_pixels = {"state": "failed", "request_id": id, "request_key": str(command.request_key)}
		if not _pixel_busy and not requested_play and not _binding.ticket.is_empty() and _pending_revision.is_empty():
			_pixel_busy = true
			_pixel_request = id
			_pixel_request_key = str(command.request_key)
			if platform.request_mpv_pixel_mask(id, int(_binding.ticket.session_id), int(_binding.ticket.slot_token)):
				_debug_pixels["state"] = "waiting_mask"
			else:
				_pixel_busy = false
				_debug_pixels["error"] = "Native pinned mask request rejected"
		else:
			_debug_pixels["error"] = "Paused immutable binding required"
	command["request_id"] = id
	if diagnostic_start > 0:
		var diagnostic_end: int = int(platform.debug_monotonic_us())
		command["diagnostic_queue_us"] = diagnostic_start - int(command.diagnostic_emitted_us)
		command["diagnostic_handler_us"] = diagnostic_end - diagnostic_start
		command["diagnostic_application_us"] = diagnostic_end - int(command.diagnostic_received_us)
	_debug_commands.append(command)
	if _debug_commands.size() > 32:
		_debug_commands.pop_front()
	_write_debug_report()

func _on_pixel_mask(id: int, payload: String) -> void:
	if id != _pixel_request:
		return
	var mask: Variant = JSON.parse_string(payload)
	if not mask is Dictionary or mask.get("state") != "ready":
		_debug_pixels = {"state": "failed", "request_id": id, "error": "Native mask readback failed", "native": mask}
		_pixel_busy = false
		_write_debug_report()
		return
	var pair: Dictionary = mask.pair
	_debug_pixels = await PixelProbe.capture(self, pair, id)
	_debug_pixels["request_key"] = _pixel_request_key
	_debug_pixels["mask_reference"] = mask
	_debug_pixels["native_pin_released"] = platform.release_mpv_pixel_pin(int(pair.session_id), int(pair.slot_token))
	_pixel_busy = false
	_write_debug_report()

## Fixture diagnostics: queue (or remove) a translated pre-generation task for
## this film, so background translation competes with live subtitles.
func _debug_subtitle_task(tasks: RefCounted, wanted: bool) -> bool:
	if wanted:
		tasks.mode = "translated"; tasks.translator.stats = {}
		return tasks.enqueue()
	var media := preload("res://scripts/file_listening_memory.gd").key_for(local_uri)
	var removed := true
	for job: Dictionary in tasks.report.get("jobs", []):
		if job.get("media") == media: removed = tasks.command({"operation": "remove", "id": job.id}) and removed
	return removed

func _write_debug_report() -> void:
	if ModeMemory.Privacy.mode != ModeMemory.Privacy.ALL: return
	if _debug_request <= 0 or not platform:
		return
	var now := Time.get_ticks_usec()
	if _debug_benchmark and now < _debug_next_report_us:
		return
	_debug_next_report_us = now + 250000
	var progress: Dictionary = {}
	var host := get_parent()
	if host and host.has_method("_menu_state"):
		var menu: Node3D = host.player_menu
		if menu and menu.visible and is_instance_valid(menu._thumb):
			progress = {"visible": true, "position_ms": int(menu._state.get("position_ms", -1)),
				"preview_ms": menu._seek_preview, "elapsed": menu._elapsed.text,
				"thumb_x": menu._thumb.position.x, "bar_width": menu.BAR_SEEK,
				"duration_ms": int(menu._state.get("duration_ms", -1))}
	var report := {"schema_version": 1, "request_id": _debug_request, "commands": _debug_commands,
		"seek_policy_ui": host.seek_policy_probe_result if host and host.get("seek_policy_probe_result") is Dictionary else {},
		"pip_probe": host.pip_probe_result if host and host.get("pip_probe_result") is Dictionary else {},
		"capture": captures.status(), "capture_result": captures.last_result,
		"open_trace": _open_trace.duplicate(true),
		"media": media.snapshot(), "layout": layout_snapshot(), "pairs": _debug_pairs,
		"portrait_shots": _debug_portrait_shots,
		"native_status": _debug_status, "engine_fps": Engine.get_frames_per_second(),
		"sample_monotonic_us": now, "engine_drawn_frames": Engine.get_frames_drawn(),
		"benchmark": _debug_benchmark,
		"pixel_probe": _debug_pixels,
		"seek_trace": _seek_trace,
		"player_menu_progress": progress,
		"loading_caption": loading_caption(),
		"hud_caption": hud_caption(),
		"thumbnail": {"available": Thumbnails.has(local_uri), "capture": _thumbnail_result, "busy": _thumbnail_busy or _layer_thumbnail_busy},
		"diagnostic_2d": OS.get_cmdline_user_args().has("--mpv-diagnostic-2d"),
		"scope": "Production MPV/RVM/Godot ownership trace; independent pixel, audio and performance validation pending"}
	platform.save_mpv_player_report(_debug_request, JSON.stringify(report))

## CPU decoding of a 4K-or-larger source; spatial MOV decodes in software by design.
func software_decode_limited() -> bool:
	var details: Dictionary = media.playback.get("details", {})
	if str(details.get("codec", "")).is_empty() or str(details.get("hwdec_current", "")) != "no": return false
	if bool(media.format.get("spatial_video", false)): return false
	return int(media.format.get("width", 0)) * int(media.format.get("height", 0)) >= SOFTWARE_DECODE_NOTICE_PIXELS

func _source_size() -> Vector2:
	return Vector2(float(media.format.width), float(media.format.height))

## Captions that come as pictures (PGS, DVD) keep their shape on the picture they are laid out for. A
## full-size 3D frame holds two pictures: laid out for the whole frame they came out half as wide.
## Half-size 3D and every other film are laid out for the frame (0). True when the player was told anew.
func _sync_caption_picture() -> bool:
	var shape := _eye_aspect() if geometry == Geometry.Geometry.FLAT and stereo_sbs and not stereo_half else 0.0
	var wanted := [media.session_id, shape]
	if wanted == _caption_picture or (shape == 0.0 and _caption_picture[1] == 0.0) or not PlatformMethods.supports(platform, "set_mpv_subtitle_picture"): return false
	_caption_picture = wanted
	return platform.set_mpv_subtitle_picture(media.session_id, shape)

## Physical eye visibility is independent of swapped source halves. Duplicating a
## single movie view is 2D. Disc menu buttons also share the PGS path.
func stereo_subtitles() -> bool:
	return not disc.menu_session and ((stereo_sbs and viewing_eye == 0) or depth_requested)

func effective_subtitle_eye() -> int:
	return subtitle_eye if stereo_subtitles() else 0

func _subtitle_pop_out_active() -> bool:
	return geometry == Geometry.Geometry.FLAT and subtitle_pop_out > 0.0 and subtitle_eye == 0 and stereo_subtitles()

func flat_subtitle_plane() -> Transform3D:
	var pose := subtitle_transform()
	if not _subtitle_pop_out_active(): return pose
	var viewer := view_camera.global_position if view_camera and view_camera.is_inside_tree() else global_position
	return SubtitleDepth.flat_plane(pose, viewer, subtitle_pop_out)

## Mode-level policy, independent of intermittent model output. No subtitle preference is changed.
func depth_subtitles_available() -> bool:
	return geometry == Geometry.Geometry.FLAT and not portrait_requested() and not disc.menu_session

func depth_subtitles_below() -> bool:
	return subtitle_below_screen and depth_subtitles_available()

func set_subtitle_below_screen(enabled: bool) -> void:
	if subtitle_below_screen == enabled: return
	subtitle_below_screen = enabled
	if is_inside_tree() and caption and material:
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false
		_sync_subtitle_surface()
		_update_layer()
	changed.emit()

func _sync_depth_subtitles() -> void:
	if not _depth_subtitles:
		_depth_subtitles = DepthSubtitles.new(self)
		add_child(_depth_subtitles)
	_depth_subtitles.sync()

## Keep the compositor's glyph resolution on eye-buffer video and rejected layers.
func _fade_flat_caption(wanted: bool) -> bool:
	if not wanted or not caption or not caption.visible or caption.text.is_empty():
		if _faded_caption: _faded_caption.visible = false
		return false
	if not _flat_subtitle_canvas:
		_flat_subtitle_canvas = FlatSubtitleCanvas.new()
		add_child(_flat_subtitle_canvas)
	if not _faded_caption:
		_faded_caption = FadedCaption.new()
		caption.add_child(_faded_caption)
		SurfaceFacing.apply(_faded_caption.material_override, _surface_front_only)
	return _faded_caption.show_caption(caption, _flat_subtitle_canvas, effective_subtitle_eye(), subtitle_backdrop)

func _sync_subtitle_surface() -> void:
	if depth_subtitles_below():
		_sync_depth_subtitles()
		_fade_flat_caption(false)
		if caption: caption.layers = 0
		material.set_shader_parameter("separate_subtitles", true)
		if _subtitle_surface: _subtitle_surface.visible = false
		_depth_subtitles.commit(_subtitle_on_layer)
		return
	if _depth_subtitles: _depth_subtitles.suspend()
	var eye := effective_subtitle_eye()
	# A layer may replace only the exact current cue.
	if caption:
		var flat := geometry == Geometry.Geometry.FLAT
		var on_layer: bool = _flat_subtitle_on_layer and _flat_subtitle_canvas and _flat_subtitle_layer_version == _flat_subtitle_canvas.version \
			and _flat_subtitle_canvas.matches(caption, subtitle_backdrop)
		var faded := _fade_flat_caption(flat and not on_layer)
		# Show the current label while glyphs are pending, unless eye filtering or a backdrop is required.
		if flat: caption.layers = 0 if on_layer or faded or eye != 0 or subtitle_backdrop else 1
	if not _subtitle_surface or not material: return
	# The layer shows no shader overlays: subtitles go on their own surface above the hole.
	var separate := portrait.active or active_mirror() != Vector2i.ZERO or not is_zero_approx(screen_rotation) or _layer_session or video_layer_shown
	# Inline overlays share the movie surface. Use the independent patch for a
	# per-eye VR caption or a bitmap at a different depth.
	separate = separate or eye != 0 or (_subtitle_pop_out_active() and bitmap_subtitles.texture != null)
	material.set_shader_parameter("separate_subtitles", separate)
	if chroma.is_active(): chroma.sync_subtitles(material)
	_subtitle_surface.visible = separate and panel.visible and not _subtitle_on_layer \
		and (material.get_shader_parameter("subtitle_enabled") == true or material.get_shader_parameter("bitmap_subtitle_enabled") == true)
	if not _subtitle_surface.visible: return
	_subtitle_material.set_shader_parameter("subtitle_eye", eye)
	if geometry == Geometry.Geometry.FLAT:
		_subtitle_surface.mesh = _upright_subtitle_mesh()
		_subtitle_surface.global_transform = flat_subtitle_plane()
	else:
		# Each eye's ray through the sphere meets the caption plane where it would meet the plane
		# itself, so drawing just the plane's patch is the same image. The whole VR180/360 sphere
		# ran this blended pass over most of each eye (a 10-20 FPS cost on XR2 Gen1 headsets).
		var extent: Variant = material.get_shader_parameter("subtitle_patch_half_extent")
		var half: float = extent if extent != null else 0.35
		var to_patch: Variant = material.get_shader_parameter("subtitle_world_to_patch")
		if not to_patch is Transform3D:
			_subtitle_surface.visible = false
			return
		if not _subtitle_patch or not is_equal_approx(_subtitle_patch.size.x, half * 2.0):
			_subtitle_patch = QuadMesh.new()
			_subtitle_patch.size = Vector2.ONE * half * 2.0
		_subtitle_surface.mesh = _subtitle_patch
		_subtitle_surface.global_transform = (to_patch as Transform3D).affine_inverse()
	for key in ["subtitle_texture", "subtitle_enabled", "subtitle_world_to_patch", "subtitle_patch_half_extent", "bitmap_subtitle_texture", "bitmap_subtitle_enabled", "rotation_degrees"]:
		_subtitle_material.set_shader_parameter(key, material.get_shader_parameter(key))
	var rect: Variant = material.get_shader_parameter("bitmap_subtitle_rect")
	if rect is Vector4 and geometry == Geometry.Geometry.FLAT:
		rect = _upright_bitmap_rect(rect, _upright_subtitle_size())
	_subtitle_material.set_shader_parameter("bitmap_subtitle_rect", rect)

## Bounds in the placement plane, before bending the horizontal axis.
func _rotated_bounds(size: Vector2, degrees: float = screen_rotation) -> Vector2:
	if is_zero_approx(degrees): return size
	var rotation := deg_to_rad(degrees)
	return Vector2(curve_span(size, rotation), curve_span(Vector2(size.y, size.x), rotation))

func screen_measurement() -> Vector2:
	return _rotated_bounds(_flat.size) if cinema.active(self) else _flat.size

func _upright_subtitle_size() -> Vector2:
	if is_zero_approx(screen_rotation): return _flat.size
	var bounds := _rotated_bounds(_flat.size)
	if disc.menu_session: return bounds
	# Quarter turns use the whole picture. At an oblique angle fit an upright rectangle inside it.
	var span := _rotated_bounds(bounds)
	return bounds * minf(_flat.size.x / span.x, _flat.size.y / span.y)

func _upright_bitmap_rect(rect: Vector4, screen: Vector2) -> Vector4:
	if disc.menu_session or screen.is_equal_approx(_flat.size): return rect
	# Preserve the cue's pixel aspect, horizontal centre and slider-controlled baseline.
	var fit := minf(screen.x / _flat.size.x, screen.y / _flat.size.y)
	var extent := Vector2(rect.z, rect.w) * _flat.size * fit / screen
	return Vector4(rect.x + (rect.z - extent.x) * 0.5,
		rect.y + (rect.w - extent.y) * (1.0 - subtitle_flat_position), extent.x, extent.y)

func _upright_subtitle_mesh() -> Mesh:
	var source: Mesh = _flat if portrait.active or screen_curve <= 0.0 else panel.mesh
	var rotation := deg_to_rad(screen_rotation)
	if absf(sin(rotation)) < 0.00001 or (disc.menu_session and source == _flat): return source
	# Reuse the exact movie surface in the unrolled caption frame. Only the bitmap
	# UVs change so that the caption can stay upright on any curve.
	var key := Vector4(screen_rotation, _flat.size.x, _flat.size.y, float(disc.menu_session))
	if not _subtitle_mesh or _subtitle_mesh_source != source or not _subtitle_mesh_key.is_equal_approx(key):
		_subtitle_mesh_key = key
		_subtitle_mesh_source = source
		var arrays := source.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var size := _upright_subtitle_size()
		for index in vertices.size():
			vertices[index] = vertices[index].rotated(Vector3.FORWARD, rotation)
			var at := Vector3((uv[index].x - 0.5) * _flat.size.x, (0.5 - uv[index].y) * _flat.size.y, 0).rotated(Vector3.FORWARD, rotation)
			uv[index] = Vector2(at.x / size.x + 0.5, 0.5 - at.y / size.y)
		arrays[Mesh.ARRAY_VERTEX] = vertices; arrays[Mesh.ARRAY_TEX_UV] = uv
		_subtitle_mesh = ArrayMesh.new(); _subtitle_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _subtitle_mesh

func _pixel_aspect() -> float:
	return float(media.format.get("pixel_aspect", 1.0))

func _apply_flat_pose() -> void:
	cinema.constrain(self)
	super._apply_flat_pose()
	_position_trim()
	if caption and caption.visible: _place_caption()
	_sync_subtitle_surface()

func set_flat_world_pose(pose: Transform3D) -> void:
	if portrait_requested() and not portrait.automatic and not (global_transform * flat_pose).is_equal_approx(pose): portrait.reset()
	if cinema.active(self): cinema.capture(self, pose)
	super.set_flat_world_pose(pose)

func set_screen_scale(value: float) -> void:
	if portrait.active and not is_equal_approx(value, screen_scale): manual_portrait_pose()
	# Leaving a preset must not move the visible bottom edge before manual resizing.
	if not screen_preset.is_empty() and cinema.active(self) and cinema.bottom is Transform3D:
		var anchor: Transform3D = cinema.content_bottom(self)
		cinema.height += anchor.origin.y - cinema.bottom.origin.y
		cinema.bottom = anchor
	screen_preset = ""
	super.set_screen_scale(value)
	if cinema.active(self): _apply_flat_pose()
	_sync_portrait()

func set_screen_distance(value: float) -> void:
	if portrait.active and not is_equal_approx(value, screen_distance): manual_portrait_pose()
	super.set_screen_distance(value)

## Flat cutouts share placement controls; only mono sources synthesize portrait relief.
## Native stereo keeps both authored views and the existing per-eye Alpha pipeline.
func flat_passthrough_requested() -> bool:
	return alpha_requested and geometry == Geometry.Geometry.FLAT and not packed_file

func portrait_requested() -> bool:
	return flat_passthrough_requested() and not stereo_sbs and not is_spatial_video()

func portrait_world_pose() -> Transform3D:
	var pose := global_transform * flat_pose
	if portrait.active and portrait.reference.z > 0.0:
		var ratio := portrait.distance / portrait.reference.z
		pose.origin = panel.to_global(Vector3(portrait.reference.x * (1.0-ratio), portrait.reference.y * (1.0-ratio), portrait.reference.z-portrait.distance))
	return pose

func manual_portrait_pose() -> void:
	if not portrait_requested() or not portrait.automatic: return
	portrait.automatic = false
	# Bake the virtual anchor into the actual movable canvas before resetting calibration.
	# The first manual movement must start at the visible plane, not the old cinema plane.
	if portrait.active and portrait.reference.z > 0.0:
		var pose := portrait_world_pose()
		screen_scale *= portrait.distance / portrait.reference.z
		screen_preset = ""
		screen_distance = (view_camera.global_position - pose.origin).dot(pose.basis.z.normalized()) if view_camera else portrait.distance
		set_flat_world_pose(pose)
		portrait.reset()
		_apply_geometry()
	_remember_mode()

func set_portrait_auto(enabled: bool) -> void:
	_portrait_auto_explicit = true
	if not enabled: manual_portrait_pose()
	portrait.automatic = enabled
	if enabled: portrait.reset()
	_sync_portrait()
	_remember_mode()
	changed.emit()

func set_portrait_enhanced(enabled: bool) -> void:
	portrait.enhanced = enabled
	_sync_portrait()
	_remember_mode()
	changed.emit()

func _send_portrait_depth() -> void:
	if not portrait_requested() or media.session_id <= 0 or not platform: return
	if not Engine.has_singleton("QuestPlayer") and not platform.has_method("set_mpv_portrait_depth"): return
	var enabled := portrait_requested() and portrait.enhanced and portrait.strength > 0.0 and screen_curve <= 0.0
	var key := "%d:%s" % [media.session_id, enabled]
	if key != _portrait_depth_sent and platform.set_mpv_portrait_depth(media.session_id, enabled):
		_portrait_depth_sent = key

func set_cinema_alpha_overlay(enabled: bool) -> void:
	if _cinema_alpha_overlay == enabled: return
	_cinema_alpha_overlay = enabled
	_sync_portrait()

## A physical outdoor screen has an opaque back. Opt in only while mounted on
## that screen; normal media and the indoor cinema retain their original shaders.
func set_surface_front_only(enabled: bool) -> void:
	if _surface_front_only==enabled: return
	_surface_front_only=enabled
	_sync_surface_facing()
	if panel and material: _sync_portrait()

func _sync_surface_facing() -> void:
	if caption:
		caption.no_depth_test=not _surface_front_only
		caption.double_sided=not _surface_front_only
	if _depth_subtitles: _depth_subtitles.sync_surface_facing(_surface_front_only)
	if _faded_caption: SurfaceFacing.apply(_faded_caption.material_override, _surface_front_only)
	for target in [material,portrait.material,portrait.core,_hole_material,_alignment_border,_subtitle_material]:
		SurfaceFacing.apply(target,_surface_front_only)
	if _scene_overlay: SurfaceFacing.apply(_scene_overlay.material,_surface_front_only)
	chroma.sync_surface_facing(_surface_front_only)

func _sync_scene_overlay() -> void:
	if _cinema_alpha_overlay and panel.material_override in [material, portrait.material]:
		if not _scene_overlay: _scene_overlay = preload("res://scripts/video_scene_overlay.gd").new()
		_scene_overlay.apply(panel, _binding, panel.material_override == portrait.material)
		# The far sphere sorts before every blended scene surface (glass, leaves, alpha-blended
		# fabric) and they would draw over the person. Draw it after them, still below menus.
		if geometry != Geometry.Geometry.FLAT: _scene_overlay.material.render_priority = SCENE_VR_CUTOUT_PRIORITY
	elif _scene_overlay:
		_scene_overlay.clear(panel, _binding)
	_sync_surface_facing()

func _sync_portrait() -> void:
	if alpha_wanted() or chroma.wanted(): set_corner_hover(-1)
	_send_portrait_depth()
	if not panel or not material: return
	if chroma.wanted():
		if _scene_overlay: _scene_overlay.clear(panel, _binding)
		portrait.active = false
		if panel.material_override == portrait.material:
			panel.material_override = material
			if geometry == Geometry.Geometry.FLAT: _shape_screen()
			panel.custom_aabb = AABB()
		if video_layer_shown and _chroma_picture:
			chroma.detach_eye_buffer(panel, _binding, material)
			return
		var ticket_session := int(_binding.ticket.get("session_id", 0))
		if chroma.accepts_frame(local_uri, ticket_session) and not _binding.layer and not _binding.warped \
			and _binding.color_texture().is_valid():
			var was_active := chroma.is_active()
			if chroma.sync_eye_buffer(panel, _binding, material, geometry, _cinema_alpha_overlay, SCENE_VR_CUTOUT_PRIORITY):
				_sync_surface_facing()
				if not was_active: changed.emit()
				return
		chroma.detach_eye_buffer(panel, _binding, material)
		chroma.active = false
		return
	chroma.detach_eye_buffer(panel, _binding, material)
	if _scene_overlay: _scene_overlay.restore(panel)
	var ready := portrait_requested() and screen_curve <= 0.0 and _rvm_alpha \
		and _binding.portrait_rid.is_valid() and not _binding.layer and not _binding.warped
	if ready:
		var eye := panel.to_local(view_camera.global_position) if view_camera else Vector3(0, 0, screen_distance)
		if portrait.update(_binding, panel, _flat.size, eye):
			_sync_scene_overlay()
			return
	portrait.active = false
	portrait.fallback = "curved_screen" if screen_curve > 0.0 else ("shape_unavailable" if _rvm_alpha else "")
	if panel.material_override == portrait.material:
		panel.material_override = material
		if geometry == Geometry.Geometry.FLAT: _shape_screen()
		panel.custom_aabb = AABB()
	_sync_scene_overlay()

func portrait_error() -> String:
	return I18n.t("Flat portrait") if portrait_requested() and not portrait.fallback.is_empty() else ""

func portrait_depth_status() -> String:
	if not portrait_requested() or not portrait.enhanced or portrait.strength <= 0.0: return ""
	if portrait.enhancement.get("active", false): return I18n.t("Detailed depth")
	return I18n.t("Preparing the model") if portrait.enhancement.get("reason", "") == "preparing" else I18n.t("Basic depth")

func screen_preset_scale(id: String) -> float:
	return ScreenPresets.scale_for(id, _rotated_bounds(_screen_base, base_screen_rotation))

func screen_content_height() -> float:
	# Trimming masks pixels without moving the original frame.
	return _rotated_bounds(_screen_base * screen_scale if _trim != Vector4.ZERO else _flat.size).y

func screen_frame_height() -> float:
	var preset: Dictionary = ScreenPresets.find(screen_preset)
	if not preset.is_empty(): return float(preset.size.y)
	return screen_content_height()

func corner_at(origin: Vector3, direction: Vector3) -> int:
	if alpha_wanted() or chroma.wanted(): return -1
	return super.corner_at(origin, direction)

func _show_handles(index: int) -> void:
	super._show_handles(-1 if alpha_wanted() or chroma.wanted() else index)

## One policy for drawing, sample requests and controls. Immersive media
## have no flat screen to crop. Other restrictions stay visible in the menu.
func _trim_reason() -> String:
	if geometry != Geometry.Geometry.FLAT or local_uri.is_empty() or vr_passthrough.active(): return "hidden"
	if disc.menu_session: return "disc"
	if packed_file: return "packed"
	if chroma.wanted(): return "chroma"
	if alpha_requested: return "alpha"
	if trim_blocked: return "scene"
	return ""

func trim_available() -> bool:
	return _trim_reason().is_empty()

func trim_menu_state() -> Dictionary:
	var reason := _trim_reason()
	if reason == "hidden": return {}
	var info := black_bars.ui() if reason.is_empty() else {"reason": reason}
	info.session = media.session_id
	return info

func set_trim_blocked(blocked: bool) -> void:
	if trim_blocked == blocked: return
	trim_blocked = blocked
	black_bars.cancel()
	black_bars.reset_tracking()
	if panel and not local_uri.is_empty(): _apply_geometry()

func trim_action(action: String, value: Variant = null) -> bool:
	if not trim_available() and action != "cancel": return false
	match action:
		"manual": black_bars.begin_edit()
		"cancel":
			if not black_bars.editing: return false
			black_bars.cancel()
		"done":
			if not black_bars.editing: return false
			var m := black_bars.draft
			var saved := [m.x, m.y, m.z, m.w]
			if not BlackBars.valid(saved): return false
			black_bars.restore(saved)
			_remember_mode()
		"auto", "off", "follow":
			var had_override := black_bars.manual
			if action != "follow": black_bars.automatic = action == "auto"
			black_bars.restore()
			if had_override: _remember_mode()
		_:
			if not black_bars.edit(action, value): return false
			if action == "estimate":
				# A stalled source may never provide a thumbnail.
				get_tree().create_timer(2.0).timeout.connect(_trim_timeout.bind(black_bars.epoch))
			_show_trim_preview()
			return true
	_apply_geometry()
	return true

func _trim_timeout(generation: int) -> void:
	if black_bars.estimating and generation == black_bars.epoch:
		accept_trim({}, generation, 0)

func accept_trim(result: Dictionary, generation: int, rotation: int) -> void:
	if generation != black_bars.epoch or not trim_available(): return
	var once := black_bars.estimating
	black_bars.accept(result, generation, rotation, active_mirror())
	if once:
		_show_trim_preview()
		changed.emit()
	elif _trim != black_bars.margins():
		_apply_geometry()

func layer_trim(turn: int) -> Rect2:
	return BlackBars.rect(BlackBars.turned(BlackBars.mirrored(_trim, active_mirror()), turn))

func _curve_radius() -> float:
	if _trim == Vector4.ZERO: return super._curve_radius()
	var full := _screen_base * screen_scale
	if effective_curve_mode() == "spherical":
		return full.length() / deg_to_rad(maxf(screen_curve, 0.001)) if screen_curve > 0.0 else INF
	return curve_radius_for(full, _curve_rotation())

## Keep retained pixels in place, including a one-sided trim on a cylinder.
func _position_trim() -> void:
	if _trim == Vector4.ZERO: return
	var offset := (BlackBars.rect(_trim).get_center() - Vector2(0.5, 0.5)) * _screen_base * screen_scale
	var at := Vector3(offset.x, -offset.y, 0)
	var x := surface_tangent(at, Vector3.RIGHT)
	var y := surface_tangent(at, Vector3.UP)
	var frame := Basis(x, y, x.cross(y)).orthonormalized()
	panel.transform = panel.transform * Transform3D(frame, surface_point(at))

func _shape_screen() -> void:
	var before := _trim
	_trim = black_bars.margins() if trim_available() else Vector4.ZERO
	if before != _trim: material.set_shader_parameter("video_trim", _trim)
	if geometry == Geometry.Geometry.FLAT and (before != Vector4.ZERO or _trim != Vector4.ZERO):
		_flat.size = _screen_base * screen_scale * BlackBars.rect(_trim).size
		super._apply_flat_pose()
		_position_trim()
	super._shape_screen()
	_show_trim_preview()

func _show_trim_preview() -> void:
	if not black_bars.editing or not trim_available():
		if _trim_overlay: _trim_overlay.visible = false
		return
	if not _trim_overlay:
		_trim_overlay = MeshInstance3D.new()
		_trim_overlay.name = "TrimPreview"
		_trim_overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var preview := ShaderMaterial.new()
		preview.shader = preload("res://shaders/video_trim_preview.gdshader")
		preview.render_priority = 5
		_trim_overlay.material_override = preview
		panel.add_child(_trim_overlay)
	_trim_overlay.mesh = panel.mesh
	_trim_overlay.visible = true
	_trim_overlay.material_override.set_shader_parameter("margins", black_bars.draft)
	_trim_overlay.material_override.set_shader_parameter("selected_edge", black_bars.edge)

func _apply_geometry() -> void:
	if geometry == Geometry.Geometry.FLAT: _head_centered_projection = Geometry.Geometry.FLAT
	# Immersive roll and the upright picture's orientation do not carry across projections.
	if (cinema.enabled or not is_zero_approx(file_rotation)) and (geometry == Geometry.Geometry.FLAT) != (_applied_geometry == Geometry.Geometry.FLAT):
		screen_rotation = file_rotation if geometry == Geometry.Geometry.FLAT else 0.0
	if black_bars.editing and not trim_available(): black_bars.cancel()
	if black_bars.automatic or black_bars.editing:
		var layout := Vector4i(int(media.format.get("width",0)), int(media.format.get("height",0)),
			int(media.format.get("source_rotation_degrees",0)), 0 if not stereo_sbs else (2 if top_bottom else 1))
		if layout.x > 0 and layout.y > 0 and layout != _trim_layout:
			_trim_layout = layout
			black_bars.reset_tracking(true)
	if geometry != Geometry.Geometry.FLAT and _trim != Vector4.ZERO:
		_trim = Vector4.ZERO
		material.set_shader_parameter("video_trim", _trim)
	if not black_bars.editing and _trim_overlay: _trim_overlay.visible = false
	super._apply_geometry()
	var stream_mesh_active := _stream_mesh_active()
	if stream_mesh_active: panel.mesh = projection_mesh()
	material.set_shader_parameter("projection_mesh", stream_mesh_active)
	material.set_shader_parameter("projection_uv_packed", stream_mesh_active and int(_stream_projection.get("stereo_mode", 0)) == 3)
	if geometry == Geometry.Geometry.FLAT and not ScreenPresets.find(screen_preset).is_empty():
		super.set_screen_scale(screen_preset_scale(screen_preset))
	# Metadata/aspect changes can alter height after the initial pose was applied.
	if cinema.active(self): _apply_flat_pose()
	_apply_stereo_view()
	if geometry != Geometry.Geometry.FLAT:
		bitmap_subtitles.clear(material)
		if _subtitle_surface: _subtitle_surface.visible = false
		for track in media.playback.get("details", {}).get("subtitle_tracks", []):
			if track is Dictionary and int(track.get("id", 0)) == subtitles.requested_track and str(track.get("codec", "")) in ["hdmv_pgs_subtitle", "dvd_subtitle"]:
				var choice := TrackMemory.describe(subtitles.requested_track, _raw_tracks("subtitle"))
				if set_subtitle_track(0, false) and not choice.is_empty(): _track_restore.subtitle = choice
	_apply_packed()
	if caption and caption.visible: _place_caption()
	_sync_subtitle_surface()
	material.set_shader_parameter("stereo_sbs", stereo_sbs or _binding.warped)
	var text_regions := PackedVector4Array()
	var text_values: Array = media.last_pair.get("depth_text_regions", []) if depth_text_protection else []
	for i in mini(8, text_values.size() / 4):
		text_regions.append(Vector4(float(text_values[i*4]), float(text_values[i*4+1]), float(text_values[i*4+2]), float(text_values[i*4+3])))
	material.set_shader_parameter("depth_text_count", text_regions.size())
	var weights := PackedFloat32Array([1,1,1,1,1,1,1,1])
	var text_weights: Array = media.last_pair.get("depth_text_weights", [])
	for i in mini(8, text_weights.size()): weights[i] = clampf(float(text_weights[i]), 0.0, 1.0)
	material.set_shader_parameter("depth_text_weights0", Vector4(weights[0],weights[1],weights[2],weights[3]))
	material.set_shader_parameter("depth_text_weights1", Vector4(weights[4],weights[5],weights[6],weights[7]))
	text_regions.resize(8)
	material.set_shader_parameter("depth_text_regions", text_regions)
	material.set_shader_parameter("depth_enabled", depth_enabled and not _binding.warped)
	material.set_shader_parameter("depth_convergence", DepthPosition.convergence(depth_position))
	material.set_shader_parameter("depth_shift", DEPTH_SHIFT * depth_strength if depth_requested else 0.0)
	material.set_shader_parameter("depth_eyes", DepthEyes.shares(active_mirror().x != 0))
	_sync_portrait()

func layout_snapshot() -> Dictionary:
	var playback := control.snapshot()
	playback["seek_method"] = "mpv_absolute_" + ("exact" if _last_seek_mode == SeekPolicy.EXACT else "keyframes") + "_and_processing_generation"
	playback["seek_mode"] = SeekPolicy.normalize(seek_mode)
	playback["active_seek_mode"] = _last_seek_mode
	playback["bookmark_seek_mode"] = SeekPolicy.bookmark_override(bookmark_seek_mode)
	playback["source_frame_pts_verified"] = not media.last_pair.is_empty()
	return {"geometry": "youtube_eac" if eac_active() else ["flat", "half_equirect_180", "fisheye_180", "equirect_360"][geometry], "stereo_sbs": stereo_sbs,
		"text_protection_error": str(media.last_pair.get("text_protection_error", "")),
		"mode_transition": mode_transition.snapshot(),
		"stream_projection": {"kind": _stream_projection.get("kind", "none"), "mesh_active": _stream_mesh_active(),
			"mesh_count": _stream_projection.get("meshes", []).size(), "stereo_mode": _stream_projection.get("stereo_mode", 0),
			"source": _stream_projection.get("source", "")},
		"portrait": portrait.snapshot() if portrait_requested() else {"requested": false, "active": false},
		"viewing_eye": viewing_eye, "stereo_horizontal": stereo_horizontal, "stereo_vertical": stereo_vertical,
		"stereo_size": stereo_size,
		"stereo_focus": {"mode": stereo_focus_mode, "manual_m": stereo_focus, "shown_m": stereo_focus_shape().x, "measured_m": autofocus.distance,
			"subtitle_follow": subtitle_follow_view, "subtitle_m": subtitle_shown_distance(), "probe": autofocus.report,
			"follow_degrees": [rad_to_deg(subtitle_follow.centre.x), rad_to_deg(subtitle_follow.centre.y)]},
		"spatial_video": is_spatial_video(), "spatial_metadata": spatial_metadata(), "spatial_auto_disparity": spatial_auto_disparity,
		"top_bottom": stereo_sbs and top_bottom, "stereo_half": stereo_sbs and stereo_half, "fisheye_fov": fisheye_fov,
		"frame_sequential": frame_sequential, "frame_sequential_refused": frame_sequential_refused(), "swap_eyes": swap_eyes,
		"alpha_requested": alpha_requested, "alpha_enabled": alpha_enabled, "profile": profile,
		"depth_requested": depth_requested, "depth_enabled": depth_enabled, "depth_strength": depth_strength, "depth_position": depth_position, "depth_foreground": depth_foreground, "auto_depth": auto_depth,
		"screen_rotation": screen_rotation, "playback_speed": playback_speed,
		"video_layer": {"shown": video_layer_shown, "surface": _layer_session, "picture_token": _picture_token,
			"frame_picture": _frame_picture, "frame_quality": _frame_quality_drawn, "frame_picture_size": [_frame_picture_size.x, _frame_picture_size.y],
			"warped": _binding.warped, "layers": video_layer.debug_layers() if video_layer else [],
			"pair_interpolation": _pair_interpolation_report()},
		"pip": pip.compositor.snapshot(),
		"alpha_ready": alpha_ready(), "backend": "Android_libmpv", "loop_enabled": loop_enabled,
		"playback_control": playback, "subtitles": {"requested_track": subtitles.requested_track,
			"cue": subtitles.cue, "text": subtitles.text,
			"bitmap_ready": geometry == Geometry.Geometry.FLAT and bitmap_subtitles.texture != null \
				and bool(material.get_shader_parameter("bitmap_subtitle_enabled")),
			"bitmap_texture_version": bitmap_subtitles.version,
			"bitmap_texture_size": [bitmap_subtitles.texture.get_width(), bitmap_subtitles.texture.get_height()] if bitmap_subtitles.texture else [],
			"render_layer": "flat_PGS_bitmap_overlay" if bitmap_subtitles.texture and geometry == Geometry.Geometry.FLAT \
				else ("independent_Label3D" if geometry == Geometry.Geometry.FLAT else "video_projection_overlay"),
			"size": subtitle_size, "flat_position": subtitle_flat_position, "rotation_independent": true,
			"eye": effective_subtitle_eye(), "pop_out_percent": subtitle_pop_out if _subtitle_pop_out_active() else 0.0,
			"distance_m": subtitle_distance, "position": subtitle_position, "direction": subtitle_direction,
			"center_degrees": [subtitle_horizontal_position, subtitle_vertical_position],
			"runtime_ipd_m": ProjectedSubtitles.runtime_ipd(),
			"projection": "flat_Label3D" if geometry == Geometry.Geometry.FLAT else "per_eye_ray_plane",
			"plane_center_world": [] if geometry == Geometry.Geometry.FLAT else [projected_subtitles.plane_pose.origin.x, projected_subtitles.plane_pose.origin.y, projected_subtitles.plane_pose.origin.z],
			"anchor_space": "screen" if geometry == Geometry.Geometry.FLAT else "video_local",
			"anchor_direction": _subtitle_anchor_direction(),
			"source_frame_sync_verified": false, "device_validation": "pending"},
		"frame_hold": {"visible": panel.visible, "frozen": _is_frozen(), "capture_pending": _freeze_request > 0,
			"frame_id": int(_binding.ticket.get("frame_id", -1)), "pts_us": int(_binding.ticket.get("pts_us", -1)),
			"frozen_frame_id": int(_binding.ticket.get("frozen_frame_id", 0)),
			"freeze_copy_us": int(_binding.ticket.get("freeze_copy_us", 0))}, "device_validation": "pending"}

## The current mode's and direction's centre: degrees in the video, or from the view centre.
func subtitle_center() -> Vector2:
	if subtitle_follow_view: return subtitle_follow_vertical_offset if subtitle_direction == 1 else subtitle_follow_horizontal_offset
	return subtitle_vertical_center if subtitle_direction == 1 else subtitle_horizontal_center

func _set_subtitle_center(axis: int, value: float) -> void:
	if subtitle_follow_view:
		if subtitle_direction == 1: subtitle_follow_vertical_offset[axis] = SubtitleDepth.follow_offset(value)
		else: subtitle_follow_horizontal_offset[axis] = SubtitleDepth.follow_offset(value)
	elif subtitle_direction == 1: subtitle_vertical_center[axis] = SubtitleDepth.position(value)
	else: subtitle_horizontal_center[axis] = SubtitleDepth.position(value)

func _subtitle_anchor() -> Basis:
	var center := subtitle_center()
	if not subtitle_follow_view: return SubtitleDepth.center_anchor(center)
	return SubtitleDepth.view_anchor(subtitle_follow.centre + Vector2(deg_to_rad(center.x), deg_to_rad(center.y)))

func _tick_subtitle_follow(delta: float) -> void:
	if subtitle_follow_view and geometry != Geometry.Geometry.FLAT and view_camera != null and view_camera.is_inside_tree() and panel.is_inside_tree():
		subtitle_follow.tick(_picture_direction(subtitle_transform().basis.orthonormalized().inverse() * -view_camera.global_basis.z), delta)
	else:
		subtitle_follow.reset()

func _subtitle_anchor_direction() -> Array:
	var anchor := _subtitle_anchor() * Vector3.FORWARD
	return [anchor.x, anchor.y, anchor.z]

func _can_loop() -> bool:
	return loop_enabled and playback_end_ready()

## A natural EOF is actionable only after its final source frame was presented.
func playback_end_ready() -> bool:
	if vr_passthrough.active(): return false
	if skip_range.finished(): return true # the ending starts here and is skipped
	if not requested_play or media.state != "ended" or _waiting_first or not _pending_revision.is_empty() or control.pending or control.in_flight > 0 or not media.error.is_empty():
		return false
	var end: Dictionary = media.playback
	var final_pair: Dictionary = media.last_pair
	var target: Variant = end.get("eof_source_ticket")
	if not end.get("eof_source_resolved", false) or not end.get("eof_pair_post_draw", false) or not target is Dictionary or final_pair.is_empty():
		return false
	return int(end.get("eof_presented_slot", 0)) == int(final_pair.get("slot_token", -1)) \
		and int(target.source_epoch) == int(final_pair.get("source_epoch", -1)) \
		and int(target.frame_id) == int(final_pair.get("frame_id", -1)) \
		and int(target.pts_us) == int(final_pair.get("pts_us", -1)) \
		and (not alpha_requested or final_pair.get("inference_ran", false) or final_pair.get("color_target") == "layer")

func _process(_delta: float) -> void:
	var _ft := FrameTimer.start()
	_process_frame(_delta)
	FrameTimer.stop("video.process", _ft)

func _process_frame(_delta: float) -> void:
	if video_layer: video_layer.sync_qiyu_passthrough()
	if _depth_eyes_seen != DepthEyes.current:
		_send_depth_view()
		_picture_refresh = 6
	_send_color_levels()
	# Monochrome film's grain where the eye buffers grade: a new pattern each frame.
	if color_grade.mono.size() > 10 and color_grade.mono[9] > 0.0:
		material.set_shader_parameter("grade_mono_grain", Vector3(color_grade.mono[9], color_grade.mono[10], float(Engine.get_process_frames() % 997)))
	_binding.refresh_plain()
	server_playback.poll(self)
	if vr_passthrough.active():
		danmaku.suspend()
		if vr_passthrough.source_session != media.session_id: _present_pending()
		# A first-use shader compile must not skip the entire short roll on its next frame.
		vr_passthrough.poll(minf(_delta, 1.0 / 30.0))
		if vr_passthrough.active():
			narration.apply()
			_update_layer()
			return
	mode_transition.poll(_delta)
	system_volume.poll()
	narration.apply()
	listening.tick()
	_poll_loading(Time.get_ticks_msec())
	_poll_network(Time.get_ticks_msec())
	if disc.poll(platform, media.session_id if media.accepts(media.session_id) else 0, Time.get_ticks_msec()): changed.emit()
	_poll_disc_menu(Time.get_ticks_msec())
	_apply_disc_tracks()
	_skip_suspension(Time.get_ticks_msec())
	_check_open_timeout(Time.get_ticks_msec())
	if not reverse.active: _check_playback_timeout(Time.get_ticks_msec())
	if not _tracks_settled():
		_restore_tracks()
		_sync_audio_timing()
	if media.accepts(media.session_id): film_sound.send(platform, media.session_id)
	if _whisper_restore_pending and PlatformMethods.supports(platform, "set_mpv_file_audio"):
		_apply_file_audio()
	if _file_audio_resume and not _whisper_restore_pending:
		_set_backend_playing(media.session_id, requested_play and not _waiting_first and not mode_transition.active() and not _scrub_hold)
	if _audio_pending:
		set_audio_options(audio_track_id, audio_volume, audio_muted)
	elif prefer_clone_voice and not _clone_applied and clone_voice_track() > 0:
		_clone_applied = set_audio_options(clone_voice_track(), audio_volume, audio_muted)
	if panel and geometry != Geometry.Geometry.FLAT:
		_center_on_view()
	if not _pending_revision.is_empty():
		_try_revision()
	var _ft := FrameTimer.start()
	_present_pending()
	FrameTimer.stop("video.present", _ft)
	reverse.tick()
	pip.sync()
	_tick_autofocus(_delta)
	_tick_subtitle_follow(_delta)
	_poll_subtitles()
	_ft = FrameTimer.start()
	_update_layer()
	FrameTimer.stop("video.update_layer", _ft)
	check_upscale_load()
	if reverse.active: danmaku.suspend()
	else: danmaku.tick(self, _delta)
	mode_transition.finish_frame()
	if _layout_match != null: _tick_layout_match()
	if _layout_match == null or _layout_match.samples >= 5 or _layout_match.review_at >= 0: _maybe_capture_thumbnail()
	_maybe_record_facts()
	if reverse.active: return
	bookmark_loop.tick()
	skip_range.tick()
	_process_playback_end()

## Track restore, subtitle matching and audio timing only change with a new state report (which
## replaces media.playback), a track choice or a pending request. Walking every subtitle track each
## frame cost Quest 2 1.8 ms with a many-track mkv. A periodic pass still covers anything unlisted.
const TRACKS_RECHECK_MS := 500
var _tracks_playback: Dictionary = {}
var _tracks_inputs: Array = []
var _tracks_checked_ms := 0
func _tracks_settled() -> bool:
	var now := Time.get_ticks_msec()
	var inputs := [media.session_id, local_uri, audio_track_id, _track_restore.size(), _subtitle_load_request, _subtitle_loaded_track,
		_encoding_pending.size(), _subtitle_delay_pending, _audio_delay_pending, subtitle_auto_load, _subtitle_auto_pending, _subtitle_files_session]
	if is_same(media.playback, _tracks_playback) and inputs == _tracks_inputs and now - _tracks_checked_ms < TRACKS_RECHECK_MS: return true
	_tracks_playback = media.playback; _tracks_inputs = inputs; _tracks_checked_ms = now
	return false

func _process_playback_end() -> void:
	if bookmark_loop.active or skip_range.ended: return
	if not playback_end_ready(): return
	if loop_enabled:
		_start_over()
	else:
		var identity := str([media.session_id, control.sequence, media.last_pair.get("slot_token", 0)])
		if identity != _completed_end:
			_completed_end = identity
			playback_completed.emit()

## Video frames shown so far: presented pairs, or on the video layer (whose pairs only mark
## restarts and positions) the frames MPV released to the layer surface minus its drops. The layer
## copy (Alpha) counts what it drew itself: it drops frames above the Alpha rate and without masks.
func presented_frames() -> int:
	if not _binding.layer:
		return media.frame_counter
	var copy: Variant = media.playback.get("layer_copy")
	if copy is Dictionary and copy.has("drawn"):
		return int(copy.drawn)
	var details: Dictionary = media.playback.get("details", {})
	return maxi(0, str(details.get("estimated_frame_number", "0")).to_int() - str(details.get("vo_frame_drop_count", "0")).to_int())

## The layer and its hole operate on the visible eye rectangle. Keep alignment
## fixed in source pixels when the black bars change.
func stereo_offset_uv() -> Vector2:
	return _source_stereo_offset() / BlackBars.rect(_trim).size

func supports_auto_vertical() -> bool:
	return geometry == Geometry.Geometry.HALF_EQUIRECT and stereo_sbs and viewing_eye == 0 \
		and not (frame_sequential or packed_file or depth_requested or is_spatial_video() or cast_token != 0) \
		and _stream_projection.is_empty() and not _binding.warped and layer_rotation == 0 \
		and int(media.format.get("source_rotation_degrees", 0)) == 0

func set_auto_vertical(enabled: bool) -> void:
	if enabled == auto_vertical or (enabled and not supports_auto_vertical()): return
	auto_vertical = enabled
	_alignment_probe = null
	_apply_stereo_view()
	_remember_mode()
	changed.emit()

func _automatic_vertical() -> float:
	if auto_vertical and _alignment_probe != null and _alignment_probe.percent != 0.0 and supports_auto_vertical():
		return -_alignment_probe.percent if swap_eyes else _alignment_probe.percent
	return 0.0

func shown_stereo_vertical() -> float:
	var active := _automatic_vertical()
	return active if active != 0.0 else stereo_vertical

## Estimate once per playback. The manual value remains intact even when other
## controls persist the current mode. No per-frame work or copies when off.
func _tick_vertical_alignment() -> void:
	if not auto_vertical or not supports_auto_vertical() or _waiting_first or not _pending_revision.is_empty() \
		or (_layout_match != null and _layout_match.review_at < 0) or _thumbnail_busy or _layer_thumbnail_busy or _pixel_busy \
		or media.last_pair.is_empty() or media.state != "playing" or not requested_play or control.in_flight or reverse.active: return
	var session := media.session_id
	if _alignment_probe == null:
		_alignment_probe = VR180Alignment.new()
		_alignment_probe.top_bottom = top_bottom
	var probe := _alignment_probe
	var pts := int(media.last_pair.get("pts_us", 0))
	if _binding.layer: pts = maxi(pts, control.observed_position_ms * 1000)
	if not probe.ready(pts, Time.get_ticks_msec()): return
	var image := await _sample_stereo_frame(media.last_pair.duplicate(true), VR180Alignment.crop(top_bottom), VR180Alignment.size_for(top_bottom))
	if probe != _alignment_probe or session != media.session_id: return
	var output := [INF]
	if image != null:
		var task := WorkerThreadPool.add_task(func(): output[0] = VR180Alignment.measure(image, probe.top_bottom))
		while not WorkerThreadPool.is_task_completed(task): await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
	if probe != _alignment_probe or session != media.session_id: return
	probe.observe(output[0])
	if probe.done and probe.percent != 0.0:
		_apply_stereo_view()
		changed.emit()

func _source_stereo_offset() -> Vector2:
	var offset := Vector2(stereo_horizontal, shown_stereo_vertical()) * 0.01
	if is_spatial_video() and spatial_auto_disparity:
		# Positive Apple disparity moves the left image left (positive sampling UV).
		# It follows the source eyes; the user's alignment follows the display eyes.
		offset.x -= float(_spatial_metadata.get("horizontal_disparity", 0.0)) * (-1.0 if swap_eyes else 1.0)
	return offset

## Stereo focus: each eye's sphere is centred on that eye (half the runtime IPD from the shared
## centre) with its radius at the focus distance. Both images of that depth then land on one world
## point, which stays put as the head moves or tilts and whatever the camera spacing. Native stereo
## spheres only. (radius, half eye separation) in metres; zero when off or not measured yet.
func stereo_focus_shape() -> Vector2:
	if geometry == Geometry.Geometry.FLAT: return Vector2.ZERO
	# Space lock: each eye's sphere about its own place beside the anchor, so the picture keeps its
	# own depth (as on the infinite sphere) and head movement adds parallax at the locked radius.
	# Mono pictures use the same two spheres; one shared sphere would show them radius metres away.
	if space_locked_view(): return Vector2(space_lock.radius, ProjectedSubtitles.runtime_ipd() * 0.5)
	if not stereo_sbs or viewing_eye != 0: return Vector2.ZERO
	var distance := autofocus.distance if stereo_focus_mode == Focus.AUTO else (stereo_focus if stereo_focus_mode == Focus.MANUAL else 0.0)
	return Vector2(distance, ProjectedSubtitles.runtime_ipd() * 0.5) if distance > 0.0 else Vector2.ZERO

## The line the two sphere centres lie on, in the video's own axes: a 180 camera pair is fixed
## across the picture, a 360 pair turns with the view.
func stereo_focus_axis() -> Vector3:
	if geometry != Geometry.Geometry.EQUIRECT_360 or not view_camera or not view_camera.is_inside_tree() or not panel.is_inside_tree():
		return Vector3.RIGHT
	var across := panel.global_basis.orthonormalized().inverse() * view_camera.global_basis.x
	across.y = 0.0
	return across.normalized() if across.length() > 0.01 else Vector3.RIGHT

## Additional right-eye sphere displacement in video axes, as a fraction of its radius.
## Equal and opposite for the left eye. Positive values reduce convergence. The size
## correction follows the viewer's eyes even when the focus baseline stays with the film.
func stereo_size_offset() -> Vector3:
	if stereo_size == 0 or not supports_stereo_size() or space_locked_view(): return Vector3.ZERO
	var across := Vector3.RIGHT
	if view_camera and view_camera.is_inside_tree() and panel.is_inside_tree():
		var origin := view_camera.get_parent_node_3d()
		var eyes := ProjectedSubtitles.runtime_eye_vector(origin.global_transform if origin else Transform3D.IDENTITY)
		if eyes.is_zero_approx(): eyes = view_camera.global_basis.x
		across = panel.global_basis.orthonormalized().inverse() * eyes.normalized()
	return across * (stereo_size * StereoView.SIZE_STEP)

func set_stereo_focus(distance: float) -> void:
	if is_finite(distance) and distance > 0.0: stereo_focus = clampf(distance, FOCUS_LIMITS.x, FOCUS_LIMITS.y)
	_apply_stereo_focus()

func set_stereo_focus_mode(mode: int) -> void:
	stereo_focus_mode = clampi(mode, Focus.OFF, Focus.MANUAL) as Focus
	_apply_stereo_focus()

func _capture_space_lock(head: Vector3) -> void:
	super(head)
	Log.record("space_lock_anchor", {"metres": snappedf(space_lock.radius, 0.01), "geometry": geometry, "stereo": stereo_sbs})

func set_space_lock_distance(metres: float) -> void:
	super(metres)
	_apply_stereo_focus()
	changed.emit()

func set_space_lock(enabled: bool) -> void:
	if space_lock.enabled == enabled: return
	super(enabled)
	_apply_stereo_focus()
	changed.emit()

## The focused sphere's size as a fraction of the shared sphere; 1 when not focused.
func _stereo_focus_scale(focus: Vector2 = stereo_focus_shape()) -> float:
	if focus.x <= 0.0: return 1.0
	return focus.x * XRServer.world_scale / maxf((panel.global_basis if panel.is_inside_tree() else panel.basis).get_scale().x, 0.0001) / SPHERE_RADIUS

## Zoom and position put the viewer off the sphere's centre by a fraction of its radius. A focused
## sphere is smaller, so its centre moves towards the viewer to keep that fraction: the picture then
## looks the same size at every focus distance. Zoomed out past 1, the viewer is outside both.
## The movement in the sphere's own axes and units.
func _stereo_focus_centre(focus_scale: float = _stereo_focus_scale()) -> Vector3:
	return view_offset() * SPHERE_RADIUS * (focus_scale - 1.0)

## The same movement in world space, for the compositor layer.
func stereo_focus_shift() -> Vector3:
	return (panel.global_basis if panel.is_inside_tree() else panel.basis) * _stereo_focus_centre()

## What the picture shows along [forward] (both in the video's axes): from the viewer's place inside
## the sphere, which zoom and position move off its centre.
func _picture_direction(forward: Vector3) -> Vector3:
	var seat := -view_offset()
	var towards := forward.normalized()
	var along := seat.dot(towards)
	return (seat + towards * (-along + sqrt(maxf(along * along - seat.length_squared() + 1.0, 0.0)))).normalized()

func _apply_stereo_focus() -> void:
	if not material or not panel: return
	var focus := stereo_focus_shape()
	var units := XRServer.world_scale / maxf((panel.global_basis if panel.is_inside_tree() else panel.basis).get_scale().x, 0.0001)
	var focus_scale := _stereo_focus_scale(focus)
	var size_shift := stereo_size_offset() * SPHERE_RADIUS
	material.set_shader_parameter("focus_scale", focus_scale)
	material.set_shader_parameter("focus_offset", stereo_focus_axis() * focus.y * units + size_shift * focus_scale)
	material.set_shader_parameter("focus_centre", _stereo_focus_centre(focus_scale))
	# The compositor's cutout and alignment edges stay on the original, full-radius mesh.
	if _hole_material:
		_hole_material.set_shader_parameter("size_shift", size_shift)
		_alignment_border.set_shader_parameter("size_shift", size_shift)

## Automatic focus measures while it places the picture or the captions: a native stereo sphere on
## the compositor layer, or a fisheye frame wherever it shows (an eye-buffer equirect picture keeps
## the shared sphere).
func _tick_autofocus(delta: float) -> void:
	if auto_vertical and (_alignment_probe == null or not _alignment_probe.done): _tick_vertical_alignment()
	var measured := (stereo_focus_mode == Focus.AUTO or subtitle_follow_view) and stereo_sbs and viewing_eye == 0 \
		and view_camera != null and view_camera.is_inside_tree() and panel.is_inside_tree() and media.accepts(media.session_id)
	var lens := _autofocus_lens() if measured and geometry == Geometry.Geometry.FISHEYE else {}
	var frame := Vector2i.ZERO
	var span := TAU if geometry == Geometry.Geometry.EQUIRECT_360 else PI
	if not lens.is_empty():
		frame = Vector2i(lens.size)
		span = VideoLayer.fisheye_span(float(fisheye_fov)).x
	elif measured and lens_on_layer():
		frame = Vector2i(shown_picture().size[0], shown_picture().size[1]) # the unrolled picture on the surface
		span = VideoLayer.fisheye_span(float(fisheye_fov)).x
		measured = frame.x > 0 and PlatformMethods.supports(platform, "request_mpv_stereo_focus")
	elif measured and geometry in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.EQUIRECT_360] and _layer_session and layer_rotation == 0 \
		and not media.last_pair.is_empty() and PlatformMethods.supports(platform, "request_mpv_stereo_focus"):
		frame = Vector2i(int(media.last_pair.width), int(media.last_pair.height))
	else:
		measured = false
	autofocus_measures = measured
	var moved := false
	if not measured:
		moved = autofocus.distance > 0.0
		autofocus.reset()
	else:
		# Measure the unflipped source at the reflected gaze point. Its original
		# disparity already includes the sign restored by exchanging views.
		var gaze := _picture_direction(panel.global_basis.orthonormalized().inverse() * -view_camera.global_basis.z)
		var mirror := active_mirror()
		if mirror.x: gaze.x = -gaze.x
		if mirror.y: gaze.y = -gaze.y
		moved = autofocus.tick(platform, media.session_id, frame, gaze,
			span, top_bottom, swap_eyes, stereo_offset_uv().x, ProjectedSubtitles.runtime_ipd(), delta, lens, _automatic_vertical() * 0.01)
	# Size follows the eye axis every frame even with focus off.
	if (stereo_focus_mode != Focus.OFF or space_locked_view() or stereo_size != 0) and geometry != Geometry.Geometry.FLAT: _apply_stereo_focus()

## The decoder's fisheye frame as automatic focus reads it (the lens has no layer surface to copy);
## empty when this frame cannot be read.
func _autofocus_lens() -> Dictionary:
	var ticket := _binding.ticket
	if ticket.is_empty() or _binding.layer or _binding.warped or packed_file or int(ticket.get("session_id", 0)) != media.session_id \
		or int(ticket.get("rotation_degrees", 0)) != 0 or int(media.format.get("source_rotation_degrees", 0)) != 0 \
		or not _binding.color_texture().is_valid() or not PlatformMethods.supports(platform, "request_lens_stereo_focus"): return {}
	var scale: Array = ticket.get("color_uv_scale", [1.0, 1.0])
	return {"texture": RenderingServer.texture_get_native_handle(_binding.color_texture()), "external": str(ticket.get("color_target", "")) == "external",
		"fov": float(fisheye_fov), "half": stereo_half, "size": Vector2(int(ticket.width), int(ticket.height)), "scale": Vector2(float(scale[0]), float(scale[1]))}

## Metres from the viewer to immersive captions: just in front of what the view centre shows when
## they follow the view and it is measured, else the chosen distance.
func subtitle_shown_distance() -> float:
	if subtitle_follow_view and autofocus.distance > 0.0: return clampf(autofocus.distance * 0.9, FOCUS_LIMITS.x, SubtitleDepth.LIMITS.y)
	return subtitle_distance

## Presentation the compositor layer can show exactly: plain decoder colour on a supported shape.
## The configuration shows on the compositor layer (independent of a reopen in progress).
func layer_capable() -> bool:
	return _layer_presentation() or (pip.video_windows().is_empty() and (_fisheye_layer_config() or _chroma_layer_config()))

## Only committed windows punch a hole. A pending crop or an image window needs no underlay.
func pip_layer_shown() -> bool:
	if not pip.active() or not video_layer or browser_screen_owned or vr_passthrough.active(): return false
	for slot in pip.windows:
		var window: Node3D = pip.windows[slot]
		if window.on_compositor and window.frame.is_visible_in_tree(): return true
	return false

## A native recording owns its decoder session. Do not silently end it to change outputs.
func pip_available(count: int = 1) -> bool:
	if _stream_mesh_active(): return false # Rectangular PiP needs a mesh-to-ray remap.
	return media.frame_counter > 0 and (pip.compositor.direct_compatible(count) or not ((_layer_session or _layer_requested) and not captures.recording.is_empty()))

func set_pip_count(count: int, head: Transform3D) -> void:
	if local_uri.is_empty() or not media.accepts(media.session_id) or media.state == "failed": return
	if count > pip.windows.size() and not pip_available(count): return
	pip.set_count(count, head)

func toggle_pip_slot(slot: int, head: Transform3D) -> void:
	if slot < 1 or slot > 3 or local_uri.is_empty() or not media.accepts(media.session_id) or media.state == "failed": return
	if not pip.windows.has(slot) and not pip_available(pip.windows.size() + 1): return
	pip.toggle_slot(slot, head)

## Fisheye settings the remapped picture layer can show exactly (the layer applies eyes, alignment,
## grading and filters); anything else stays in the eye buffers.
func _fisheye_layer_config() -> bool:
	return _fisheye_layer_fits() and (_fisheye_quality() or video_layer.grades(color_grade))

## The same, whatever the colour settings.
func _fisheye_layer_fits() -> bool:
	return (geometry == Geometry.Geometry.FISHEYE or _packed_equirect()) and not _fisheye_failed and layer_enabled and video_layer != null \
		and video_layer.available() and video_layer.supports_surface(self, Geometry.Geometry.HALF_EQUIRECT) \
		and not alpha_requested and not depth_requested and not chroma.wanted() and _fisheye_packed_layer() \
		and int(media.format.get("source_rotation_degrees", 0)) == 0 and PlatformMethods.supports(platform, "remap_layer_fisheye")

## Native passthrough on the remapped fisheye layer: the remap cuts the picture out by the source's own
## mask into a picture with alpha, so the 8K frame is not drawn into both eye buffers every refresh (Quest 3,
## 8K60 fisheye: 62 of 72 fps there, GPU 94%). Over a 3D scene the cut-out stays in the eye buffers to sit
## in the scene. Picture quality mode never moves it there: see _fisheye_quality.
func _fisheye_packed_layer() -> bool:
	return not packed_mask_on() or not alpha_over_scenery # the mask unused: a plain fisheye picture

## The film's own mask is cut out on the picture layer, or can be.
func _own_mask_on_layer() -> bool:
	return packed_mask_on() and _fisheye_layer_fits()

## A VR180 film with its own mask in the frame takes the same draw, without a lens to unroll: from the
## decoder's surface the compositor could neither cut it out nor leave the mask's blocks away.
func _packed_equirect() -> bool:
	return packed_file and geometry == Geometry.Geometry.HALF_EQUIRECT and packed_mask_available()

## How the layer copy (Alpha) unrolls a lens film onto the decoder's compositor surface: layout, half-width
## eyes, fov degrees, span across and down (radians), pixels a degree. Empty for other pictures.
var _layer_lens := PackedFloat32Array()

func _lens_values() -> PackedFloat32Array:
	if geometry != Geometry.Geometry.FISHEYE: return PackedFloat32Array()
	var span := VideoLayer.fisheye_span(float(fisheye_fov))
	return PackedFloat32Array([0.0 if not stereo_sbs else (2.0 if top_bottom else 1.0), 1.0 if stereo_sbs and stereo_half else 0.0,
		float(fisheye_fov), span.x, span.y, _lens_density()])

## No layer has a lens's shape, but Alpha's layer copy draws every frame anyway and can unroll it as the
## remap does; the film then keeps its own rate, whatever the matting model's (in the eye buffers each frame
## waits for its mask: 19 of 60 frames on Quest 3, 2026-12-28). Alpha off again, the open session stays.
## It needs the mask layer: PICO Space Pro, whose compositor does not blend by one, keeps drawing its own cut-out
## picture (VideoPipCompositor.alpha_picture), older PICO headsets the eye buffers.
func _lens_layer() -> bool:
	return geometry == Geometry.Geometry.FISHEYE and (_layer_alpha() if alpha_requested else _layer_session and _layer_alpha_host) \
		and video_layer != null and video_layer.supports_surface(self, Geometry.Geometry.HALF_EQUIRECT) \
		and PlatformMethods.supports(platform, "set_mpv_layer_lens")

## The film on show is unrolled on the layer surface.
func lens_on_layer() -> bool: return _layer_session and geometry == Geometry.Geometry.FISHEYE and not _layer_lens.is_empty()

func _sync_layer_lens(opening := false) -> void:
	if not PlatformMethods.supports(platform, "set_mpv_layer_lens"): return
	var wanted := _lens_values() if _layer_session or _layer_requested else PackedFloat32Array()
	if wanted == _layer_lens and not opening: return
	_layer_lens = wanted
	platform.set_mpv_layer_lens(wanted)
	# A paused picture is drawn again by decoding it again.
	if not opening and not requested_play and media.state in ["paused", "ended"]: seek_absolute(control.display_position_ms(), SeekPolicy.EXACT)

## The source's six-block mask cuts the picture out (see _apply_packed).
func _packed_mask_shown() -> bool:
	return packed_mask_on() and packed_mask_available() and not media.last_pair.is_empty() \
		and Geometry.packed_frame_compatible(media.format, stereo_sbs)

func _fisheye_picture_wanted() -> bool:
	var ticket := _binding.ticket
	if not _fisheye_layer_config() or ticket.is_empty() or _binding.layer or _binding.warped: return false
	if int(ticket.get("session_id", 0)) != media.session_id or media.state == "failed" or int(ticket.get("rotation_degrees", 0)) != 0: return false
	return _binding.color_texture().is_valid()

## Picture quality mode on the remapped fisheye picture: the remap sharpens around where the head looks
## and grades in its one draw; denoising or super resolution add enhance_layer_texture's passes after it.
## Those draws keep no alpha, so a film's own mask goes without the mode, saved as on or not: the mode kept
## such a film in the slower eye buffers and did nothing for it there.
func _fisheye_quality() -> bool:
	return not packed_mask_on() and _frame_quality() and PlatformMethods.supports(platform, "enhance_layer_fisheye")
var _fisheye_quality_drawn := false
var _fisheye_look := []
const FISHEYE_WINDOW_DEGREES := 40.0 # the layer copy's starting window; this draw has no cost governor

## The sharpening window in one eye's remapped picture ([span] radians across and high): centre and half
## size, or no size for the whole picture when the head's direction is not known.
func _fisheye_window(span: Vector2) -> Array:
	if view_camera == null: return [0.5, 0.5, 0.0, 0.0]
	var head := panel.global_transform.affine_inverse() * view_camera.global_transform
	var from := head.origin
	var along := -head.basis.z.normalized()
	var toward := from.dot(along)
	var inside := toward * toward - from.length_squared() + SPHERE_RADIUS * SPHERE_RADIUS
	if inside < 0.0: return [0.5, 0.5, 0.0, 0.0]
	var hit := from + along * (sqrt(inside) - toward)
	var reach := deg_to_rad(FISHEYE_WINDOW_DEGREES)
	var at := Vector2(0.5 + atan2(hit.x, -hit.z) / span.x, 0.5 - asin(clampf(hit.y / SPHERE_RADIUS, -1.0, 1.0)) / span.y)
	at = _source_focus(at).snapped(Vector2(0.002, 0.002))
	return [at.x, at.y, reach / span.x, reach / span.y]

## Sharpen the source region seen through the mirrored layer.
func _source_focus(at: Vector2) -> Vector2:
	var mirror := active_mirror()
	return Vector2(1.0 - at.x if mirror.x else at.x, 1.0 - at.y if mirror.y else at.y)

func _show_fisheye_picture(origin: XROrigin3D, extras: Array) -> bool:
	var ticket := _binding.ticket
	var size := Vector2i(int(ticket.width), int(ticket.height))
	var equirect := geometry != Geometry.Geometry.FISHEYE # a VR180 film with its own mask
	var span := Vector2(PI, PI) if equirect else VideoLayer.fisheye_span(float(fisheye_fov))
	var remapped := fisheye_picture_size(size, span, stereo_sbs, top_bottom, _lens_density())
	var quality := _fisheye_quality()
	var values := _picture_values() if quality else PackedFloat32Array()
	# Super resolution treats the remapped picture as a VR180 one, which it is once drawn.
	var picture := upscale_size(remapped, 1, 2 if stereo_sbs and not top_bottom else 1, 2 if stereo_sbs and top_bottom else 1,
		int(values[13])) if quality and values[13] > 0.5 else remapped
	var staged := quality and (picture != remapped or values[18] > 0.0)
	var window := _fisheye_window(span) if quality and not staged and values[0] > 0.0 else [0.5, 0.5, 0.0, 0.0]
	# While playing each frame's draw takes the head's direction of the moment; a paused picture is drawn
	# again when the head has turned, as it is when the settings change.
	var look := [quality, picture, values, window if not requested_play else []]
	var token := int(ticket.get("slot_token", 0))
	var scale: Array = ticket.get("color_uv_scale", [1.0, 1.0])
	var layout := 0 if not stereo_sbs else (2 if top_bottom else 1)
	var params := PackedFloat32Array([layout, 2.0 if equirect else (1.0 if stereo_sbs and stereo_half else 0.0), float(fisheye_fov),
		span.x, span.y, size.x, size.y, float(scale[0]), float(scale[1])])
	var cut_out := _packed_mask_shown() and not quality
	if cut_out:
		var mask := Geometry.packed_dimensions(size.x, size.y)
		params.append_array(PackedFloat32Array([1.0, mask.x, mask.y, alpha_edge.x, alpha_edge.y]))
	if token != _picture_token or params != _fisheye_parameters or _fisheye_generation != video_layer.generation \
		or Vector2i(video_layer.picture_size) != picture or look != _fisheye_look:
		if not platform.create_layer_image(VideoLayer.PICTURE_SLOT, picture.x, picture.y, 1, false):
			return _fisheye_fail("create", picture)
		if Vector2i(video_layer.picture_size) != picture:
			video_layer.invalidate() # a new swapchain for this size
			video_layer.picture_size = Vector2(picture)
		if platform.acquire_layer_image(VideoLayer.PICTURE_SLOT) <= 0: return false
		var external := str(ticket.get("color_target", "")) == "external"
		var source := RenderingServer.texture_get_native_handle(_binding.color_texture())
		var drawn: bool = platform.enhance_layer_fisheye(VideoLayer.PICTURE_SLOT, source, external, params,
			PackedFloat32Array([1.0 if staged else 0.0, remapped.x, remapped.y, values[0], window[0], window[1], window[2], window[3], values[1]])
				+ values.slice(2, 13) + PackedFloat32Array([values[17], values[18]]) + values.slice(MONO_AT, MONO_AT + MONO_FLOATS)) if quality \
			else platform.remap_layer_fisheye(VideoLayer.PICTURE_SLOT, source, external, params)
		if not platform.release_layer_image(VideoLayer.PICTURE_SLOT, false) or not drawn: return _fisheye_fail("remap", picture)
		_picture_token = token
		_fisheye_look = look; _fisheye_quality_drawn = quality
		_frame_picture_size = picture; _picture_upscaled = picture != remapped
		_fisheye_parameters = params; _fisheye_generation = video_layer.generation
		if _fisheye_session != media.session_id:
			_fisheye_session = media.session_id
			DiagnosticLog.record("fisheye_picture", {"source": [size.x, size.y], "picture": [picture.x, picture.y], "fov": 0 if equirect else fisheye_fov, "external": external, "mask": cut_out})
	# Until this session's first remap is on the layer, the eye buffers show the lens.
	if _fisheye_session != media.session_id: return false
	_check_fisheye_load()
	return video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(picture), -1, Vector2.ZERO, Vector4(0, 0, 1, 1),
		VideoLayer.SOURCE_ALPHA if cut_out else VideoLayer.OPAQUE, extras)

## Remapped picture size: each view [span] radians at [density] pixels per degree, never denser than
## the source's own view, laid out as the source (side by side, above each other, or mono).
static func fisheye_picture_size(source: Vector2i, span: Vector2, sbs: bool, top_bottom: bool, density: float) -> Vector2i:
	return VideoLayer.fisheye_picture_size(source, span, sbs, top_bottom, density)

## Once a second while a file plays: [rate] is the panel's rate now, [menu] whether a menu is up.
func check_refresh_load(rate: float, menu: bool, now: int = Time.get_ticks_msec(), fps: float = Engine.get_frames_per_second()) -> void:
	if now - _refresh_checked_ms < 1000: return
	_refresh_checked_ms = now
	var key := local_uri + ("|quality" if picture_quality else "")
	if refresh_overloaded:
		if key != _refresh_overloaded_key: refresh_overloaded = false
		return
	if not requested_play or media.state != "playing" or not XrDisplay.refresh_slow(fps, rate):
		_refresh_slow_seconds = 0; _refresh_slow_menu = false; return
	_refresh_slow_seconds += 1
	_refresh_slow_menu = _refresh_slow_menu or menu
	if _refresh_slow_seconds >= (XrDisplay.REFRESH_SLOW_MENU_SECONDS if _refresh_slow_menu else XrDisplay.REFRESH_SLOW_SECONDS):
		refresh_overloaded = true; _refresh_overloaded_key = key; _refresh_slow_seconds = 0; _refresh_slow_menu = false
		DiagnosticLog.record("refresh_overloaded", {"refresh": rate, "fps": fps, "menu": menu, "picture": picture_diagnostic()})

func _check_fisheye_load() -> void:
	var now := Time.get_ticks_msec()
	if fisheye_overloaded or now - _fisheye_checked_ms < 1000: return
	_fisheye_checked_ms = now
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var rate := xr.display_refresh_rate if xr and xr.is_initialized() else 0.0
	if rate <= 90.5 or not requested_play: _fisheye_slow_seconds = 0; return
	_fisheye_slow_seconds = _fisheye_slow_seconds + 1 if Engine.get_frames_per_second() < rate * FISHEYE_SLOW_RATIO else 0
	if _fisheye_slow_seconds >= FISHEYE_SLOW_SECONDS:
		fisheye_overloaded = true; _fisheye_overloaded_uri = local_uri
		DiagnosticLog.record("fisheye_overloaded", {"refresh": rate, "fps": Engine.get_frames_per_second()})

## Once a second while super resolution enlarges a playing picture: see UPSCALE_SLOW_RATIO. [rate] is the
## panel's refresh rate, [fps] the frames the app drew in the last second.
func check_upscale_load(now: int = Time.get_ticks_msec(), rate: float = -1.0, fps: float = Engine.get_frames_per_second()) -> void:
	if picture_upscale_locked or upscale_overloaded or now - _upscale_checked_ms < 1000: return
	_upscale_checked_ms = now
	if rate < 0.0:
		var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
		rate = xr.display_refresh_rate if xr and xr.is_initialized() else 0.0
	# Anime4K enlarges in its place and stops itself for its own load.
	var enlarging := picture_quality and picture_upscale > Upscale.OFF and not _anime4k_running() and bool(shown_picture().upscaled)
	if rate <= 0.0 or not enlarging or not requested_play or media.state != "playing" or fps >= rate * UPSCALE_SLOW_RATIO:
		_upscale_slow_seconds = 0; return
	_upscale_slow_seconds += 1
	if _upscale_slow_seconds < UPSCALE_SLOW_SECONDS: return
	upscale_overloaded = true; _upscale_overloaded_uri = local_uri; _upscale_slow_seconds = 0
	Log.record("upscale_overloaded", {"refresh": rate, "fps": fps, "picture": picture_diagnostic(), "shown": shown_picture().size,
		"source": [int(media.format.get("width", 0)), int(media.format.get("height", 0))],
		"fps_source": str(media.playback.get("details", {}).get("container_fps", ""))})
	changed.emit()

## Choosing a super resolution level again after it stopped for the load tries once more.
func retry_upscale() -> void:
	if not upscale_overloaded: return
	upscale_overloaded = false; _upscale_slow_seconds = 0
	Log.record("upscale_retried", {"session_id": media.session_id})

## Why super resolution does not run on the picture now, for the menu: "" or "load" (stopped for the load).
func picture_upscale_blocker() -> String:
	return "load" if upscale_overloaded else ""

## Super resolution is chosen for the picture on show and the load stopped it: the notice over the film.
func upscale_stopped() -> bool:
	return upscale_overloaded and picture_quality and picture_upscale > Upscale.OFF and picture_quality_available() and not _anime4k_running()

func _fisheye_fail(stage: String, size: Vector2i) -> bool:
	_fisheye_failed = true
	DiagnosticLog.record("fisheye_picture_failed", {"stage": stage, "size": [size.x, size.y]})
	return false

## ChromaKey on the OpenXR picture composition layer (VideoLayer.PICTURE_SLOT + SOURCE_ALPHA):
## keys green/blue screens once per decoded frame across Flat, Curved, 180, 360 and Fisheye.
## Automatically falls back to the isolated eye-buffer material over 3D scenery, with PiP, or on failure.
func _chroma_layer_config() -> bool:
	if not chroma.wanted() or _chroma_failed or alpha_over_scenery: return false
	if not pip.video_windows().is_empty(): return false
	if not layer_enabled or video_layer == null or not video_layer.available(): return false
	var layer_geometry := Geometry.Geometry.HALF_EQUIRECT if geometry == Geometry.Geometry.FISHEYE else geometry
	if not video_layer.supports_surface(self, layer_geometry): return false
	if active_mirror() != Vector2i.ZERO or not is_zero_approx(screen_rotation) or int(media.format.get("source_rotation_degrees", 0)) != 0: return false
	return PlatformMethods.supports(platform, "draw_layer_chroma")

func _chroma_picture_wanted() -> bool:
	var ticket := _binding.ticket
	if not _chroma_layer_config() or ticket.is_empty() or _binding.layer or _binding.warped: return false
	if not chroma.accepts_frame(local_uri, int(ticket.get("session_id", 0))) or int(ticket.get("session_id", 0)) != media.session_id: return false
	if media.state == "failed" or int(ticket.get("rotation_degrees", 0)) != 0: return false
	return _binding.color_texture().is_valid()

func _chroma_picture_size(source: Vector2i, span: Vector2) -> Vector2i:
	var target := fisheye_picture_size(source, span, stereo_sbs, top_bottom,
		_lens_density()) if geometry == Geometry.Geometry.FISHEYE else source
	var limit: Vector2i = video_layer.runtime_image_size if video_layer else Vector2i.ZERO
	return _chroma_fit(_chroma_fit(target, limit), _chroma_picture_cap)

## The largest even size of target's shape inside limit; target itself when it fits or limit is unset.
static func _chroma_fit(target: Vector2i, limit: Vector2i) -> Vector2i:
	if limit.x <= 0 or limit.y <= 0 or (target.x <= limit.x and target.y <= limit.y): return target
	var scale := minf(float(limit.x) / float(target.x), float(limit.y) / float(target.y))
	return Vector2i(maxi(16, int(floorf(target.x * scale)) & ~1), maxi(16, int(floorf(target.y * scale)) & ~1))

func _show_chroma_picture(origin: XROrigin3D, extras: Array) -> bool:
	var ticket := _binding.ticket
	var source := Vector2i(int(ticket.width), int(ticket.height))
	if source.x <= 0 or source.y <= 0: return false
	var fisheye := geometry == Geometry.Geometry.FISHEYE
	var span := VideoLayer.fisheye_span(float(fisheye_fov)) if fisheye else Vector2.ZERO
	var picture := _chroma_picture_size(source, span)
	var layout := 0 if not stereo_sbs else (2 if top_bottom else 1)
	var scale: Array = ticket.get("color_uv_scale", [1.0, 1.0])
	var params := chroma.layer_params(fisheye, layout, stereo_sbs and stereo_half, float(fisheye_fov), span, source, Vector2(float(scale[0]), float(scale[1])))
	var grade := _look_grade(_picture_values())
	var token := int(ticket.get("slot_token", 0))
	var stamp := [params, grade, picture, video_layer.generation]
	if token != _picture_token or stamp != _chroma_stamp or Vector2i(video_layer.picture_size) != picture:
		if not platform.create_layer_image(VideoLayer.PICTURE_SLOT, picture.x, picture.y, 1, false):
			# A runtime that does not report its image limit refused this size: take 4096 as the limit for
			# the rest of the session, so later refreshes ask for the size that worked instead of
			# destroying it to retry the refused one.
			var down := _chroma_fit(picture, CHROMA_FALLBACK_SIZE)
			if down == picture or not platform.create_layer_image(VideoLayer.PICTURE_SLOT, down.x, down.y, 1, false):
				return _chroma_fail("create", down)
			_chroma_picture_cap = CHROMA_FALLBACK_SIZE
			picture = down
			stamp[2] = picture
			# The refused create already destroyed the slot's swapchain and dropped its layers natively,
			# even when the new one has the size last sent: send the layer again.
			video_layer.invalidate()
		if Vector2i(video_layer.picture_size) != picture:
			video_layer.invalidate()
			video_layer.picture_size = Vector2(picture)
		if platform.acquire_layer_image(VideoLayer.PICTURE_SLOT) <= 0: return false
		var external := str(ticket.get("color_target", "")) == "external"
		var handle := RenderingServer.texture_get_native_handle(_binding.color_texture())
		var drawn: bool = platform.draw_layer_chroma(VideoLayer.PICTURE_SLOT, handle, external, params, grade)
		if not platform.release_layer_image(VideoLayer.PICTURE_SLOT, false) or not drawn:
			return _chroma_fail("draw", picture)
		_picture_token = token
		_chroma_stamp = stamp
		_frame_picture_size = picture
		_picture_upscaled = false
		if _chroma_session != media.session_id:
			_chroma_session = media.session_id
			DiagnosticLog.record("chroma_picture", {"source": [source.x, source.y], "picture": [picture.x, picture.y], "geometry": geometry, "external": external})
	if _chroma_session != media.session_id: return false
	var shown := video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(picture), -1, Vector2.ZERO, Vector4(0, 0, 1, 1),
		VideoLayer.SOURCE_ALPHA, extras)
	if shown:
		var was_active := chroma.is_active()
		chroma.active = true
		if not was_active: changed.emit()
	return shown

func _chroma_fail(stage: String, size: Vector2i) -> bool:
	_chroma_failed = true
	DiagnosticLog.record("chroma_picture_failed", {"stage": stage, "size": [size.x, size.y]})
	return false

## A feather mask over the camera feed requires the same destination alpha
## blending as AI passthrough. Some runtimes advertise it but fail to preserve
## the mask. Follow the platform policy there and fade the movie itself.
func _feather_needs_eye_buffer() -> bool:
	return _soft_edge_needs_eye_buffer() or _rounded_quality_needs_eye_buffer()

func _soft_edge_needs_eye_buffer() -> bool:
	return _screen_edge.w > 0.0 and not (_layer_alpha_allowed and video_layer != null and video_layer.alpha_blend) and _edge_over_camera()

## Hard rounded corners keep the mask layer, which holds under the decoder's own pictures. Space Pro's
## December system loses it once picture quality draws them (the layer copy): the room then shows through
## the whole film (2027-01-02, seen on the headset). Only that pair leaves the layer, and only there.
func _rounded_quality_needs_eye_buffer() -> bool:
	return _alpha_picture_allowed and _screen_edge.z > 0.0 and _edge_over_camera() and _eye_quality_possible() and _quality_wanted()

func _edge_over_camera() -> bool:
	return _screen_over_passthrough and geometry == Geometry.Geometry.FLAT \
		and not alpha_wanted() and not chroma.wanted() and (passthrough_window == null or not passthrough_window.on())

func _layer_presentation() -> bool:
	if _stream_mesh_active(): return false
	# A recording owns its decoder session. Defer sampled edges until it ends.
	var recording := _layer_session and not captures.recording.is_empty()
	if not recording and (_feather_needs_eye_buffer() or LayerRoute.eye_buffer): return false
	var pip_ready := pip.video_windows().is_empty() or pip.compositor.direct_compatible() or recording
	return pip_ready and layer_enabled and video_layer != null and (not alpha_requested or _layer_alpha()) and not depth_requested and not packed_file and not chroma.wanted() \
		and video_layer.capacity() >= (2 if stereo_sbs else 1) + 1 \
		and (local_uri.is_empty() or local_uri != _layer_blocked_uri) \
		and (_quality_wanted() or video_layer.grades(color_grade)) and (video_layer.supports_surface(self) or _lens_layer()) \
		and (int(media.format.get("source_rotation_degrees", 0)) == 0 or _layer_turns())

## _layer_presentation() term by term, for the exported log when a layer session falls back.
func _layer_presentation_terms() -> Dictionary:
	return {"route": LayerRoute.eye_buffer, "stream_mesh": _stream_mesh_active(), "pip_windows": pip.video_windows().size(),
		"pip_direct": pip.compositor.direct_compatible(), "layer_enabled": layer_enabled, "feather_eye_buffer": _feather_needs_eye_buffer(),
		"alpha": alpha_requested, "layer_alpha": alpha_requested and _layer_alpha(), "depth": depth_requested,
		"packed": packed_file, "chroma": chroma.wanted(), "capacity": video_layer.capacity() if video_layer else -1, "stereo": stereo_sbs,
		"blocked_uri": not local_uri.is_empty() and local_uri == _layer_blocked_uri,
		"grades": video_layer != null and video_layer.grades(color_grade), "quality": _quality_wanted(),
		"surface": video_layer != null and (video_layer.supports_surface(self) or _lens_layer()),
		"rotation": int(media.format.get("source_rotation_degrees", 0)), "turns": _layer_turns()}

## The settings a failed return to the layer was tried with. Another return waits until one changes:
## a seek alone must not retry it.
var _layer_return_attempt := ""
var _layer_return_refused := ""
func _layer_return_key() -> String:
	return str([local_uri, color_grade.snapshot(), alpha_requested, depth_requested, stereo_sbs, top_bottom,
		geometry, eac_active(), screen_curve, screen_rotation, active_mirror(), packed_file, chroma.wanted(), layer_enabled, pip.video_windows().size(), hdr_to_sdr_mode(),
		picture_quality, _feather_needs_eye_buffer()])

## Alpha may stay on the layer: allowed by the platform, and the runtime blends layers by the mask
## (XR_FB_composition_layer_alpha_blend). Without that blend the video layer would show uncut, so
## Alpha uses the eye buffers instead.
func _layer_alpha() -> bool:
	return not insta360_recording() and not alpha_over_scenery and not portrait_requested() and _layer_alpha_allowed and video_layer != null and video_layer.alpha_blend

## An Insta360 recording: the backend draws its panorama where the layer copy would do the picture
## settings' work, so the mode and Alpha's mask on the layer are not available to it.
func insta360_recording() -> bool:
	return _insta360_named or bool(media.format.get("insv", false))

func set_insta360_steady(enabled: bool) -> void:
	if insta360_steady == enabled: return
	insta360_steady = enabled
	if not bool(media.format.get("insv_steady", false)) or not PlatformMethods.supports(platform, "set_mpv_insv_steady"): return
	platform.set_mpv_insv_steady(enabled)
	# A paused picture is drawn again by decoding it again.
	if not requested_play and media.state in ["paused", "ended"]: seek_absolute(control.display_position_ms(), SeekPolicy.EXACT)
	changed.emit()

## Short code for the FPS overlay: why playback is in the eye buffers ("" when on the layer).
func layer_block_reason() -> String:
	if video_layer_shown: return ""
	if portrait_requested(): return "portrait"
	if (alpha_requested or chroma.wanted() or packed_mask_on()) and alpha_over_scenery: return "background"
	if not pip.video_windows().is_empty(): return "pip"
	if LayerRoute.eye_buffer: return "setting"
	if video_layer == null or not video_layer.available(): return "xr"
	if chroma.wanted(): return "chroma"
	if _feather_needs_eye_buffer(): return "feather" if _soft_edge_needs_eye_buffer() else "round"
	# Alpha itself blocks the layer only where it may not use it; otherwise name the real blocker.
	if alpha_requested and not _layer_alpha_allowed: return "alpha"
	if alpha_requested and not video_layer.alpha_blend: return "blend" # runtime without XR_FB_composition_layer_alpha_blend
	if depth_requested: return "3d"
	if packed_file: return "packed"
	if not local_uri.is_empty() and local_uri == _layer_blocked_uri:
		return "hdr" if local_uri == _hdr_blocked_uri else "decoder"
	if not _quality_wanted() and not video_layer.grades(color_grade): return "color"
	if not (video_layer.supports_surface(self) or _lens_layer()): return "shape"
	return "wait"

## The shape and the cut-out for the exported log's playback windows: what the shown path was chosen for.
func view_diagnostic() -> String:
	var shape: String = ["flat", "180", "fisheye%d" % fisheye_fov, "360"][geometry]
	var eyes := "" if not stereo_sbs else (" tb" if top_bottom else " lr") + ("-half" if stereo_half else "")
	return shape + eyes + (" own_mask" if packed_mask_on() else " ai" if alpha_requested else " chroma" if chroma.wanted() else "")

## RGBA frames already have their file orientation baked by MPV. Keep manual rotation as an
## extra adjustment. A flat, uncurved, mono screen shows a rotated source on the decoder surface by
## turning its quad; other shapes never reopen this file on the unnormalized surface.
func _accept_source_rotation(rotation: int) -> void:
	if rotation == 0 or _layer_turns(): return
	_layer_blocked_uri = local_uri
	_layer_return_uri = ""

## The compositor can turn only a quad: a rotated source keeps the layer on flat, uncurved, mono screens.
func _layer_turns() -> bool:
	return geometry == Geometry.Geometry.FLAT and screen_curve <= 0.0 and not stereo_sbs

func _stream_mesh_active() -> bool:
	return eac_active() or (_stream_mesh != null and geometry == int(_stream_projection.get("geometry", -1)))

func projection_mesh() -> ArrayMesh:
	if not eac_active(): return _stream_mesh if _stream_mesh_active() else null
	var key := Vector3i(int(media.format.get("width", 0)), int(media.format.get("height", 0)),
		0 if not stereo_sbs else (2 if top_bottom else 1))
	if not _eac_mesh or key != _eac_layout:
		_eac_layout = key
		_eac_mesh = StreamProjection.youtube_eac(Vector2i(key.x, key.y), stereo_sbs, top_bottom)
	return _eac_mesh

## The viewer's choice of layers or eye buffers (layer_route.gd). A video on the layer opens again in the
## eye buffers at its place (_update_layer); one opened there goes to the layer once that is wanted again.
func set_layer_route(choice: int) -> void:
	LayerRoute.apply(choice)
	_layer_return_attempt = ""; _layer_return_refused = ""
	if not LayerRoute.eye_buffer and not _layer_session and not local_uri.is_empty() and local_uri != _layer_blocked_uri:
		_layer_return_uri = local_uri
	changed.emit()

## Nothing is shown on the compositor's layers here: Qiyu's sharp display has none, or the viewer chose the eye buffers.
static func _without_layers() -> bool: return QiyuController.sharp or LayerRoute.eye_buffer

func _layer_wanted() -> bool:
	if cast_token > 0: return false # Keep frames available for effects without reopening the LAN source.
	if video_layer: video_layer.update_session()
	return video_layer != null and video_layer.available() and _layer_presentation()

## Picture quality mode: plain layer playback goes through the plugin's layer copy, which sharpens the
## picture where the head looks and applies the whole colour grade, so gamma and saturation no longer
## take 8K off the compositor layer. The copy joins the decoder's path at open: switching reopens the file.
var picture_quality := false
## Sharpening of the mode as the slider shows it, 0 (none: the mode's other work stands on its own) to 2:
## 1 is all RCAS gives without overshoot, and above it the picture is plainly oversharpened. (It ran to 5
## at first; users found nothing worth having past 2 and the old default of 1 too strong.)
const SHARPNESS_DEFAULT := PictureMemory.SHARPNESS_DEFAULT
const SHARPNESS_MAX := PictureMemory.SHARPNESS_MAX
var picture_sharpness := SHARPNESS_DEFAULT:
	set(value):
		picture_sharpness = clampf(value, 0.0, SHARPNESS_MAX) if is_finite(value) else SHARPNESS_DEFAULT

## The layer copy's strength for a slider value. RCAS answers about as the 2.4th power of its amount
## (Quest 3 captures: detail +0.6%, +7%, +34% at 0.1, 0.5, 1), so the slider's lower part takes the
## root; above 1 the excess is passed on as it is and becomes overshoot.
static func sharpen_strength(slider: float) -> float:
	if slider <= 0.0: return 0.0
	return pow(slider, 1.0 / 2.4) if slider <= 1.0 else slider
## Super resolution within the mode: a low-resolution picture is enlarged (FSR 1 EASU before the
## sharpening). Each eye's picture grows to fit the box for its kind: flat video 4K (long side 3840, as
## many pixels as 3840 x 2160, so portrait and 4:3 pictures fit too), a VR180 eye 2880 x 2880 (6K side by
## side), a VR360 eye 5760 x 2880. The whole frame stays within the pixels of an 8K VR frame, which lets a
## 3840 x 3840 top-bottom 360 picture (a common older format) reach 5760 x 5760. LayerCopy.enlargedSize
## is the same rule on the frames themselves. Its level: off, moderate (twice the size at most, where EASU
## is at its best and the load stays lower) or maximum (all the way to the box).
enum Upscale { OFF, MODERATE, MAXIMUM }
## Keep it through dropped frames (check_upscale_load): one switch for every video, in the app's settings and
## not with a film's look (user request, 2026-12-28).
const UPSCALE_LOCK_KEY := "upscale_locked"
signal upscale_lock_changed(locked: bool)
var _upscale_lock_chosen := false # saved already: an old film's own lock no longer decides
var picture_upscale_locked := false:
	set(value):
		if picture_upscale_locked == value: return
		picture_upscale_locked = value
		_upscale_slow_seconds = 0
		_upscale_checked_ms = Time.get_ticks_msec()
		if value: retry_upscale()

func set_upscale_lock(enabled: bool) -> void:
	_upscale_lock_chosen = true
	picture_upscale_locked = enabled
	Log.record("upscale_lock", {"locked": enabled})
	upscale_lock_changed.emit(enabled)

var picture_upscale := Upscale.OFF:
	set(value):
		picture_upscale = clampi(int(value), Upscale.OFF, Upscale.MAXIMUM)
## Denoising before any enlargement or sharpening, against compression noise that both would bring out
## (old and low-bitrate video): off, or three strengths. Each is the distance between the samples in
## source pixels and the colour tolerance, tuned on a 352 x 240 MPEG-2 DVD. Samples two pixels apart left a
## fine crosshatch in flat colour (Quest 3 captures), so the strongest level widens the tolerance instead.
const DENOISE := [Vector2.ZERO, Vector2(1.0, 0.0012), Vector2(1.5, 0.004), Vector2(1.5, 0.012)]
var picture_denoise := 0:
	set(value):
		picture_denoise = clampi(int(value), 0, DENOISE.size() - 1)
## The layer copy and picture layer interpolate up to 60 pictures a second by default.
## With the limit off they can draw one for every display refresh.
## For sources up to 4K and 33 frames a second on the decoder's surface, where the runtime reports its
## refreshes (the copy paces its draws by them).
var picture_interpolation := false
var picture_interpolation_limit := true
## The saved switch is independent of the current zoom and other effects.
var picture_perspective := false
const INTERPOLATION_MAX_FPS := 33.0
const INTERPOLATION_MAX_PIXELS := 4096 * 2304
## 2D->3D draws both eyes' pictures every refresh: up to the pair edge stretching makes of a 4K film.
const INTERPOLATION_MAX_EYE_PIXELS := 2560 * 1440
## Anime4K (bloc97, MIT), the plugins tab: one of its official v4 modes runs over the whole picture in
## place of denoising and super resolution (native/xr-layer/anime4k.cpp): A restores then enlarges, B the
## same with a softer restore, C enlarges and denoises in one. Tiers S to VL trade load for quality. It
## takes one SDR picture at a time, the layer copy's decoder frames or a software decoder's frames on the
## picture layer: not 2D->3D's pairs, a lens or 3D picture, or Alpha.
## On or off, and the mode it runs in when on: kept apart, so switching it off and on keeps the mode.
enum Anime4k { OFF, A, B, C }
var picture_anime4k := false
var picture_anime4k_mode := Anime4k.A:
	set(value):
		picture_anime4k_mode = clampi(int(value), Anime4k.A, Anime4k.C)
const ANIME4K_TIER_DEFAULT := PictureMemory.ANIME4K_TIER_DEFAULT
var picture_anime4k_tier := ANIME4K_TIER_DEFAULT:
	set(value):
		picture_anime4k_tier = clampi(int(value), 0, ANIME4K_RESTORE_MS.size() - 1)
## Monochrome film (the plugins tab): the grade's last step turns the picture black and white with a
## film's look (native/xr-layer/picture_glsl.h). It runs wherever the mode grades, 2D->3D's pairs included,
## and costs a few arithmetic steps a pixel: nothing gates it but the mode itself.
var picture_mono := false
var picture_mono_style := 0:
	set(value):
		picture_mono_style = clampi(int(value), 0, MONO_STYLES.size() - 1)
var picture_mono_grain := PictureMemory.MONO_GRAIN_DEFAULT:
	set(value):
		picture_mono_grain = clampi(int(value), 0, MONO_GRAIN.size() - 1)
## Per style: the film's weights of red, green and blue, the chroma lift, the S curve's power and its
## pivot, the black point and paper white. Standard: Kodak Tri-X's weights (SweetFX Monochrome.fx,
## CeeJay.dk, MIT), a moderate S. Noir: an orange filter's weights (darker blue skies, lighter skin), a
## strong S around mid grey, deeper blacks. Soft: Ilford Pan F's weights, a flatter curve, dimmer highlights. The pivot
## sits a little below mid grey: lower buried the shadows of dark scenes, higher washed out bright ones.
const MONO_STYLES := [[0.25, 0.35, 0.40, 0.12, 1.2, 0.45, 0.0, 1.0], [0.42, 0.44, 0.14, 0.08, 1.45, 0.5, 0.03, 0.98],
	[0.33, 0.36, 0.31, 0.15, 0.9, 0.45, 0.0, 0.94]]
## Per grain level (off, low, medium, high): its amount and its cell in output pixels.
const MONO_GRAIN := [Vector2(0.0, 1.0), Vector2(0.045, 1.0), Vector2(0.075, 1.5), Vector2(0.11, 2.2)]

func _mono_running() -> bool:
	return picture_quality and picture_mono and picture_quality_available()

## Monochrome film as the grade carries it after its 11 values (picture_glsl.h), or empty.
func _mono_values() -> PackedFloat32Array:
	if not _mono_running(): return PackedFloat32Array()
	var style: Array = MONO_STYLES[picture_mono_style]
	var grain: Vector2 = MONO_GRAIN[picture_mono_grain]
	# The pivot travels as the exponent that takes it to 0.5.
	return PackedFloat32Array([1.0] + style.slice(0, 5) + [log(0.5) / log(style[5])] + style.slice(6) + [grain.x, grain.y])

## Quest 3's GPU milliseconds per source megapixel of each network, by tier S, M, L, VL: restoring, and
## enlarging (its doubled output included). docs/ANIME4K_PLUGIN_BENCH_20261125_CN.md; VL from the DVD's.
const ANIME4K_RESTORE_MS := [1.23, 3.56, 5.6, 12.0]
const ANIME4K_UPSCALE_MS := [2.13, 4.48, 6.8, 14.0]
## A tier whose networks would take longer than this a frame is not offered: the copy stops Anime4K for
## a file whose frames stay past it (LayerCopy.ANIME4K_BUDGET_MS).
const ANIME4K_BUDGET_MS := 20.0
## An XR2 Gen1 class GPU (Quest 2, PICO Neo3: main.gd's low_end_gpu) takes about 2.1 to 2.8 times Quest 3's
## time (Quest 2 at 1080p: A S 19.8 ms against 9.3, C S 14.0), and its own rendering leaves less room:
## there C S at 14 ms kept 72 fps and A S at 19.8 ms fell to 53.
var anime4k_low_end := false
const ANIME4K_LOW_END_SCALE := 2.5
const ANIME4K_LOW_END_BUDGET_MS := 15.0
const ANIME4K_DOUBLE_UP_TO := 1920
const UPSCALE_FLAT_LONG := 3840.0
const UPSCALE_FLAT_PIXELS := 3840.0 * 2160.0
const UPSCALE_VR180_EYE := 2880.0
const UPSCALE_VR360_EYE := Vector2(5760.0, 2880.0)
const UPSCALE_FRAME_PIXELS := 8192.0 * 4096.0
const UPSCALE_MIN := 1.15 # less than this is not worth a second pass
## The output width cap sources open with (DisplayQuality.output_width; 0: none). The layer copy scales a
## wider video down to it and enlarges no further than it; the picture layer and the eye buffers have none.
var output_cap := 0

## The kind and the eyes come from the playback mode on show (projection and stereo layout), so a change
## of mode changes the size at once; while a new file is still being recognised nothing is enlarged.
## kind: 0 flat, 1 VR180, 2 VR360. The picture stops at max_width (0: none) rather than giving up there.
## Returns source when there is nothing to enlarge (LayerCopy.enlargedSize is the same rule).
static func upscale_size(source: Vector2i, kind: int, across: int, down: int, level: int = Upscale.MAXIMUM, max_width: int = 0) -> Vector2i:
	if level <= Upscale.OFF: return source
	if source.x <= 0 or source.y <= 0: return source
	var eye := Vector2(source) / Vector2(across, down)
	var scale := minf(UPSCALE_VR360_EYE.x / eye.x, UPSCALE_VR360_EYE.y / eye.y)
	if kind == 0: scale = minf(UPSCALE_FLAT_LONG / maxf(eye.x, eye.y), sqrt(UPSCALE_FLAT_PIXELS / (eye.x * eye.y)))
	elif kind == 1: scale = minf(UPSCALE_VR180_EYE / eye.x, UPSCALE_VR180_EYE / eye.y)
	scale = minf(scale, sqrt(UPSCALE_FRAME_PIXELS / (float(source.x) * source.y)))
	if level == Upscale.MODERATE: scale = minf(scale, 2.0)
	if max_width > 0: scale = minf(scale, float(max_width) / source.x)
	if scale < UPSCALE_MIN: return source
	return Vector2i(roundi(source.x * scale) & ~1, roundi(source.y * scale) & ~1)

func _upscale_kind() -> int:
	return 0 if geometry == Geometry.Geometry.FLAT else (2 if geometry == Geometry.Geometry.EQUIRECT_360 else 1)

## How many times Anime4K doubles a source (LayerCopy.anime4kDoublings is the same rule): again while its
## long side is at most 1920, twice at most, never past max_width (0: none). A DVD's 720 x 480 becomes
## 2880 x 1920, 1080p becomes 4K, and larger sources are only restored.
static func anime4k_doublings(source: Vector2i, max_width: int = 0) -> int:
	var longest := maxi(source.x, source.y)
	var doublings := 0
	while doublings < 2 and (longest << doublings) <= ANIME4K_DOUBLE_UP_TO \
		and (max_width <= 0 or (source.x << (doublings + 1)) <= max_width):
		doublings += 1
	return doublings

## Estimated GPU milliseconds of a frame's networks: the restore (A, B) at the source's size, the first
## enlargement by the tier, a second one by the tier below at four times the pixels.
static func anime4k_cost(source: Vector2i, mode: int, tier: int, doublings: int) -> float:
	var megapixels := source.x * source.y / 1e6
	var ms := 0.0
	if mode == Anime4k.A or mode == Anime4k.B: ms += ANIME4K_RESTORE_MS[tier] * megapixels
	if doublings >= 1: ms += ANIME4K_UPSCALE_MS[tier] * megapixels
	if doublings >= 2: ms += ANIME4K_UPSCALE_MS[1 if tier >= 2 else 0] * megapixels * 4.0
	return ms

## This headset's frame budget for the networks: the copy stops Anime4K past it, and tiers estimated past it
## are not offered.
func anime4k_budget_ms() -> float:
	return ANIME4K_LOW_END_BUDGET_MS if anime4k_low_end else ANIME4K_BUDGET_MS

## For the menu: whether each tier (S, M, L, VL) fits this video under the mode chosen, on this headset.
## Unknown sizes count as fitting.
func anime4k_tiers() -> Array:
	var source: Vector2i = picture_upscale_sizes().source
	var doublings := anime4k_doublings(source, _copy_width_cap())
	var scale := ANIME4K_LOW_END_SCALE if anime4k_low_end else 1.0
	var fits := []
	for tier in ANIME4K_RESTORE_MS.size():
		fits.append(source.x <= 0 or anime4k_cost(source, picture_anime4k_mode, tier, doublings) * scale <= anime4k_budget_ms())
	return fits

## Why Anime4K cannot run on this video, for the menu: "" when it can, else the way it is shown ("mode":
## 2D->3D, Alpha, a lens or 3D picture, the eye buffers), "sharp" (Qiyu's sharp display has no layers), "compatible" (the viewer chose the eye buffers), "hdr", "c_size" (mode C enlarges, and this
## video is too large to), "tier" (the tier chosen is too heavy for its size), "load" (the copy stopped it:
## its frames took too long), "unsupported" (this GPU refused the networks).
func picture_anime4k_blocker() -> String:
	if QiyuController.sharp: return "sharp"
	if LayerRoute.eye_buffer: return "compatible"
	if depth_requested or alpha_requested or geometry == Geometry.Geometry.FISHEYE or stereo_sbs or packed_file or chroma.wanted(): return "mode"
	var copy: Variant = media.playback.get("layer_copy")
	if _layer_session:
		if copy is Dictionary:
			if copy.get("anime4k_refused", false): return "unsupported"
			if copy.get("anime4k_hdr", false): return "hdr"
			if copy.get("anime4k_overloaded", false): return "load"
	elif _frame_picture:
		if not PlatformMethods.supports(platform, "enhance_layer_texture_plugin"): return "mode"
		if picture_anime4k and PlatformMethods.supports(platform, "anime4k_picture_refused") and platform.anime4k_picture_refused():
			return "unsupported"
	elif not _binding.ticket.is_empty(): return "mode"
	var source: Vector2i = picture_upscale_sizes().source
	if picture_anime4k_mode == Anime4k.C and source.x > 0 and anime4k_doublings(source, _copy_width_cap()) == 0: return "c_size"
	if not anime4k_tiers()[picture_anime4k_tier]: return "tier"
	return ""

## Anime4K runs on the picture on show: chosen, and nothing above keeps it off.
func _anime4k_running() -> bool:
	return picture_quality and picture_anime4k and picture_quality_available() and picture_anime4k_blocker().is_empty()

## What the picture layer's draw takes for a software-decoded frame of [source]: mode, tier and doublings,
## or empty where Anime4K does not run.
func _anime4k_values(source: Vector2i) -> PackedFloat32Array:
	if not _anime4k_running(): return PackedFloat32Array()
	var doublings := anime4k_doublings(source)
	if picture_anime4k_mode == Anime4k.C and doublings == 0: return PackedFloat32Array()
	return PackedFloat32Array([picture_anime4k_mode, picture_anime4k_tier, doublings])

## For the menu: the source's size, the sizes each level of super resolution shows it at (the source's
## own when there is nothing to enlarge) and whether it is a VR picture. Zero sizes: not known yet.
func picture_upscale_sizes() -> Dictionary:
	var source := Vector2i(int(media.format.get("width", 0)), int(media.format.get("height", 0)))
	# 2D->3D enlarges each eye of the bridge's pair, which may be smaller than the source (4K: 2560 wide).
	if _binding.warped: source = Vector2i(Binding.warp_size(_binding.ticket).x / 2, Binding.warp_size(_binding.ticket).y)
	var across := 2 if stereo_sbs and not top_bottom else 1
	var down := 2 if stereo_sbs and top_bottom else 1
	var cap := _copy_width_cap()
	return {"source": source, "moderate": upscale_size(source, _upscale_kind(), across, down, Upscale.MODERATE, cap),
		"maximum": upscale_size(source, _upscale_kind(), across, down, Upscale.MAXIMUM, cap), "vr": geometry != Geometry.Geometry.FLAT}

## The cap the layer copy draws this playback within; the picture layer and the eye buffers have none.
func _copy_width_cap() -> int:
	return output_cap if (_layer_session or _layer_requested) and not _frame_picture and not _fisheye_picture else 0

## For the info page: the size the picture is shown at, and whether super resolution enlarged it or the
## output cap made it smaller than the source. A zero size while nothing is shown yet. for_3d: the size is
## one eye of 2D->3D's stereo pair, which the bridge draws at most 2560x2160 an eye (a 4K source 2560x1440),
## so a smaller size there is that limit, not the output resolution (user report, 2026-12-06).
## Masks the matting model finishes a second while AI portrait passthrough plays on the mask layer (the
## bridge's smoothed time between two masks); 0 when it is off, has not made two yet, or runs in the eye buffers.
func alpha_mask_fps() -> float:
	if not alpha_shown(): return 0.0
	var copy: Variant = media.playback.get("layer_copy", media.playback.get("layer_fanout"))
	var interval := float(copy.get("mask_interval_ms", 0.0)) if copy is Dictionary else 0.0
	return 1000.0 / interval if is_finite(interval) and interval > 1.0 else 0.0

func shown_picture() -> Dictionary:
	var source := Vector2i(int(media.format.get("width", 0)), int(media.format.get("height", 0)))
	var size := Vector2i.ZERO
	var upscaled := false
	var for_3d := false
	if _layer_session:
		var copy: Variant = media.playback.get("layer_copy")
		if copy is Dictionary and int(copy.get("output_width", 0)) > 0:
			size = Vector2i(int(copy.output_width), int(copy.output_height))
			upscaled = bool(copy.get("enlarged", false))
		else:
			size = source # the decoder's own surface
	elif _frame_picture or _fisheye_picture or _chroma_picture:
		size = _frame_picture_size; upscaled = _picture_upscaled
	elif _depth_picture and not _binding.ticket.is_empty(): # none while the film is parked
		# 2D->3D: one eye of the stereo pair, as the source is one picture.
		size = Vector2i(_depth_picture_size.x / 2, _depth_picture_size.y)
		upscaled = _depth_picture_size != Binding.warp_size(_binding.ticket)
		for_3d = true
	elif not _binding.ticket.is_empty():
		var frame := Binding.warp_size(_binding.ticket) if _binding.warped else Vector2i(int(_binding.ticket.width), int(_binding.ticket.height))
		size = _binding.enhanced_size() if _binding.enhanced() else frame
		upscaled = _binding.enhanced() and size != frame
		if _binding.warped: size.x /= 2
		for_3d = _binding.warped
	# A remapped fisheye picture differs from the source by its projection, not by being reduced.
	var remapped := _fisheye_picture or lens_on_layer() or (_chroma_picture and geometry == Geometry.Geometry.FISHEYE)
	var reduced := not upscaled and not remapped and size.x > 0 and source.x > 0 and size.x < source.x
	var shown := {"size": [size.x, size.y], "upscaled": upscaled, "reduced": reduced, "for_3d": for_3d}
	# Use the bound image, including while paused. The decoder may already be
	# several frames ahead, or still have counters from before a seek.
	if not _layer_session and _binding.ticket.has("fel_composited"):
		shown.fel_composited = _binding.ticket.fel_composited
	return shown

## The source has something to enlarge (unknown sizes count as that).
func picture_upscale_available() -> bool:
	var sizes := picture_upscale_sizes()
	return sizes.source.x <= 0 or sizes.maximum != sizes.source

var _quality_requested := false # the session on show was opened with the copy
var _quality_refused_uri := ""
var _copy_picture := PackedFloat32Array()
var _copy_focus := []

func load_picture_preferences(settings: ConfigFile) -> void:
	for preference in [_video_reuse, _web_reuse]:
		preference.enabled = bool(settings.get_value(preference.section, "reuse_last_picture", false))
		var stored: Variant = settings.get_value(preference.section, "last_picture", {})
		if not preference.enabled or not stored is Dictionary: stored = {}
		preference.picture = picture_memory.clean(stored.get("picture"))
		preference.network = preference == _web_reuse or bool(stored.get("network", false))
	chroma.start = chroma_memory.clean(settings.get_value("video", "chroma_start", {}))
	if not chroma.wanted(): chroma.reset_parameters()
	_upscale_lock_chosen = settings.has_section_key("video", UPSCALE_LOCK_KEY)
	picture_upscale_locked = bool(settings.get_value("video", UPSCALE_LOCK_KEY, false))
	_apply_picture(picture_defaults)

func picture_snapshot() -> Dictionary:
	return {"picture_quality": picture_quality, "picture_sharpness": picture_sharpness,
		"picture_upscale": picture_upscale, "picture_denoise": picture_denoise, "picture_interpolation": picture_interpolation,
		"picture_interpolation_limit": picture_interpolation_limit,
		"picture_perspective": picture_perspective,
		"picture_anime4k": picture_anime4k, "picture_anime4k_mode": picture_anime4k_mode, "picture_anime4k_tier": picture_anime4k_tier,
		"picture_mono": picture_mono, "picture_mono_style": picture_mono_style, "picture_mono_grain": picture_mono_grain,
		"color_grade": color_grade.snapshot()}

func _apply_picture(picture: Dictionary) -> void:
	if picture_quality != picture.picture_quality: set_picture_quality(picture.picture_quality)
	picture_sharpness = picture.picture_sharpness
	picture_upscale = picture.picture_upscale
	# A film locked by itself in 0.20.12 or 0.20.13 turns the lock on for every video, until the user has chosen.
	if picture.get("picture_upscale_locked", false) and not _upscale_lock_chosen: set_upscale_lock(true)
	picture_denoise = picture.picture_denoise
	picture_interpolation = picture.get("picture_interpolation", false)
	picture_interpolation_limit = picture.get("picture_interpolation_limit", true)
	picture_perspective = picture.get("picture_perspective", false)
	picture_anime4k = picture.get("picture_anime4k", false)
	picture_anime4k_mode = picture.get("picture_anime4k_mode", Anime4k.A)
	picture_anime4k_tier = picture.get("picture_anime4k_tier", ANIME4K_TIER_DEFAULT)
	picture_mono = picture.get("picture_mono", false)
	picture_mono_style = picture.get("picture_mono_style", 0)
	picture_mono_grain = picture.get("picture_mono_grain", PictureMemory.MONO_GRAIN_DEFAULT)
	color_grade.restore(picture.color_grade)
	_sync_picture_lock()
	color_grade.mono = _mono_values()
	color_grade.apply(material)
	if chroma.is_active():
		_chroma_stamp.clear()
		_sync_portrait()

func _open_picture(uri: String, eligible: bool, diagnostic: bool = false) -> void:
	picture_open_id += 1
	_picture_eligible = not _web_handoff and eligible and not ModeMemory.key_for(uri).is_empty()
	_picture_pending = true
	_picture_edited = false
	var saved := picture_memory.lookup(uri) if _picture_can_remember() else {}
	var inherited := reuse_last_picture and _picture_can_inherit() and not _picture_reuse.picture.is_empty()
	picture_source = "file" if not saved.is_empty() else "last" if inherited else "default"
	if not diagnostic:
		_apply_picture(saved if picture_source == "file" else _picture_reuse.picture if inherited else picture_defaults)
	_picture_committed = picture_snapshot()

func _picture_can_remember() -> bool:
	return _picture_eligible and ModeMemory.Privacy.settings_allowed(local_uri)

func _picture_can_inherit() -> bool:
	return _picture_eligible or (_web_handoff and cast_token == 0)

func _remember_last_picture() -> void:
	if reuse_last_picture and _capture_last_picture(): picture_reuse_changed.emit(_picture_reuse)

func _capture_last_picture() -> bool:
	if not _picture_can_inherit() or _picture_pending or not media.accepts(media.session_id): return false
	var network := _web_handoff or not ModeMemory.Privacy.is_local(local_uri)
	if _picture_reuse.picture == _picture_committed and _picture_reuse.network == network: return false
	_picture_reuse.picture = _picture_committed.duplicate(true)
	_picture_reuse.network = network
	return true

func clear_last_picture(network_only: bool = false) -> void:
	for preference in [_video_reuse, _web_reuse]:
		if preference.picture.is_empty() or (network_only and not preference.network): continue
		preference.picture = {}
		picture_reuse_changed.emit(preference)

func set_reuse_last_picture(enabled: bool) -> void:
	if reuse_last_picture == enabled: return
	_picture_reuse.enabled = enabled
	if enabled: _capture_last_picture()
	else: _picture_reuse.picture = {}
	picture_reuse_changed.emit(_picture_reuse)

func preview_picture(key: String, value: Variant) -> void:
	if not PictureMemory.is_adjustment(key): return
	if not media.accepts(media.session_id) or not cast_allows("color_grade"): return
	var current := picture_snapshot()
	var edited := picture_memory.edited(current, key, value)
	if edited != current: _apply_picture(edited)

func commit_picture() -> void:
	if not media.accepts(media.session_id): return
	var chosen := picture_snapshot()
	if chosen == _picture_committed: return
	_picture_edited = true
	if _picture_can_remember():
		if not picture_memory.remember(local_uri, chosen) or not picture_memory.save():
			Log.record("file_picture_save_failed", {"error": picture_memory.last_error})
			return
		picture_source = "file"
	else:
		picture_source = "session"
	_picture_committed = chosen
	_remember_last_picture()
	Log.record("picture_committed", {"picture": picture_diagnostic(), "source": picture_source})

## For exported diagnostics: the picture settings on show, compact ("off", or "on up2 dn1 sh0.50"),
## with why the copy cannot carry them when it cannot.
func picture_diagnostic() -> String:
	if not picture_quality: return "off"
	var blocker := picture_quality_blocker()
	var interpolation := "" if not picture_interpolation else " fi" if picture_interpolation_blocker().is_empty() else " fi:" + picture_interpolation_blocker()
	var anime4k := "" if not picture_anime4k else " a4k%s%s%s" % ["ABC"[picture_anime4k_mode - 1], ["S", "M", "L", "VL"][picture_anime4k_tier],
		"" if picture_anime4k_blocker().is_empty() else ":" + picture_anime4k_blocker()]
	var mono := "" if not picture_mono else " bw%d g%d" % [picture_mono_style, picture_mono_grain]
	return "on up%d%s dn%d sh%.2f%s%s%s%s" % [picture_upscale, ":load" if upscale_overloaded else ":locked" if picture_upscale_locked else "", picture_denoise, picture_sharpness, interpolation, anime4k, mono, "" if blocker.is_empty() else " blocked:" + blocker]

func clear_current_picture() -> void:
	if picture_source != "file" or not _picture_can_remember(): return
	if not picture_memory.clear_picture(local_uri):
		Log.record("file_picture_save_failed", {"error": picture_memory.last_error})
		return
	_restore_default_picture()
	_remember_last_picture()

func _restore_default_picture() -> void:
	picture_source = "default"
	_picture_edited = true
	_apply_picture(picture_defaults)
	_picture_committed = picture_snapshot()

func _restore_usb_picture(identity: String) -> void:
	if picture_memory.identity_aliases.get(local_uri, "") == identity: return
	if _picture_edited and _picture_can_remember() and picture_memory.relocate(local_uri, identity):
		if not picture_memory.save(): Log.record("file_picture_save_failed", {"error": picture_memory.last_error})
	if not picture_memory.register_usb_identity(local_uri, identity) or not _picture_can_remember() \
		or _picture_edited or picture_snapshot() != _picture_committed: return
	var saved := picture_memory.lookup(local_uri)
	if saved.is_empty(): return
	picture_source = "file"
	_apply_picture(saved)
	_picture_committed = picture_snapshot()
	_remember_last_picture()

## The user's switch. A file the plugin refused before gets another try: the output cap may have changed.
func set_picture_quality(enabled: bool) -> void:
	picture_quality = enabled
	_quality_refused_uri = ""

## Why the mode cannot carry this playback, for the menu: "" when it can.
func picture_quality_blocker() -> String:
	if picture_quality_available(): return ""
	if chroma.wanted(): return "chroma"
	if oversized_source(): return "size"
	if insta360_recording(): return "source"
	if packed_mask_on(): return "packed"
	if alpha_requested and _layer_alpha() and alpha_copy_packed: return "alpha_memory"
	if alpha_requested and not _eye_quality_possible():
		# A plugin without the eye buffers' draw carries the mode under Alpha only on the layer: say what keeps it off there.
		if alpha_over_scenery: return "alpha_background"
		if portrait_requested(): return "alpha_flat"
		if geometry == Geometry.Geometry.FISHEYE: return "alpha_fisheye"
		return "alpha"
	if depth_requested: return "3d"
	return "source"

## Why this video cannot be interpolated, for the menu: "" when it can, else the runtime (no refresh
## timing), the way it is shown (off the decoder's surface: Alpha, a lens picture, software frames), its
## frame rate, its size, or the load (the copy gave up: this GPU cannot draw the pictures, or did not
## draw them in time). 2D->3D's stereo pairs are interpolated on the picture layer (_interpolate_pair),
## by Godot's own frames: that needs the runtime's display times, not its latches.
func picture_interpolation_blocker() -> String:
	if QiyuController.sharp: return "sharp"
	if LayerRoute.eye_buffer: return "compatible"
	# Both the decoder copy and stereo-pair interpolation draw to compositor layers.
	if not _layer_session and _feather_needs_eye_buffer(): return "mode"
	if depth_requested: return _pair_interpolation_blocker()
	# Anime4K works on each frame as it comes; the pictures in between would run its networks every refresh.
	if _anime4k_running(): return "anime4k"
	if _frame_picture:
		if video_layer == null or not video_layer.frame_timed(): return "runtime"
		if not _converted_frame_interpolation() or not PlatformMethods.supports(platform, "interpolate_frame_push"): return "mode"
		if _pair_failed == media.session_id or (_pair_timeline != null and _pair_session == media.session_id and _pair_timeline.overloaded): return "load"
	elif not _layer_session and not local_uri.is_empty() and local_uri == _hdr_blocked_uri:
		return "mode" # No picture layer to receive the converted frames.
	elif video_layer == null or not (video_layer.cadence_supported or video_layer.copy_cadence): return "runtime"
	if alpha_requested or geometry == Geometry.Geometry.FISHEYE or packed_file or chroma.wanted(): return "mode"
	var copy: Variant = media.playback.get("layer_copy")
	if picture_quality and _quality_requested and copy is Dictionary and not _quality_copying(): return "mode"
	if copy is Dictionary and (copy.get("interpolation_overloaded", false) or copy.get("interpolation_unsupported", false)): return "load"
	var fps := str(media.playback.get("details", {}).get("container_fps", ""))
	if fps.is_valid_float() and float(fps) > INTERPOLATION_MAX_FPS: return "fps"
	var source: Vector2i = Vector2i(int(_binding.ticket.get("width", 0)), int(_binding.ticket.get("height", 0))) \
		if _frame_picture else picture_upscale_sizes().source
	if source.x * source.y > INTERPOLATION_MAX_PIXELS: return "size"
	return ""

## HDR conversion leaves the decoder surface. MPV has already tone-mapped the texture
## we show on the picture layer. This path handles a single, flat image.
func _converted_frame_interpolation() -> bool:
	return _frame_picture and not _binding.ticket.is_empty() and not local_uri.is_empty() and _hdr_blocked_uri == local_uri \
		and geometry == Geometry.Geometry.FLAT and not stereo_sbs and not _frame_picture_failed

func _pair_interpolation_blocker() -> String:
	if video_layer == null or not video_layer.frame_timed(): return "runtime"
	var ticket := _binding.ticket
	# Without the bridge's stereo pair (older GPUs: the shader's own parallax) there are no two pictures to draw between.
	if alpha_requested or geometry != Geometry.Geometry.FLAT or packed_file or chroma.wanted() or not PlatformMethods.supports(platform, "interpolate_pair_draw") \
		or not picture_quality_available() or _depth_quality_failed == media.session_id \
		or (not ticket.is_empty() and bool(ticket.get("depth_ran", false)) and not _binding.warped): return "mode"
	if _pair_failed == media.session_id or (_pair_timeline != null and _pair_session == media.session_id and _pair_timeline.overloaded): return "load"
	var fps := str(media.playback.get("details", {}).get("container_fps", ""))
	if fps.is_valid_float() and float(fps) > INTERPOLATION_MAX_FPS: return "fps"
	if _binding.warped:
		var pair := Binding.warp_size(ticket)
		if pair.x / 2 * pair.y > INTERPOLATION_MAX_EYE_PIXELS: return "depth_size"
	return ""

## An active interpolator can fill refreshes independently of the source frame rate.
func picture_interpolating() -> bool:
	return picture_quality and picture_interpolation \
		and (_quality_requested or (depth_requested and _quality_wanted()) or (_converted_frame_interpolation() and _frame_quality())) \
		and picture_interpolation_blocker().is_empty() and interpolation_speed_fits()

## Played fast enough a film has a frame for every refresh, and very slowly they are too far apart. The
## choice stays on: back at a speed that fits, the pictures in between return by themselves.
func interpolation_speed_fits() -> bool:
	var fps := str(media.playback.get("details", {}).get("container_fps", ""))
	if not fps.is_valid_float() or float(fps) <= 0.0 or playback_speed <= 0.0: return true
	return PairInterpolation.step_fits(1e6 / float(fps), playback_speed)

## Without layers the eye buffers' draw carries the mode, whatever the video.
func picture_quality_supported() -> bool:
	if _without_layers(): return _eye_quality_possible()
	return video_layer != null and video_layer.available() and video_layer.picture_quality and layer_enabled \
		and PlatformMethods.supports(platform, "set_layer_picture_quality")

## A fisheye picture takes the mode where it is remapped onto the picture layer: not under Alpha, and
## not once the remap failed or proved too slow for this headset (the eye buffers show the lens then).
func _fisheye_quality_possible() -> bool:
	if alpha_requested or _without_layers(): return _eye_quality_possible()
	return not _fisheye_failed and not fisheye_overloaded and PlatformMethods.supports(platform, "enhance_layer_fisheye")

## The mode in the eye buffers: each frame Godot's shader shows is drawn denoised, enlarged and sharpened
## into a texture first (enhance_frame_texture), the whole of it and 8 bits a channel. It carries what
## the layer cannot: Alpha over scenery, on a flat or a fisheye picture.
func _eye_quality_possible() -> bool:
	return PlatformMethods.supports(platform, "enhance_frame_texture")
var _eye_quality_stamp := []
var _eye_quality_failed := 0 # the session it failed in: that one keeps its frames as they are

func _sync_eye_quality() -> void:
	var ticket := _binding.ticket
	var wanted := _quality_wanted() and _eye_quality_possible() and not _layer_session and not _binding.layer and _binding.material != null \
		and not ticket.is_empty() and not _frame_picture and not _fisheye_picture and not _chroma_picture and not chroma.wanted() and (not _processed_picture or pip.compositor.alpha_picture()) and not _depth_picture \
		and _eye_quality_failed != media.session_id
	var values := _picture_values() if wanted else PackedFloat32Array()
	var source := Vector2i.ZERO
	var size := Vector2i.ZERO
	if wanted:
		source = _binding.warp_size(ticket) if _binding.warped else Vector2i(int(ticket.width), int(ticket.height))
		var paired: bool = stereo_sbs or _binding.warped
		size = upscale_size(source, _upscale_kind(), 2 if paired and not top_bottom else 1, 2 if paired and top_bottom else 1,
			int(values[13])) if values[13] > 0.5 else source
		wanted = values[0] > 0.0 or values[18] > 0.0 or size != source
	_binding.enhance_expected = wanted
	if not wanted:
		_binding.show_original()
		_eye_quality_stamp = []
		return
	var stamp := [media.session_id, int(ticket.get("slot_token", 0)), int(ticket.get("frame_id", 0)), _binding.warp_revision, values, size]
	if stamp == _eye_quality_stamp and _binding.enhanced(): return
	var external := str(ticket.get("color_target", "")) == "external"
	var scale: Array = ticket.get("color_uv_scale", [1.0, 1.0]) if external else [1.0, 1.0]
	var two_eyes: bool = stereo_sbs or _binding.warped
	var drawn: int = platform.enhance_frame_texture(RenderingServer.texture_get_native_handle(_binding.color_texture()), external,
		source.x, source.y, float(scale[0]), float(scale[1]), size.x, size.y, 2 if two_eyes and not top_bottom else 1,
		2 if two_eyes and top_bottom else 1, values[0], values[17], values[18])
	if drawn <= 0 or not _binding.show_enhanced(drawn, size):
		_eye_quality_failed = media.session_id
		_binding.enhance_expected = false
		_binding.show_original()
		DiagnosticLog.record("eye_quality_failed", {"source": [source.x, source.y], "size": [size.x, size.y], "external": external})
		return
	_eye_quality_stamp = stamp

## The memory saver in effect (main.gd): Alpha's layer copy then packs its frames small and early, which
## the mode cannot work on.
var alpha_copy_packed := false

## The mode can carry this playback. Alpha on the layer shows the copy's picture under its mask; off the
## layer the eye buffers' draw sharpens what the shader shows. 2D to 3D takes it wherever its picture is:
## the stereo pair on the picture layer, or the frame the shader's parallax reads in the eye buffers (the
## user asked for it at any size, 4K too, with the frame rate it costs; 2026-11-21).
func picture_quality_available(uri: String = "") -> bool:
	if uri.is_empty(): uri = local_uri
	if not _layer_session and _soft_edge_needs_eye_buffer() and not _eye_quality_possible(): return false
	return picture_quality_supported() and (not alpha_requested or (not alpha_copy_packed if _layer_alpha() else _eye_quality_possible())) \
		and (not depth_requested or (_eye_quality_possible() and PlatformMethods.supports(platform, "enhance_layer_texture"))) \
		and not packed_file and not chroma.wanted() and not insta360_recording() and not oversized_source() \
		and (geometry != Geometry.Geometry.FISHEYE or _fisheye_quality_possible()) and (uri.is_empty() or (uri != _quality_refused_uri \
		and (uri != _layer_blocked_uri or PlatformMethods.supports(platform, "enhance_layer_texture"))))

func _quality_wanted(uri: String = "") -> bool:
	return picture_quality and picture_quality_available(uri)

func _quality_copying() -> bool:
	var copy: Variant = media.playback.get("layer_copy")
	return copy is Dictionary and bool(copy.get("quality", false)) and not bool(copy.get("scaled_down", false))

## The picture on the layer is sharpened and graded already (see VideoLayer.layer_values): by the layer copy
## on the decoder surface, or by the picture layer's own draw of a software-decoded frame.
func layer_picture_baked(source_kind: int = VideoLayer.SURFACE) -> bool:
	if source_kind == VideoLayer.SURFACE: return _layer_session and _quality_requested
	return _chroma_picture or (_frame_picture and _frame_quality_drawn) or (_fisheye_picture and _fisheye_quality_drawn) \
		or (_binding.warped and not _frame_picture and not _fisheye_picture and _depth_quality_drawn)

## 2D->3D's stereo pair on the picture layer (_show_depth_picture), and what picture quality mode did to it.
var _depth_picture := false
var _depth_picture_look := []
var _depth_quality_drawn := false
var _depth_picture_size := Vector2i.ZERO # both eyes
var _depth_quality_failed := 0 # the session the draw failed in
var _depth_upscale_failed := 0 # the session the runtime refused the enlarged pair in
## Frame interpolation for those pairs: the session's timeline, the pair last handed to the native side,
## what the picture layer was last drawn with, and the process frame it last ran in (it stops, and frees
## the native copies, once a frame passes without it).
var _pair_timeline: PairInterpolation
var _pair_session := 0
var _pair_token := -1
var _pair_warp_revision := 0
var _pair_stamp := []
var _pair_frame := -1
var _pair_delay_ms := 0.0 # as told to the plugin, which delays the audio as long
var _pair_failed := 0 # the session this GL could not interpolate in
## The kept pairs are the mode's finished pictures (shown at their own size), so a refresh is one draw; with
## super resolution enlarging them they are kept as they came and each picture passes the mode's draw.
var _pair_direct := false
var _pair_drawn := Vector2i.ZERO # for the debug report: its draws of the picture layer, and those of them in between two pairs
var _pair_output_id := -1
var _pair_output_phase := 0.0

## Picture quality mode for frames a software decoder made (a DVD's MPEG-2, Profile 5...): they never
## pass the layer copy, so the picture layer draws them enlarged, sharpened and graded itself.
func _frame_quality() -> bool:
	return picture_quality and picture_quality_supported() and PlatformMethods.supports(platform, "enhance_layer_texture")
var _frame_quality_drawn := false
var _frame_picture_size := Vector2i.ZERO # what the picture layer was last drawn at, for the debug report
var _picture_upscaled := false # super resolution enlarged that picture
var _frame_picture_look := []

## Gamma and saturation wait for the mode wherever it could run on a layer; elsewhere the shader applies them as before.
## A film's own mask on the picture layer goes without them too: they would take it to the eye buffers.
## Monochrome film follows the mode on and off.
func _sync_picture_lock() -> void:
	var locked := (picture_quality_available() and not picture_quality and not _without_layers()) or _own_mask_on_layer()
	var mono := _mono_values()
	if locked == color_grade.curves_locked and mono == color_grade.mono: return
	color_grade.curves_locked = locked
	color_grade.mono = mono
	color_grade.apply(material)

## The mode's settings as the plugin takes them: sharpening, 1 when graded, the grade's gain, gamma and
## offset per channel, contrast and saturation; then super resolution: its level, the kind and the eyes;
## then denoising's step and tolerance, interpolation (0 off, 1 up to 60 fps, 2 every refresh), Anime4K's mode (0 where it
## does not run), tier and this headset's budget in milliseconds; then monochrome film's 11 from MONO_AT
## (1 when on, picture_glsl.h), which grade the picture even with the Original preset.
func _picture_values() -> PackedFloat32Array:
	var p := color_grade.values()
	var gain := color_grade.gain()
	var mono := _mono_values()
	if mono.is_empty(): mono.resize(MONO_FLOATS)
	return PackedFloat32Array([sharpen_strength(picture_sharpness), 0.0 if color_grade.preset == "Original" and mono[0] < 0.5 else 1.0, gain.x, gain.y, gain.z,
		p.red_gamma * p.gamma, p.green_gamma * p.gamma, p.blue_gamma * p.gamma,
		p.red_offset, p.green_offset, p.blue_offset, p.contrast, p.saturation,
		float(picture_upscale) if _layout_pending == null and not upscale_overloaded else 0.0, _upscale_kind(), 2.0 if stereo_sbs and not top_bottom else 1.0,
		2.0 if stereo_sbs and top_bottom else 1.0, DENOISE[picture_denoise].x, DENOISE[picture_denoise].y,
		(1.0 if picture_interpolation_limit else 2.0) if picture_interpolation and picture_interpolation_blocker().is_empty() else 0.0,
		float(picture_anime4k_mode) if _anime4k_running() else 0.0, float(picture_anime4k_tier), anime4k_budget_ms()]) + mono

const MONO_AT := 23
const MONO_FLOATS := 11
## The grade a draw takes from _picture_values' [look]: its 11 values and monochrome film's 11, or none.
static func _look_grade(look: PackedFloat32Array) -> PackedFloat32Array:
	return look.slice(2, 13) + look.slice(MONO_AT, MONO_AT + MONO_FLOATS) if look[1] > 0.5 else PackedFloat32Array()

## Only the decoder surface copy can remap a normal full-width SBS hemisphere.
## Keep the switch available before zooming out, and resume it when a conflict ends.
func picture_perspective_blocker() -> String:
	if geometry != Geometry.Geometry.HALF_EQUIRECT or not stereo_sbs or top_bottom or stereo_half or frame_sequential \
			or _stream_mesh_active() or QiyuController.sharp or not PlatformMethods.supports(platform, "set_layer_copy_picture"):
		return "hidden"
	if LayerRoute.eye_buffer: return "compatible" # the viewer's own choice took it away: say so
	if not _layer_session or layer_rotation != 0 or alpha_requested or depth_requested: return "mode"
	if space_locked_view(): return "lock"
	if not is_zero_approx(view_horizontal) or not is_zero_approx(view_vertical): return "offset"
	if _anime4k_running(): return "anime4k"
	if picture_denoise > 0: return "denoise"
	if picture_interpolation and picture_interpolation_blocker().is_empty(): return "interpolation"
	# Before starting the copy, check the dimensions it would request. A saved
	# upscale level is harmless on 8K material that already exceeds the target.
	if not _quality_requested:
		var cap := _copy_width_cap()
		var source := Vector2i(int(media.format.get("width", 0)), int(media.format.get("height", 0)))
		if cap > 0 and source.x > cap: return "mode"
		if not upscale_overloaded and upscale_size(source, _upscale_kind(), 2, 1, picture_upscale, cap).x > source.x: return "upscale"
	var copy: Variant = media.playback.get("layer_copy")
	if copy is Dictionary:
		if copy.get("enlarged", false): return "upscale"
		if copy.get("scaled_down", false): return "mode"
	return ""

## Sharpening and grade for the layer copy, sent when they change; it draws its frame again with them.
func _sync_copy_picture() -> void:
	if not _quality_requested or not PlatformMethods.supports(platform, "set_layer_copy_picture"): return
	var values := _picture_values()
	if picture_quality and picture_perspective and view_zoom > 0.0 and picture_perspective_blocker().is_empty():
		values.append(view_zoom)
	if values == _copy_picture: return
	_copy_picture = values
	platform.set_layer_copy_picture(values)

## Where the head looks in one eye's picture, for the layer copy's sharpening window. Sent when it
## moved; the copy thread uses it on its next draw.
func _sync_copy_focus() -> void:
	if not _quality_copying() or view_camera == null or not PlatformMethods.supports(platform, "set_layer_copy_focus"): return
	var head := panel.global_transform.affine_inverse() * view_camera.global_transform
	var from := head.origin
	var along := -head.basis.z.normalized()
	var at := Vector2(0.5, 0.5)
	var per_degree := Vector2.ZERO
	if geometry == Geometry.Geometry.FLAT:
		if along.z > -0.0001: return
		var hit := from + along * (-from.z / along.z)
		at = Vector2(hit.x / _flat.size.x + 0.5, 0.5 - hit.y / _flat.size.y)
		per_degree = Vector2.ONE * absf(from.z) * tan(deg_to_rad(1.0)) / _flat.size
	else:
		# The picture sphere is not centred on the head once zoomed or moved: where the gaze meets it.
		var toward := from.dot(along)
		var inside := toward * toward - from.length_squared() + SPHERE_RADIUS * SPHERE_RADIUS
		if inside < 0.0: return
		var hit := from + along * (sqrt(inside) - toward)
		var span := Vector2(TAU if geometry == Geometry.Geometry.EQUIRECT_360 else PI, PI)
		if geometry == Geometry.Geometry.FISHEYE: span = VideoLayer.fisheye_span(float(fisheye_fov))
		at = Vector2(0.5 + atan2(hit.x, -hit.z) / span.x, 0.5 - asin(clampf(hit.y / SPHERE_RADIUS, -1.0, 1.0)) / span.y)
		per_degree = Vector2(deg_to_rad(1.0) / span.x, deg_to_rad(1.0) / span.y)
	at = _source_focus(at)
	var layout := (2 if top_bottom else 1) if stereo_sbs else 0
	var wraps := geometry == Geometry.Geometry.EQUIRECT_360
	var sent := [at.snapped(Vector2(0.002, 0.002)), per_degree, layout, wraps]
	if sent == _copy_focus: return
	_copy_focus = sent
	platform.set_layer_copy_focus(at.x, at.y, per_degree.x, per_degree.y, layout, wraps)

func _origin() -> XROrigin3D:
	return view_camera.get_parent() as XROrigin3D if view_camera else null

func _recover_layer_output() -> bool:
	var hdr := _hdr_converts()
	if hdr and not (_layer_session or _layer_requested):
		# The eye buffers already show MPV's SDR: keep the file there instead of returning to the layer.
		if local_uri != _layer_blocked_uri: _block_layer_for_hdr()
		return false
	if not (_layer_session or _layer_requested) or not media.accepts(media.session_id) \
		or (media.playback.get("layer_compatible", true) != false and not hdr) or local_uri.is_empty():
		return false
	if not hdr and _await_web_decoder(): return true
	if not hdr and software_decode_limited() and _take_web_quality_fallback():
		_reopen_at(-1, true, "web_quality_fallback", false)
		return true
	if hdr: _block_layer_for_hdr()
	else: _layer_blocked_uri = local_uri
	# Profile 5, software decode, rotation or HDR: MPV must normalize.
	_reopen_on_eye_buffer(-1, "hdr_to_sdr" if hdr else "layer_incompatible")
	return true

func _take_web_quality_fallback() -> bool:
	if not local_uri.begins_with("https://www.youtube.com/watch?") or not PlatformMethods.supports(platform, "web_video_fallback"):
		return false
	if not platform.web_video_fallback(local_uri): return false
	Log.record("web_quality_fallback", {"session_id": media.session_id})
	return true

func hdr_to_sdr_mode() -> String:
	return hdr_to_sdr if not hdr_to_sdr.is_empty() else HdrToSdr.default_mode(video_layer != null and video_layer.hdr_surface)

## This session's source is HDR (PQ/HLG, as decoded) and the setting converts it.
func _hdr_converts() -> bool:
	return hdr_to_sdr_mode() == HdrToSdr.ON \
		and not local_uri.is_empty() and media.accepts(media.session_id) \
		and bool(media.playback.get("details", {}).get("hdr_source", false))

func _block_layer_for_hdr() -> void:
	_layer_blocked_uri = local_uri
	_hdr_blocked_uri = local_uri
	_layer_return_uri = ""

## Off returns a file held off the layer only for HDR; On moves a layer session on the next update.
func set_hdr_to_sdr(mode: String) -> void:
	hdr_to_sdr = HdrToSdr.normalize(mode)
	if hdr_to_sdr_mode() != HdrToSdr.OFF or local_uri.is_empty() or _hdr_blocked_uri != local_uri: return
	_hdr_blocked_uri = ""
	if _layer_blocked_uri == local_uri:
		_layer_blocked_uri = ""
		_layer_return_uri = local_uri

## The retained page's player keeps its MediaCodec for a few seconds after the pause, so an
## 8K source finds the hardware decoder busy (OMX -12) right after a handoff although the
## library plays the same file in hardware. Retry the layer before settling on CPU decoding.
func _await_web_decoder() -> bool:
	if not _web_handoff or bool(media.playback.get("details", {}).get("dolby_profile5", false)): return false
	if _decoder_retry_uri != local_uri:
		_decoder_retry_uri = local_uri; _decoder_retries = 0; _decoder_retry_at = 0
	if _decoder_retries >= WEB_DECODER_RETRIES: return false
	var now := Time.get_ticks_msec()
	if _decoder_retry_at == 0: _decoder_retry_at = now + WEB_DECODER_RETRY_MS
	if now < _decoder_retry_at: return true
	_decoder_retry_at = 0; _decoder_retries += 1
	Log.record("web_decoder_retry", {"attempt": _decoder_retries})
	_reopen_at(-1, true, "web_decoder_retry")
	return true

## Keep the layer, the hole and the subtitles in step with the video surface every frame.
var browser_screen_owned := false
var _browser_panel_was_visible := false
func set_browser_screen_owned(value: bool) -> void:
	if browser_screen_owned == value: return
	browser_screen_owned = value
	if value:
		_browser_panel_was_visible = panel.visible
		panel.visible = false
	else:
		panel.visible = _browser_panel_was_visible and not local_uri.is_empty()
	_update_layer()

const LayerLook := preload("res://scripts/layer_picture_look.gd")
var _layer_look := LayerLook.new("film")
var _layer_film := LayerLook.Film.new()
## The decoder's picture on the layer, looked at now and then for the exported log.
func _look_at_layer(shown: bool) -> void:
	if not shown or not _layer_session:
		_layer_look.tick(Time.get_ticks_msec(), _layer_look._key, false, null)
		return
	_layer_film.platform = platform
	_layer_film.pair = media.last_pair
	_layer_look.tick(Time.get_ticks_msec(), media.session_id, media.state == "playing", _layer_film)

func _update_layer() -> void:
	# Picture-layer interpolation ran, and not in the frame before this one: the mode, the file or the picture's place changed.
	if _pair_frame >= 0 and Engine.get_process_frames() - _pair_frame > 1: _stop_pair_interpolation()
	_record_interpolation()
	if vr_passthrough.active() or browser_screen_owned or not video_layer:
		# Nothing below runs: the frames stay as they are bound rather than wait on a draw that will not come.
		_binding.enhance_expected = false
		_binding.show_original()
	if vr_passthrough.active():
		vr_passthrough.hide_source()
		if video_layer: video_layer.hide(self)
		video_layer_shown = false
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false
		return
	if not video_layer:
		return
	video_layer.update_session()
	if browser_screen_owned:
		video_layer.hide(self); video_layer_shown = false; panel.visible = false
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false; _sync_subtitle_surface()
		return
	if parked:
		# Quest rejects every frame that holds a layer whose decoder has gone. The session then never
		# becomes visible again, so the film would wait for a focus that cannot come.
		video_layer.hide(self); video_layer_shown = false
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false; _sync_subtitle_surface()
		return
	_sync_picture_lock()
	var layer_settled: bool = _layer_session and media.accepts(media.session_id) and media.frame_counter > 0 \
		and media.state != "failed" and _pending_revision.is_empty()
	if layer_settled and not _layer_presentation():
		var failed_return := _layer_return_attempt == local_uri
		Log.record("video_layer_fallback", {"return_attempt": failed_return, "terms": _layer_presentation_terms()})
		_reopen_on_eye_buffer(-1, "layer_fallback")
		if failed_return:
			# The return itself fell back at its first frame: retrying after every seek reopened
			# the source twice per seek and exhausted the native slots (Quest 3, 2026-11-09).
			_layer_return_attempt = ""
			_layer_return_refused = _layer_return_key()
		return
	if layer_settled: _layer_return_attempt = "" # the return held past its first frame
	if layer_settled and captures.recording.is_empty() and _freeze_request == 0 and not _waiting_first:
		if _quality_requested and presented_frames() >= 30 and not _quality_copying():
			# The plugin kept the decoder's own surface (its output cap would shrink this file).
			_quality_refused_uri = local_uri
			Log.record("picture_quality_refused", {"width": int(media.playback.get("layer_surface_width", 0))})
		if _quality_requested != _quality_wanted():
			_reopen_at(-1, true, "picture_quality") # the copy joins or leaves the decoder's path only at open
			return
	if _layer_session and video_layer.generation != _layer_generation and media.accepts(media.session_id) \
		and _pending_revision.is_empty():
		_reopen_at(-1, true, "xr_session") # a new XR session replaced the swapchain MPV decodes into
		return
	if media.accepts(media.session_id) and media.playback.get("network_interleave_retry", false):
		media.playback["network_interleave_retry"] = false # close_video updates the layer before retiring this session.
		_network_interleave_compat = true
		var starved := str(media.playback.get("network_interleave_diagnostic", "")) == "reinterleave_starved"
		_reopen_at(int(media.playback.get("network_interleave_restart_ms", 0)), _layer_session or _layer_requested, "network_interleave")
		_starved_view_session = media.session_id if starved else 0
		return
	# Profile 5 and a software decoder are known before the surface shows anything (no frame would come).
	if _recover_layer_output(): return
	# Back from a temporary shader effect: the layer again, at the shown position.
	if not _layer_session and not _layer_return_uri.is_empty() and _layer_return_uri == local_uri and not disc.menu_session \
		and media.accepts(media.session_id) and media.frame_counter > 0 and _pending_revision.is_empty() \
		and captures.recording.is_empty() \
		and _freeze_request == 0 and not _waiting_first and _thumb_after_ms < 0 and not _thumbnail_busy and _layer_wanted() \
		and _layer_return_key() != _layer_return_refused:
		_layer_return_uri = ""
		_layer_return_attempt = local_uri
		_reopen_at(-1, true, "layer_return")
		return
	if layer_settled: _sync_layer_lens() # another angle or eye layout: the copy unrolls the next frame by it
	var origin := _origin()
	if _layer_seek_hold and not _waiting_first: _layer_seek_hold = false
	var layer_size := layer_surface_size()
	var previous_processed := _processed_picture
	if pip.compositor.alpha_picture(): _sync_eye_quality() # Alpha's own picture is drawn from the enhanced frame
	_processed_picture = pip.compositor.prepare_main() if origin != null else false
	if previous_processed and not _processed_picture:
		_picture_token = -1 # processed main owned slot 0; an older copy there no longer exists
		_fisheye_session = 0
		_chroma_session = 0
		_apply_stereo_view()
	_chroma_picture = not _processed_picture and not _layer_session and origin != null and _chroma_picture_wanted()
	_frame_picture = not _processed_picture and not _chroma_picture and not _layer_session and origin != null and _frame_picture_wanted()
	_fisheye_picture = not _processed_picture and not _chroma_picture and not _layer_session and origin != null and not _frame_picture and _fisheye_picture_wanted()
	var extras := _subtitle_layer_extras(origin) if origin != null else []
	var masked := alpha_probe > 0 and origin != null and video_layer.alpha_blend and geometry == Geometry.Geometry.FLAT and _alpha_probe_layers(origin, layer_size, extras)
	if not masked and alpha_requested and _layer_session and origin != null and video_layer.alpha_blend:
		masked = _alpha_mask_layers(origin, layer_size, extras)
	_sync_window_mask(origin, masked)
	# Reserve main eyes and subtitles/masks before allocating complete PiP eye pairs.
	var main_layers := 0
	if _layer_session or _layer_seek_hold or _frame_picture or _fisheye_picture or _chroma_picture or (_binding.warped and not _feather_needs_eye_buffer()):
		main_layers = 2 if stereo_sbs or _binding.warped else 1
	if _processed_picture: main_layers = pip.compositor.main_eyes
	# Menu providers have already been reserved by main. A tight runtime budget drops
	# only the text overlay, leaving its eye-buffer capture and the video available.
	if (_flat_subtitle_on_layer or depth_subtitles_below()) and main_layers + extras.size() > video_layer.capacity():
		extras = extras.filter(func(extra): return int(extra.values[26]) != VideoLayer.SUBTITLE_SLOT)
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false
	var pip_layers: Array = pip.compositor.prepare(origin, main_layers + extras.size()) if pip.active() else []
	extras.append_array(pip_layers)
	# A late projection change can precede the decoder reopen, including during a seek hold.
	var shown := (_layer_session or _layer_seek_hold) and not video_layer.video_requires_eye_buffer(geometry) \
		and media.accepts(media.session_id) \
		and (media.frame_counter > 0 or _layer_seek_hold) \
		and media.state != "failed" and origin != null \
		and video_layer.show(self, origin, VideoLayer.SURFACE, layer_size, -1, Vector2.ZERO, Vector4(0, 0, 1, 1),
			VideoLayer.MASKED if masked else VideoLayer.OPAQUE, extras)
	_look_at_layer(shown)
	if not shown and _processed_picture:
		shown = video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(pip.compositor.main_size),
			1 if pip.compositor.main_eyes == 2 else 0, Vector2.ZERO, Vector4(0, 0, 1, 1), VideoLayer.SOURCE_ALPHA, extras, true)
	if not shown and _chroma_picture:
		shown = _show_chroma_picture(origin, extras)
		if not shown: _chroma_picture = false
	if not shown and _frame_picture: shown = _show_frame_picture(origin, extras)
	if not shown and _fisheye_picture: shown = _show_fisheye_picture(origin, extras)
	_depth_picture = false
	if not shown and not _layer_session and origin != null:
		shown = _show_depth_picture(origin, extras)
		_depth_picture = shown
	var overlays_shown := false
	if not shown and not pip_layers.is_empty() and not pip.compositor.needs_main():
		overlays_shown = video_layer.show_overlays(self, pip_layers)
	pip.compositor.commit((shown or overlays_shown) and not pip_layers.is_empty())
	if not shown:
		_subtitle_on_layer = false; _flat_subtitle_on_layer = false
	video_layer_shown = shown
	_mask_layer_shown = masked
	if shown and _layer_session:
		_sync_copy_focus()
		_sync_copy_picture()
	if not shown and not overlays_shown:
		video_layer.hide(self)
	if shown:
		panel.visible = true
		if _chroma_picture: chroma.detach_eye_buffer(panel, _binding, material)
		if _processed_picture or _chroma_picture: _hole_material.next_pass = null # processed alpha borders already have the correct transparency
		panel.material_override = _hole_material
	elif panel.material_override == _hole_material:
		panel.material_override = material
	_sync_eye_quality()
	if not shown: _sync_portrait()
	# A picture layer replaces the video shader too. Keep captions above its hole when
	# their own layer is unavailable, and restore the shader overlay on video-layer failure.
	_sync_subtitle_surface()

## Eye-buffer video fades directly. An opaque compositor video behind a rendered
## scene fades by leaving part of that scene in the eye buffer. Over passthrough
## the eye buffer is already clear, so the video needs its own mask or shader.
func set_screen_style(edge: Vector2, over_passthrough: bool = false, strength := 1.0) -> void:
	if not material or not _hole_material: return
	var parameters := Vector4.ZERO
	if edge != Vector2.ZERO and geometry == Geometry.Geometry.FLAT and _flat.size.y > 0.0:
		parameters = ScreenEdge.parameters(_flat.size.x / _flat.size.y, edge)
	if _screen_edge.is_equal_approx(parameters) and _screen_over_passthrough == over_passthrough and strength == _feather_strength: return
	if strength != _feather_strength:
		_feather_strength = strength
		_uploaded_screen_edge = Vector4.ZERO
		for target in [material, _alignment_border, _hole_material]:
			target.set_shader_parameter("screen_feather_strength", strength)
	_screen_edge = parameters
	_screen_over_passthrough = over_passthrough
	material.set_shader_parameter("screen_edge", parameters)
	_alignment_border.set_shader_parameter("screen_edge", parameters)
	_hole_material.set_shader_parameter("screen_edge", Vector4.ZERO if over_passthrough else parameters)

func screen_feather_active() -> bool:
	return _screen_edge.w > 0.0

## Over scenery the hole must erase the halo along with the background. Over the
## camera only the native video needs compensation for the projection above it.
func screen_halo(peak: float, plain_camera := false) -> Dictionary:
	var joined := peak > 0.0 and _screen_edge.w > 0.0
	# Clear the plain halo's inner row with the movie's own aperture too.
	var clear_glow := (joined and not _screen_over_passthrough) or (plain_camera and peak > 0.0)
	var priority := -125 if clear_glow else -128
	if _hole_material and _hole_material.render_priority != priority:
		_hole_material.render_priority = priority
		_alignment_border.render_priority = priority + 1
	_screen_halo_alpha = peak if joined and _screen_over_passthrough else 0.0
	if not joined: return {}
	var overlay := _screen_over_passthrough and video_layer_shown
	if overlay and (not video_layer or not video_layer.window_mask_applied or video_layer.window_mask_owner != self \
			or (passthrough_window != null and passthrough_window.on())):
		return {}
	return {"edge": Vector2(_screen_edge.z, _screen_edge.w), "overlay": overlay, "strength": _feather_strength}

## Window passthrough (set by main): its mask goes into the mask slot whenever the window changes,
## and VideoLayer.show() puts it beneath whichever opaque picture this video shows on the layer.
var passthrough_window: RefCounted
var _window_mask_revision := -1
var _window_mask_logged := ""

func _sync_window_mask(origin: XROrigin3D, alpha_masked: bool) -> void:
	var window: RefCounted = passthrough_window
	if _mask_generation != video_layer.generation:
		_mask_generation = video_layer.generation
		_window_mask_revision = -1
		_uploaded_screen_edge = Vector4.ZERO
	var wanted: bool = window != null and window.on() and origin != null and not alpha_masked and window.rect.has_area() \
		and window.valid_for(self)
	# Portrait and the passthrough window take priority. Do not submit a
	# disabled feather mask even while recording or leaving the decoder layer.
	if _screen_over_passthrough and _screen_edge != Vector4.ZERO and origin != null and video_layer.alpha_blend \
			and not _feather_needs_eye_buffer() \
			and geometry == Geometry.Geometry.FLAT and not alpha_masked and not alpha_requested and not chroma.wanted() \
			and (window == null or not window.on()) and (_layer_session or _layer_seek_hold or _frame_picture or _binding.warped):
		_window_mask_revision = -1
		var halo := _screen_halo_alpha if _screen_edge.w > 0.0 else 0.0
		if _uploaded_screen_edge != _screen_edge or _uploaded_halo_alpha != halo:
			_uploaded_screen_edge = _screen_edge
			_uploaded_halo_alpha = halo
			var image := ScreenEdge.create(_screen_edge.x / _screen_edge.y, Vector2(_screen_edge.z, _screen_edge.w), halo, _feather_strength)
			_screen_mask_failed = not _upload_window_mask(image)
			if _screen_mask_failed: DiagnosticLog.record("screen_edge_mask", {"state": "upload_failed"})
		if not _screen_mask_failed:
			video_layer.window_mask = video_layer.window_mask_values(self, origin, Vector2.ONE * ScreenEdge.SIZE)
			video_layer.window_mask_owner = self
			return
	else:
		_uploaded_screen_edge = Vector4.ZERO
	if wanted and not video_layer.alpha_blend:
		# No compositor blending on this runtime: the window shows the room only off the video layer.
		if _window_mask_logged != "unsupported": DiagnosticLog.record("passthrough_window_mask", {"state": "unsupported"})
		_window_mask_logged = "unsupported"
		wanted = false
	if not wanted:
		if video_layer.window_mask_owner == self:
			video_layer.window_mask = PackedFloat32Array(); video_layer.window_mask_owner = null
		_window_mask_revision = -1
		return
	var mask: Dictionary = window.mask()
	var size: Vector2i = mask.size
	if _window_mask_revision != int(mask.revision):
		if not _upload_window_mask(mask.image):
			if _window_mask_logged != "upload_failed": DiagnosticLog.record("passthrough_window_mask", {"state": "upload_failed"})
			_window_mask_logged = "upload_failed"
			video_layer.window_mask = PackedFloat32Array(); video_layer.window_mask_owner = null
			return
		_window_mask_revision = int(mask.revision)
		if _window_mask_logged != "uploaded":
			DiagnosticLog.record("passthrough_window_mask", {"state": "uploaded", "size": [size.x, size.y], "kind": window.kind})
			_window_mask_logged = "uploaded"
	video_layer.window_mask = video_layer.window_mask_values(self, origin, Vector2(size))
	video_layer.window_mask_owner = self

func _upload_window_mask(image: Image) -> bool:
	if not PlatformMethods.supports(platform, "copy_layer_texture"): return false
	var size := image.get_size()
	var texture := ImageTexture.create_from_image(image)
	if not platform.create_layer_image(VideoLayer.MAGNIFIER_SLOT, size.x, size.y, 1, false) \
			or platform.acquire_layer_image(VideoLayer.MAGNIFIER_SLOT) <= 0: return false
	var copied: bool = platform.copy_layer_texture(VideoLayer.MAGNIFIER_SLOT, RenderingServer.texture_get_native_handle(texture.get_rid()))
	return platform.release_layer_image(VideoLayer.MAGNIFIER_SLOT, false) and copied

## Plan B: RVM's mask (drawn by the bridge over the frame layout into the mask slot) as layers of the
## video's own shape and eyes beneath it; their rects scale from the nominal surface to the mask's size.
func _alpha_mask_layers(origin: XROrigin3D, layer_size: Vector2, extras: Array) -> bool:
	var state := str(platform.video_layer_mask()).split(" ")
	if state.size() != 3 or int(state[0]) <= 0: return false
	var scale := Vector2(float(state[1]), float(state[2])) / layer_size
	var mirror := active_mirror()
	var shape := video_layer.layer_values(self, origin, VideoLayer.SURFACE, layer_size)
	for start in range(0, shape.size(), VideoLayer.STRIDE):
		var values := shape.slice(start, start + VideoLayer.STRIDE)
		values[9] *= scale.x; values[10] *= scale.y; values[11] *= scale.x; values[12] *= scale.y
		# Same relative flip as the colour layer, with the mask's own GL baseline.
		values[17] = 1.0 if mirror.x == mirror.y else 0.0
		values[18] = 0 # no compositor supersampling or sharpening: either widens the mask's soft edge into a halo
		values[19] = VideoLayer.PICTURE
		for i in 3: values[20 + i] = 1.0; values[23 + i] = 0.0
		values[26] = VideoLayer.MAGNIFIER_SLOT; values[27] = VideoLayer.MASK_WRITE | VideoLayer.SOURCE_ALPHA
		extras.append({"values": values, "order": VideoLayer.MASK_ORDER})
	return true

## Plan B prototype: the test mask (and backdrop) as layers of the video's own shape beneath it.
## Mask: the top half ramps alpha 0 -> 1 left to right, the bottom half is a solid disc.
func _alpha_probe_layers(origin: XROrigin3D, layer_size: Vector2, extras: Array) -> bool:
	if not _alpha_probe_uploaded:
		var mask := Image.create_empty(512, 256, false, Image.FORMAT_RGBA8)
		var backdrop := Image.create_empty(256, 256, false, Image.FORMAT_RGBA8)
		for y in 256:
			for x in 512:
				var m := float(x) / 511.0 if y < 128 else (1.0 if Vector2(x - 256, y - 192).length() < 56.0 else 0.0)
				mask.set_pixel(x, y, Color(m, m, m, m)) # premultiplied white
			for x in 256:
				backdrop.set_pixel(x, y, Color(0.9, 0.1, 0.1) if (x / 32 + y / 32) % 2 == 0 else Color(1.0, 0.85, 0.1))
		for job in [[VideoLayer.MAGNIFIER_SLOT, mask], [VideoLayer.PICTURE_SLOT, backdrop]]:
			var texture := ImageTexture.create_from_image(job[1])
			if not platform.create_layer_image(job[0], job[1].get_width(), job[1].get_height(), 1, true) \
				or platform.acquire_layer_image(job[0]) <= 0: return false
			var copied: bool = platform.copy_layer_texture(job[0], RenderingServer.texture_get_native_handle(texture.get_rid()))
			if not platform.release_layer_image(job[0], false) or not copied: return false
		_alpha_probe_uploaded = true
		video_layer.invalidate()
		DiagnosticLog.record("alpha_probe_uploaded", {"mode": alpha_probe})
	var shape := video_layer.layer_values(self, origin, VideoLayer.SURFACE, layer_size)
	if shape.size() != VideoLayer.STRIDE: return false # one flat mono layer only
	var mirror := active_mirror()
	var layers := [[VideoLayer.MAGNIFIER_SLOT, Vector2(512, 256), VideoLayer.MASK_WRITE | VideoLayer.SOURCE_ALPHA, VideoLayer.MASK_ORDER]]
	if alpha_probe == 2: layers.append([VideoLayer.PICTURE_SLOT, Vector2(256, 256), VideoLayer.OPAQUE, VideoLayer.MASK_ORDER - 1])
	for layer in layers:
		var values := shape.duplicate()
		values[9] = 0; values[10] = 0; values[11] = layer[1].x; values[12] = layer[1].y
		values[17] = 1.0 if mirror.x == mirror.y else 0.0
		values[19] = VideoLayer.PICTURE
		for i in 3: values[20 + i] = 1.0; values[23 + i] = 0.0
		values[26] = layer[0]; values[27] = layer[2]
		extras.append({"values": values, "order": layer[3]})
	return true

## Use the same physical eye for all subtitle shapes, independent of video eye order.
func _subtitle_layer_extras(origin: XROrigin3D) -> Array:
	var extras := _prepare_subtitle_layers(origin)
	for extra in extras:
		extra.values[1] = effective_subtitle_eye() # OpenXR eyeVisibility, including cylinders and below-screen quads.
	return extras

func _prepare_subtitle_layers(origin: XROrigin3D) -> Array:
	_subtitle_on_layer = false
	_flat_subtitle_on_layer = false
	if not _layer_session and not _layer_seek_hold and _feather_needs_eye_buffer(): return []
	if depth_subtitles_below():
		_sync_depth_subtitles()
		var extras: Array = _depth_subtitles.layer_extras(origin)
		_subtitle_on_layer = not extras.is_empty()
		return extras
	if geometry == Geometry.Geometry.FLAT:
		if caption and caption.visible and not caption.text.is_empty(): return _flat_text_layer_extras(origin)
		return _bitmap_layer_extras(origin)
	# An immersive caption's projected plane is a quad in space. The canvas reaches the
	# swapchain one frame after each redraw; the previous copy stays up meanwhile.
	if not (_layer_session or _frame_picture or _fisheye_picture or _chroma_picture or _processed_picture) or _subtitle_layer_failed \
		or material.get_shader_parameter("subtitle_enabled") != true or not projected_subtitles or not projected_subtitles.viewport \
		or not PlatformMethods.supports(platform, "copy_layer_texture"):
		return []
	var to_patch: Variant = material.get_shader_parameter("subtitle_world_to_patch")
	if not to_patch is Transform3D: return []
	_check_subtitle_generation()
	var canvas: SubViewport = projected_subtitles.viewport
	var version: int = projected_subtitles.version
	if version != _subtitle_layer_version:
		if _subtitle_copy_after < 0: _subtitle_copy_after = Engine.get_frames_drawn() + 1
		if Engine.get_frames_drawn() > _subtitle_copy_after:
			_subtitle_copy_after = -1
			if not _copy_subtitle_canvas(canvas):
				_subtitle_layer_failed = true
				DiagnosticLog.record("subtitle_layer_failed", {"version": version, "size": [canvas.size.x, canvas.size.y]})
				return []
			_subtitle_layer_version = version
	if _subtitle_layer_version < 0: return []
	var pose := (to_patch as Transform3D).affine_inverse()
	var extent: Variant = material.get_shader_parameter("subtitle_patch_half_extent")
	var half: float = extent if extent != null else 0.35
	var size := Vector2.ONE * half * 2.0 * pose.basis.x.length()
	_subtitle_on_layer = true
	return [{"values": video_layer.quad_values(origin, pose, size, VideoLayer.SUBTITLE_SLOT, Vector2(canvas.size)),
		"order": VideoLayer.OVERLAY_ORDER}]

func _flat_text_layer_extras(origin: XROrigin3D) -> Array:
	if not (_layer_session or _frame_picture or _chroma_picture or _processed_picture or _binding.warped) or _subtitle_layer_failed \
		or not panel.visible or not video_layer.available() or not video_layer.supports(Geometry.Geometry.FLAT, false) \
		or not PlatformMethods.supports(platform, "copy_layer_texture"):
		return []
	var eyes := pip.compositor.main_eyes if _processed_picture else (2 if stereo_sbs or _binding.warped else 1)
	if video_layer.capacity() < eyes + 1: return []
	_check_subtitle_generation()
	if not _flat_subtitle_canvas:
		_flat_subtitle_canvas = FlatSubtitleCanvas.new()
		add_child(_flat_subtitle_canvas)
	# A changed cue must never submit the old capture.
	if not _flat_subtitle_canvas.request_layer(caption, video_layer.runtime_image_size, effective_subtitle_eye(), subtitle_backdrop): return []
	if not _flat_subtitle_canvas.fits_surface(caption, flat_subtitle_plane(), _upright_subtitle_size()): return []
	if _flat_subtitle_layer_version != _flat_subtitle_canvas.version:
		_subtitle_layer_version = -1
		if not _copy_subtitle_canvas(_flat_subtitle_canvas.viewport):
			_subtitle_layer_failed = true
			DiagnosticLog.record("subtitle_layer_failed", {"flat_text": true})
			return []
		_flat_subtitle_layer_version = _flat_subtitle_canvas.version
	var values := video_layer.quad_values(origin, _flat_subtitle_canvas.pose(caption),
		_flat_subtitle_canvas.physical_size(caption), VideoLayer.SUBTITLE_SLOT, Vector2(_flat_subtitle_canvas.viewport.size))
	# Subtitle filtering follows the requested sampling quality, without video sharpening.
	values[18] = [0, VideoLayer.NORMAL_SUPER_SAMPLING, VideoLayer.QUALITY_SUPER_SAMPLING][clampi(video_layer.supersampling, 0, 2)] if video_layer._settings else 0
	_subtitle_on_layer = true; _flat_subtitle_on_layer = true
	return [{"values": values, "order": VideoLayer.OVERLAY_ORDER}]

func _check_subtitle_generation() -> void:
	if video_layer.generation != _subtitle_layer_generation:
		_subtitle_layer_generation = video_layer.generation # a new session dropped the swapchain
		_subtitle_layer_version = -1
		_flat_subtitle_layer_version = -1
		_bitmap_layer_texture = null
		_bitmap_layer_size = Vector2i.ZERO

## Flat-screen PGS: the cue's rectangle of the subtitle surface (the screen, kept upright when it
## rolls) as its own layer. The eye-buffer surface covered the whole screen for a strip of text.
func _bitmap_layer_extras(origin: XROrigin3D) -> Array:
	if not cylinder_layer_compatible() or (screen_curve > 0.0 and effective_curve_mode() != "horizontal"): return []
	var texture: ImageTexture = bitmap_subtitles.texture
	var rect: Variant = material.get_shader_parameter("bitmap_subtitle_rect")
	if not (_layer_session or _frame_picture or _chroma_picture or _processed_picture or _binding.warped) or _subtitle_layer_failed or texture == null or not rect is Vector4 \
		or material.get_shader_parameter("bitmap_subtitle_enabled") != true or material.get_shader_parameter("rotation_degrees") not in [null, 0] \
		or not PlatformMethods.supports(platform, "copy_layer_texture"):
		return []
	_check_subtitle_generation()
	var size := Vector2i(texture.get_size())
	if texture != _bitmap_layer_texture:
		# Buckets of 256 x 64 pixels: most cues reuse the swapchain of the one before.
		var bucket := Vector2i(ceili(size.x / 256.0) * 256, ceili(size.y / 64.0) * 64).max(_bitmap_layer_size)
		if not _copy_bitmap_cue(bucket):
			_subtitle_layer_failed = true
			DiagnosticLog.record("subtitle_layer_failed", {"bitmap": [size.x, size.y], "bucket": [bucket.x, bucket.y]})
			return []
		_bitmap_layer_texture = texture
		_bitmap_layer_size = bucket
	# The cue's part of the surface, clipped to it as the surface clipped it.
	var upright_size := _upright_subtitle_size()
	var upright_rect := _upright_bitmap_rect(rect, upright_size)
	var cue := Rect2(upright_rect.x, upright_rect.y, upright_rect.z, upright_rect.w)
	var shown := cue.intersection(Rect2(0, 0, 1, 1))
	if not shown.has_area(): return []
	var start := ((shown.position - cue.position) / cue.size * Vector2(size)).round()
	var pixels := Rect2(start, ((shown.end - cue.position) / cue.size * Vector2(size)).round() - start)
	var pose := flat_subtitle_plane()
	var scale := Vector2(pose.basis.x.length(), pose.basis.y.length())
	pose.basis = pose.basis.orthonormalized()
	var screen := upright_size * scale
	var middle := (shown.get_center() - Vector2(0.5, 0.5)) * screen
	var extent := shown.size * screen
	var values: PackedFloat32Array
	var image := Vector2(_bitmap_layer_size)
	if screen_curve > 0.0:
		var radius := _curve_radius() * scale.x
		# The mesh bends towards the viewer from the panel origin; the cylinder centre sits on that axis.
		pose.origin += pose.basis * Vector3(0, -middle.y, radius)
		pose.basis = pose.basis * Basis(Vector3.UP, -middle.x / radius)
		values = video_layer.cylinder_values(origin, pose, radius, extent.x / radius, extent.x / extent.y,
			VideoLayer.SUBTITLE_SLOT, image, pixels)
	else:
		pose.origin += pose.basis * Vector3(middle.x, -middle.y, 0)
		values = video_layer.quad_values(origin, pose, extent, VideoLayer.SUBTITLE_SLOT, image, pixels)
	_subtitle_on_layer = true
	return [{"values": values, "order": VideoLayer.OVERLAY_ORDER}]

## The cue's premultiplied pixels at the top left of a transparent bucket-sized image, copied once.
func _copy_bitmap_cue(bucket: Vector2i) -> bool:
	_subtitle_layer_version = -1 # the immersive canvas no longer is in the swapchain
	_flat_subtitle_layer_version = -1
	var cue: Image = bitmap_subtitles.image
	if cue == null or cue.is_empty(): return false
	if cue.get_format() != Image.FORMAT_RGBA8: cue.convert(Image.FORMAT_RGBA8)
	var padded := Image.create_empty(bucket.x, bucket.y, false, Image.FORMAT_RGBA8)
	padded.blit_rect(cue, Rect2i(Vector2i.ZERO, cue.get_size()), Vector2i.ZERO)
	if _subtitle_texture and Vector2i(_subtitle_texture.get_size()) == bucket: _subtitle_texture.update(padded)
	else: _subtitle_texture = ImageTexture.create_from_image(padded)
	if not platform.create_layer_image(VideoLayer.SUBTITLE_SLOT, bucket.x, bucket.y, 1, false): return false
	if platform.acquire_layer_image(VideoLayer.SUBTITLE_SLOT) <= 0: return false
	var copied: bool = platform.copy_layer_texture(VideoLayer.SUBTITLE_SLOT, RenderingServer.texture_get_native_handle(_subtitle_texture.get_rid()))
	return platform.release_layer_image(VideoLayer.SUBTITLE_SLOT, false) and copied

func _copy_subtitle_canvas(canvas: SubViewport) -> bool:
	_bitmap_layer_texture = null; _bitmap_layer_size = Vector2i.ZERO # the PGS cue no longer is in the swapchain
	_flat_subtitle_layer_version = -1
	var size := Vector2i(canvas.size)
	if not platform.create_layer_image(VideoLayer.SUBTITLE_SLOT, size.x, size.y, 1, false): return false
	# A viewport texture has no GL texture of its own in this renderer: read the canvas back once per
	# cue into a plain texture (on caption changes only) and copy that.
	var image := canvas.get_texture().get_image()
	if image == null or image.is_empty(): return false
	if image.get_format() != Image.FORMAT_RGBA8: image.convert(Image.FORMAT_RGBA8)
	if _subtitle_texture and Vector2i(_subtitle_texture.get_size()) == image.get_size(): _subtitle_texture.update(image)
	else: _subtitle_texture = ImageTexture.create_from_image(image)
	if platform.acquire_layer_image(VideoLayer.SUBTITLE_SLOT) <= 0: return false
	var copied: bool = platform.copy_layer_texture(VideoLayer.SUBTITLE_SLOT, RenderingServer.texture_get_native_handle(_subtitle_texture.get_rid()))
	return platform.release_layer_image(VideoLayer.SUBTITLE_SLOT, false) and copied

## 2D->3D: the bridge's stereo pair of each frame, copied into the picture layer once per pair.
## Picture quality mode draws the pair there instead: each eye denoised, enlarged and sharpened on its
## own, and graded. Its settings redraw the pair on show, so a paused picture follows the sliders.
## Until the model's first map (shader parallax) the frame stays in the eye buffers.
func _show_depth_picture(origin: XROrigin3D, extras: Array = []) -> bool:
	var ticket := _binding.ticket
	var quality := _quality_wanted() and PlatformMethods.supports(platform, "enhance_layer_texture") \
		and _depth_quality_failed != media.session_id
	if not _binding.warped or geometry != Geometry.Geometry.FLAT or _feather_needs_eye_buffer() or not video_layer.available() \
		or not video_layer.supports_surface(self) or not (quality or video_layer.grades(color_grade)) \
		or not PlatformMethods.supports(platform, "copy_layer_texture"):
		return false
	var source := Binding.warp_size(ticket)
	var look := _picture_values() if quality else PackedFloat32Array()
	var size := upscale_size(source, _upscale_kind(), 2, 1, int(look[13])) \
		if quality and look[13] > 0.5 and _depth_upscale_failed != media.session_id else source
	var token := int(ticket.get("slot_token", 0))
	if quality and look[19] > 0.5 and _pair_failed != media.session_id:
		var drawn := _interpolate_pair(ticket, source, size, look)
		if drawn == PAIR_FAILED: return false
		if drawn == PAIR_DRAWN:
			return video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(_depth_picture_size), 1, Vector2.ZERO, Vector4(0, 0, 1, 1),
				VideoLayer.OPAQUE, extras)
	var stamp := [quality, size, look, _binding.warp_revision]
	if token != _picture_token or _picture_refresh > 0 or stamp != _depth_picture_look:
		_picture_refresh = maxi(0, _picture_refresh - 1)
		var warp := int(ticket.get("warp_texture_id", 0))
		size = _depth_picture_image(source, size) if warp > 0 else Vector2i.ZERO
		stamp[1] = size
		if size == Vector2i.ZERO or platform.acquire_layer_image(VideoLayer.PICTURE_SLOT) <= 0:
			return false
		var copied: bool = platform.enhance_layer_texture(VideoLayer.PICTURE_SLOT, warp, source.x, source.y, 2, 1,
			look[0], _look_grade(look), look[17], look[18]) if quality \
			else platform.copy_layer_texture(VideoLayer.PICTURE_SLOT, warp)
		if not platform.release_layer_image(VideoLayer.PICTURE_SLOT, false) or not copied:
			if quality:
				# This session keeps its pairs as the bridge drew them.
				_depth_quality_failed = media.session_id
				DiagnosticLog.record("depth_quality_failed", {"source": [source.x, source.y], "size": [size.x, size.y]})
			return false
		_picture_token = token
		_depth_picture_look = stamp
		_depth_quality_drawn = quality
		_depth_picture_size = size
		if _pair_frame >= 0 and token == _pair_token and _pair_timeline != null:
			_count_pair_output(_pair_timeline.pushed() - 1, 0.0)
	return video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(size), 1, Vector2.ZERO, Vector4(0, 0, 1, 1),
		VideoLayer.OPAQUE, extras)

## The picture layer's swapchain for a pair shown at `size`; a runtime may refuse an enlarged one, and
## the session then shows its pairs at their own size. Returns the size made, or zero.
func _depth_picture_image(source: Vector2i, size: Vector2i) -> Vector2i:
	var created: bool = platform.create_layer_image(VideoLayer.PICTURE_SLOT, size.x, size.y, 1, false)
	if not created and size != source:
		DiagnosticLog.record("depth_upscale_failed", {"source": [source.x, source.y], "size": [size.x, size.y]})
		_depth_upscale_failed = media.session_id
		size = source
		created = platform.create_layer_image(VideoLayer.PICTURE_SLOT, size.x, size.y, 1, false)
	if not created: return Vector2i.ZERO
	if Vector2i(video_layer.picture_size) != size:
		video_layer.invalidate() # a new swapchain for this size
		video_layer.picture_size = Vector2(size)
	return size

const PAIR_IDLE := 0 # nothing between two pairs to show now: the pair on show is drawn as without interpolation
const PAIR_DRAWN := 1
const PAIR_FAILED := -1 # no picture image

## This refresh's picture between two converted frames or two of the bridge's stereo pairs, drawn
## into the picture layer with the mode's sharpening and grade (the native side keeps a copy of each pair
## as it comes and the motion between them, each eye on its own; frame_interp.cpp). The timeline is
## PairInterpolation's. A pause ends in the newest pair, which the caller then draws as ever: it is the
## one the bridge redraws when the depth's strength changes.
func _interpolate_pair(ticket: Dictionary, source: Vector2i, size: Vector2i, look: PackedFloat32Array, mono := false) -> int:
	var display := video_layer.predicted_display_ns()
	var period := video_layer.refresh_period_ns()
	var texture := int(ticket.get("color_texture_id" if mono else "warp_texture_id", 0))
	if display <= 0 or period <= 0 or texture <= 0: return PAIR_IDLE
	if _pair_timeline == null or _pair_session != media.session_id:
		if _pair_frame >= 0: _stop_pair_interpolation()
		_pair_timeline = PairInterpolation.new()
		_pair_session = media.session_id; _pair_token = -1; _pair_stamp = []; _pair_drawn = Vector2i.ZERO
		_pair_output_id = -1
		_pair_delay_ms = 0.0 # the plugin's delay is the session's
	if _pair_timeline.overloaded: return PAIR_IDLE
	var direct := size == source and PlatformMethods.supports(platform, "interpolate_pair_show")
	# Do not blend a rewarped pair with copies made for the old visible edges.
	if _pair_frame >= 0 and (direct != _pair_direct or (not mono and _pair_warp_revision != _binding.warp_revision)):
		_stop_pair_interpolation()
	_pair_direct = direct
	_pair_warp_revision = _binding.warp_revision
	_pair_frame = Engine.get_process_frames()
	var grade := _look_grade(look)
	var token := int(ticket.get("slot_token", 0))
	if token != _pair_token:
		_pair_token = token
		var ids := _pair_timeline.push(int(ticket.get("pts_us", 0)), display, period, playback_speed)
		var kept: bool
		if mono:
			kept = platform.interpolate_frame_push(texture, source.x, source.y, ids.x, ids.y, direct, look[0], grade, look[17], look[18])
		elif direct:
			kept = platform.interpolate_pair_push_enhanced(texture, source.x, source.y, ids.x, ids.y, look[0], grade, look[17], look[18])
		else:
			kept = platform.interpolate_pair_push(texture, source.x, source.y, ids.x, ids.y)
		if not kept:
			_pair_failed = media.session_id
			DiagnosticLog.record("pair_interpolation_failed", {"source": [source.x, source.y], "step": "push"})
			_stop_pair_interpolation()
			return PAIR_IDLE
	_send_pair_delay(_pair_timeline.delay_ns / 1e6)
	var pick := _pair_timeline.pick(display, playback_speed)
	if pick.is_empty() or pick.settled:
		if not _pair_stamp.is_empty():
			_pair_stamp = []
			_picture_token = -1 # the layer holds a picture of this function's: the caller draws the pair over it
		return PAIR_IDLE
	# Kept as finished pictures, the pairs carry the look they came with: a slider reaches the next pairs.
	var stamp := [pick.before, pick.after, pick.phase, size, PackedFloat32Array() if direct else look]
	var due := _pair_timeline.output_due(display, picture_interpolation_limit)
	if stamp != _pair_stamp and (due or _pair_stamp.is_empty() or _pair_stamp[3] != size):
		size = _depth_picture_image(source, size) if not mono else _frame_picture_image(size)
		if size == Vector2i.ZERO or platform.acquire_layer_image(VideoLayer.PICTURE_SLOT) <= 0: return PAIR_FAILED
		stamp[3] = size
		var phase := -1.0
		var drawn: bool
		if direct and PlatformMethods.supports(platform, "interpolate_pair_show_phase"):
			phase = platform.interpolate_pair_show_phase(VideoLayer.PICTURE_SLOT, pick.before, pick.after, pick.phase)
			drawn = phase >= 0.0
		elif not direct and PlatformMethods.supports(platform, "interpolate_pair_draw_phase"):
			phase = platform.interpolate_pair_draw_phase(VideoLayer.PICTURE_SLOT, pick.before, pick.after, pick.phase,
				source.x, source.y, look[0], grade, look[17], look[18])
			drawn = phase >= 0.0
		else:
			# Older plugins can draw the picture but cannot identify a fallback to a source frame.
			drawn = platform.interpolate_pair_show(VideoLayer.PICTURE_SLOT, pick.before, pick.after, pick.phase) if direct \
				else platform.interpolate_pair_draw(VideoLayer.PICTURE_SLOT, pick.before, pick.after, pick.phase, source.x, source.y,
					look[0], grade, look[17], look[18])
		if not platform.release_layer_image(VideoLayer.PICTURE_SLOT, false) or not drawn:
			_pair_failed = media.session_id
			DiagnosticLog.record("pair_interpolation_failed", {"source": [source.x, source.y], "size": [size.x, size.y], "step": "draw"})
			_stop_pair_interpolation()
			_picture_token = -1
			return PAIR_IDLE
		_pair_stamp = stamp
		_picture_token = -1
		if mono:
			_frame_picture_look = []
			_frame_quality_drawn = true
			_frame_picture_size = size
			_picture_upscaled = size != source
		else:
			_depth_picture_look = []
			_depth_quality_drawn = true
			_depth_picture_size = size
		if phase >= 1.0: _count_pair_output(pick.after, 0.0)
		elif phase >= 0.0: _count_pair_output(pick.before, phase)
	_pair_timeline.paced(display, period)
	if not mono and media.playback.has("depth_updates"):
		_pair_timeline.depth_counts(int(media.playback.depth_updates), int(media.playback.get("captured_frames", 0)))
	if _pair_timeline.overloaded:
		DiagnosticLog.record("pair_interpolation_overloaded", {"source": [source.x, source.y], "size": [size.x, size.y],
			"depth": _pair_timeline.depth_starved, "depth_share": _pair_timeline.depth_share})
		_send_pair_delay(0.0)
	return PAIR_DRAWN

func _count_pair_output(id: int, phase: float) -> void:
	if id == _pair_output_id and phase == _pair_output_phase: return
	_pair_output_id = id
	_pair_output_phase = phase
	_pair_drawn += Vector2i(1, 1 if phase > 0.0 else 0)

func _output_epoch() -> Array:
	return [media.session_id, media.generation, server_playback.seek_serial, control.sequence, depth_requested, playback_speed, picture_interpolation_limit]

## Counts and their observation time travel together: copy status arrives in snapshots from Android.
func interpolation_sample(now: int) -> Dictionary:
	if not picture_quality or not picture_interpolation or local_uri.is_empty() or media.state in ["closed", "failed", "ended"]: return {}
	var blocker := picture_interpolation_blocker()
	var details: Dictionary = media.playback.get("details", {})
	var state := "playing"
	if blocker == "load": state = "stopped"
	elif not blocker.is_empty(): state = "unavailable"
	elif not interpolation_speed_fits(): state = "speed"
	elif media.state == "paused" or not requested_play: state = "paused"
	elif str(details.get("paused_for_cache", "")) in ["yes", "true"]: state = "buffering"
	elif media.state != "playing" or _waiting_first or control.pending or control.in_flight > 0 or _scrub_hold: state = "waiting"
	var sample := {"open": picture_open_id, "epoch": _output_epoch(),
		"state": state, "source": str(details.get("container_fps", "")).to_float()}
	if state != "playing": return sample
	if depth_requested or _converted_frame_interpolation():
		if _pair_frame < 0 or _pair_session != media.session_id or not video_layer_shown: return sample
		sample.merge({"total": _pair_drawn.x, "between": _pair_drawn.y, "time": now})
	else:
		var copy: Variant = media.playback.get("layer_copy")
		if copy is Dictionary and copy.get("interpolating", false) and copy.has("output_frames"):
			sample.merge({"total": int(copy.output_frames), "between": int(copy.between), "time": int(copy.sample_ms)})
	return sample

## Sample only on the menu's existing value pass. A zero rate means that no complete, uninterrupted
## interval is available. Keep the source and shown dimensions useful even while paused.
const InterpolationFeedback := preload("res://scripts/interpolation_feedback.gd")
var _bar_epoch: Array = []
var _bar_frames := 0
var _bar_time := 0
var _bar_sampled := 0
var _bar_fps := 0

func menu_output_fps(feedback: InterpolationFeedback, now := Time.get_ticks_msec()) -> int:
	var details: Dictionary = media.playback.get("details", {})
	if not _quality_wanted() or not requested_play or media.state != "playing" or _waiting_first or _scrub_hold or control.pending or control.in_flight > 0 \
			or str(details.get("paused_for_cache", "")) in ["yes", "true"]:
		_bar_epoch.clear()
		return 0
	var epoch := _output_epoch()
	if picture_interpolating():
		_bar_epoch.clear()
		return feedback.output_fps(picture_open_id, epoch, now)
	var at := now
	var total := media.frame_counter
	if _binding.layer:
		var copy: Variant = media.playback.get("layer_copy")
		if copy is Dictionary and copy.has("output_frames") and copy.has("sample_ms"):
			# Count new frames, not repeated swaps of a held picture.
			epoch.append("copy")
			total = int(copy.output_frames)
			at = int(copy.sample_ms)
		else:
			# Direct decoder surfaces report estimated frame numbers and drops in the MPV snapshot.
			epoch.append("layer")
			total = presented_frames()
			at = int(details.get("observed_monotonic_ns", 0)) / 1000000
	if at <= 0 or total <= 0:
		_bar_epoch.clear()
		return 0
	var elapsed := at - _bar_time
	if epoch != _bar_epoch or total < _bar_frames or elapsed < 0 or elapsed > 2200 or now - _bar_sampled > 2200:
		_bar_fps = 0
	elif elapsed < 900:
		return _bar_fps if now - _bar_sampled < 1500 else 0
	else:
		_bar_fps = roundi((total - _bar_frames) * 1000.0 / elapsed)
	_bar_epoch = epoch
	_bar_frames = total
	_bar_time = at
	_bar_sampled = now
	return _bar_fps

func _pair_interpolation_report() -> Dictionary:
	return {"active": _pair_frame >= 0, "drawn": _pair_drawn.x, "between": _pair_drawn.y, "delay_ms": _pair_delay_ms,
		"pairs": _pair_timeline.pushed() if _pair_timeline else 0, "held": _pair_timeline.frames.size() if _pair_timeline else 0,
		"overloaded": _pair_timeline != null and _pair_timeline.overloaded, "failed": _pair_failed == media.session_id,
		"direct": _pair_direct, "depth_starved": _pair_timeline != null and _pair_timeline.depth_starved,
		"depth_share": _pair_timeline.depth_share if _pair_timeline else 1.0,
		"missed": [_pair_timeline.missed_total, _pair_timeline.paced_total, _pair_timeline.last_window] if _pair_timeline else []}

## For the logs users send: what frame interpolation did, every ten seconds while it is asked for. It is
## a Beta, and on PICO its timing is a guess (Meta's latch lead): these lines are how it gets judged there.
const INTERPOLATION_LOG_MS := 10_000
const COPY_LOG_KEYS := ["arrived", "drawn", "between", "late", "failed", "interpolating", "interpolation_delay_ms",
	"interpolation_overloaded", "interpolation_unsupported", "estimate_gpu_ms", "between_gpu_ms", "gpu_ms", "latch_margin_ms",
	"after_latch", "display_ahead_ms", "display_estimated", "period_ms", "lead_ms", "output_width", "output_height", "enlarged",
	"pending_reads", "finish_fallbacks", "error"]
var _interpolation_logged_ms := -INTERPOLATION_LOG_MS

func _record_interpolation() -> void:
	if not picture_quality or not picture_interpolation or video_layer == null: return
	var now := Time.get_ticks_msec()
	if now - _interpolation_logged_ms < INTERPOLATION_LOG_MS: return
	_interpolation_logged_ms = now
	var entry := {"blocker": picture_interpolation_blocker(), "session_id": media.session_id, "depth": depth_requested,
		"limit_60": picture_interpolation_limit,
		"meta_latches": video_layer.cadence_supported, "copy_latches": video_layer.copy_cadence,
		"refresh_ms": video_layer.refresh_period_ns() / 1e6, "fps": str(media.playback.get("details", {}).get("container_fps", "")),
		"speed": playback_speed}
	if _converted_frame_interpolation():
		entry["converted"] = _pair_interpolation_report()
	elif depth_requested:
		entry["pairs"] = _pair_interpolation_report()
		entry["depth_updates"] = media.playback.get("depth_updates", -1)
		entry["captured_frames"] = media.playback.get("captured_frames", -1)
	var copy: Variant = media.playback.get("layer_copy")
	if not depth_requested and copy is Dictionary:
		var values := {}
		for key in COPY_LOG_KEYS: if copy.has(key): values[key] = copy[key]
		entry["copy"] = values
	Log.record("frame_interpolation", entry)

## An open menu is drawn beside the pictures in between and can cost them their refreshes, so a stop while it
## is up, or in the seconds its last windows reach back to, says nothing of the video alone: it is lifted
## once the menu is gone. A stop later than that stays, so a video the headset cannot keep up with stops.
const MENU_LOAD_MS := 5_000
const MENU_GONE_MS := 400
var _menu_seen_ms := -MENU_LOAD_MS
var _overload_seen := false
var _overload_by_menu := false

func follow_menu(open: bool, now: int) -> void:
	if open: _menu_seen_ms = now
	if not _interpolation_overloaded():
		_overload_seen = false; _overload_by_menu = false
		return
	if not _overload_seen:
		_overload_seen = true
		_overload_by_menu = now - _menu_seen_ms < MENU_LOAD_MS
	if not _overload_by_menu or now - _menu_seen_ms < MENU_GONE_MS: return
	DiagnosticLog.record("interpolation_resumed_after_menu", {"session_id": media.session_id, "depth": depth_requested})
	retry_interpolation()
	_overload_seen = false; _overload_by_menu = false

## Stopped for falling behind, as against a GPU or driver that refused.
func _interpolation_overloaded() -> bool:
	if not picture_quality or not picture_interpolation or picture_interpolation_blocker() != "load": return false
	if depth_requested or _frame_picture: return _pair_failed != media.session_id and _pair_timeline != null and _pair_timeline.overloaded
	var copy: Variant = media.playback.get("layer_copy")
	return copy is Dictionary and copy.get("interpolation_overloaded", false) and not copy.get("interpolation_unsupported", false)

## Frame interpolation stopped for this video (the headset fell behind, or its GPU refused): the user
## turning it on again, after easing the load elsewhere, tries again instead of reopening the video.
func retry_interpolation() -> void:
	if picture_interpolation_blocker() != "load": return
	if _pair_failed == media.session_id or (_pair_timeline != null and _pair_timeline.overloaded):
		_stop_pair_interpolation()
		_pair_timeline = null; _pair_failed = 0
	if PlatformMethods.supports(platform, "retry_layer_interpolation"): platform.retry_layer_interpolation()
	# The copy's stats say so until they are read again.
	var copy: Variant = media.playback.get("layer_copy")
	if copy is Dictionary: copy.interpolation_overloaded = false; copy.interpolation_unsupported = false
	DiagnosticLog.record("interpolation_retried", {"session_id": media.session_id, "depth": depth_requested})

func _send_pair_delay(ms: float) -> void:
	if is_equal_approx(ms, _pair_delay_ms) or not PlatformMethods.supports(platform, "set_mpv_pair_delay"): return
	if platform.set_mpv_pair_delay(media.session_id, ms) or ms == 0.0: _pair_delay_ms = ms

## The pairs are shown as they come again: the audio's delay goes and the native copies are freed.
func _stop_pair_interpolation() -> void:
	_pair_frame = -1; _pair_token = -1
	if _pair_timeline != null: _pair_timeline.clear()
	if not _pair_stamp.is_empty():
		_pair_stamp = []
		_picture_token = -1
	_send_pair_delay(0.0)
	if PlatformMethods.supports(platform, "interpolate_pair_release"): platform.interpolate_pair_release()

## Profile 5 and software decode cannot use the decoder surface; MPV normalizes their colour and
## orientation into RGBA frames. Each new frame is copied into the picture layer once, instead of the
## frame being sampled into both eye buffers every display frame. Same presentation rules as the surface.
func _frame_picture_wanted() -> bool:
	var ticket := _binding.ticket
	return not _frame_picture_failed and not ticket.is_empty() and not _binding.layer and not _binding.warped and not _feather_needs_eye_buffer() \
		and int(ticket.get("session_id", 0)) == media.session_id and media.state != "failed" \
		and str(ticket.get("color_target", "")) != "external" and int(ticket.get("color_texture_id", 0)) > 0 \
		and not local_uri.is_empty() and (local_uri == _layer_blocked_uri or (_cast_frame_copy and cast_token > 0)) \
		and layer_enabled and video_layer.available() and not alpha_requested and not depth_requested and not packed_file and not chroma.wanted() \
		and (_frame_quality() or video_layer.grades(color_grade)) and video_layer.supports_surface(self) \
		and PlatformMethods.supports(platform, "copy_layer_texture")

func _frame_picture_image(size: Vector2i) -> Vector2i:
	# A runtime may refuse a large swapchain (XR2 Gen 1 headsets): this file stays in the eye buffers.
	if not platform.create_layer_image(VideoLayer.PICTURE_SLOT, size.x, size.y, 1, false):
		_frame_picture_failed = true
		DiagnosticLog.record("frame_picture_failed", {"stage": "create", "size": [size.x, size.y]})
		return Vector2i.ZERO
	if Vector2i(video_layer.picture_size) != size:
		video_layer.invalidate()
		video_layer.picture_size = Vector2(size)
	return size

func _show_frame_picture(origin: XROrigin3D, extras: Array) -> bool:
	var ticket := _binding.ticket
	var source := Vector2i(int(ticket.width), int(ticket.height))
	var token := int(ticket.get("slot_token", 0))
	# Picture quality mode draws the frame itself: enlarged where super resolution has room, sharpened and
	# graded. Its settings redraw the frame on show, so a paused picture follows the sliders.
	var quality := _frame_quality()
	var look := _picture_values() if quality else PackedFloat32Array()
	# Anime4K in place of the denoising and super resolution: the picture is the size its doublings make.
	var networks := _anime4k_values(source) if quality else PackedFloat32Array()
	var size := Vector2i(source.x << int(networks[2]), source.y << int(networks[2])) if not networks.is_empty() \
		else upscale_size(source, _upscale_kind(), 2 if stereo_sbs and not top_bottom else 1, 2 if stereo_sbs and top_bottom else 1,
		int(look[13])) if quality and look[13] > 0.5 else source
	if quality and look[19] > 0.5 and _converted_frame_interpolation():
		var drawn := _interpolate_pair(ticket, source, size, look, true)
		if drawn == PAIR_FAILED: return false
		if drawn == PAIR_DRAWN:
			return video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(size), -1, Vector2.ZERO, Vector4(0, 0, 1, 1),
				VideoLayer.OPAQUE, extras)
	var stamp := [quality, size, look]
	if token != _picture_token or stamp != _frame_picture_look:
		var start_us := Time.get_ticks_usec() if _yvr_openxr and _spatial_video else 0
		if _frame_picture_image(size) == Vector2i.ZERO or platform.acquire_layer_image(VideoLayer.PICTURE_SLOT) <= 0:
			return false
		var copied: bool = false
		if not networks.is_empty():
			# The networks' result is kept by the frame's token: a slider moved on a paused frame does not run them again.
			copied = platform.enhance_layer_texture_plugin(VideoLayer.PICTURE_SLOT, int(ticket.color_texture_id), source.x, source.y, 1, 1,
				look[0], _look_grade(look), look[17], look[18], networks, token)
		elif quality:
			copied = platform.enhance_layer_texture(VideoLayer.PICTURE_SLOT, int(ticket.color_texture_id), source.x, source.y,
				2 if stereo_sbs and not top_bottom else 1, 2 if stereo_sbs and top_bottom else 1, look[0], _look_grade(look), look[17], look[18])
		else:
			copied = platform.copy_layer_texture(VideoLayer.PICTURE_SLOT, int(ticket.color_texture_id))
		if not platform.release_layer_image(VideoLayer.PICTURE_SLOT, false) or not copied:
			_frame_picture_failed = true
			DiagnosticLog.record("frame_picture_failed", {"stage": "enhance" if quality else "copy", "size": [size.x, size.y]})
			return false
		if start_us > 0:
			spatial_layer_us += Time.get_ticks_usec() - start_us
			spatial_layer_frames += 1
		_picture_token = token
		# Drawn without Anime4K while its networks are linked: drawn again next frame, also when paused.
		var linking: bool = not networks.is_empty() and PlatformMethods.supports(platform, "anime4k_picture_pending") 			and platform.anime4k_picture_pending()
		_frame_picture_look = [] if linking else stamp
		_frame_quality_drawn = quality
		_frame_picture_size = size; _picture_upscaled = size != source
		if _pair_frame >= 0 and token == _pair_token and _pair_timeline != null:
			_count_pair_output(_pair_timeline.pushed() - 1, 0.0)
	return video_layer.show(self, origin, VideoLayer.PICTURE, Vector2(size), -1, Vector2.ZERO, Vector4(0, 0, 1, 1),
		VideoLayer.OPAQUE, extras)

## Same file and position, decoded for Godot's shader (Alpha, 2D->3D, fisheye, grading, Profile 5).
func _reopen_on_eye_buffer(position_ms: int, trigger: String = "", preserve_frame: bool = true) -> void:
	if local_uri != _layer_blocked_uri:
		_layer_return_uri = local_uri
	_reopen_at(position_ms, false, trigger, preserve_frame)

## Reopen the shown file at its position (layer: may decode into the compositor layer).
## trigger: the caller, for the exported log only.
func _reopen_at(position_ms: int, layer: bool, trigger: String = "", preserve_frame: bool = true) -> void:
	if local_uri.begins_with("airplayvideo://"):
		_request_revision()
		return
	if local_uri.is_empty():
		return
	if preserve_frame and mode_transition.guard_reopen(position_ms, layer): return
	var position := position_ms if position_ms >= 0 else maxi(0, int(int(media.last_pair.get("pts_us", control.observed_position_ms * 1000)) / 1000))
	if position_ms < 0 and media.last_pair.is_empty(): position = maxi(position, int(media.playback.get("source_start_ms", 0)))
	var remember := _remember_file
	var mode_user_changed := _mode_user_changed
	var mode_memory_cleared := _mode_memory_cleared
	var persisted := _file_permission_persisted
	var eye := viewing_eye
	var alignment := Vector2(stereo_horizontal, stereo_vertical)
	var saved_auto_vertical := auto_vertical
	var saved_size := stereo_size
	var spatial := [_spatial_video, spatial_metadata(), spatial_auto_disparity]
	var view := [_view_basis, view_yaw, view_pitch, view_zoom, view_horizontal, view_vertical, _head_centered_projection]
	var rotation := base_screen_rotation
	var tilt := wrist_tilt
	var speed := playback_speed
	var tracks := _capture_track_choices()
	if _title_audio and _preferred_audio > 0 and int(tracks.get("audio", {}).get("id", 0)) == _preferred_audio:
		tracks.erase("audio") # The language was preferred, not this very track: ask the new title for it.
		_preferred_audio = 0
	_title_audio = false
	var narration_state := narration.capture_reopen()
	var encoding_state := _encoding_choices.duplicate()
	var listening_state := listening.capture_reopen()
	var timing := [_subtitle_timing_key, subtitle_delay]
	var whisper := audio_whisper
	var audio_step := file_volume_step
	var touched := _file_audio_touched
	var whisper_save := _whisper_remember or _whisper_restore_remember
	Log.record("video_layer_reopen", {"layer": layer, "trigger": trigger, "position_ms": position, "alpha": alpha_requested,
		"depth": depth_requested, "geometry": geometry, "compatible": media.playback.get("layer_compatible", true),
		"picture": picture_diagnostic(), "copy": _quality_wanted()})
	_eye_buffer_only = not layer
	var return_uri := _layer_return_uri
	var auto_subtitle := _subtitle_auto_pending # An internal reopen keeps an unfinished automatic choice.
	_network_interleave_next = _network_interleave_compat
	if _network_interleave_compat and PlatformMethods.supports(platform, "set_mpv_interleave_compat"):
		platform.set_mpv_interleave_compat(true)
	pip.reopening = true
	mode_transition.reopening = true
	var capture_reopened := open_local(local_uri, display_name, position, false, alpha_wanted(), "",
		{"web_handoff": _web_handoff, "bilibili_cid": danmaku.cid})
	mode_transition.reopening = false
	mode_transition.preparing()
	pip.reopening = false
	if not capture_reopened: pip.clear(); danmaku.close()
	if not capture_reopened: captures.stop()
	if capture_reopened:
		narration.restore_reopen(narration_state)
		_encoding_choices = encoding_state
		listening.restore_reopen(listening_state)
		audio_whisper = whisper; file_volume_step = audio_step; _file_audio_touched = touched
		_whisper_restore_pending = whisper > 0 or audio_step != 0 or whisper_save
		_whisper_restore_remember = whisper_save
		_subtitle_auto_pending = auto_subtitle
		_queue_track_restore(tracks)
		_subtitle_timing_key = timing[0]; subtitle_delay = timing[1]; subtitles.set_delay(subtitle_delay); _subtitle_delay_pending = true
		_remember_file = remember
		_mode_user_changed = mode_user_changed
		_mode_memory_cleared = mode_memory_cleared
		_file_permission_persisted = persisted
		viewing_eye = eye
		stereo_horizontal = alignment.x
		stereo_vertical = alignment.y
		auto_vertical = saved_auto_vertical
		stereo_size = saved_size
		_spatial_video = spatial[0]
		_spatial_metadata = spatial[1]
		spatial_auto_disparity = spatial[2]
		if is_spatial_video(): _complete_layout()
		_view_basis = view[0]
		view_yaw = view[1]
		view_pitch = view[2]
		view_zoom = view[3]
		view_horizontal = view[4]
		view_vertical = view[5]
		_head_centered_projection = view[6]
		screen_rotation = rotation
		wrist_tilt = tilt
		set_playback_speed(speed, false)
		_apply_stereo_view()
		_apply_geometry()
	_layer_return_uri = return_uri
	if not capture_reopened and mode_transition.active():
		if not mode_transition.recover():
			mode_transition.cancel()
			playback_failed.emit()

func _exit_tree() -> void:
	close_video()
	if is_instance_valid(caption) and caption.get_parent() != self:
		caption.queue_free()

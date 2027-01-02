extends "res://scripts/ray_menu.gd"
const FrameTimer := preload("res://scripts/frame_section_timer.gd")

## Bundled samples whose effect has not been tried yet: uri -> icons of the controls to point out
## (builtin_experience.gd GUIDES). Using any one of them is enough.
signal sample_guide_used(uri: String)
var sample_guides := {}

func _sample_control(target: int, icon: String, centre: Vector2, size: float, enabled: bool, tip: String, caption: String) -> void:
	_glyph(target, icon, centre, size, enabled, tip)
	# An effect already on needs no introduction: the same button would switch it off. A picture that opened in 3D
	# (automatic, after 3D was used on another one) still has its passthrough to show.
	if not enabled or section != 0 or not sample_guides.get(_state.get("source_uri", ""), []).has(icon) \
		or _state.get("alpha_requested", false) or _state.get("portrait_requested", false) \
		or (icon == "depth" and _state.get("depth_requested", false)): return
	_invite(_buttons.back(), caption)

func _consume_sample_control(target: int) -> void:
	if not _invited.any(func(button): return button.target == target): return
	var uri := str(_state.get("source_uri", ""))
	sample_guides.erase(uri)
	_invited.clear()
	sample_guide_used.emit(uri)

signal screen_lock_blocked(hand: String)
const ScreenLockMenu := preload("res://scripts/screen_lock_menu.gd")
var screen_lock_ui := ScreenLockMenu.new(self)

signal space_lock_blocked(hand: String)
const SpaceLockMenu := preload("res://scripts/space_lock_menu.gd")
var space_lock_ui := SpaceLockMenu.new(self)

func flash_screen_lock() -> void:
	screen_lock_ui.flash_until = Time.get_ticks_msec() + 1500
	refresh_values()

signal action_requested(operation: String)
signal favorite_requested
## Values refreshed in place (clock, icons, toggles): menu layers repaint only if the capture changed.
signal composition_values_changed
var favorite_provider: Callable
var _favorite_notice := ""
var _favorite_notice_until := 0
const FAVORITE := 980
const MUSIC_OPEN := 981
const CAPTURE := 982
const CAPTURE_PICTURE := 983
const CAPTURE_RECORD := 984
const PIP := 998000
const PIP_COUNT := 998010
const PipControls := preload("res://scripts/video_pip_controls.gd")
const PIP_ADD := PipControls.ADD
const PIP_CLOSE := PipControls.CLOSE
var _pip_open := false
var pip_controls := PipControls.new(self)
const DiscPanel := preload("res://scripts/disc_titles_panel.gd")
var disc_titles := DiscPanel.new(self)
var _capture_open := false
var _capture_hover_ms := 0
var _capture_leave_ms := 0
var _capture_time: Label3D
signal recent_requested
signal seek_requested(position_ms: int)
signal cast_requested(action: String)
var cast_state := {}
const CastPanel := preload("res://scripts/cast_panel.gd")
const CastCapabilities := preload("res://scripts/cast_capabilities.gd")

func _cast_allowed(operation: String) -> bool:
	return not _state.has("cast") or CastCapabilities.allows(_state.cast, operation)
signal bookmark_requested(operation: String, marker_id: String, scope: String)
signal bookmark_loop_requested(operation: String, payload: Dictionary, scope: String)
signal bookmark_mode_requested(mode: String, scope: String)
signal volume_requested(volume: float, muted: bool)
signal file_audio_requested(step: int, enhanced: bool, source_uri: String, session: int, commit: bool)
signal whisper_haptic(hand: String)
signal subtitle_requested(track_id: int)
signal secondary_subtitle_requested(track_id: int)
signal subtitle_files_requested
signal subtitle_search_requested(session: int, data: Dictionary)
signal subtitle_file_requested(filename: String)
signal subtitle_browse_requested
signal depth_strength_requested(strength: float)
signal adjustment_requested(key: String, value: Variant)
signal adjustment_committed
signal depth_strength_committed

const SEEK := 200
const BookmarkMenu := preload("res://scripts/bookmark_menu.gd")
var bookmarks := BookmarkMenu.new(self)
const ChoiceFields := preload("res://scripts/choice_fields.gd")
const SubtitleDepth := preload("res://scripts/subtitle_depth.gd")
const SubtitleStyle := preload("res://scripts/subtitle_style.gd")
const SubtitleTiming := preload("res://scripts/file_subtitle_timing.gd")
const NarrationSettings := preload("res://scripts/narration_settings.gd")
const Listening := preload("res://scripts/live_interpretation.gd")
const SpeechPicker := preload("res://scripts/modern_ui/speech_picker.gd")
const DownloadCard := preload("res://scripts/modern_ui/download_card.gd")
const AUDIO_CLOSE := 520
const AUDIO_UP := 521
const AUDIO_DOWN := 522
const AUDIO_ROW := 23000
const NARRATION_RETRY := 525
const NARRATION_PREVIEW := 526
const NARRATION_CLONE_START := 527
const SPEECH_OPEN := 6950
const SPEECH_BACK := 6951
const NARRATION_VOICES := 528
const SUBTITLE_GENERATE := 529
const SUBTITLE_TASK_CANCEL := 530
const SUBTITLE_TASKS := 531
const SUBTITLE_CACHE_DELETE := 532
const ClonePanel := preload("res://scripts/narration_clone_panel.gd")
var clone_panel := ClonePanel.new(self)
const AudioTiming := preload("res://scripts/file_audio_timing.gd")
var _audio_open := false
var _audio_offset := 0
var _audio_ids := {}
var _track_drag := {}
var _narration_busy: MeshInstance3D
var _listening_status: Label3D
var _audio_source := ""
var choices := ChoiceFields.new(self)
signal setting_requested(key: String, value: Variant)
const MODE := 120
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const MODE_PROJECTION := 130
const MODE_EAC := MODE_PROJECTION + 4
const MODE_STEREO := 140
const MODE_LENS := 150
const MODE_FS3D := MODE_STEREO + 7
const MODE_RECHECK := 157
## The video's own Alpha mask: a separate switch beside the projection choices.
const MODE_PACKED := 158
const MODE_REUSE := 159
const MODE_CHROMA := 170
const MODE_CHROMA_GREEN := 171
const MODE_CHROMA_BLUE := 172
const MODE_CHROMA_SIMILARITY := 174
const MODE_CHROMA_SMOOTHNESS := 175
const MODE_CHROMA_DESPILL := 176
const MODE_CHROMA_BLACK := 177
const MODE_CHROMA_PICK := 178
const MODE_CHROMA_COLORS := {MODE_CHROMA_GREEN: "green", MODE_CHROMA_BLUE: "blue", MODE_CHROMA_BLACK: "black", MODE_CHROMA_PICK: "picked"}
const VideoModeDefault := preload("res://scripts/video_mode_default.gd")
const VOLUME := 160
## Volume slider over the sound icon: track span (bottom, top) and its x; the lowest steps mute.
const VOLUME_X := -0.5
const VOLUME_SPAN := Vector2(0.20, 0.44)
const VOLUME_CLOSE := 163
const VOLUME_MUTE := 3
const FileAudio := preload("res://scripts/file_whisper_memory.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const BOOST_HEIGHT := 0.14
const BOOST_BUTTON_SIZE := Vector2(0.078, 0.052)
const DepthPosition := preload("res://scripts/depth_position.gd")
const DepthForeground := preload("res://scripts/depth_foreground.gd")
const DepthStrength := preload("res://scripts/depth_strength.gd")
const VideoAuto3D := preload("res://scripts/video_auto_3d.gd")
const HdrToSdr := preload("res://scripts/hdr_to_sdr.gd")
const DEPTH := 161
const DEPTH_OFF := 162
const DEPTH_BOOST := 164
const DEPTH_X := 0.32
const DEPTH_SPAN := Vector2(0.2, 0.44)
const LENS_FOVS := [180, 190, 200, 220]
## Timeline width: the slim bar while watching, the full width in the expanded panel.
const TimelinePoints := preload("res://scripts/timeline_points.gd")
const BAR_SEEK := 0.82
const SUBTITLE_ROW := 300
const SUBTITLE_UP := 290
const SUBTITLE_DOWN := 291
const SUBTITLE_ROWS := 3
const SUBTITLE_SETTING_PITCH := 0.082
const SUBTITLE_SETTING_HEIGHT := 0.062
const SUBTITLE_POSITION := 292
const SUBTITLE_APPEARANCE := 293
const SUBTITLE_CLOSE := 294
const SUBTITLE_AUTO := 295
const SUBTITLE_FILES := 296
const SUBTITLE_FILES_UP := 297
const SUBTITLE_FILES_DOWN := 298
const SUBTITLE_FILES_RETRY := 299
const SUBTITLE_DUAL := 286
const SUBTITLE_PRIMARY := 287
const SUBTITLE_SECONDARY := 288
const SUBTITLE_BROWSE := 289
const SUBTITLE_LISTENING := 22300
const SUBTITLE_NARRATION := 22301
const SUBTITLE_COMMON := 22303
const SUBTITLE_PLACEMENT := 22304
const SUBTITLE_COLORS := 22305
const SubtitleSearchPanel := preload("res://scripts/subtitle_search_panel.gd")
var search_panel := SubtitleSearchPanel.new(self)
# Keep the left plate and seam within the 0.50 m side layer after margin and grid rounding.
const SUBTITLE_MAIN_WIDTH := 0.43
const SUBTITLE_DETAIL_WIDTH := 0.85
const SUBTITLE_DETAIL_X := (SUBTITLE_MAIN_WIDTH + SUBTITLE_DETAIL_WIDTH) / 2
const SUBTITLE_MAIN_PITCH := 0.064
const HEADING_SWITCHES := ["listening_enabled", "narration_enabled"]
const SUBTITLE_FILE_ROW := 22000
const PLAYBACK_SETTINGS := 470
const ROTATION_RESET := 471
const MIRROR_HORIZONTAL := 6120
const MIRROR_VERTICAL := 6121
const MIRROR_RESET := 6122
const MIRROR_STATES := ["Not flipped", "Left/right", "Up/down", "Both axes"]
const ROTATION_PRESET := 620
const ROTATION_ANGLES := [-90.0, 0.0, 90.0, 180.0]
const GRIP_ROTATION_OFF := 624
const GRIP_ROTATION_ON := 625
const GRIP_ROTATION_TITLE := "Wrist rotation with Grip"
const GRIP_ROTATION_TIP := "Hold Grip and twist your wrist to rotate flat 2D photos and videos."
const SPEED_RESET := 472
const SLIDER_RESET_BASE := 6000
## − and + beside a screen placement slider: these plus the slider's own target.
const NUDGE_DOWN := 600000
const NUDGE_UP := 800000
const NUDGE_KEYS := ["screen_distance", "cabin_screen_distance", "screen_scale", "cinema_picture_size"]
## Held, a nudge button repeats after the delay.
const NUDGE_DELAY_MS := 400
const NUDGE_REPEAT_MS := 125
## {hand, target, next_ms, on}: the nudge button under a held trigger.
var _nudge: Dictionary = {}
const GRADE_PAGE_RESET := 441
const StereoView := preload("res://scripts/stereo_view.gd")
const VIEWING_EYE := 480
const EYE_SWAP := 483
const ALIGNMENT_RESET := 484
const ALIGNMENT_HORIZONTAL := 485
const ALIGNMENT_VERTICAL := 486
const VR_HORIZONTAL := 610
const VR_VERTICAL := 611
const VR_ZOOM := 612
const VR_RESET := 613
const VR_GAUGES_ON := 614
const VR_GAUGES_OFF := 615
const VR_SPACE_LOCK_ON := 640
const VR_SPACE_LOCK_OFF := 641
const VR_SPACE_LOCK_DISTANCE := 642
const SPATIAL_DISPARITY := 487
const SPATIAL_FOV := 488
const STEREO_FOCUS := 489
const FOCUS_SPAN := Vector3(0.3, 5.0, 0.05) # metres, the manual focus slider
const FOCUS_DEFAULT := 1.5
const STEREO_FOCUS_MODE := 630 # + off, automatic, manual
const STEREO_SIZE := 633
const AUTO_VERTICAL := 634
const FOCUS_MODES := ["Off", "Auto", "Manual"]
## Settings is a popup above the bar like subtitles: its own tab, tile and close targets keep the
## bar's controls (100+) usable while it is open.
const SCREEN_SETTINGS := 473
const SCREEN_PLACEMENT_GROUP := 650
const SCREEN_SHAPE_GROUP := 651
const SCREEN_ROTATION_GROUP := 652
const SCREEN_RECENTER_GROUP := 653
const VR_VIEW_GROUP := 654
const VR_ORIENTATION_GROUP := 655
const VR_RECENTER_GROUP := 657
const SCREEN_ROW := SETTINGS_ROW
var _expanded_screen_group := SCREEN_PLACEMENT_GROUP # 0 keeps all groups closed.
const ChromaMemory := preload("res://scripts/file_chroma_key_memory.gd")
var trim_panel := preload("res://scripts/video_trim_panel.gd").new(self)
var _group_headers: Array[int] = []
var _tab_targets: Array[int] = []
## Card rows of the modern layout; the classic one never draws with it.
const CINEMA_SEAT := 9101
const CINEMA_PICTURE_SIZE := 9108
const SETTINGS_CLOSE := 474
const SCREEN_SET_DEFAULT := 475
const SCREEN_AUTO_DEFAULT := 478
const SCREEN_CINEMA := 476
const SCREEN_CINEMA_OFF := 477
const SCREEN_PRESET := 490
const SCREEN_EYE_LEVEL := 530
## What the screen does when it is pushed away: keep its size and look smaller, or grow.
const SCREEN_PUSH := 534
const SCREEN_CURVE := 540
const SCREEN_CURVE_SLIDER := 544
const EYE_LEVELS := [1.0 / 3.0, 0.5]
const ScreenPresets := preload("res://scripts/screen_presets.gd")
const VideoAspect := preload("res://scripts/video_aspect.gd")
const VIDEO_ASPECT_FACTOR := 616
const VIDEO_ASPECT_LOCK := 617
var _screen_measurement: Label3D
var _measurement_drop := 0.018
var _mirror_state: Label3D
const ERROR_DETAILS := 496
const ERROR_OPEN := 499
const USB_TAKEOVER := 497
## Sends the failure's log in one tap; the problem type follows the failure (main.quick_diagnostic).
const FAILURE_LOG := 498
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
var _failure_open := false
var _error_details_open := false
var _error_identity := ""
const SETTINGS_TILE := 560
const PLAYBACK_MODE_BUTTON := 580
const PLAYBACK_MODE_ROW_HEIGHT := 0.15
const ALPHA_GROUP := 458
const PORTRAIT_SIZE := 459
const DEPTH_POSITION := 460
const PICTURE_SHARPNESS := 461
const PICTURE_OPEN := 11280
const DANMAKU_OPEN := 998300
const DANMAKU_TOGGLE := 998301
const DANMAKU_MODE := 998302
const DANMAKU_DENSITY := 998304
const DANMAKU_COVER := 998307
const DANMAKU_TRANSPARENCY := 998308
const DANMAKU_OUTSIDE := 998309
var _danmaku_open := false
var danmaku_panel := preload("res://scripts/danmaku_panel.gd").new(self)
var _popups_drawn := [] # which panels the last full draw showed
const PICTURE_CLOSE := 11281
const PICTURE_QUALITY_TAB := 11282
const PICTURE_ADVANCED := 11284
const PICTURE_CLEAR := 11286
const PICTURE_SOURCE := 11287
const PICTURE_PLUGIN_TAB := 11288
const PICTURE_PANEL_WIDTH := 0.90
const PICTURE_PANEL_HEIGHT := 0.63
const PICTURE_PANEL_X := 0.17
var picture_controls_open_id := 0
var _picture_tab := 0
var _picture_advanced := false
var _picture_panel_bounds := Rect2()
var _picture_drawn: Array = []
var _interpolation_label: Label3D
## The 2D to 3D settings fold under one header above Alpha's, closed each time like it.
const DEPTH_GROUP := 462
const SkipRange := preload("res://scripts/skip_range.gd")
const SKIP_RANGE := 660 # the row leading to the page below
const SKIP_INTRO := 661
const SKIP_OUTRO := 662
const SKIP_INTRO_HERE := 663
const SKIP_OUTRO_HERE := 664
const ALPHA_TUNING := 658
const DEPTH_FOREGROUND := 463
const DEPTH_GROUP_SETTINGS := ["video_auto_3d", "depth_render", "depth_eyes", "depth_edge_steady", "depth_edge_fade", "depth_motion", "depth_full_size", "depth_model", "depth_backend"]
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
const MatteBackend := preload("res://scripts/matte_backend.gd")
const MatteModel := preload("res://scripts/matte_model.gd")
const DepthEdgeSteady := preload("res://scripts/depth_edge_steady.gd")
const DepthEdgeFade := preload("res://scripts/depth_edge_fade.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const DepthFullSize := preload("res://scripts/depth_full_size.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const PICTURE_QUALITY_HINT := "Sharper picture, with gamma and saturation adjustable. Uses more battery and the headset runs warmer. Turn off 2D to 3D first. The picture pauses briefly when switching."
## Such a film plays as it is; what works on copies of its pictures does not (mpv_video_display.oversized_source).
const OVERSIZED := "Unavailable for video larger than 8192×4320"
const PICTURE_QUALITY_BLOCKERS := {"alpha": "Unavailable while AI portrait passthrough is on", "3d": "Unavailable while 2D to 3D is on",
	"chroma": "Unavailable while Chroma key passthrough is on", "packed": "Unavailable while Native passthrough is on",
	"alpha_background": "Unavailable for AI portrait passthrough while Keep background during passthrough is on", "alpha_flat": "Unavailable for AI portrait passthrough on flat video", "alpha_memory": "Unavailable for AI portrait passthrough while Memory is set to Saver",
	"alpha_fisheye": "Unavailable for AI portrait passthrough on fisheye video",
	"source": "Unavailable for this video", "size": OVERSIZED}
const PICTURE_LOCKED_HINT := "Turn on Picture quality mode to adjust"
## Super resolution describes what it does to the video on show: its size and the size it becomes.
const PICTURE_UPSCALE_HINT := "Shows low-resolution video enlarged, with cleaner edges: flat video below 4K to 4K, VR video below 6K to 6K. Uses more battery and the headset runs warmer; sharpening then covers the centre of your view only."
const PICTURE_UPSCALE_LEVELS := {1: "Balanced: this video is shown enlarged from %d×%d to %d×%d, twice its size at most. Cleaner edges at a lighter load than Maximum.", 2: "Maximum: this video is shown enlarged from %d×%d to %d×%d. The cleanest edges; uses more battery and the headset runs warmer."}
const PICTURE_DENOISE_HINT := "Evens out compression noise and blotches before sharpening; suits old and low-bitrate video. Set too high it wipes out fine detail such as skin and fabric."
const PICTURE_INTERPOLATION_HINT := "Draws the pictures between a film's frames, so 24 to 30 fps video moves smoothly. Fast motion and text over moving pictures can smear. Uses more battery and the headset runs warmer."
const PICTURE_INTERPOLATION_LIMIT_HINT := "Turn off to interpolate at the display refresh rate."
const PICTURE_UPSCALE_STOPPED := "The headset could not keep up, so super resolution stopped for this video. Choose a level to try again."
const PICTURE_INTERPOLATION_STOPPED := "The headset could not keep up, so frame interpolation stopped. Turn it on to try again."
const PICTURE_INTERPOLATION_BLOCKERS := {
	"fps": "This video already runs above 30 fps: there is nothing to add between its frames.",
	"size": "This video is larger than 4K: the headset cannot draw the pictures in between in time.",
	"mode": "Not available with passthrough cut-out or lens-shaped video yet.",
	"depth_size": "2D to 3D makes this video's two pictures too large for the headset to draw the pictures in between in time.",
	"load": "The headset could not draw the pictures in between in time for this video.",
	"anime4k": "Not available while Anime4K is on.",
	"sharp": "Not available while Sharp display is on.",
	"compatible": "Not available while Web and video display is Compatible.",
	"runtime": "This headset does not report its display timing, which the pictures in between are paced by."}
## The plugins tab and the reasons an effect cannot run on the current video.
const PICTURE_PERSPECTIVE_HINT := "When you zoom out in VR180, this straightens lines such as door frames and rooflines in front of you. Lines near the edges may still curve."
const PICTURE_PERSPECTIVE_CONFLICTS := {"lock": "Space lock", "upscale": "Super resolution",
	"interpolation": "Frame interpolation (Beta)", "denoise": "Denoise", "anime4k": "Anime4K"}
const PICTURE_ANIME4K_HINT := "Anime4K: sharpens and enlarges the line art of 2D cartoons and anime. When on, it takes the place of super resolution and denoising."
const PICTURE_ANIME4K_MODES := ["A", "B", "C"]
const PICTURE_ANIME4K_HINTS := ["Mode A: restores blurred, compressed lines, then enlarges. Suits most anime.",
	"Mode B: a gentler restore, then enlarges. For video that A leaves too sharp or with halos.",
	"Mode C: enlarges and removes noise, without restoring. For clean video."]
const PICTURE_ANIME4K_TIERS := ["S", "M", "L", "VL"]
const PICTURE_ANIME4K_TIER_HINT := "Higher levels draw cleaner lines and use more of the headset's GPU."
const PICTURE_ANIME4K_BLOCKERS := {
	"mode": "Not available for 3D, lens-shaped or passthrough cut-out video, or with 2D to 3D on.",
	"hdr": "Not available for HDR video.",
	"load": "Stopped for this video: the headset could not keep up.",
	"sharp": "Not available while Sharp display is on.",
	"compatible": "Not available while Web and video display is Compatible.",
	"unsupported": "This headset's GPU cannot run Anime4K."}
const PICTURE_ANIME4K_TOO_HEAVY := "Too heavy for this video's resolution."
const PICTURE_ANIME4K_C_SIZE := "Mode C enlarges, and this video is already large."
const PICTURE_ANIME4K_REPLACES := "Anime4K is on: it enlarges and cleans the picture itself."
## The plugins tab: monochrome film, its styles and grain.
const PICTURE_MONO_HINT := "Monochrome film: shows the video in black and white with the tones and grain of film. Colors of the same brightness stay apart."
const PICTURE_MONO_STYLES := ["Standard", "Noir", "Soft"]
const PICTURE_MONO_STYLE_HINTS := ["Standard: the tones of a classic black-and-white film, with moderate contrast.",
	"Noir: as through an orange filter: darker skies and reds, strong contrast, deep blacks.",
	"Soft: low contrast and gentle highlights."]
const PICTURE_MONO_GRAINS := ["Off", "Low", "Medium", "High"]
const PICTURE_MONO_GRAIN_HINT := "Film grain, new in every frame."
const PICTURE_MONO_REPLACES := "Monochrome film is on: the picture is black and white."
const PICTURE_UPSCALE_FULL := {false: "This video is already %d×%d: flat video is enlarged up to 4K, so there is nothing to enlarge.", true: "This video is already %d×%d: VR video is enlarged up to 6K, so there is nothing to enlarge."}
## The three Alpha sliders fold under one header, as in the library's video settings; closed each time.
var _alpha_expanded := false # the AI passthrough tab
var _skip_open := false # the page of the opening and ending to skip
var _alpha_tuning := false # the page behind it
var _depth_expanded := false # the 2D to 3D tab
const EYE_BUFFER_NOTE := 7000
const POPUP_WIDTH := 1.10
const POPUP_BOTTOM := 0.285
## Every page under the settings' tabs has this height: the tabs stay under the ray, and the film stays
## in view over the panel. What does not fit shares a line or opens a page; the panel does not grow.
const SETTINGS_HEIGHT := 0.63
const SETTINGS_ROW := 0.078
const SETTINGS_HEAD := 0.11 # from the panel's top to its first row
static var WARNING: Color:
	get: return UiTheme.color("warning")
## Grade sliders the compositor layer cannot apply: they move playback to the eye buffers.
const EYE_BUFFER_GRADES := ["gamma", "saturation", "red_gamma", "green_gamma", "blue_gamma"]

## The bar already carries video mode, recenter, volume and subtitles, and Alpha resolution
## lives in the library's Settings: this panel keeps only what neither has.
const TABS := ["Playback", "Settings", "Info"]
const OPERATIONS := [
	["recent", "previous_video", "play", "next_video", "alpha", "projection", "stereo", "stop", "recenter", "mute", "subtitles",
		"audio", "depth"],
	["color_grade", "seek_mode", "hdr_to_sdr", "stereo_view", "video_auto_3d", "depth_render", "depth_eyes", "depth_edge_steady", "depth_edge_fade",
		"depth_motion", "depth_full_size", "depth_model", "depth_backend", "alpha_keep_background", "show_status_info", "show_fps"],
	["capabilities"]]
const HEADINGS := ["Picture quality & color", "Video time positioning", HdrToSdr.TITLE, "Stereo viewing", VideoAuto3D.TITLE, "2D to 3D effect", DepthEyes.TITLE, DepthEdgeSteady.TITLE, DepthEdgeFade.TITLE,
	DepthMotion.TITLE, DepthFullSize.TITLE, DepthModel.TITLE, DepthBackend.TITLE, "Keep background during passthrough", "Show status information", "Show FPS"]
## Plain on/off tiles: display choices of the player itself, on offer whatever is playing or cast.
const SWITCH_SETTINGS := ["alpha_keep_background", "show_status_info", "show_fps"]
const PLAYBACK_MODES := ["single", "repeat_one", "sequence", "repeat_all", "shuffle"]
const PLAYBACK_NAMES := {"single": "Single video", "repeat_one": "Repeat video", "sequence": "Play in order", "repeat_all": "Repeat playlist", "shuffle": "Shuffle"}
const PLAYBACK_MODE_ICONS := {"single": "play", "repeat_one": "repeat_one", "sequence": "sequence", "repeat_all": "repeat_all", "shuffle": "shuffle"}
const PLAYBACK_MODE_TIPS := {
	"single": "Single video: stop after the current video.",
	"repeat_one": "Repeat video: loop the current video.",
	"sequence": "Play in order: stop at the end of the current list.",
	"repeat_all": "Repeat playlist: loop the current list.",
	"shuffle": "Shuffle: play videos in random order."}
const Surface := preload("res://scripts/media_surface.gd")
const SeekFeedback := preload("res://scripts/seek_feedback.gd")
## Curvature reference ticks and slider use total arc degrees, shared with the media surface.

const Grade := preload("res://scripts/color_grade.gd")
var _adjustment := ""
const SPACE_LOCK := 987101
const BAR_TRANSPARENCY := 987102
const BAR_DONE := 987103
## Wrist watch on/off, beside the lock. Always shown: following the hand-tracking state made it
## flicker and swallowed taps when the bar redrew under the finger.
const WATCH := 987104
const HAND_LOCK := 987105
## Info page: refresh what the device reports it can play (was a tile of its own).
const INFO_REFRESH := 987106
const MediaInfoPage := preload("res://scripts/media_info_page.gd")
const HandLockIndicator := preload("res://scripts/hand_lock_indicator.gd")
var _hand_lock_ring: MeshInstance3D

func set_hand_lock_progress(value: float) -> void:
	if not is_instance_valid(_hand_lock_ring): return
	_hand_lock_ring.visible = value > 0
	_hand_lock_ring.material_override.set_shader_parameter("progress", value)

func refresh_hand_lock_icon(locked: bool) -> void:
	for button in _buttons:
		if button.target != HAND_LOCK: continue
		button.foreground = UiTheme.color("active_ink") if locked else MUTED
		_tips[HAND_LOCK] = I18n.t("Unlock hand gestures" if locked else "Lock hand gestures")
		for child in button.node.get_children():
			if child is MeshInstance3D and child.material_override is BaseMaterial3D:
				child.material_override.albedo_texture = Icons.texture("hand_locked" if locked else "hand_unlocked")
				child.material_override.albedo_color = button.foreground
var bar_transparency := 14.0

func set_bar_transparency(value: float) -> void:
	bar_transparency = clampf(value, 0, 80) if is_finite(value) else 14.0
	_state["bar_transparency"] = bar_transparency
	if is_instance_valid(_backdrop) and _backdrop.get_meta("control_bar", false):
		_backdrop.material_override.set_shader_parameter("surface_color", Color(PANEL, 1.0 - bar_transparency / 100.0))
	if _adjustment == "bar_transparency": _refresh_adjustments()
	composition_changed.emit()

func _style_control_bar() -> void:
	# A translucent plate belongs in the eye buffer. Capturing it in an underlay
	# and using its alpha again for the projection hole would attenuate it twice.
	# Buttons, labels and popups retain their independent high-resolution captures.
	_style_face(_backdrop, Finish.TRANSPORT)
	_backdrop.set_meta("control_bar", true)
	_backdrop.set_meta("menu_eye_buffer", true)
	# Before the compositor coverage pass, so the plate cannot refill
	# glyph holes and dim the high-resolution labels beneath the projection layer.
	_backdrop.material_override.render_priority = 4
	_backdrop.material_override.set_shader_parameter("keep_opacity", true)
	_backdrop.material_override.set_shader_parameter("surface_color", Color(PANEL, 1.0 - bar_transparency / 100.0))
	_glyph(SPACE_LOCK, "lock" if space_locked() else "unlock", Vector2(0.535, 0.10), 0.065, true,
		I18n.t("Unpin control bar position" if space_locked() else "Pin control bar position"))
	_buttons.back().foreground = UiTheme.color("active_ink") if space_locked() else MUTED
	if _state.get("hand_lock_available", false):
		var hand_locked: bool = _state.get("hand_locked", false)
		_glyph(HAND_LOCK, "hand_locked" if hand_locked else "hand_unlocked", Vector2(0.465, 0.10), 0.06, true,
			I18n.t("Unlock hand gestures" if hand_locked else "Lock hand gestures"))
		_buttons.back().foreground = UiTheme.color("active_ink") if hand_locked else MUTED
		_hand_lock_ring = HandLockIndicator.make_ring(_buttons.back().node, 0.064)
		_hand_lock_ring.material_override.render_priority = 13
		_hand_lock_ring.visible = false
	if _state.get("watch_available", false):
		var watch_on: bool = _state.get("watch_enabled", true)
		_glyph(WATCH, "watch" if watch_on else "watch_off", Vector2(0.395 if _state.get("hand_lock_available", false) else 0.465, 0.10), 0.06, true,
			I18n.t("Show a watch on the left wrist in hand tracking") + ": " + I18n.t("On" if watch_on else "Off"))
		_buttons.back().foreground = UiTheme.color("active_ink") if watch_on else MUTED

func show_bar_appearance() -> void:
	_reset_navigation()
	_adjustment = "bar_transparency"
	visible = true
	refresh()
var _seek_hand := ""
var _seek_start := -1
var _seek_preview := -1
## Letting go moves the ray: the fingers open, the trigger springs back. A ray that had come to rest
## commits the time it rested on; one let go in mid-sweep commits where it is.
const SEEK_LET_GO_MS := 120
## A headset may report the open pinch this late, the ray already 30 ms into its jerk (Quest 3 at 50 fps).
const SEEK_LATE_MS := 200
const SEEK_REST_MS := 160
const SEEK_REST := 0.008 # of the bar's length
## The drag so far as (clock ms, previewed ms), oldest first, no longer than those two need.
var _seek_trail: Array[Vector2i] = []
## Where each hand's ray rests on the seek bar without pressing, in whole seconds.
var _seek_hover := {}
var _chapter_fit := ["", ""]
var _seek_card := preload("res://scripts/seek_card.gd").new()
var point_pictures := preload("res://scripts/timeline_point_pictures.gd").new()
var _grade_page := 0
var _adjust_hand := ""
var _adjust_target := -1
var _adjust_rows := {}
var _preset_buttons := {}
var state_provider: Callable
## 0: the bar alone; 1 and 2: the settings popup (Playback/Screen, Info) above the bar.
var section := 0
var _state: Dictionary = {}
var _status: Label3D
var _video_caption := ""
var _video_sizes := "" # the caption without what enlarged the picture
var _panel_status: Label3D
var _info: Label3D
## The info page's position row, updated in place.
## The info page's rows that change while it is open (position, read speed), by key.
var _info_live := {}
const VALUES_REFRESH_MS := 250
var _refresh_ms := 0

## When the next periodic value pass is due. Each rebuilds the whole player state (about 4 ms of the
## main thread on Quest 3 during 8K playback): four a second each pushed a frame past its slot while the
## bar showed. The bar moves a whole second at a time during playback, so steady playback refreshes when
## the shown second changes; seek feedback, previews, loading and notices keep the quick pace.
func _next_values_ms(now: int) -> int:
	if not values_steady(): return now + VALUES_REFRESH_MS
	var speed := float(_state.get("playback_speed", 1.0))
	var position := int(_state.get("position_ms", 0))
	# Just after the next whole second of the video, as the bar shows it; at most a second away.
	return now + clampi(int(ceil((1000 - posmod(position, 1000)) / speed)) + 20, VALUES_REFRESH_MS, 1000)

## Whether the periodic value pass is due (main's per-frame change handler follows it in steady playback).
func values_due() -> bool:
	return Time.get_ticks_msec() >= _refresh_ms

## The last state read was plain playback: no seek feedback or preview, loading caption or notice.
func values_steady() -> bool:
	var speed := float(_state.get("playback_speed", 1.0))
	return bool(_state.get("playing", false)) and str(_state.get("playback_state", "")) == "playing" \
		and str(_state.get("loading_caption", "")).is_empty() and (_state.get("seek_feedback", {}) as Dictionary).is_empty() \
		and _seek_preview < 0 and _favorite_notice.is_empty() and speed > 0.0 and is_finite(speed)
var _title: Label3D
var _elapsed: Label3D
var _duration: Label3D
var _progress: MeshInstance3D
var _thumb: MeshInstance3D
var _seek_origin: MeshInstance3D
var _skip_marks := [] # [part that is skipped, tick at its edge] for the opening and the ending
var _modes: Dictionary = {} # bar button target -> its mode caption
var _mode_open := false
var _bar_drawn := "" # what decides the bar's buttons (clone voice, projection) when it was drawn
var _settings_drawn := ""
var _lit_modes: Dictionary = {} # video mode tiles lit as current; pressing one again locks the mode
var _volume_open := false
var _volume_hand := "" # the hand dragging the volume slider
var _volume_sent := -1 # last level sent during this press (0 = muted)
var _volume_source := ""
var _volume_session := 0
var _volume_breakthrough := false
var _volume_fill: MeshInstance3D
var _volume_knob: MeshInstance3D
var _volume_label: Label3D
var _file_audio_target := -1
var _file_volume_names: Array = []
var _depth_open := false
var _depth_hand := ""
var _depth_sent := -1
var _depth_fill: MeshInstance3D
var _depth_knob: MeshInstance3D
var _depth_label: Label3D
var _depth_boost := false
var _depth_boost_source := ""
var _depth_boost_fill: MeshInstance3D
const ICON_DOUBLE_CLICK_MS := 350
static var MUTE_INK: Color:
	get: return UiTheme.color("danger")
static var MUTE_TINT: Color:
	get: return UiTheme.color("danger_surface")
var _icon_tap := {}
## Comet arc around the bar's 3D icon while depth is requested but not yet running (cold model compile).
var _depth_busy: MeshInstance3D
var _matte_busy: MeshInstance3D
var _subtitle_open := false
var _subtitle_detail := ""
var _subtitle_last_detail := ""
var _subtitle_page_title := "" # the group open as a page of its own
var _subtitle_section := SUBTITLE_COMMON
var _listening_detail_label: Label3D
## Older callers address the appearance column by its former disclosure flag.
var _subtitle_appearance_open: bool:
	get: return _subtitle_detail == "appearance"
	set(value):
		if value: _subtitle_detail = "appearance"
		elif _subtitle_detail == "appearance": _subtitle_detail = ""
var _subtitle_main_bounds := Rect2()
var _subtitle_panel_bounds := Rect2()
var _subtitle_status_label: Label3D
var _subtitle_group_states := {}
var _subtitle_offset := 0
var _subtitle_scroll := 0.0
var _subtitle_first_id := 0
var _subtitle_browsing := false
var _subtitle_source := ""
var _subtitle_ids: Dictionary = {}
var _subtitle_files_open := false
var _subtitle_files_offset := 0
var _subtitle_file_ids: Dictionary = {}
var expanded_library: Node3D
var _popup_surfaces: Array[Node3D] = []
var _popup_layout_key := ""
var _transport_bounds := Rect2()
const CinemaMenuLayout := preload("res://scripts/environments/cinema_menu_layout.gd")
const CinemaFeature := preload("res://scripts/environments/cinema_feature.gd")
var cinema_world_anchor := false
var _cinema_popup_centres: Dictionary = {}

func set_cinema_world_anchor(enabled: bool) -> void:
	if cinema_world_anchor == enabled: return
	cinema_world_anchor = enabled
	_cinema_popup_centres.clear()
	_popup_layout_key = ""
	if visible: refresh()

func panel_centre() -> Vector3:
	return Vector3(0, -0.025, 0) if _settings_popup() else super()

func _clear_layout() -> void:
	# The tooltip outlives page geometry, even when it was attached to a popup.
	if is_instance_valid(_tooltip) and _tooltip.get_parent() != self: _tooltip.reparent(self, false)
	super()
	for surface in _popup_surfaces: surface.free()
	_popup_surfaces.clear()
	_transport_bounds = Rect2()

## Keep logical control coordinates intact inside an independently oriented surface.
func _draw_popup(draw: Callable) -> void:
	var before := get_children()
	draw.call()
	if (_layout_eye == null and not cinema_world_anchor) or not _settings_popup(): return
	var method := draw.get_method()
	var key := str([method, section, _adjustment])
	if method == "_draw_modes":
		key += str([_state.get("chroma_requested", false), int(_state.get("geometry", 0))])
	var anchor_rect := Rect2()
	if method == "_draw_subtitles" and not clone_panel.opened:
		anchor_rect = _subtitle_panel_bounds
	elif method == "_draw_picture_panel":
		anchor_rect = _picture_panel_bounds
	if anchor_rect.has_area(): key += str(anchor_rect.size)
	var changed := key != _popup_layout_key
	_popup_layout_key = key
	if changed: _cinema_popup_centres.clear()
	var surface := Node3D.new()
	add_child(surface)
	for child in get_children():
		if child != surface and child is Node3D and not before.has(child): child.reparent(surface, false)
	if surface.get_child_count() == 0: surface.free(); return
	_popup_surfaces.append(surface)
	surface.set_meta("cinema_popup_key", key)
	# Keep rotation settings ahead of the small corner arrows. The modern
	# transport already has priority, so its side panel needs the same priority.
	if method == "_draw_adjustments" and _adjustment == "screen" and (_modern_finish() or _expanded_screen_group == SCREEN_ROTATION_GROUP):
		surface.set_meta("menu_capture_priority", 1)
	if anchor_rect.has_area(): surface.set_meta("popup_anchor_bounds", anchor_rect)
	# Establish the new hierarchy before measuring the bar: new popup nodes are not bar controls.
	if changed: refresh_layout_reference()
	arrange_surfaces()

func _bar_bounds() -> Rect2:
	if _transport_bounds.has_area(): return _transport_bounds
	var nodes: Array = [_backdrop]
	for button in _buttons:
		if button.node.get_parent() == self: nodes.append(button.node)
	for node in _labels + _decorations:
		if node.get_parent() == self: nodes.append(node)
	_transport_bounds = SurfaceLayout.bounds(nodes, self)
	return _transport_bounds

func arrange_surfaces() -> void:
	if _layout_eye == null and not cinema_world_anchor: return
	for surface in _popup_surfaces:
		# Bounds are measured in the unchanged logical coordinate system.
		var rect: Rect2 = surface.get_meta("menu_surface_bounds") if surface.has_meta("menu_surface_bounds") else SurfaceLayout.bounds(surface.get_children(), surface)
		_place_upper_surface(surface, rect)
	if is_instance_valid(expanded_library) and expanded_library.visible and expanded_library.get_parent() == self:
		arrange_library(expanded_library)

func _place_upper_surface(surface: Node3D, rect: Rect2) -> void:
	if rect.size.y <= 0: return
	var anchor_rect: Rect2 = surface.get_meta("popup_anchor_bounds", rect)
	var key := str(surface.get_meta("cinema_popup_key", "library"))
	var centre := panel_centre()
	if "_draw_picture_panel" in key: centre.x += PICTURE_PANEL_X
	if "_draw_danmaku" in key: centre.x = rect.get_center().x
	if cinema_world_anchor:
		if not _cinema_popup_centres.has(key):
			var head: Variant = layout_head_provider.call() if layout_head_provider.is_valid() else null
			if space_locked(): head = get_meta("space_head", head)
			if not head is Transform3D: return
			var eye: Vector3 = to_global(_layout_eye) if _layout_eye != null else head.origin
			# Volume and 3D strength sliders keep their own layout, directly above their
			# buttons exactly as outside the cinema; only their surface is separate.
			if "_draw_volume" in key or "_draw_depth" in key:
				_cinema_popup_centres[key] = Transform3D.IDENTITY
			else:
				_cinema_popup_centres[key] = global_transform.affine_inverse() * SurfaceLayout.above(global_transform, eye, centre, _bar_bounds().end.y, anchor_rect, global_basis * _layout_up)
		# Freeze the layout relative to the bar so unlocked grip movement carries
		# settings/library surfaces with it, including after a redraw.
		surface.transform = _cinema_popup_centres[key]
		surface.set_meta("menu_surface_bounds", rect)
		composition_layout_changed.emit()
		return
	var world := SurfaceLayout.above(global_transform, to_global(_layout_eye), centre, _bar_bounds().end.y, anchor_rect, global_basis * _layout_up)
	surface.global_transform = world
	surface.set_meta("menu_surface_bounds", rect)
	composition_layout_changed.emit()

func arrange_library(library: Node3D, measured: Variant = null) -> bool:
	if _layout_eye == null and not cinema_world_anchor: return false
	var rect: Rect2 = measured if measured is Rect2 else (library.get_meta("menu_surface_bounds") if library.has_meta("menu_surface_bounds") else library.panel_bounds())
	_place_upper_surface(library, rect)
	return true

func _input_surface(target: int) -> Node3D:
	for button in _buttons:
		if button.target != target: continue
		var node: Node = button.node.get_parent()
		while node != self and node is Node3D:
			if _popup_surfaces.has(node): return node
			node = node.get_parent()
	return self

func _input_point(hit: Dictionary) -> Vector3:
	return _input_surface(int(hit.target)).to_local(to_global(hit.point))

func has_expanded_library() -> bool:
	return is_instance_valid(expanded_library) and expanded_library.get_parent() == self and expanded_library.visible and visible

func _controls_pointer_capture() -> bool:
	return footer_captured() or not choices.capture.is_empty() or not bookmarks.capture.is_empty() or not _seek_hand.is_empty() or not _volume_hand.is_empty() \
		or not _depth_hand.is_empty() or not _adjust_hand.is_empty() or not _track_drag.is_empty()

func ray_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := super(origin, direction)
	if has_expanded_library():
		var browser_hit: Dictionary = expanded_library.ray_hit(origin, direction)
		if not browser_hit.is_empty() and (hit.is_empty() or float(browser_hit.distance) < float(hit.distance)):
			return {"target": NONE, "point": to_local(expanded_library.to_global(browser_hit.point)), "distance": browser_hit.distance, "enabled": false, "library": true}
	return hit

func grab_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := super(origin, direction)
	if has_expanded_library():
		var browser_hit: Dictionary = expanded_library.grab_hit(origin, direction)
		if not browser_hit.is_empty() and (hit.is_empty() or float(browser_hit.distance) < float(hit.distance)):
			return {"target": NONE, "point": to_local(expanded_library.to_global(browser_hit.point)), "distance": browser_hit.distance, "enabled": false, "library": true}
	return hit

func _pointer_hit_over(origin: Vector3, direction: Vector3, button_hit: Dictionary) -> Dictionary:
	var hit := super(origin, direction, button_hit)
	if has_expanded_library():
		var browser_hit: Dictionary = expanded_library.pointer_hit(origin, direction)
		if not browser_hit.is_empty() and (hit.is_empty() or float(browser_hit.distance) < float(hit.distance)):
			return {"target": NONE, "point": to_local(expanded_library.to_global(browser_hit.point)), "distance": browser_hit.distance, "enabled": false, "library": true}
	return hit

func has_pointer_capture() -> bool:
	return _controls_pointer_capture() or (has_expanded_library() and expanded_library.has_pointer_capture())

## The transport bar has no list navigation; popups and settings keep their own input.
func allows_playback_sticks() -> bool:
	return not _pip_open and allows_pip_input()

## The small PiP picker blocks playback shortcuts, but not rays outside its buttons.
func allows_pip_input() -> bool:
	return visible and section == 0 and _state.get("has_video", false) and _adjustment.is_empty() \
		and choices.opened.is_empty() and not _audio_open and not disc_titles.opened and not _mode_open and not _subtitle_open and not bookmarks.opened and not _failure_open and not has_pointer_capture() and not has_expanded_library()

func _finish_depth_drag() -> void:
	if not _depth_hand.is_empty():
		_depth_hand = ""
		_restore_after_adjustment()
		depth_strength_committed.emit()

func _close_depth_slider() -> void:
	_finish_depth_drag()
	_depth_open = false

## Pop controls above the transport before the owning app hides the transport itself.
## Leaves the page a group of settings opened in the modern layout; false on a panel's first page.
func _close_group_page() -> bool:
	if _subtitle_open:
		if _subtitle_detail_group() != "appearance" or _subtitle_section not in [SUBTITLE_PLACEMENT, SUBTITLE_COLORS]: return false
		_subtitle_section = SUBTITLE_COMMON
	elif _adjustment == "screen":
		var main := VR_VIEW_GROUP if int(_state.get("geometry", 0)) != 0 else SCREEN_PLACEMENT_GROUP
		if _expanded_screen_group in [0, main]: return false
		_finish_adjustment()
		_expanded_screen_group = main
	elif _adjustment == "picture":
		if not _picture_advanced or (_picture_tab != 1 and _state.get("picture_quality_supported", false)): return false
		_finish_adjustment()
		_picture_advanced = false; _grade_page = 0
	elif section == 1 and _adjustment.is_empty() and _alpha_tuning: _alpha_tuning = false
	elif setting_skip_range(): _finish_adjustment(); _skip_open = false
	else: return false
	choices.reset()
	return true

func navigate_back() -> bool:
	if danmaku_panel.opened:
		danmaku_panel.back()
		return true
	if _controls_pointer_capture():
		for hand in ["left_hand", "right_hand"]: cancel_pointer(hand)
	elif clone_panel.opened:
		if not choices.opened.is_empty(): choices.reset(); refresh()
		else: clone_panel.back()
	elif choices.back(): pass
	elif _danmaku_open:
		_danmaku_open = false; refresh()
	elif _pip_open:
		_pip_open = false; refresh()
	elif _audio_open:
		_audio_open = false; refresh()
	elif disc_titles.opened:
		disc_titles.reset(); refresh()
	elif bookmarks.opened:
		if not cards.on() or not bookmarks.back(): bookmarks.reset()
		refresh()
	elif _adjustment == "screen" and trim_panel.editing():
		choices.reset(); trim_panel.cancel(); refresh()
	elif cards.on() and _close_group_page():
		refresh()
	elif cards.on() and _adjustment == "screen":
		_reset_navigation(); refresh() # a tab of the settings, not a page under Playback
	elif not _adjustment.is_empty():
		_finish_adjustment(); _adjustment = ""; refresh()
	elif _subtitle_open and _subtitle_detail == "search" and search_panel.back():
		refresh()
	elif _subtitle_open and _subtitle_files_open:
		_subtitle_files_open = false; refresh()
	elif _subtitle_open:
		_subtitle_open = false; refresh()
	elif _mode_open:
		_mode_open = false; refresh()
	elif _volume_open:
		_volume_open = false; refresh()
	elif _depth_open:
		_close_depth_slider(); refresh()
	elif _error_details_open:
		_error_details_open = false; refresh()
	elif _failure_open:
		_failure_open = false; refresh()
	elif section != 0:
		_reset_navigation(); refresh()
	else:
		return false
	return true

func dismiss() -> void:
	danmaku_panel.close()
	trim_panel.cancel()
	search_panel.close()
	_danmaku_open = false
	if clone_panel.opened: clone_panel.close()
	_failure_open = false
	_error_details_open = false
	if has_expanded_library(): expanded_library.dismiss()
	_icon_tap.clear()
	_track_drag.clear()
	choices.reset()
	bookmarks.reset()
	_seek_hand = ""
	_seek_preview = -1
	_finish_adjustment()
	_adjustment = ""
	_alpha_expanded = false; _alpha_tuning = false; _skip_open = false
	_depth_expanded = false
	_subtitle_open = false
	_subtitle_detail = ""
	_subtitle_files_open = false
	disc_titles.reset()
	_close_depth_slider()
	_volume_hand = ""
	super.dismiss()

func _reset_navigation() -> void:
	danmaku_panel.close()
	trim_panel.cancel()
	search_panel.close()
	_danmaku_open = false
	_pip_open = false
	_audio_open = false; _audio_offset = 0
	disc_titles.reset()
	_failure_open = false
	_error_details_open = false
	_icon_tap.clear()
	choices.reset()
	bookmarks.reset()
	_seek_hand = ""
	_seek_preview = -1
	_finish_adjustment()
	_adjustment = ""
	_alpha_expanded = false; _alpha_tuning = false; _skip_open = false
	_depth_expanded = false
	_subtitle_open = false
	_subtitle_detail = ""
	_subtitle_files_open = false
	_subtitle_offset = 0
	_subtitle_scroll = 0.0
	_subtitle_browsing = false
	section = 0
	_mode_open = false
	_volume_open = false
	_volume_hand = ""
	_close_depth_slider()

func refresh() -> void:
	_sync_adjust_clear()
	_state = _read_state()
	_drop_replaced_picture_controls()
	_state["bar_transparency"] = bar_transparency
	_draw()
	_sync_adjust_clear()

func show_playback_error() -> void:
	visible = true
	_reset_navigation()
	if has_expanded_library(): expanded_library.dismiss()
	_failure_open = true
	refresh()

## Exported diagnostics (playback windows): full redraws of the bar and the CPU they and the periodic
## value passes took, in microseconds. Monotonic counters.
const FrameHitches := preload("res://scripts/frame_hitches.gd")
var redraws := 0
var redraw_usec := 0
var values_usec := 0

func refresh_values() -> void:
	var started := Time.get_ticks_usec()
	_refresh_values()
	values_usec += Time.get_ticks_usec() - started

func _refresh_values() -> void:
	composition_values_changed.emit()
	if not visible:
		return
	_state = _read_state()
	_refresh_ms = _next_values_ms(Time.get_ticks_msec()) # a fresh state needs no periodic pass
	if _drop_replaced_picture_controls():
		refresh(); return
	refresh_hand_lock_icon(bool(_state.get("hand_locked", false)))
	_state["bar_transparency"] = bar_transparency
	if _depth_open and _depth_boost_available() and _state.get("depth_requested", false) and float(_state.get("depth_strength", 0.0)) > DepthStrength.VIDEO_NORMAL and not _depth_boost:
		_depth_boost = true
		refresh()
		return
	# Until the exit popup closes, values change in place; the keys below then still differ.
	var redraws_wait: bool = app_actions.in_use()
	if not redraws_wait and editing_picture() and _picture_drawn != _picture_key() and _adjust_hand.is_empty():
		refresh()
		return
	if is_instance_valid(_interpolation_label):
		_interpolation_label.text = _interpolation_caption()
	# Taking over the automatic offset flips the toggle. Keep the slider captured until release.
	var taking_over := _adjustment == "stereo_view" and not _adjust_hand.is_empty() and _adjust_target == ALIGNMENT_VERTICAL
	if not redraws_wait and not taking_over and _adjustment in ["screen", "stereo_view"] and _settings_drawn != _settings_key():
		_finish_adjustment()
		if _adjustment == "stereo_view" and not _enabled("stereo_view"): _adjustment = ""
		refresh()
		return
	# The bar stays under the settings popup: it redraws when its own buttons change.
	if not redraws_wait and _bar_drawn != _bar_key() and _adjust_hand.is_empty():
		refresh()
		return
	if not redraws_wait and (section in [1, 2] or _failure_open) and _adjustment.is_empty() and _settings_drawn != _settings_key():
		refresh()
		return
	for button in _buttons:
		if button.target in [SCREEN_SET_DEFAULT, SCREEN_AUTO_DEFAULT]:
			_mark_choice(button, (button.target == SCREEN_SET_DEFAULT) == bool(_state.get("screen_default_locked", false)))
		# Tiles drawn with a choice field keep their value label empty: the field shows the value.
		if section == 1 and _choice_tile(button.target): continue
		if button.target == BookmarkMenu.ADD:
			button.enabled = _state.get("bookmark_ready", false) and _seek_hand.is_empty()
			button.node.get_child(1).material_override.albedo_color = button.foreground if button.enabled else MUTED
			continue
		if bookmarks.targets.get(button.target, {}).get("kind", "") == "group":
			# The picker validates each endpoint/group when drawing; retain that result.
			if bookmarks.picker.is_empty(): button.enabled = _state.get("bookmark_seekable", false)
			continue
		if button.target == SEEK:
			button.enabled = _can_seek()
			continue
		var bar := _bar_target(button.target)
		var tile: bool = section != 0 and _adjustment.is_empty() and button.target >= SETTINGS_TILE and button.target < SETTINGS_TILE + OPERATIONS[section].size()
		if not bar and not tile:
			continue
		var operation: String = OPERATIONS[0][button.target - 100] if bar else OPERATIONS[section][button.target - SETTINGS_TILE]
		button.enabled = _enabled(operation)
		var label: Label3D = button.node.get_child(0)
		if button.has("card_row"):
			if is_instance_valid(button.get("value_label")): button.value_label.text = _fit_title(_caption(operation), "", 0.45, TEXT_AUX)
		else: label.text = "" if bar else _caption(operation)
		if _modes.has(button.target):
			_modes[button.target].text = _caption(operation)
		label.modulate = button.foreground if button.enabled else UiTheme.color("disabled_ink")
		if bar and button.target in [104, 110, 112]:
			button.node.get_child(1).material_override.albedo_color = button.foreground if button.enabled else MUTED
		if bar and button.target == 102:
			button.node.get_child(1).material_override.albedo_texture = Icons.texture(_play_icon())
			_tips[102] = _play_tip()
		if bar and button.target == 109:
			button.node.get_child(1).material_override.albedo_texture = Icons.texture(_sound_icon())
			_style_sound(button)
			_tips[109] = _volume_tip()
		if bar and button.target == 112: _tips[112] = _depth_tip()
	if is_instance_valid(_status):
		_read_video_caption()
		_refresh_status()
	if is_instance_valid(_panel_status):
		_panel_status.text = _status_text()
	if is_instance_valid(_info):
		_info.text = _info_text()
	for key in _info_live:
		if is_instance_valid(_info_live[key]):
			_info_live[key].text = _fit_title(MediaInfoPage.live_text(_state, str(key)), "", 0.30, MediaInfoPage.VALUE_SIZE)
	if is_instance_valid(_title):
		if _title.has_meta("filename_width"):
			var caption := _fit_title(str(_state.get("title", "")), "", float(_title.get_meta("filename_width")), 15)
			if caption != _title.text:
				_title.text = caption
				_back_filename(_title, float(_title.get_meta("filename_width")))
				composition_layout_changed.emit()
		else:
			_title.text = _fit_title(str(_state.get("title", "")) if _state.get("has_video", false) else I18n.t("Your player"), "", 1.14, 23)
	_refresh_progress()
	_refresh_volume()
	_refresh_depth()
	_refresh_adjustments()
	_refresh_depth_position()
	_update_highlights()
	# The pass above shows fills, resets and the seek thumb by value: a hold hides them again.
	_sync_adjust_clear()

func _process(_delta: float) -> void:
	if danmaku_panel.editor.active(): danmaku_panel.editor.tick(_delta)
	if search_panel.editor.active(): search_panel.editor.tick(_delta)
	var _ft := FrameTimer.start()
	_process_menu()
	FrameTimer.stop("menu.player_process", _ft)

func _process_menu() -> void:
	_apply_held_choice()
	_repeat_nudge()
	_sync_adjust_clear()
	_process_capture_hover()
	if _favorite_notice_until > 0 and Time.get_ticks_msec() >= _favorite_notice_until and not has_pointer_capture():
		_favorite_notice = ""; _favorite_notice_until = 0
		if visible: refresh()
	if visible and Time.get_ticks_msec() >= _refresh_ms:
		refresh_values()

func _draw() -> void:
	if danmaku_panel.opened and (section != 1 or not _state.get("danmaku", {}).get("api", false)):
		danmaku_panel.close()
	search_panel.sync()
	if not _subtitle_open or _subtitle_detail != "search": search_panel.close()
	var started := Time.get_ticks_usec()
	_draw_menu()
	_popups_drawn = _open_popups()
	redraws += 1
	redraw_usec += Time.get_ticks_usec() - started
	FrameHitches.spent("player", started)

func _open_popups() -> Array:
	return [section, _adjustment, _subtitle_open, _mode_open, _volume_open, _audio_open, _depth_open, _danmaku_open, _pip_open, _failure_open,
		bookmarks.opened, disc_titles.opened]

## After an action: values in place, or the whole menu when the action also closed a panel that is still drawn.
func _refresh_action() -> void:
	if _open_popups() == _popups_drawn: refresh_values()
	else: refresh()

func _draw_menu() -> void:
	_group_headers.clear(); _tab_targets.clear()
	if not _state.get("danmaku", {}).get("available", false) or section != 0:
		_danmaku_open = false
	if not _danmaku_open and choices.opened == "danmaku_ring_position": choices.reset()
	if _volume_source != str(_state.get("source_uri", "")) or _volume_session != int(_state.get("audio_session", 0)):
		_volume_hand = ""; _volume_breakthrough = false
	_volume_source = str(_state.get("source_uri", ""))
	_volume_session = int(_state.get("audio_session", 0))
	if bookmarks.opened: _volume_open = false
	if not _track_drag.is_empty() and _track_drag.source != str(_state.get("source_uri", "")): _track_drag.clear()
	if _audio_open and (_audio_source != str(_state.get("source_uri", "")) or section != 0 or _subtitle_open or _mode_open or _volume_open):
		_audio_open = false; choices.reset()
	if disc_titles.opened and (section != 0 or editing_picture() or _audio_open or _subtitle_open or _mode_open or _volume_open or _pip_open or bookmarks.opened):
		disc_titles.reset()
	_clear_layout()
	if str(_state.get("error", "")).is_empty():
		_failure_open = false; _error_details_open = false
	choices.begin(str([section, _volume_source, _volume_session if _volume_open else 0, _state.get("bookmark_scope", ""), _state.get("subtitle_timing_key", ""), _state.get("narration_source", -1), _state.get("narration_resolved_language", "")]), Vector2(-0.43, 0.32))
	_info = null
	_info_live = {}
	_title = null
	_progress = null
	_thumb = null
	_seek_origin = null
	_skip_marks.clear()
	_elapsed = null
	_duration = null
	_status = null
	_listening_status = null
	_listening_detail_label = null
	_interpolation_label = null
	_subtitle_status_label = null
	_subtitle_group_states.clear()
	_panel_status = null
	_modes = {}
	_volume_fill = null
	_volume_knob = null
	_volume_label = null
	_file_audio_target = -1
	_depth_fill = null
	_depth_knob = null
	_depth_label = null
	_depth_boost_fill = null
	_depth_busy = null
	_matte_busy = null
	_narration_busy = null
	_audio_ids = {}
	_subtitle_ids = {}
	_subtitle_file_ids = {}
	_adjust_rows = {}
	_screen_measurement = null
	_mirror_state = null
	_preset_buttons = {}
	if not _immersive_subtitles():
		if choices.opened == "subtitle_distance": choices.reset()
		if _adjustment == "subtitle_distance":
			_finish_adjustment()
			_adjustment = ""
	if not _settings_popup() and not _adjustment.is_empty():
		_draw_adjustments()
		_finish_surface_layout()
		return
	if not _state.get("has_video", false) or _subtitle_source != str(_state.get("source_uri", "")):
		_subtitle_open = false
		_set_subtitle_detail("")
		_subtitle_section = SUBTITLE_COMMON
		_subtitle_offset = 0
		_subtitle_files_open = false; _subtitle_files_offset = 0
	_subtitle_source = str(_state.get("source_uri", ""))
	if not _can_depth(): _close_depth_slider()
	if _failure_open:
		_draw_bar()
		_draw_popup(_draw_failure_panel)
		_finish_surface_layout()
		return
	if not _settings_popup():
		if section == 0: _draw_bar()
		else: _draw_panel()
	else:
		_draw_bar()
		if editing_picture():
			_draw_popup(_draw_picture_panel)
		elif not _adjustment.is_empty():
			_draw_popup(_draw_adjustments)
		elif section != 0:
			_draw_popup(_draw_panel)
	_finish_surface_layout()

func _finish_surface_layout() -> void:
	_spread_invites()
	if inviting() and is_instance_valid(_title) and _title.has_meta("filename_plate"):
		# A file name the invitations reach is put away whole rather than cut in half.
		var plate: MeshInstance3D = _title.get_meta("filename_plate")
		var end: float = _title.position.x + plate.position.x + plate.mesh.size.x * 0.5
		if _invited.any(func(button): return button.node.position.x + button.invite_plate.position.x - button.invite_plate.mesh.size.x * 0.5 < end): _title.visible = false
	if _popup_surfaces.is_empty() and not has_expanded_library():
		_popup_layout_key = ""
		_cinema_popup_centres.clear()
	if cinema_world_anchor:
		for button in _buttons:
			if button.node.get_parent() == self: button["tip_below"] = true
	if scene_overlay: apply_scene_overlay()
	_update_highlights()

## Video settings open as a popup above the bar; the photo menu (a subclass) still swaps its bar
## for full panels and keeps that layout.
func _settings_popup() -> bool:
	return true

func _slider_geometry() -> Dictionary:
	return cards.slider(0.34 if editing_picture() else 0.52 if setting_skip_range() else 0.36)

## Bar controls (100+) stay active under the settings popup; settings tiles use SETTINGS_TILE.
func _bar_target(target: int) -> bool:
	return target >= 100 and target < 100 + OPERATIONS[0].size()

func editing_picture() -> bool:
	return _adjustment == "picture"

func _pip_button_x() -> float:
	return -0.28

func _picture_button_x() -> float:
	var capture_shown: bool = _state.get("capture", {}).get("available", false)
	return 0.42 + 0.14 * (int(capture_shown) + int(disc_titles.available()))

func _read_state() -> Dictionary:
	return state_provider.call() if state_provider.is_valid() else {}

func _drop_replaced_picture_controls() -> bool:
	if _adjustment != "picture" or picture_controls_open_id == int(_state.get("picture_open_id", 0)): return false
	_adjust_hand = ""
	_adjust_target = -1
	_restore_after_adjustment()
	_adjustment = ""
	choices.reset()
	return true

func _picture_key() -> Array:
	return [_state.get("picture_quality"), _state.get("picture_quality_supported"), _state.get("picture_quality_available"),
		_state.get("picture_quality_blocker"), _state.get("grade_curves_locked"), _state.get("picture_upscale_sizes"),
		_state.get("picture_upscale_locked", false), _state.get("picture_upscale_available"), _state.get("picture_denoise"), _state.get("picture_upscale"), _state.get("picture_upscale_blocker"),
		_state.get("picture_interpolation"), _state.get("picture_interpolation_limit", true), _state.get("picture_interpolation_blocker"),
		_state.get("picture_perspective"), _state.get("picture_perspective_blocker"),
		_state.get("picture_anime4k"), _state.get("picture_anime4k_mode"), _state.get("picture_anime4k_tier"), _state.get("picture_anime4k_blocker"), _state.get("picture_anime4k_tiers"),
		_state.get("picture_mono"), _state.get("picture_mono_style"), _state.get("picture_mono_grain"),
		_state.get("picture_source"), _state.get("picture_clear_available"), _state.get("reuse_last_picture"), _state.get("picture_inherit_available")]

func _open_picture_controls() -> void:
	picture_controls_open_id = int(_state.get("picture_open_id", 0))
	_adjustment = "picture"
	# A plugin on: the panel opens on the plugins tab, where its settings are.
	var plugged: bool = _state.get("picture_anime4k", false) or _state.get("picture_mono", false)
	plugged = plugged or (_state.get("picture_perspective", false) and _state.get("picture_perspective_blocker", "hidden") != "hidden")
	_picture_tab = (2 if plugged else 0) if _state.get("picture_quality_supported", false) else 1
	_picture_advanced = false
	_grade_page = 0
	_capture_open = false
	refresh()

## Picture quality, colour and plugins are tabs of one height; the colour tab's advanced values are a
## page of their own, whose three groups are the tabs.
func _draw_picture_panel() -> void:
	const ROW := 0.064
	var x := PICTURE_PANEL_X
	var has_mode: bool = _state.get("picture_quality_supported", false)
	var in_color := _picture_tab == 1 or not has_mode
	var advanced := in_color and _picture_advanced
	var rows: Array = _grade_rows(Grade.PAGES[_grade_page] if advanced else ["exposure", "contrast", "saturation"]) if in_color \
		else _picture_plugin_rows() if _picture_tab == 2 else _picture_quality_rows()
	if in_color and not advanced: rows.append([func(y: float) -> void: cards.link(PICTURE_ADVANCED, I18n.t("Advanced color"), y), 1])
	var foot := []
	if advanced: foot.append([func(y: float) -> void: cards.link(440, I18n.t("Reset custom"), y, "", "reset"), 2])
	elif _state.get("picture_inherit_available", false):
		# Clearing keeps its place with nothing to clear, so a second press finds no other control there.
		foot.append([func(y: float) -> void: cards.setting(I18n.t("Reuse last picture settings"), {"key": "reuse_last_picture", "value": _state.get("reuse_last_picture", false), "switch": true, "choices": []}, y), 2])
	var clearable: bool = _state.get("picture_clear_available", false)
	if clearable or not foot.is_empty(): foot.append([func(y: float) -> void: cards.link(PICTURE_CLEAR, I18n.t("Clear video settings"), y, "", "trash", clearable), 2])
	var tail: float = 0.030 + (ROW + cards.GAP if not foot.is_empty() else 0.0)
	var height := PICTURE_PANEL_HEIGHT if has_mode or advanced else SETTINGS_HEAD + 0.074 + rows.size() * ROW + tail
	var top := POPUP_BOTTOM + height
	var size := Vector2(PICTURE_PANEL_WIDTH, height)
	_picture_panel_bounds = Rect2(Vector2(x - size.x / 2, POPUP_BOTTOM), size)
	cards.frame(size, Vector2(x, POPUP_BOTTOM + height / 2))
	_picture_drawn = _picture_key()
	cards.open(x - 0.42, x + 0.42, ROW)
	var head := top - 0.055
	var end: float = cards.right - 0.075
	_glyph(PICTURE_CLOSE, "close", Vector2(cards.right - 0.036, head), 0.055, true, I18n.t("Close"))
	var source: String = _state.get("picture_source", "")
	if source in ["file", "last"]:
		# A mark, not a button.
		_glyph(PICTURE_SOURCE, "history", Vector2(cards.right - 0.104, head), 0.054, false, I18n.t("Saved for this video" if source == "file" else "Reuse last picture settings"))
		_buttons.back()["hover_disabled"] = true
		end -= 0.066
	var back := section == 1 and not advanced # opened from the Playback tab
	if back:
		_glyph(400, "previous", Vector2(cards.left + 0.030, head), 0.058, true, I18n.t("Back"))
		_buttons.back().base_color = TILE
	if advanced:
		_glyph(PICTURE_ADVANCED, "previous", Vector2(cards.left + 0.030, head), 0.058, true, I18n.t("Back"))
		_buttons.back().base_color = TILE
		_glyph(GRADE_PAGE_RESET, "reset", Vector2(end - 0.029, head), 0.054, _grade_page_needs_reset(), I18n.t("Reset page"))
		_tab_strip(GRADE_PAGES.map(func(title: String) -> Array: return [430 + GRADE_PAGES.find(title), title, GRADE_PAGES[_grade_page] == title, true]), cards.left + 0.075, end - 0.066, head)
	elif has_mode:
		_tab_strip([[PICTURE_QUALITY_TAB, "Picture quality", _picture_tab == 0, true], [PICTURE_QUALITY_TAB + 1, "Color", _picture_tab == 1, true], [PICTURE_PLUGIN_TAB, "Plugins", _picture_tab == 2, true]], cards.left + (0.075 if back else 0.0), end, head)
	else: cards.header(I18n.t("Picture quality & color"), head, 0, 400 if back else 0)
	var y := top - SETTINGS_HEAD
	if has_mode and not advanced:
		_picture_quality_switch(y - ROW * 0.5)
		cards.close()
		y -= ROW + cards.GAP
	if in_color and not advanced:
		_draw_picture_presets(x, y - 0.027)
		cards.segments(Grade.PRESETS.size(), 0.832, x)
		y -= 0.074
	cards.pitch = cards.fit_pitch(rows, y - POPUP_BOTTOM - tail, ROW + 0.008 if advanced else ROW)
	cards.flow(rows, y - cards.pitch * 0.5)
	cards.close()
	cards.pitch = ROW
	cards.flow(foot, POPUP_BOTTOM + 0.030 + ROW * 0.5)
	cards.close()
	_refresh_adjustments()
	choices.bounds = Vector2(POPUP_BOTTOM + 0.015, top - 0.01)
	choices.finish()

const GRADE_PAGES := ["Basic", "RGB gain", "RGB gamma / offset"]

func _draw_picture_presets(x: float, y: float) -> void:
	for index in Grade.PRESETS.size():
		var preset: String = Grade.PRESETS[index]
		_button(410 + index, I18n.t(preset), Vector2(x + (index - 1.5) * 0.17, y), Vector2(0.157, 0.05))
		set_label_size(_buttons.back().node.get_child(0), TEXT_AUX)
		_preset_buttons[preset] = _buttons.back()

## One slider row per colour value, for cards.flow.
func _grade_rows(keys: Array) -> Array:
	return range(keys.size()).map(func(index: int) -> Array:
		var key: String = keys[index]
		return [func(y: float) -> void:
			_adjustment_row(450 + index, key, "Brightness" if key == "exposure" and not _picture_advanced else Grade.NAMES[key], Grade.limits(key), y)
			if _grade_locked(key): _lock_row(450 + index, _grade_lock_reason())
			elif key == "saturation" and _mono_on(): _lock_row(450 + index, PICTURE_MONO_REPLACES), 1])

func _settings_open() -> bool:
	return _failure_open or section != 0 or not _adjustment.is_empty()

## The settings popup's panel above the bar, like the subtitle and video mode popups; returns its top.
## The settings popup's panel above the bar, like the subtitle and video mode popups; returns its top.
func _settings_frame(height: float = SETTINGS_HEIGHT) -> float:
	var panel := _quad(Vector2(POPUP_WIDTH, height), Vector3(0, POPUP_BOTTOM + height / 2, 0.001), Color(PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.045 if _modern_finish() else 0.025)
	add_child(panel); _decorations.append(panel)
	_block_rays(panel, Vector2(POPUP_WIDTH, height))
	return POPUP_BOTTOM + height

## Both layouts draw the playback settings and the subtitle panel as the same rows.
func _card_pages() -> bool:
	if not _settings_popup() or _failure_open: return false
	return _subtitle_open and not clone_panel.opened or _settings_open() and _adjustment in ["", "screen", "stereo_view", "picture"]

## Pages under the tabs: the video's own playback, its screen, then the two effects with many rows.
func _settings_tabs() -> Array:
	var tabs := [[PLAYBACK_SETTINGS, "Playback"], [SCREEN_SETTINGS, "Screen"]]
	if _has_depth_settings(): tabs.append([DEPTH_GROUP, "2D to 3D"])
	if _enabled("alpha"): tabs.append([ALPHA_GROUP, "AI passthrough"])
	return tabs + [[12, "Info"]]

func _settings_tab() -> int:
	if _adjustment == "screen": return SCREEN_SETTINGS
	if section == 2: return 12
	if _depth_expanded and _has_depth_settings(): return DEPTH_GROUP
	return ALPHA_GROUP if _alpha_expanded and _enabled("alpha") else PLAYBACK_SETTINGS

var _settings_left := PLAYBACK_SETTINGS

func _open_settings_tab(target: int) -> void:
	danmaku_panel.close()
	_settings_left = target
	trim_panel.cancel()
	_failure_open = false; _error_details_open = false
	_finish_adjustment()
	choices.reset()
	_subtitle_open = false; _mode_open = false; _volume_open = false
	_close_depth_slider()
	section = 2 if target == 12 else 1
	if target == SCREEN_SETTINGS and _adjustment != "screen": _expanded_screen_group = SCREEN_PLACEMENT_GROUP
	_adjustment = "screen" if target == SCREEN_SETTINGS else ""
	_depth_expanded = target == DEPTH_GROUP; _alpha_expanded = target == ALPHA_GROUP; _alpha_tuning = false; _skip_open = false
	refresh()

func _tab_strip(tabs: Array, from: float, to: float, y: float) -> void:
	super(tabs, from, to, y)
	for tab: Array in tabs: _tab_targets.append(int(tab[0]))

## The head of a page behind the tabs: the way back, its title, close.
func _settings_heading(title: String, top: float, back: int = 400) -> void:
	cards.open()
	cards.header(I18n.t(title), top - 0.055, SETTINGS_CLOSE, back)
	if _adjustment == "screen": _group_headers.append(back)

## Yellow "!" before an option that leaves the compositor layer; the ray tooltip explains why.
func _eye_buffer_note(target: int, centre: Vector2, parent: Node3D = null, diameter: float = 0.036) -> void:
	if not _state.get("layer_available", false): return
	# A quiet outline, not a filled badge: an invisible hover target carrying a ring and the mark.
	_button(EYE_BUFFER_NOTE + target, "", centre, Vector2.ONE * diameter, false, "", false, parent)
	var note: Dictionary = _buttons.back()
	note["hover_disabled"] = true
	note["radius"] = diameter / 2
	note.base_color = Color(TILE, 0)
	note.node.position.z += 0.003
	note.node.material_override.set_shader_parameter("surface_color", note.base_color)
	note.node.add_child(_ring(diameter, WARNING))
	_tips[note.target] = I18n.t("Leaves the compositor layer: higher GPU load, may drop frames")

static var _ring_shader: Shader

func _ring(diameter: float, tint: Color) -> MeshInstance3D:
	if not _ring_shader:
		_ring_shader = Shader.new()
		_ring_shader.code = """shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled;
uniform vec4 tint : source_color;
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float w = fwidth(r);
	ALBEDO = tint.rgb;
	float ring = smoothstep(0.78 - w, 0.78 + w, r) * (1.0 - smoothstep(0.95 - w, 0.95 + w, r));
	// "!": a bar and a dot drawn here, so the mark stays bold at a few millimetres.
	vec2 p = UV * 2.0 - 1.0;
	float bar = (1.0 - smoothstep(0.11 - w, 0.11 + w, abs(p.x))) * step(-0.52, p.y) * step(p.y, 0.16);
	float point_mark = 1.0 - smoothstep(0.13 - w, 0.13 + w, length(p - vec2(0.0, 0.40)));
	ALPHA = tint.a * max(ring, max(bar, point_mark));
}"""
	var node := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * diameter
	node.mesh = mesh
	node.position = Vector3(0, 0, 0.002)
	var material := ShaderMaterial.new()
	material.shader = _ring_shader
	material.set_shader_parameter("tint", tint)
	material.render_priority = 13
	node.material_override = material
	return node

func _bookmark_caption(text: String, point: Vector3, size: int) -> void:
	_label(text, point, size)

func _back_filename(label: Label3D, width: float) -> void:
	label.set_meta("filename_width", width)
	# An opaque, close-fitting caption plate keeps fractional glyph coverage inside
	# one HD capture. It avoids both eye-buffer blur and double-alpha glyph holes.
	# Label3D's mesh/AABB is deferred; measure the font now, before the first capture.
	var text_size := label.font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size) * label.pixel_size
	var size := Vector2(text_size.x + 0.024, maxf(text_size.y + 0.014, 0.036))
	var plate: MeshInstance3D = label.get_meta("filename_plate") if label.has_meta("filename_plate") else null
	if not is_instance_valid(plate):
		plate = _quad(size, Vector3.ZERO, Color(PANEL, 1.0), 11)
		label.add_child(plate); label.set_meta("filename_plate", plate)
	plate.position = Vector3(0, 0, -0.002)
	plate.mesh.size = size
	plate.material_override.set_shader_parameter("surface_size", size)
	plate.material_override.set_shader_parameter("corner_radius", size.y * 0.5)
	plate.visible = not label.text.is_empty()

## While watching, laid out like common VR players: a small translucent bar (title, then
## sound and subtitles | previous, play, next | Alpha, 2D -> 3D, video mode, settings, then the timeline),
## round actions floating above it, icons only with their names on hover.
func _draw_bar() -> void:
	CastPanel.draw(self, cast_state, 0.65 if _volume_open else 0.42, false)
	_set_backdrop(Vector2(1.16, 0.34), Vector2(0, -0.025))
	_style_control_bar()
	_backdrop.material_override.set_shader_parameter("corner_radius", 0.05)
	var title_width := 0.84 if _state.get("watch_available", false) else 0.9
	_title = _label(_fit_title(str(_state.get("title", "")) if _state.get("has_video", false) else "", "", title_width, 15), Vector3(0, 0.1, 0.004), 15)
	_back_filename(_title, title_width)
	if not str(_state.get("error", "")).is_empty():
		_title.visible = false
		var usb_action := _usb_action() if not _failure_open else ""
		var takeover := not usb_action.is_empty()
		# The USB action sits where the failure is first seen, beside the failure entry.
		_button(ERROR_OPEN, I18n.t("Playback failed") + "  ›", Vector2(-0.17 if takeover else 0.0, 0.1), Vector2(0.5 if takeover else 0.90, 0.055))
		_buttons.back().base_color = Color(TILE, 0.0)
		_buttons.back().foreground = WARNING
		_buttons.back().node.get_child(0).modulate = WARNING
		if takeover: _button(USB_TAKEOVER, I18n.t(usb_action), Vector2(0.28, 0.1), Vector2(0.38, 0.055), true, "usb", true)
	_title.modulate = MUTED
	var row := 0.025
	_glyph(109, _sound_icon(), Vector2(VOLUME_X, row), 0.075, _enabled("mute"), _volume_tip())
	_style_sound(_buttons.back())
	_glyph(110, "subtitle_voice" if _narration_on() else "subtitle", Vector2(-0.4, row), 0.075, _enabled("subtitles"), I18n.t("Subtitles") + ": " + _subtitle_name() + ("\n" + _narration_status() if _narration_on() else ""))
	_narration_busy = _busy_ring(_buttons.back().node, 0.075)
	_bar_drawn = _bar_key()
	_glyph(111, "voice", Vector2(-0.3, row), 0.075, _enabled("audio"), I18n.t("Audio"))
	if _cast_allowed("previous_video"): _glyph(101, "previous_video", Vector2(-0.13, row), 0.08, _enabled("previous_video"), I18n.t("Previous video"))
	if _cast_allowed("play"):
		_round(102, _play_icon(), Vector2(0, row), 0.095, _enabled("play"), true, _play_tip())
	if _cast_allowed("next_video"): _glyph(103, "next_video", Vector2(0.13, row), 0.08, _enabled("next_video"), I18n.t("Next video"))
	var spatial := bool(_state.get("spatial_video", false))
	if spatial: _close_depth_slider()
	_sample_control(104, "alpha", Vector2(0.26 if spatial else 0.23, row), 0.075, _enabled("alpha"), I18n.t(OVERSIZED if _state.get("oversized", false) and not _state.get("packed_mask", false) else "AI portrait passthrough"), I18n.t("AI portrait passthrough"))
	_matte_busy = _busy_ring(_buttons.back().node, 0.075)
	if not spatial:
		_sample_control(112, "depth", Vector2(0.32, row), 0.075, _enabled("depth"), _depth_tip(), I18n.t("2D to 3D"))
		_depth_busy = _busy_ring(_buttons.back().node, 0.075)
	_glyph(MODE, "view_mode", Vector2(0.38 if spatial else 0.41, row), 0.075, true, I18n.t("Video mode"))
	_glyph(11, "settings", Vector2(0.5, row), 0.075, true, I18n.t("Settings"))
	if not _state.get("cast", {}).get("live_mirror", false): _seek_bar(-0.08)
	# Transient seek feedback must leave the bookmark endpoints readable.
	var has_markers: bool = not _state.get("bookmarks", []).is_empty()
	_status = _label("", Vector3(0, -0.044 if has_markers else -0.15, 0.004), 14 if has_markers else 20)
	_read_video_caption()
	_refresh_status()
	_refresh_seek_card()
	var show_bookmarks := _cast_allowed("bookmarks")
	if _shortcuts_yield():
		# Omit the whole shortcuts row, including hits and hover-only controls.
		if music_quick: music_quick.reset()
		_capture_time = null
		var capture: Dictionary = _state.get("capture", {})
		if capture.get("recording", false):
			_round(CAPTURE_RECORD, "stop", Vector2(0.50, 0.215), 0.08, true, false, I18n.t("Stop recording · B"))
			_buttons.back().node.get_child(1).material_override.albedo_color = UiTheme.color("record")
			_capture_time = _label(preload("res://scripts/capture_overlay.gd").clock_text(int(capture.get("duration_ms", 0))), Vector3(0.39, 0.215, 0.008), 16)
	else:
		_draw_bar_shortcuts(show_bookmarks)
	_place_device_status(Vector2(0, -0.245))
	if show_bookmarks: bookmarks.draw(not _shortcuts_yield())
	_expand_bar_action_hits()
	if _mode_open:
		_draw_popup(_draw_modes)
	if _volume_open:
		if cinema_world_anchor: _draw_popup(_draw_volume)
		else: _draw_volume()
	if _depth_open:
		if cinema_world_anchor: _draw_popup(_draw_depth)
		else: _draw_depth()
	if _subtitle_open:
		_draw_popup(_draw_subtitles)
	if _audio_open:
		_draw_popup(_draw_audio)
	if disc_titles.opened:
		_draw_popup(disc_titles.draw)
	if _danmaku_open:
		_draw_popup(_draw_danmaku)

## The row of shortcuts gives its place to a panel opened from the bar below it.
func _shortcuts_yield() -> bool: return _volume_open

func _draw_bar_shortcuts(show_bookmarks: bool) -> void:
	# Floating actions above the bar.
	_round(PIP, "pip", Vector2(_pip_button_x(), 0.215), 0.08, bool(_state.get("has_video", false)) and bool(_state.get("pip_available", true)), int(_state.get("pip_count", 0)) > 0,
		I18n.t("Finish recording to open picture in picture" if not _state.get("pip_available", true) and _state.get("capture", {}).get("recording", false) else "Picture in picture"))
	if not _state.get("pip_available", true) and _state.get("capture", {}).get("recording", false): _buttons.back()["hover_disabled"] = true
	if _pip_open:
		pip_controls.draw()
	_round(107, "close", Vector2(-0.14, 0.215), 0.08, _enabled("stop"), false, I18n.t("Return to picture-in-picture" if _state.get("cast", {}).get("live_mirror", false) else ("End cast" if _state.has("cast") else ("Close" if clone_panel.opened else "Close video"))))
	_round(100, "folder", Vector2(0, 0.215), 0.08, true, false, I18n.t("Library"))
	_round(108, "recenter", Vector2(0.14, 0.215), 0.08, true, false, I18n.t("Recenter"))
	if _cast_allowed("favorite"): _draw_favorite(Vector2(0.28, 0.215))
	disc_titles.draw_button(Vector2(0.56 if _state.get("capture", {}).get("available", false) else 0.42, 0.215))
	_draw_capture_action()
	if _state.get("has_video", false) and _cast_allowed("color_grade"):
		var picture := Vector2(_picture_button_x(), 0.215)
		_round(PICTURE_OPEN, "adjust", picture, 0.08, true, _adjustment == "picture", I18n.t("Picture quality & color"))
		if _quality_on():
			_mark_active(_buttons.back())
			_tips[PICTURE_OPEN] += "\n" + I18n.t("Picture quality mode") + ": " + I18n.t("On")
		# Bilibili web playback or a validated companion file.
		if _state.get("danmaku", {}).get("available", false): _draw_danmaku_button(picture + Vector2(0.14, 0.0))
	if _state.get("audio_play_during_video", false):
		if not music_quick: music_quick = preload("res://scripts/music_quick_controls.gd").new(self, func(): action_requested.emit("music_toggle"))
		_draw_music_entry(show_bookmarks)
	elif music_quick: music_quick.reset()

func _draw_music_entry(show_bookmarks: bool) -> void:
	var x := -0.56 if show_bookmarks and bookmarks.list_visible() else -0.42
	music_quick.draw(MUSIC_OPEN, Vector2(x, 0.215), _state)

func _draw_danmaku_button(centre: Vector2) -> void:
	var enabled := bool(_state.danmaku.get("enabled", false))
	_round(DANMAKU_OPEN, "", centre, 0.08, true, enabled, I18n.t("Danmaku") + " · " + I18n.t("On" if enabled else "Off"))
	var label: Label3D = _buttons.back().node.get_child(0)
	label.text = "弹"
	label.font = ui_bold_font()
	set_label_size(label, 24)

func _danmaku_panel_x(width: float) -> float:
	return _picture_button_x() + 0.18 - width * 0.5

func _draw_danmaku() -> void:
	var state: Dictionary = _state.danmaku
	var enabled := bool(state.enabled)
	# Outside the picture only applies while the comments may not cover it.
	var outside: bool = not state.cover_screen and state.get("outside_available", false)
	if cards.on():
		_draw_danmaku_page(state, enabled, outside)
		return
	var api := bool(state.get("api", false))
	var width := 0.61
	var height := (0.502 if api else 0.434) + (0.069 if outside else 0.0)
	var x := _danmaku_panel_x(width)
	var top := POPUP_BOTTOM + height
	var panel := _quad(Vector2(width, height), Vector3(x, POPUP_BOTTOM + height * 0.5, 0.001), Color(PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.025)
	add_child(panel); _decorations.append(panel); _block_rays(panel, Vector2(width, height))
	var heading := _label(I18n.t("Danmaku"), Vector3(x - 0.264, top - 0.044, 0.004), TEXT_TITLE)
	heading.font = ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_button(DANMAKU_TOGGLE, I18n.t("On" if enabled else "Off"), Vector2(x + 0.202, top - 0.044),
		Vector2(0.13, 0.051), true, "", enabled)
	if api:
		_draw_danmaku_source(top - 0.115, x - 0.264, x + 0.267, 0.05)
		top -= 0.069
	for index in range(2):
		var title: String = ["360° surround", "Vertical rain"][index]
		_button(DANMAKU_MODE + index, I18n.t(title), Vector2(x + (index - 0.5) * 0.279, top - 0.115),
			Vector2(0.264, 0.053), true, "", state.mode == index)
	_danmaku_row_title("Danmaku density", x, top - 0.184, -0.041)
	for index in range(3):
		var title: String = ["Low", "Medium", "High"][index]
		_button(DANMAKU_DENSITY + index, I18n.t(title), Vector2(x + 0.006 + index * 0.105, top - 0.184),
			Vector2(0.094, 0.05), true, "", state.density == index)
	_danmaku_row_title("Allow covering the picture", x, top - 0.253)
	_button(DANMAKU_COVER, I18n.t("On" if state.cover_screen else "Off"), Vector2(x + 0.202, top - 0.253),
		Vector2(0.13, 0.05), true, "", state.cover_screen)
	var y := top - 0.322
	if outside and state.mode == 0:
		_danmaku_row_title("Placement", x, y, -0.073)
		choices.field(null, {"key": "danmaku_ring_position", "value": state.get("ring_position", "around"),
			"dropdown": true, "width": 0.59, "choices": [
				{"label": "Around the picture", "value": "around"},
				{"label": "Above and below", "value": "both"},
				{"label": "Above only", "value": "above"},
				{"label": "Below only", "value": "below"}]}, Vector2(x + 0.097, y), 0.34, 0.05)
		if choices.opened == "danmaku_ring_position": choices.anchor.x = x
		y -= 0.069
	elif outside:
		_danmaku_row_title("Only outside the picture", x, y)
		var only := bool(state.get("outside_only", false))
		_button(DANMAKU_OUTSIDE, I18n.t("On" if only else "Off"), Vector2(x + 0.202, y), Vector2(0.13, 0.05), true, "", only)
		y -= 0.069
	_adjustment_row(DANMAKU_TRANSPARENCY, "danmaku_transparency", "Transparency", Vector3(0, 90, 5), y, {
		"title_x": x - 0.264, "title_size": TEXT_BODY, "value_x": x - 0.05, "value_size": TEXT_AUX,
		"left": x - 0.03, "width": 0.21, "hit": 0.04, "height": 0.055, "thickness": 0.007, "knob": 0.021,
		"reset_x": x + 0.24, "reset_size": 0.046})
	_refresh_adjustments()
	var message := str(state.status) if enabled and not api else ""
	if not message.is_empty():
		var status := _label(I18n.t(message), Vector3(x - 0.264, y - 0.064, 0.004), TEXT_AUX)
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		status.modulate = MUTED
	if api:
		top += 0.069
		_button(danmaku_panel.ENTRY, I18n.t("Danmaku API"), Vector2(x - 0.074, POPUP_BOTTOM + 0.042), Vector2(0.38, 0.053))
		var auto := bool(state.get("automatic", false))
		_button(danmaku_panel.SWITCH, I18n.t("On" if auto else "Off"), Vector2(x + 0.202, POPUP_BOTTOM + 0.042), Vector2(0.13, 0.053), true, "", auto)
	# Let the list extend above this short panel so its field remains visible.
	choices.bounds = Vector2(POPUP_BOTTOM, top + 0.06)
	choices.finish()

## Where the comments come from, in words, and what can be done about it at the right end.
func _draw_danmaku_source(y: float, left: float, right: float, height: float) -> void:
	var line := danmaku_panel.line(_state.danmaku)
	var room := right
	for spec in [[danmaku_panel.CHANGE, line.change], [danmaku_panel.ACT, line.act]]:
		if str(spec[1]).is_empty(): continue
		var title := I18n.t(str(spec[1]))
		var wide := clampf(text_width(title, TEXT_BODY) + 0.05, 0.10, 0.20)
		_button(spec[0], title, Vector2(room - wide * 0.5, y), Vector2(wide, height))
		if cards.on():
			_buttons.back().base_color = cards.fill()
			cards.lift(_buttons.back())
		room -= wide + 0.012
	var words := _label(line.text, Vector3(left, y, 0.004), TEXT_BODY)
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	cards.put(words, line.text, room - left - 0.01)
	if line.warn: words.modulate = UiTheme.color("warning")
	# The whole of a line that was cut stands with the button beside it.
	var whole: String = line.text + "\n" if words.text != line.text else ""
	if not line.change.is_empty(): _tips[danmaku_panel.CHANGE] = whole + I18n.t("Danmaku source and timing")
	if not line.act.is_empty() and not whole.is_empty(): _tips[danmaku_panel.ACT] = line.text

func _draw_danmaku_page(state: Dictionary, enabled: bool, outside: bool) -> void:
	const WIDTH := 0.70
	var api := bool(state.get("api", false))
	var status := str(state.status) if enabled and not api else ""
	var rows := 5 + int(outside) + int(api) * 2
	var ROW := minf(0.075, (SETTINGS_HEIGHT - 0.056 - cards.GAP) / rows)
	var height: float = 0.056 + cards.GAP + rows * ROW + (0.04 if not status.is_empty() else 0.0)
	var x := _danmaku_panel_x(WIDTH)
	var top := POPUP_BOTTOM + height
	cards.frame(Vector2(WIDTH, height), Vector2(x, POPUP_BOTTOM + height * 0.5))
	cards.open(x - 0.322, x + 0.322, ROW)
	var y := top - 0.028 - ROW * 0.5
	cards.toggle(DANMAKU_TOGGLE, DANMAKU_TOGGLE, I18n.t("Danmaku"), enabled, y)
	cards.named.font = ui_bold_font()
	cards.close()
	y -= ROW + cards.GAP
	if api:
		cards.plate(y)
		_draw_danmaku_source(y, cards.left + cards.PAD, cards.right - cards.PAD, 0.052)
		y -= ROW
	cards.plate(y)
	for index in 2:
		_button(DANMAKU_MODE + index, I18n.t(["360° surround", "Vertical rain"][index]), Vector2(x + (index - 0.5) * 0.279, y), Vector2(0.264, 0.055))
		if state.mode == index: _buttons.back().base_color = SELECTED
	cards.segments(2, 0.588, x)
	y -= ROW
	cards.plate(y)
	cards.title(I18n.t("Danmaku density"), y, 0.26)
	for index in 3:
		_button(DANMAKU_DENSITY + index, I18n.t(["Low", "Medium", "High"][index]), Vector2(x + 0.05 + index * 0.105, y), Vector2(0.094, 0.055))
		if state.density == index: _buttons.back().base_color = SELECTED
	cards.segments(3, 0.31, cards.right - cards.PAD - 0.155)
	y -= ROW
	cards.toggle(DANMAKU_COVER, DANMAKU_COVER, I18n.t("Allow covering the picture"), bool(state.cover_screen), y)
	y -= ROW
	if outside and state.mode == 0:
		cards.setting(I18n.t("Placement"), {"key": "danmaku_ring_position", "value": state.get("ring_position", "around"), "dropdown": true, "choices": [
			{"label": "Around the picture", "value": "around"}, {"label": "Above and below", "value": "both"},
			{"label": "Above only", "value": "above"}, {"label": "Below only", "value": "below"}]}, y)
		y -= ROW
	elif outside:
		cards.toggle(DANMAKU_OUTSIDE, DANMAKU_OUTSIDE, I18n.t("Only outside the picture"), bool(state.get("outside_only", false)), y)
		y -= ROW
	_adjustment_row(DANMAKU_TRANSPARENCY, "danmaku_transparency", "Transparency", Vector3(0, 90, 5), y, cards.slider(0.21))
	cards.close()
	_refresh_adjustments()
	if api:
		y -= ROW
		cards.right = x + 0.125
		cards.link(danmaku_panel.ENTRY, I18n.t("Danmaku API"), y)
		cards.right = x + 0.322
		cards.toggle(danmaku_panel.SWITCH, danmaku_panel.SWITCH, "", state.get("automatic", false), y, true, "", x + 0.125, x + 0.322)
		cards.close()
	if not status.is_empty(): cards.caption(I18n.t(status), y - ROW * 0.5 - 0.024)
	choices.bounds = Vector2(POPUP_BOTTOM, top + 0.06)
	choices.finish()

## [to]: where the row's control begins.
func _danmaku_row_title(title: String, x: float, y: float, to: float = 0.137) -> void:
	var label := _label(I18n.t(title), Vector3(x - 0.264, y, 0.004), TEXT_BODY)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_fit_label(label, to + 0.264 - 0.01)

func danmaku_exclusions() -> Array[Dictionary]:
	var areas: Array[Dictionary] = [{"pose": global_transform, "rect": _bar_bounds()}]
	for surface in _popup_surfaces:
		areas.append({"pose": surface.global_transform, "rect": surface.get_meta("menu_surface_bounds", Rect2())})
	return areas

## Whether this player can place surround sound around the listener. Where it cannot, there is no row.
func _surround_offered() -> bool: return _state.get(SoundField.KEY) != null

func _surround_field(point: Vector2, height: float) -> void:
	var options := SoundField.choices()
	var chosen: String = _state[SoundField.KEY]
	for option in options:
		if option.value == SoundField.SURROUND and not _state.get("surround_available", false): option.disabled = true; option.hint = SoundField.NEEDS_SURROUND
		elif option.value == chosen and not str(_state.get("surround_error", "")).is_empty(): option.hint = SoundField.FAILED
	# A track with nothing to put around the viewer plays as plain stereo, and the row says so.
	if chosen == SoundField.SURROUND and not _state.get("surround_available", false): chosen = SoundField.STEREO
	choices.field(null, {"key": SoundField.KEY, "value": chosen, "choices": options, "compact": true}, point, 0.64, height)

## Tracks as rows with the playing one checked, then how surround sound is played and the sync slider.
func _draw_audio_page(tracks: Array, scrolling: bool) -> void:
	const ROW := 0.078
	var shown := mini(4, tracks.size())
	var height: float = 0.105 + shown * ROW + (0.072 if scrolling else 0.0) + (cards.GAP if shown > 0 and not scrolling else 0.0) + (0.18 if _surround_offered() else 0.09) + 0.03
	var top := _settings_frame(height)
	cards.open(-0.51, 0.51, ROW)
	cards.header(I18n.t("Audio"), top - 0.055, AUDIO_CLOSE)
	var y := top - 0.105 - ROW * 0.5
	for index in range(_audio_offset, _audio_offset + shown):
		var track: Dictionary = tracks[index]
		var target := AUDIO_ROW + index
		_audio_ids[target] = int(track.value)
		var title := I18n.t(str(track.label))
		var suffix := str(track.get("suffix", ""))
		var button: Dictionary = cards.button(target, _fit_title(title, suffix, 0.88, TEXT_BODY), y)
		_tips[target] = title + suffix
		if int(track.value) == int(_state.get("audio_track_id", -1)):
			button.base_color = SELECTED
			_icon("check", Vector3(0.466, 0, 0.004), 0.029, ACCENT, button.node)
		y -= ROW
	cards.close()
	if scrolling:
		y += ROW * 0.5 - 0.036
		_button(AUDIO_UP, "↑", Vector2(-0.075, y), Vector2(0.13, 0.054), _audio_offset > 0)
		_button(AUDIO_DOWN, "↓", Vector2(0.075, y), Vector2(0.13, 0.054), _audio_offset + 4 < tracks.size())
		y -= 0.036 + 0.045
	else: y += ROW * 0.5 - 0.045 - (cards.GAP if shown > 0 else 0.0)
	if _surround_offered():
		cards.plate(y, 0.09)
		var name: Label3D = cards.title(I18n.t(SoundField.TITLE), y, 0.26)
		_surround_field(Vector2(0.162, y), 0.056)
		y -= 0.09
	cards.plate(y, 0.09)
	cards.title(I18n.t("Audio sync"), y, 0.26)
	choices.field(null, AudioTiming.slider_row(float(_state.get("audio_delay", 0.0)), str(_state.get("source_uri", "")), str(_state.get("audio_timing_key", ""))), Vector2(0.162, y), 0.64, 0.056)
	cards.close()
	choices.bounds = Vector2(POPUP_BOTTOM, top - 0.08)
	choices.finish()

func _draw_audio() -> void:
	var tracks: Array = _state.get("audio_options", [])
	_audio_offset = clampi(_audio_offset, 0, maxi(0, tracks.size() - 4))
	var scrolling := tracks.size() > 4
	if cards.on():
		_draw_audio_page(tracks, scrolling)
		return
	var height := 0.23 + mini(4, tracks.size()) * 0.075 + (0.06 if scrolling else 0.0) + (0.08 if _surround_offered() else 0.0)
	var top := POPUP_BOTTOM + height
	var panel := _quad(Vector2(POPUP_WIDTH, height), Vector3(0, POPUP_BOTTOM + height / 2, 0.001), Color(PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.025)
	add_child(panel); _decorations.append(panel); _block_rays(panel, Vector2(POPUP_WIDTH, height))
	var heading := _label(I18n.t("Audio"), Vector3(-0.48, top - 0.05, 0.004), TEXT_TITLE)
	heading.font = ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_glyph(AUDIO_CLOSE, "close", Vector2(0.465, top - 0.05), 0.055, true, I18n.t("Close"))
	var y := top - 0.13
	for index in range(_audio_offset, mini(tracks.size(), _audio_offset + 4)):
		var track: Dictionary = tracks[index]
		var target := AUDIO_ROW + index
		_audio_ids[target] = int(track.value)
		var title := I18n.t(str(track.label))
		var suffix := str(track.get("suffix", ""))
		_button(target, _fit_title(title, suffix, 0.78, TEXT_BODY), Vector2(0, y), Vector2(0.92, 0.065))
		var button: Dictionary = _buttons.back()
		var label: Label3D = button.node.get_child(0)
		set_label_size(label, TEXT_BODY); label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.position.x = -0.42
		_tips[target] = title + suffix
		if int(track.value) == int(_state.get("audio_track_id", -1)):
			button.base_color = SELECTED
			_icon("check", Vector3(0.414, 0, 0.004), 0.029, ACCENT, button.node)
		y -= 0.075
	if scrolling:
		_button(AUDIO_UP, "↑", Vector2(-0.07, y + 0.015), Vector2(0.10, 0.05), _audio_offset > 0)
		_button(AUDIO_DOWN, "↓", Vector2(0.07, y + 0.015), Vector2(0.10, 0.05), _audio_offset + 4 < tracks.size())
		y -= 0.06
	if _surround_offered():
		var name := _label(_fit_title(I18n.t(SoundField.TITLE), "", 0.27, TEXT_BODY), Vector3(-0.48, y - 0.01, 0.004), TEXT_BODY)
		name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_surround_field(Vector2(0.14, y - 0.01), 0.056)
		y -= 0.08
	var label := _label(I18n.t("Audio sync"), Vector3(-0.48, y - 0.01, 0.004), TEXT_BODY)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	choices.field(null, AudioTiming.slider_row(float(_state.get("audio_delay", 0.0)), str(_state.get("source_uri", "")), str(_state.get("audio_timing_key", ""))), Vector2(0.14, y - 0.01), 0.64, 0.065)
	choices.bounds = Vector2(POPUP_BOTTOM, top - 0.08)
	choices.finish()

func _scroll_audio(rows: int) -> void:
	var offset := clampi(_audio_offset + rows, 0, maxi(0, _state.get("audio_options", []).size() - 4))
	if offset != _audio_offset: _audio_offset = offset; refresh()

func _narration_status() -> String:
	if not _narration_on(): return ""
	if not str(_state.get("narration_preview_status", "")).is_empty(): return I18n.t(str(_state.narration_preview_status))
	if not str(_state.get("narration_voice_warning", "")).is_empty(): return I18n.t(str(_state.narration_voice_warning))
	var status := I18n.t(NarrationSettings.status_label(str(_state.get("narration_status", "off"))))
	if status.is_empty(): return ""
	if int(_state.get("narration_progress", -1)) >= 0: status += " · %d%%" % int(_state.narration_progress)
	if int(_state.get("narration_missing", 0)) > 0:
		var failed := str(_state.get("narration_miss_reason", "")) in ["generation_limit", "generation_error"]
		status += " · " + I18n.t("Speech generation failed" if failed else "Speech not ready before next subtitle")
	if int(_state.get("narration_delay", 0)) > 0: status += " · " + I18n.t("Delay %d s") % int(_state.narration_delay)
	return status

func _subtitle_tracks() -> Array:
	return _state.get("subtitle_options", [])

func _subtitle_list() -> Array:
	var data: Dictionary = _state.get("subtitle_search", {})
	if not data.get("ready", false): return _subtitle_tracks()
	var rows := []
	var active := {}
	for track in _subtitle_tracks():
		var uri := str(track.get("source_uri", ""))
		if uri.begins_with("substore://"): active[uri] = track
		else: rows.append(track)
	for file in data.files:
		var row: Dictionary = active.get(file.uri, {}).duplicate()
		row.source_uri = file.uri
		row.title = SubtitleSearchPanel.label(file)
		if not row.has("id"): row.codec = file.format
		rows.append(row)
	return rows

func _subtitle_label(track: Dictionary) -> String:
	var title := str(track.get("title", "")).strip_edges()
	if title.is_empty(): title = str(track.get("language", "")).strip_edges()
	if title.is_empty(): title = I18n.t("Subtitles") + " %d" % int(track.id)
	var codec := str(track.get("codec", "")).to_upper().replace("SUBRIP", "SRT").replace("WEBVTT", "VTT").replace("HDMV_PGS_SUBTITLE", "PGS").replace("DVD_SUBTITLE", "VobSub")
	if codec == "VobSub" and track.get("external", false): # the languages of one IDX share its file name
		var language := MediaInfoPage.language_name(track.get("language", ""))
		if not language.is_empty(): codec = language + " · " + codec
	return _fit_title(title.replace("\n", " "), " · " + codec, SUBTITLE_MAIN_WIDTH - 0.16, TEXT_BODY)

func _subtitle_detail_group() -> String:
	return _subtitle_detail

func _set_subtitle_detail(group: String) -> void:
	if _subtitle_detail == "search" and group != "search": search_panel.close()
	choices.reset(); _speech_open = false
	_subtitle_detail = group
	if not group.is_empty(): _subtitle_last_detail = group

func on_listening_auto_started() -> void:
	# Prefer the active switch on the next open, without interrupting an open search or settings page.
	_subtitle_last_detail = "listening"
	# Don't wait for the next timed playback update. The switch's action must now be Off.
	if visible: refresh_values()

func _default_subtitle_detail() -> String:
	var groups := _subtitle_groups().filter(func(group): return group.enabled).map(func(group): return group.group)
	if _subtitle_last_detail in groups: return _subtitle_last_detail
	if _state.get("listening_enabled", false) and "listening" in groups: return "listening"
	if _narration_on() and "narration" in groups: return "narration"
	if int(_state.get("subtitle_track", 0)) > 0 and "appearance" in groups: return "appearance"
	return str(groups[0]) if not groups.is_empty() else ""

func _subtitle_groups() -> Array:
	var groups: Array = []
	if _state.get("listening_visible", _state.get("listening_available", false)):
		groups.append({"group": "listening", "title": "Live captions", "target": SUBTITLE_LISTENING,
			"enabled": true, "state": bool(_state.get("listening_enabled", false)),
			"hint": str(_state.get("listening_unavailable_hint", ""))})
	var listening: bool = _state.get("listening_enabled", false)
	var authored_text := _subtitle_tracks().any(func(track): return int(track.id) == int(_state.get("subtitle_track", 0)) and video_text_subtitle(track))
	if NarrationSettings.FEATURE_ENABLED and _state.get("narration_configurable", _state.get("narration_available", false) or (listening and authored_text)):
		groups.append({"group": "narration", "title": "Subtitle narration", "target": SUBTITLE_NARRATION, "enabled": true, "state": _narration_on()})
	var search: bool = not _state.get("subtitle_search", {}).is_empty()
	if search:
		groups.append({"group": "search", "title": "Search subtitles", "target": SubtitleSearchPanel.ENTRY, "enabled": true})
	var adjustable: bool = not _state.get("listening_available", false) or listening or not _subtitle_tracks().is_empty()
	if search or adjustable:
		groups.append({"group": "appearance", "title": "Subtitle adjustments", "target": SUBTITLE_APPEARANCE, "enabled": adjustable})
	return groups

## The languages and their downloads take the place of the live-caption rows: opened from their row,
## or by turning captions on without a model.
var _speech_open := false
func _speech_page() -> bool:
	return _speech_open or _state.get("listening_speech", {}).get("needed", false)

func _subtitle_controls() -> Array:
	var group := _subtitle_detail_group()
	var listening: bool = _state.get("listening_enabled", false)
	var rows: Array = []
	if group == "listening":
		return [{"speech_page": true}] if _speech_page() else Listening.rows(_state)
	if group == "search": return [{"search": true}]
	if group == "narration" and NarrationSettings.FEATURE_ENABLED:
		var narration_rows := NarrationSettings.rows(_state)
		var language_field: Dictionary = {}
		for row in narration_rows:
			if row.field.key == "narration_language": language_field = row.field
		language_field.hint = "Reading language"
		var clone_after := "narration_voice_kind" if _state.get("narration_personal_voices", []).is_empty() else "narration_custom_voice"
		for row in narration_rows:
			if row.field.key == "narration_language": continue
			if row.field.key == "narration_enabled":
				if not language_field.is_empty(): row.language_field = language_field
				row.field["switch"] = true; row.field.hint = "Subtitle narration"
			rows.append(row)
			if row.field.key == "narration_enabled":
				# Without its model there is nothing to choose a voice for yet.
				var needed := NarrationSettings.Models.missing(_state, [NarrationSettings.Models.READING])
				if not needed.is_empty(): return rows + [{"download": needed[0]}]
			if _narration_on() and row.field.key == clone_after and _state.get("narration_voice_kind", "preset") == "custom" and _state.get("narration_clone_supported", false): rows.append({"clone_actions": true})
		return rows
	if group != "appearance": return rows
	var secondary: bool = _state.get("subtitle_edit_secondary", false)
	var selected := int(_state.get("secondary_subtitle_track" if secondary else "subtitle_track", 0))
	var pgs := not listening and _subtitle_tracks().any(func(track): return int(track.id) == selected and str(track.get("codec", "")) in ["hdmv_pgs_subtitle", "dvd_subtitle"])
	if not listening:
		var sync := SubtitleTiming.slider_row(float(_state.get("secondary_subtitle_delay" if secondary else "subtitle_delay", 0.0)), str(_state.get("source_uri", "")), str(_state.get("secondary_subtitle_timing_key" if secondary else "subtitle_timing_key", "")))
		if secondary: sync.key = "secondary_subtitle_delay"
		rows.append({"title": "Subtitle sync", "field": sync})
	if _state.get("subtitle_stereo", false):
		rows.append({"title": "3D subtitle eye", "field": SubtitleDepth.eye_row(_state.get("subtitle_eye", 0))})
		if not _immersive_subtitles() and _state.get("subtitle_eye", 0) == 0:
			rows.append({"title": "Flat 3D subtitle pop-out", "field": SubtitleDepth.pop_out_row(_state.get("subtitle_pop_out", SubtitleDepth.DEFAULT_POP_OUT))})
	if _immersive_subtitles():
		var follow: bool = _state.get("subtitle_follow_view", false)
		rows.append({"title": "Subtitle mode", "field": SubtitleDepth.mode_row(follow)})
		rows.append({"title": "Subtitle direction", "field": SubtitleDepth.direction_row(int(_state.get("subtitle_direction", 0)))})
		for axis in ["horizontal", "vertical"]:
			var key: String = "subtitle_" + axis + "_position"
			var value := float(_state.get(key, 0.0))
			rows.append({"title": axis.capitalize() + (" offset" if follow else " position"),
				"field": SubtitleDepth.follow_row(key, value, int(_state.get("subtitle_direction", 0)) == 1) if follow else SubtitleDepth.slider_row(key, value)})
		# A picture whose depth cannot be measured keeps following captions at the chosen distance.
		if not follow or not _state.get("subtitle_distance_measured", false):
			rows.append({"title": "Distance", "field": SubtitleDepth.slider_row("subtitle_distance", float(_state.get("subtitle_distance", 5.0)))})
	elif not _state.get("subtitle_below_screen", false):
		rows.append({"title": "Vertical position", "field": {"key": "subtitle_flat_position", "value": _state.get("subtitle_flat_position", 0.0), "slider": true, "span": Vector3(0, 100, 1), "unit": "%", "reset_value": 0.0}})
	rows.append({"title": "Subtitle size", "field": SubtitleStyle.size_row(float(_state.get("subtitle_size", 100.0)))})
	if pgs:
		rows.append({"title": "PGS tint", "field": SubtitleStyle.pgs_row(_state.get("subtitle_pgs_tint", SubtitleStyle.PGS_DEFAULT))})
	else:
		rows.append({"title": "Subtitle color style", "field": SubtitleStyle.style_row(_state.get("subtitle_style", SubtitleStyle.DEFAULT))})
		rows.append({"title": "Text subtitle backdrop", "field": SubtitleStyle.backdrop_row(bool(_state.get("subtitle_backdrop", false)))})
		rows.append({"title": "Subtitle display", "field": SubtitleStyle.line_row(_state.get("subtitle_line", 0))})
	rows.append({"title": "Subtitle transparency", "field": SubtitleStyle.transparency_row(float(_state.get("subtitle_transparency", 0.0)))})
	var encoding: Dictionary = _state.get("subtitle_encoding_row", {})
	if not listening and not pgs and not encoding.is_empty(): rows.append({"title": "Subtitle encoding", "field": encoding})
	if _state.get("subtitle_below_available", false):
		rows.append({"title": "Below-screen subtitles", "field": {"key": "subtitle_below_screen", "value": bool(_state.get("subtitle_below_screen", false)), "switch": true, "choices": [], "hint": "Below-screen subtitles"}})
	return rows

## Arrange the controls already allowed for this track. Every field belongs to
## exactly one section, including controls that only exist on some platforms.
func _subtitle_section_rows(controls: Array) -> Array:
	var common := []
	var placement := []
	var colors := []
	var fields := {}
	for row in controls:
		var key: String = row.field.key
		fields[key] = row.field.value
		match key:
			"subtitle_eye", "subtitle_pop_out", "subtitle_below_screen", "subtitle_flat_position", \
			"subtitle_follow_view", "subtitle_direction", "subtitle_horizontal_position", "subtitle_vertical_position", "subtitle_distance":
				placement.append(row)
			"subtitle_style", "subtitle_pgs_tint", "subtitle_backdrop", "subtitle_transparency":
				colors.append(row)
			_: common.append(row)

	var positions := []
	var short_position := ""
	if fields.has("subtitle_follow_view"):
		positions.append("Follow view" if fields.subtitle_follow_view else "Fixed position")
		if fields.has("subtitle_distance"): positions.append("%.1f m" % fields.subtitle_distance)
		short_position = positions.back()
	elif fields.has("subtitle_eye"):
		positions.append(SubtitleDepth.EYES[fields.subtitle_eye])
		if fields.has("subtitle_pop_out"): positions.append(I18n.t("Pop-out %d%%") % fields.subtitle_pop_out)
		short_position = positions.back()
	elif fields.has("subtitle_flat_position"):
		positions.append("%d%%" % fields.subtitle_flat_position)
	elif fields.get("subtitle_below_screen", false):
		positions.append("Below-screen subtitles")
		short_position = "Below screen"

	var appearance := []
	var short_color := ""
	if fields.has("subtitle_pgs_tint"):
		for preset in SubtitleStyle.PGS_PRESETS:
			if preset.value == fields.subtitle_pgs_tint: appearance.append(preset.label)
		short_color = appearance[0]
		appearance.append(I18n.t("Transparency %d%%") % fields.subtitle_transparency)
	else:
		appearance.append(SubtitleStyle.colors(fields.subtitle_style).hint)
		short_color = "Backdrop on" if fields.subtitle_backdrop else "Backdrop off"
		appearance.append(short_color)

	_subtitle_page_title = ""
	var place_title := "Position & depth" if fields.has("subtitle_eye") or fields.has("subtitle_follow_view") else "Subtitle position"
	var color_title := "Color & transparency" if fields.has("subtitle_pgs_tint") else "Color & backdrop"
	# The common values are the page itself; the other two groups each open one.
	if _subtitle_section == SUBTITLE_PLACEMENT and not placement.is_empty(): _subtitle_page_title = place_title; return placement
	if _subtitle_section == SUBTITLE_COLORS and not colors.is_empty(): _subtitle_page_title = color_title; return colors
	_append_subtitle_section(common, SUBTITLE_PLACEMENT, place_title, "move", positions, short_position, placement)
	_append_subtitle_section(common, SUBTITLE_COLORS, color_title, "image", appearance, short_color, colors)
	return common

func _append_subtitle_section(rows: Array, target: int, title: String, icon: String, preview: Array, brief: String, controls: Array) -> void:
	if not controls.is_empty(): rows.append({"section": target, "title": title, "icon": icon, "preview": preview, "brief": brief})

func video_text_subtitle(track: Dictionary) -> bool:
	return str(track.get("codec", "")) in ["subrip", "ass", "ssa", "webvtt", "mov_text", "text", "sami", "microdvd", "subviewer", "ttml"]

func _subtitle_order(tracks: Array, secondary: bool) -> Array:
	# Restoration can finish after the picker opens. Freeze the order once the user
	# starts browsing so a late track or a click cannot move the row under the ray.
	if not _subtitle_browsing:
		_subtitle_first_id = 0 if _state.get("listening_enabled", false) else int(_state.get("secondary_subtitle_track" if secondary else "subtitle_track", 0))
	var order := range(tracks.size())
	if _subtitle_first_id > 0:
		var first := tracks.find_custom(func(track): return track.get("id") == _subtitle_first_id)
		if first > 0:
			order.remove_at(first)
			order.push_front(first)
	return order

## The tracks on the left; what belongs to subtitles in tabs beside them, all in one low panel.
func _draw_subtitles() -> void:
	if clone_panel.opened:
		clone_panel.draw()
		if clone_panel.opened: return
	var before := get_children()
	var dual: bool = _state.get("dual_subtitles_enabled", false)
	var secondary: bool = dual and _state.get("subtitle_edit_secondary", false)
	var tracks := _subtitle_list()
	var order := _subtitle_order(tracks, secondary)
	if not search_panel.focused.is_empty():
		for i in order.size():
			if tracks[order[i]].get("source_uri") == search_panel.focused:
				_subtitle_offset = i
				_subtitle_browsing = true
				break
		search_panel.focused = ""
	_subtitle_offset = clampi(_subtitle_offset, 0, maxi(0, tracks.size() - SUBTITLE_ROWS))
	var groups := _subtitle_groups()
	if not groups.any(func(group): return group.group == _subtitle_detail_group() and group.enabled):
		_set_subtitle_detail(_default_subtitle_detail())
	var rows := _subtitle_controls()
	if _subtitle_appearance_open: rows = _subtitle_section_rows(rows)
	if not _has_other_subtitles() and _state.get("subtitle_files_state", "idle") == "ready": _subtitle_files_open = false
	var height := SETTINGS_HEIGHT
	var top := POPUP_BOTTOM + height
	var alone := groups.is_empty()
	_subtitle_main_bounds = Rect2(-SUBTITLE_MAIN_WIDTH / 2, POPUP_BOTTOM, SUBTITLE_MAIN_WIDTH, height)
	var panel := _quad(_subtitle_main_bounds.size, Vector3(0, POPUP_BOTTOM + height / 2, 0.001), Color(PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.045 if _modern_finish() else 0.025)
	panel.material_override.set_shader_parameter("round_right", alone)
	add_child(panel); _decorations.append(panel)
	_block_rays(panel, panel.mesh.size)
	var heading := _label(I18n.t("Subtitles"), Vector3(-0.17, top - 0.055, 0.004), TEXT_TITLE)
	heading.font = ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var tool_x := 0.165
	if alone:
		_glyph(SUBTITLE_CLOSE, "close", Vector2(tool_x, top - 0.055), 0.055, true, I18n.t("Close"))
		tool_x -= 0.07
	if _state.get("subtitle_browse_available", false):
		_glyph(SUBTITLE_BROWSE, "folder", Vector2(tool_x, top - 0.055), 0.055, str(_state.get("subtitle_file_loading", "")).is_empty(), I18n.t("Browse subtitles"))
		tool_x -= 0.07
	if _state.get("dual_subtitles_available", false) or dual:
		_glyph(SUBTITLE_DUAL, "subtitle_dual", Vector2(tool_x, top - 0.055), 0.055, true, I18n.t("Dual subtitles"))
		_buttons.back().node.get_child(1).scale.x = 1.35
		if dual: _buttons.back().base_color = SELECTED
	cards.open(-0.187, 0.187, SUBTITLE_MAIN_PITCH)
	var y := top - 0.10 - SUBTITLE_MAIN_PITCH * 0.5
	var auto_caption := "Loading subtitle…" if not str(_state.get("subtitle_file_loading", "")).is_empty() else "Loading subtitles…" if _state.get("subtitle_files_state", "idle") == "loading" else "Auto-load subtitles"
	var automatic := bool(_state.get("subtitle_auto_load", true))
	cards.toggle(SUBTITLE_AUTO, SUBTITLE_AUTO, I18n.t(auto_caption), automatic, y)
	_tips[SUBTITLE_AUTO] = I18n.t("Auto-load subtitles") + " · " + I18n.t("On" if automatic else "Off")
	cards.close()
	y -= SUBTITLE_MAIN_PITCH + 0.012
	if dual:
		for slot in [false, true]:
			_button(SUBTITLE_SECONDARY if slot else SUBTITLE_PRIMARY, I18n.t("Secondary" if slot else "Primary"), Vector2(0.093 if slot else -0.093, y), Vector2(0.174, 0.052))
			if secondary == slot: _buttons.back().base_color = SELECTED
		cards.segments(2, 0.366, 0.0)
		y -= SUBTITLE_MAIN_PITCH
	if _subtitle_files_open: _draw_subtitle_files(y)
	else:
		if not (bool(_state.get("listening_available", false)) and tracks.is_empty() and not _has_other_subtitles()):
			_subtitle_row(SUBTITLE_ROW, 0, I18n.t("Off"), y)
			y -= SUBTITLE_MAIN_PITCH
		for i in range(_subtitle_offset, mini(tracks.size(), _subtitle_offset + SUBTITLE_ROWS)):
			var index: int = order[i]
			var track: Dictionary = tracks[index]
			var pending := not track.has("id")
			_subtitle_row(SUBTITLE_ROW + index + 1, track.source_uri if pending else int(track.id), _subtitle_label(track), y)
			if pending:
				_buttons.back().enabled = str(_state.get("subtitle_file_loading", "")).is_empty()
			elif dual:
				var other_id := int(_state.get("subtitle_track", 0) if secondary else _state.get("secondary_subtitle_track", 0))
				if (secondary and not video_text_subtitle(track)) or int(track.id) == other_id: _buttons.back().enabled = false
			_tips[SUBTITLE_ROW + index + 1] = str(track.get("title", ""))
			y -= SUBTITLE_MAIN_PITCH
	cards.close()
	_draw_subtitle_list_tools(POPUP_BOTTOM + 0.102, tracks.size())
	var counters := rows.find_custom(func(row): return row.get("listening_detail", false))
	if counters >= 0 and y > POPUP_BOTTOM + 0.17:
		rows.remove_at(counters)
		_listening_detail_label = _label("", Vector3(0, POPUP_BOTTOM + 0.160, 0.004), TEXT_AUX)
		_listening_detail_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_listening_detail_label.width = 0.38 / _listening_detail_label.pixel_size
		_listening_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_listening_detail_label.modulate = MUTED
	if groups.any(func(group): return group.has("state")):
		_subtitle_status_label = _label("", Vector3(0, POPUP_BOTTOM + 0.042, 0.004), TEXT_AUX)
		_subtitle_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_subtitle_status_label.width = 0.34 / _subtitle_status_label.pixel_size
		_subtitle_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		# A missing model has its download beside the switch; trying again would not bring it.
		if str(_state.get("narration_status", "")) in ["model_error", "timeline_error", "speech_error"]:
			_glyph(NARRATION_RETRY, "refresh", Vector2(0.185, POPUP_BOTTOM + 0.042), 0.04, true, I18n.t("Retry"))
	for child in get_children():
		if child is Node3D and not before.has(child): child.set_meta("menu_capture_region", "subtitle_main")
	if alone:
		choices.finish()
		_subtitle_panel_bounds = _subtitle_main_bounds
	else: _draw_subtitle_details(rows, groups, top, height)
	_update_subtitle_status()
	# The two columns together are centred over the playback bar.
	var shift := 0.0 if alone else SUBTITLE_DETAIL_WIDTH / 2
	_subtitle_main_bounds.position.x -= shift
	if not alone: _subtitle_panel_bounds = Rect2(-(SUBTITLE_MAIN_WIDTH + SUBTITLE_DETAIL_WIDTH) / 2, POPUP_BOTTOM, SUBTITLE_MAIN_WIDTH + SUBTITLE_DETAIL_WIDTH, height)
	for child in get_children():
		if child is Node3D and not before.has(child): child.position.x -= shift
	for button in _buttons:
		if not before.has(button.node) and button.node.get_parent() == self: button.rect.position.x -= shift

## Under the list: the files beside the video that are not loaded yet, then the arrows of what is listed.
func _draw_subtitle_list_tools(y: float, tracks: int) -> void:
	var files := _other_subtitle_files().size() if _has_other_subtitles() else 0
	var error := str(_state.get("subtitle_file_error", ""))
	var count := files if _subtitle_files_open else tracks
	var arrows := count > SUBTITLE_ROWS
	if arrows:
		var up := SUBTITLE_FILES_UP if _subtitle_files_open else SUBTITLE_UP
		var offset := _subtitle_files_offset if _subtitle_files_open else _subtitle_offset
		_glyph(up, "chevron_up", Vector2(0.095, y), 0.052, offset > 0, I18n.t("Previous page"))
		_glyph(up + 1, "chevron_down", Vector2(0.160, y), 0.052, offset + SUBTITLE_ROWS < count, I18n.t("Next page"))
	if files > 0:
		var right := 0.052 if arrows else 0.187
		_button(SUBTITLE_FILES, _fit_title(I18n.t("Choose other subtitles"), "", right + 0.187 - 0.075, TEXT_BODY), Vector2((right - 0.187) / 2, y), Vector2(right + 0.187, 0.056))
		_tips[SUBTITLE_FILES] = I18n.t("Choose other subtitles")
		var entry: Dictionary = _buttons.back()
		var title: Label3D = entry.node.get_child(0)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.position.x = -(right + 0.187) / 2 + 0.024
		_icon("chevron_down" if _subtitle_files_open else "next", Vector3((right + 0.187) / 2 - 0.026, 0, 0.005), 0.020, MUTED, entry.node)
		if _subtitle_files_open: entry.base_color = SELECTED
	elif not error.is_empty():
		var label := _label(_fit_title(I18n.t(error), "", 0.22 if arrows else 0.28, 16), Vector3(-0.17, y, 0.004), 16)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if _state.get("subtitle_files_available", false): _glyph(SUBTITLE_FILES_RETRY, "refresh", Vector2(0.030 if arrows else 0.165, y), 0.05, true, I18n.t("Retry"))

func _update_subtitle_status() -> void:
	if not is_instance_valid(_subtitle_status_label): return
	var listening: bool = _state.get("listening_enabled", false)
	var status := _listening_status_text() if listening else _narration_status()
	if not str(_state.get("listening_notice", "")).is_empty(): status = str(_state.listening_notice)
	if status.is_empty(): status = I18n.t(str(_state.get("listening_unavailable_hint", "")))
	if status.is_empty() and _subtitle_detail_group() == "narration" and not _state.get("narration_available", false):
		status = I18n.t("Turn off live captions to narrate" if listening else "Select text subtitles to narrate")
	_subtitle_status_label.text = _fit_title(status, "", 0.62, TEXT_AUX)
	_subtitle_status_label.modulate = ACCENT if (_listening_preparing() if listening else (_narration_preparing() or _state.get("narration_preview_busy", false))) else MUTED
	if listening: _listening_status = _subtitle_status_label
	if is_instance_valid(_listening_detail_label):
		var lines := PackedStringArray()
		for line in str(_state.get("listening_detail_caption", "")).split("\n"):
			lines.append(_fit_title(line, "", 0.58, TEXT_AUX))
		_listening_detail_label.text = "\n".join(lines)
	for group in _subtitle_group_states:
		_subtitle_group_states[group].visible = listening if group == "listening" else _narration_on()

func _subtitle_tabs(groups: Array, y: float) -> void:
	_tab_strip(groups.map(func(group: Dictionary) -> Array: return [int(group.target), group.title, group.group == _subtitle_detail_group(), group.enabled]), cards.left, cards.right - 0.075, y)
	for index in groups.size():
		var group: Dictionary = groups[index]
		var tab: Dictionary = _buttons[_buttons.size() - groups.size() + index]
		_tips[tab.target] = I18n.t(group.title) + (" · " + I18n.t("On" if group.state else "Off") if group.has("state") else "")
		if not str(group.get("hint", "")).is_empty():
			_tips[tab.target] = I18n.t(str(group.hint))
			if not group.enabled: tab.hover_disabled = true
		if not group.has("state"): continue
		_subtitle_group_states[group.group] = _tab_dot(tab, group.state)

func _draw_subtitle_details(rows: Array, groups: Array, top: float, height: float) -> void:
	var before := get_children()
	var panel := _quad(Vector2(SUBTITLE_DETAIL_WIDTH, height), Vector3(0, top - height / 2, 0.001), Color(PANEL, 0.96), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.045 if _modern_finish() else 0.025)
	panel.material_override.set_shader_parameter("round_left", false)
	add_child(panel); _decorations.append(panel); _block_rays(panel, panel.mesh.size)
	cards.open(0.028 - SUBTITLE_DETAIL_WIDTH / 2, SUBTITLE_DETAIL_WIDTH / 2 - 0.028, SETTINGS_ROW)
	if _subtitle_page_title.is_empty() or _subtitle_detail_group() != "appearance":
		_subtitle_tabs(groups, top - 0.055)
		_glyph(SUBTITLE_CLOSE, "close", Vector2(cards.right - 0.036, top - 0.055), 0.055, true, I18n.t("Close"))
	else:
		_group_headers.append(_subtitle_section)
		cards.header(I18n.t(_subtitle_page_title), top - 0.055, SUBTITLE_CLOSE, _subtitle_section)
	if _subtitle_detail_group() == "search":
		search_panel.draw(top - SETTINGS_HEAD - 0.032, top - height + 0.050)
	else:
		var lines := _subtitle_detail_lines(rows)
		cards.pitch = cards.fit_pitch(lines, height - SETTINGS_HEAD - 0.022, SETTINGS_ROW)
		cards.flow(lines, top - SETTINGS_HEAD - cards.pitch * 0.5)
	cards.close()
	choices.bounds = Vector2(top - height, top - 0.01)
	# Build choice popups in the same local coordinates as before, then translate the
	# complete detail area. Sliders and ray captures retain their original control planes.
	if not choices.opened.is_empty() and not choices.popup.get("align_right", false): choices.anchor.x = 0.0
	choices.finish()
	for child in get_children():
		if child is Node3D and not before.has(child):
			child.position.x += SUBTITLE_DETAIL_X
			child.set_meta("menu_capture_region", "subtitle_detail")
	for button in _buttons:
		if not before.has(button.node) and button.node.get_parent() == self: button.rect.position.x += SUBTITLE_DETAIL_X
	# Both halves are one plate; the classic layout rules a line between them.
	var divider := _decoration(Vector2(0.003, height - 0.08), Vector2(SUBTITLE_MAIN_WIDTH / 2, top - height / 2), Color(MUTED, 0.0 if _modern_finish() else 0.70))
	divider.set_meta("menu_capture_region", "subtitle_main")
	# The inside edge is square: cover the half-plates' rounded ray-test corners.
	_block_rays(divider, Vector2(0.05, height), 0.0)

## Settings that share a line where both fit, by key: the first with the one after it.
const SUBTITLE_PAIRS := {"listening_enabled": "listening_lead", "translation_style": "listening_translation_only",
	"narration_enabled": "narration_hide_subtitles", "narration_language": "narration_line", "subtitle_eye": "subtitle_below_screen"}

## The rows of a subtitle tab for cards.flow, those that share a line next to each other.
func _subtitle_detail_lines(rows: Array) -> Array:
	var source := []
	for row in rows:
		source.append(row)
		if row.has("language_field"): source.append({"title": "Reading language", "field": row.language_field})
	var fields := {}
	for row in source:
		if row.has("field"): fields[row.field.key] = row
	var half: float = (cards.right - cards.left) * 0.5
	var lines := []; var placed := []
	for row: Dictionary in source:
		if row in placed: continue
		if row.get("speech_page", false):
			var speech: Dictionary = _state.get("listening_speech", {})
			var tall := SpeechPicker.height(speech, cards.right - cards.left, choices.page)
			lines.append([func(y: float) -> void: cards.button(SPEECH_BACK, "", y); _speech_heading(), 1])
			lines.append([func(y: float) -> void: SpeechPicker.draw(self, cards.left, cards.right, y + tall * 0.5, speech), 1, tall + 0.03])
		elif row.has("download"):
			lines.append([func(y: float) -> void: DownloadCard.draw(self, Rect2(cards.left, y - 0.05, cards.right - cards.left, 0.1), row.download, NarrationSettings.Models.KEY), 1, 0.12])
		elif row.get("speech", false): lines.append([func(y: float) -> void: cards.link(SPEECH_OPEN, I18n.t(row.title), y, Listening.speech_label(_state)), 1])
		elif row.has("section"): lines.append([func(y: float) -> void: _group_header(row.section, row.title, false, y, row.icon, row.preview, 0.59, row.brief), 2])
		elif row.get("listening_detail", false): lines.append([_draw_listening_detail, 1, 0.050])
		elif row.get("clone_actions", false):
			var ready := not str(_state.get("narration_resolved_language", "")).is_empty()
			lines.append([func(y: float) -> void: cards.link(NARRATION_CLONE_START, I18n.t("Start cloning"), y, "", "next", ready), 2])
			if not _state.get("narration_personal_voices", []).is_empty(): lines.append([func(y: float) -> void: cards.link(NARRATION_VOICES, I18n.t("My cloned voices"), y), 2])
		elif row.get("subtitle_task", false): lines.append([_draw_subtitle_task.bind(false), 1])
		elif row.get("subtitle_task_status", false):
			if not _subtitle_task_settled(): lines.append([_draw_subtitle_task.bind(true), 1, 0.046])
		elif row.field.key in ["subtitle_delay", "secondary_subtitle_delay"]: lines.append([_draw_subtitle_setting.bind(row), 1, 0.094])
		else:
			var other: Dictionary = fields.get(SUBTITLE_PAIRS.get(row.field.key, ""), {})
			var shared := not other.is_empty() and choices.shares(row.field, row.title, half) and choices.shares(other.field, other.title, half)
			lines.append([_draw_subtitle_setting.bind(row), 2 if shared else 1])
			if shared: lines.append([_draw_subtitle_setting.bind(other), 2]); placed.append(other)
	return lines

## The way back stands before the page's name, on one row.
func _speech_heading() -> void:
	var row: Dictionary = _buttons.back()
	var label: Label3D = row.node.get_child(0)
	label.text = I18n.t("Speech language"); label.position.x += 0.044; label.font = ui_bold_font()
	_icon("previous", Vector3(-row.rect.size.x * 0.5 + cards.PAD + 0.010, 0, 0.004), 0.032, MUTED, row.node)
	row["fixed_ink"] = true

## Running or finished, the full-film row itself says how far it is.
func _subtitle_task_settled() -> bool:
	return _subtitle_task_running() or _subtitle_task_done()

func _subtitle_task_running() -> bool:
	var job: Dictionary = _state.get("subtitle_task", {})
	return not job.is_empty() and str(job.get("state", "")) not in ["complete", "cancelled", "error"]

func _draw_listening_detail(y: float) -> void:
	_listening_detail_label = _label("", Vector3(cards.left + cards.PAD, y, 0.004), TEXT_AUX)
	_listening_detail_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_listening_detail_label.modulate = MUTED

func _draw_subtitle_setting(y: float, row: Dictionary) -> void:
	var field: Dictionary = row.field.duplicate()
	if field.key in ["subtitle_delay", "secondary_subtitle_delay"]: field["nudge_sides"] = true
	if field.key in ["narration_voice", "narration_custom_voice"]:
		field["title"] = I18n.t(row.title)
		var node: MeshInstance3D = cards.plate(y)
		var start: float = choices.setting(node, field, node.mesh.size.x * 0.5 - cards.PAD - 0.070)
		cards.title(I18n.t(row.title), y, node.mesh.size.x * 0.5 + start - cards.PAD - 0.02)
		_draw_narration_preview(y)
		return
	cards.setting(I18n.t(row.title), field, y)
	if field.key not in HEADING_SWITCHES: return
	# Configuration remains accessible; only activation uses the existing capability gate.
	var can_start: bool = _state.get("listening_available", false) if field.key == "listening_enabled" else (_state.get("narration_available", false) and not _state.get("listening_enabled", false))
	if can_start or bool(field.value): return
	var toggle_button: Dictionary = _buttons.back()
	_set_button_enabled(toggle_button, false); toggle_button.hover_disabled = true
	choices.targets[toggle_button.target].kind = "unavailable"
	var reason := str(_state.get("listening_unavailable_hint", "")) if field.key == "listening_enabled" else ("Turn off live captions to narrate" if _state.get("listening_enabled", false) else "Select text subtitles to narrate")
	_tips[toggle_button.target] = I18n.t(reason)

func _subtitle_task_complete() -> bool:
	return _state.get("listening_cache_complete", false) or _state.get("subtitle_task", {}).get("original_complete", false)

func _subtitle_task_translated() -> bool:
	return _state.get("subtitle_task_mode", "original") == "translated" and not str(_state.get("listening_target", "")).is_empty() and Listening.Protocol.listening_language(str(_state.get("listening_source", "ja"))) != str(_state.get("listening_target", ""))

func _subtitle_task_done() -> bool:
	return _subtitle_task_complete() and (not _subtitle_task_translated() or _state.get("listening_translation_complete", false) or _state.get("subtitle_task", {}).get("state") == "complete")

func _subtitle_task_caption() -> String:
	var job: Dictionary = _state.get("subtitle_task", {})
	if not _subtitle_task_complete(): return preload("res://scripts/subtitle_tasks.gd").caption(job) if not job.is_empty() else str(_state.get("subtitle_task_notice", ""))
	# A finished film from an earlier recognizer stays in use; it can be deleted.
	if _subtitle_task_outdated(): return I18n.t("Full-film subtitles from an earlier recognizer")
	var translated := _subtitle_task_translated()
	var persistent: bool = _state.get("listening_cache_persistent", job.get("persistent", false))
	var caption := I18n.t("Full-film original subtitles cached" if persistent else "Full-film original subtitles ready for this session")
	if translated and (_state.get("listening_translation_complete", false) or job.get("state") == "complete"):
		caption = I18n.t("Full-film translated subtitles cached" if persistent else "Full-film translated subtitles ready for this session")
	if translated and job.get("state") == "translating": caption += " · %d/%d" % [int(job.get("translated", 0)), int(job.get("total", 0))]
	return caption

func _subtitle_task_outdated() -> bool:
	return _subtitle_task_complete() and not _subtitle_task_running() and _state.get("listening_cache_outdated", false)

func _draw_subtitle_task(y: float, status: bool) -> void:
	var running := _subtitle_task_running()
	var outdated := _subtitle_task_outdated() and status != _subtitle_task_settled()
	if outdated: _glyph(SUBTITLE_CACHE_DELETE, "trash", Vector2(cards.right - (0.042 if status else 0.105), y), 0.052, true, I18n.t("Delete these subtitles to regenerate with the current recognizer"))
	if status:
		_label(_fit_title(_subtitle_task_caption(), "", 0.58 if outdated else 0.72, TEXT_AUX), Vector3(-0.05 if outdated else 0.0, y, 0.004), TEXT_AUX).modulate = MUTED
		return
	if outdated: cards.lift(_buttons.back())
	var translated := _subtitle_task_translated()
	var caption := I18n.t(("Generate full-film translation" if _subtitle_task_complete() else "Pre-generate full-film translation") if translated else "Pre-generate full-film original subtitles")
	if _subtitle_task_settled(): caption = _subtitle_task_caption()
	# The row is the button up to the list glyph, giving way to cancel while running.
	cards.plate(y)
	var right: float = cards.right - (0.145 if running or outdated else 0.080)
	var width: float = right - cards.left - 0.012
	_button(SUBTITLE_GENERATE, _fit_title(caption, "", width - 0.03, TEXT_BODY), Vector2(right - width / 2, y), Vector2(width, cards.pitch - 0.016), not running and not _subtitle_task_done())
	var button: Dictionary = _buttons.back()
	cards.lift(button)
	_tips[SUBTITLE_GENERATE] = I18n.t("Transcribe the entire audio track without playing it. Reuses cached subtitles; cancel keeps completed work.")
	if translated: _tips[SUBTITLE_GENERATE] += "\n" + I18n.t("Recognized text is sent to Microsoft")
	if running:
		var job: Dictionary = _state.get("subtitle_task", {})
		var ratio := float(job.get("progress", 0)) / 100.0
		if job.get("state") == "translating": ratio = float(job.get("translated", 0)) / maxf(1, float(job.get("total", 0)))
		var length := width - 0.030
		var line := (0.016 - cards.pitch) * 0.5 + 0.007
		button.node.get_child(0).position.y = 0.004
		button.node.add_child(_quad(Vector2(length, 0.005), Vector3(0, line, 0.004), UiTheme.color("track"), 14))
		if ratio > 0: button.node.add_child(_quad(Vector2(length * ratio, 0.005), Vector3(length * (ratio - 1.0) * 0.5, line, 0.005), ACCENT, 15))
		_glyph(SUBTITLE_TASK_CANCEL, "close", Vector2(cards.right - 0.105, y), 0.052, true, I18n.t("Cancel")); cards.lift(_buttons.back())
	_glyph(SUBTITLE_TASKS, "list", Vector2(cards.right - 0.042, y), 0.052, true, I18n.t("Subtitle pre-generation tasks")); cards.lift(_buttons.back())

func _draw_narration_preview(y: float) -> void:
	var busy := bool(_state.get("narration_preview_busy", false))
	var voice_available: bool = _state.get("narration_voice_kind", "preset") != "custom" or not str(_state.get("narration_custom_voice", "")).is_empty()
	_draw_voice_preview(NARRATION_PREVIEW, y, busy, _state.get("narration_available", false) and voice_available and not str(_state.get("narration_resolved_language", "")).is_empty())

func _draw_voice_preview(target: int, y: float, busy: bool, available: bool) -> void:
	_button(target, "", Vector2(cards.right - cards.PAD - 0.026, y), Vector2.ONE * 0.052, busy or available, "stop" if busy else "play")
	cards.lift(_buttons.back())
	_tips[target] = I18n.t("Stop preview" if busy else "Preview voice")

func _other_subtitle_files() -> Array:
	var loaded: Array = _subtitle_tracks().map(func(track): return str(track.get("source_file", "")))
	return _state.get("subtitle_files", []).filter(func(filename): return not loaded.has(filename))

func _has_other_subtitles() -> bool:
	return _state.get("subtitle_files_available", false) and _state.get("subtitle_files_state", "idle") == "ready" and not _other_subtitle_files().is_empty()

## The files in place of the tracks, while that list is open.
func _draw_subtitle_files(y: float) -> void:
	var files := _other_subtitle_files()
	_subtitle_files_offset = clampi(_subtitle_files_offset, 0, maxi(0, files.size() - SUBTITLE_ROWS))
	var loading := not str(_state.get("subtitle_file_loading", "")).is_empty()
	for index in range(_subtitle_files_offset, mini(files.size(), _subtitle_files_offset + SUBTITLE_ROWS)):
		var target := SUBTITLE_FILE_ROW + index - _subtitle_files_offset
		var filename: String = files[index]
		_subtitle_file_ids[target] = filename
		cards.button(target, _fit_title(filename, "", 0.32, TEXT_BODY), y, not loading)
		_tips[target] = filename
		y -= SUBTITLE_MAIN_PITCH
	var error := str(_state.get("subtitle_file_error", ""))
	if loading or not error.is_empty(): _label(_fit_title(I18n.t("Loading subtitle…" if loading else error), "", 0.34, 16), Vector3(0, y, 0.004), 16)

func _immersive_subtitles() -> bool:
	return _state.get("has_video", false) and int(_state.get("geometry", 0)) != 0

func _subtitle_row(target: int, id: Variant, text: String, y: float) -> void:
	_subtitle_ids[target] = id
	var button: Dictionary = cards.button(target, text, y)
	if id is int and id == int(_state.get("secondary_subtitle_track", 0) if _state.get("subtitle_edit_secondary", false) else _state.get("subtitle_track", 0)) and not _state.get("listening_enabled", false):
		button.base_color = SELECTED
		_icon("check", Vector3(0.154, 0, 0.004), 0.029, ACCENT, button.node)

func stick_scroll(y: float, delta: float) -> void:
	if has_expanded_library():
		if not _controls_pointer_capture(): expanded_library.stick_scroll(y, delta)
		return
	if choices.stick_scroll(y, delta): return
	if clone_panel.opened: clone_panel.stick(y, delta); return
	if visible and bookmarks.opened:
		bookmarks.stick_scroll(y, delta)
		return
	if not visible or not (_subtitle_open or _audio_open or disc_titles.opened) or not is_finite(y) or absf(y) < 0.4:
		_subtitle_scroll = 0.0
		return
	_subtitle_scroll -= y * delta * 7.0
	if absf(_subtitle_scroll) >= 1.0:
		if _audio_open: _scroll_audio(int(_subtitle_scroll))
		elif disc_titles.opened: disc_titles.scroll(int(_subtitle_scroll))
		elif _subtitle_files_open: _scroll_subtitle_files(int(_subtitle_scroll))
		else: _scroll_subtitles(int(_subtitle_scroll))
		_subtitle_scroll -= int(_subtitle_scroll)

func stick_scroll_horizontal(x: float, delta: float) -> void:
	if has_expanded_library() and not _controls_pointer_capture():
		expanded_library.stick_scroll_horizontal(x, delta)

func _scroll_subtitles(rows: int) -> void:
	var offset := clampi(_subtitle_offset + rows, 0, maxi(0, _subtitle_list().size() - SUBTITLE_ROWS))
	if offset != _subtitle_offset:
		_subtitle_browsing = true
		_subtitle_offset = offset
		refresh()

func _scroll_subtitle_files(rows: int) -> void:
	var offset := clampi(_subtitle_files_offset + rows, 0, maxi(0, _other_subtitle_files().size() - SUBTITLE_ROWS))
	if offset != _subtitle_files_offset:
		_subtitle_files_offset = offset; refresh()

func _can_depth() -> bool:
	if not _cast_allowed("depth") or _state.get("oversized", false): return false
	return _state.get("has_video", false) and not _state.get("spatial_video", false) and int(_state.get("geometry", 0)) == 0 and not _state.get("stereo", false)

func _toggle_depth_slider() -> void:
	if not _can_depth(): return
	if _depth_open and (_state.get("depth_requested", false) or _state.get("native_stereo", false)):
		_close_depth_slider()
	else:
		_depth_open = true
		_audio_open = false
		_subtitle_open = false
		_mode_open = false
		_volume_open = false
		_volume_hand = ""
		if not _state.get("depth_requested", false) and not _state.get("native_stereo", false):
			depth_strength_requested.emit(DepthStrength.remembered(float(_state.get("depth_strength", _depth_default())), _depth_maximum(), _depth_default()))
			depth_strength_committed.emit()
	refresh()

func _depth_icon_target() -> int:
	return 112

func _depth_tip() -> String:
	if not _cast_allowed("depth"): return I18n.t("Available for seekable videos")
	if _state.get("oversized", false): return I18n.t(OVERSIZED)
	return I18n.t("Click to adjust 3D")

func _volume_tip() -> String:
	return I18n.t("Click to adjust · Double-click to unmute" if _state.get("muted", false) else "Click to adjust · Double-click to mute")

func _press_quick_icon(hand: String, target: int) -> bool:
	# Only sound retains a double-click shortcut. Every 3D click opens/folds its rail.
	if target != 109:
		_icon_tap.clear(); return false
	var now := Time.get_ticks_msec()
	var source := str(_state.get("source_uri", ""))
	var double: bool = _icon_tap.get("released", false) and _icon_tap.get("hand") == hand and _icon_tap.get("target") == target \
		and _icon_tap.get("source") == source and now - int(_icon_tap.get("time", 0)) <= ICON_DOUBLE_CLICK_MS
	if not double:
		_icon_tap = {"hand": hand, "target": target, "source": source, "time": now, "released": false}
		return false
	_icon_tap.clear()
	_close_depth_slider(); _volume_open = false
	volume_requested.emit(float(_state.get("unmute_volume", _state.get("volume", 100.0))), not _state.get("muted", false))
	refresh()
	return true

func _depth_x() -> float:
	return DEPTH_X

func _draw_depth() -> void:
	var rail_x := _depth_x()
	var before := get_children()
	var span := _depth_span()
	var height := span.y - span.x
	var middle := (span.x + span.y) / 2
	var boost_available := _depth_boost_available()
	if boost_available:
		var source := str(_state.get("source_uri", ""))
		if _depth_boost_source != source:
			_depth_boost_source = source
			_depth_boost = float(_state.get("depth_strength", 0.0)) > DepthStrength.VIDEO_NORMAL
		elif _state.get("depth_requested", false) and float(_state.get("depth_strength", 0.0)) > DepthStrength.VIDEO_NORMAL:
			_depth_boost = true
	var enhanced := boost_available and _depth_boost
	var top := span.y + (BOOST_HEIGHT if enhanced else 0.0)
	var cap_y := top + 0.09
	const RAIL_END_PADDING := 0.02
	const OFF_DIAMETER := 0.075
	const CONTROL_GAP := 0.005
	var rail_hit := Rect2(rail_x - 0.055, span.x - RAIL_END_PADDING, 0.11, top - span.x + 2 * RAIL_END_PADDING)
	var off_y := rail_hit.position.y - CONTROL_GAP - OFF_DIAMETER / 2
	var bottom := off_y - OFF_DIAMETER / 2 - 0.003
	var panel_top := cap_y + 0.038 if boost_available else span.y + 0.095
	var panel := _quad(Vector2(0.13, panel_top - bottom), Vector3(rail_x, (panel_top + bottom) / 2, 0.001), Color(PANEL, 1.0), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.05)
	add_child(panel)
	_decorations.append(panel)
	_block_rays(panel, panel.mesh.size, 0.05)
	_button(DEPTH, "", rail_hit.get_center(), rail_hit.size, _can_depth())
	_buttons.back().base_color = Color(TILE, 0.0)
	_decoration(Vector2(0.012, height), Vector2(rail_x, middle), UiTheme.color("track"))
	# Mark whole multiples of the original parallax within this media's range.
	for value in [1.0, 2.0, 3.0]:
		if value > (DepthStrength.VIDEO_NORMAL if boost_available else _depth_maximum()): continue
		_decoration(Vector2(0.035, 0.003), Vector2(rail_x, span.x + height * _depth_to_fraction(value)), MUTED)
	_depth_fill = _decoration(Vector2(0.012, height), Vector2(rail_x, middle), ACCENT)
	_depth_fill.material_override.render_priority = 13
	if enhanced:
		_decoration(Vector2(0.012, BOOST_HEIGHT), Vector2(rail_x, span.y + BOOST_HEIGHT / 2), Color(WARNING, 0.35))
		_depth_boost_fill = _decoration(Vector2(0.012, BOOST_HEIGHT), Vector2(rail_x, span.y + BOOST_HEIGHT / 2), WARNING)
		_depth_boost_fill.material_override.render_priority = 13
		_decoration(Vector2(0.08, 0.004), Vector2(rail_x, span.y), UiTheme.color("track_tick"))
	_depth_knob = _decoration(Vector2(0.03, 0.03), Vector2(rail_x, span.x), UiTheme.color("knob"))
	_style_slider_marker(_depth_knob)
	_depth_knob.material_override.set_shader_parameter("corner_radius", 0.015)
	_depth_knob.material_override.render_priority = 14
	_depth_label = _label("", Vector3(rail_x, top + (0.038 if boost_available else 0.045), 0.004), 16)
	if boost_available: _compact_boost_button(DEPTH_BOOST, Vector2(rail_x, cap_y), _can_depth())
	_round(DEPTH_OFF, "power", Vector2(rail_x, off_y), OFF_DIAMETER, false, false, I18n.t("Turn off 3D"))
	_buttons.back().base_color = MUTE_TINT
	_buttons.back().foreground = MUTE_INK
	_refresh_depth()
	_raise_quick_popup(before)
	_depth_rail_nodes.assign(get_children().filter(func(child): return child is Node3D and not before.has(child)))

func _refresh_depth_position() -> void:
	if choices.capture.is_empty():
		for target in choices.sliders:
			if choices.targets.get(target, {}).get("key", "") == DepthPosition.KEY: choices._refresh_slider(target, float(_state.get(DepthPosition.KEY, 0)))

func _draw_depth_position_field(centre: Vector2, width: float) -> void:
	var row := DepthPosition.row(_state.get(DepthPosition.KEY, 0))
	choices.field(null, row, centre, width, 0.065)
	_label(I18n.t("Into screen"), Vector3(centre.x - width * 0.34, centre.y - 0.055, 0.004), TEXT_AUX)
	_label(I18n.t("Out of screen"), Vector3(centre.x + width * 0.05, centre.y - 0.055, 0.004), TEXT_AUX)

## Quick sliders cover floating actions in the UI pass and in ray hit testing.
func _raise_quick_popup(before: Array) -> void:
	for child in get_children():
		if child is Node3D and not before.has(child):
			child.position.z += 0.02
			_raise_quick_popup_materials(child)

func _raise_quick_popup_materials(node: Node) -> void:
	if node is MeshInstance3D and node.material_override:
		node.material_override.render_priority += 10
	elif node is Label3D:
		node.render_priority += 10
	for child in node.get_children(): _raise_quick_popup_materials(child)

func _depth_maximum() -> float:
	return DepthStrength.VIDEO_MAX if _depth_boost_available() else DepthStrength.MAX

func _depth_boost_available() -> bool:
	return not _state.get("portrait_requested", false)

## Where a strength lies on the rail below its boost.
func _depth_to_fraction(value: float) -> float:
	return DepthStrength.video_to_fraction(value) if _depth_boost_available() else DepthStrength.to_fraction(value, _depth_maximum())

func _depth_default() -> float:
	return 1.0 if _state.get("portrait_requested", false) else DepthStrength.VIDEO_DEFAULT

func _depth_span() -> Vector2:
	return DEPTH_SPAN

func _depth_caption() -> String:
	return "%d%%" % roundi(DepthStrength.clamp_value(float(_state.get("depth_strength", _depth_default())), _depth_maximum()) * 100) if _state.get("depth_requested", false) else I18n.t("Off")

func _refresh_depth() -> void:
	if not is_instance_valid(_depth_fill): return
	var span := _depth_span()
	var strength := float(_state.get("depth_strength", _depth_default())) if _state.get("depth_requested", false) else 0.0
	var fraction := _depth_to_fraction(strength)
	var boost := clampf((strength - DepthStrength.VIDEO_NORMAL) / (DepthStrength.VIDEO_MAX - DepthStrength.VIDEO_NORMAL), 0.0, 1.0) if _depth_boost_available() and _depth_boost else 0.0
	var height := span.y - span.x
	_depth_fill.visible = fraction > 0
	_depth_fill.mesh.size.y = maxf(0.001, height * fraction)
	_depth_fill.position.y = span.x + height * fraction / 2
	_depth_fill.material_override.set_shader_parameter("surface_size", _depth_fill.mesh.size)
	_depth_knob.position.y = span.y + BOOST_HEIGHT * boost if boost > 0.0 else span.x + height * fraction
	_depth_knob.material_override.set_shader_parameter("surface_color", WARNING if boost > 0.0 else UiTheme.color("knob"))
	_depth_label.text = _depth_caption()
	_depth_label.modulate = WARNING if boost > 0.0 else UiTheme.color("label")
	if is_instance_valid(_depth_boost_fill):
		_depth_boost_fill.visible = boost > 0.0
		_depth_boost_fill.mesh.size.y = maxf(0.001, BOOST_HEIGHT * boost)
		_depth_boost_fill.position.y = span.y + BOOST_HEIGHT * boost / 2
		_depth_boost_fill.material_override.set_shader_parameter("surface_size", _depth_boost_fill.mesh.size)
	for button in _buttons:
		if button.target == DEPTH_BOOST:
			# Off, the boosted range is only offered: nothing is boosted yet.
			var lit: bool = _depth_boost and (not cards.on() or bool(_state.get("depth_requested", false)))
			button.base_color = SELECTED if lit else TILE
			button.node.get_child(0).modulate = (WARNING if _depth_boost and not cards.on() else UiTheme.color("label")) if button.enabled else MUTED
		if button.target == DEPTH_OFF:
			button.enabled = _can_depth() and _state.get("depth_requested", false)
			button.node.get_child(1).material_override.albedo_color = button.foreground if button.enabled else MUTED

func _set_depth_at(y: float) -> void:
	var span := _depth_span()
	var fraction := (y - span.x) / (span.y - span.x)
	var strength := DepthStrength.video_from_fraction(fraction) if _depth_boost_available() else DepthStrength.from_fraction(fraction, _depth_maximum())
	if _depth_boost_available() and _depth_boost and y > span.y:
		strength = DepthStrength.clamp_value(DepthStrength.VIDEO_NORMAL + (y - span.y) / BOOST_HEIGHT * (DepthStrength.VIDEO_MAX - DepthStrength.VIDEO_NORMAL), DepthStrength.VIDEO_MAX)
	if fraction < 0.02: strength = 0.0 # Small bottom dead zone makes Off easy to reach.
	var level := roundi(strength * 100)
	if level == _depth_sent: return
	_depth_sent = level
	depth_strength_requested.emit(strength)
	refresh_values()

## Compact cap for the video-depth rail.
func _compact_boost_button(target: int, centre: Vector2, enabled: bool) -> void:
	_button(target, I18n.t("Boost"), centre, BOOST_BUTTON_SIZE, enabled)
	var label: Label3D = _buttons.back().node.get_child(0)
	var size := 13
	while size > 10 and text_width(label.text, size) > BOOST_BUTTON_SIZE.x - 0.014: size -= 1
	set_label_size(label, size)

## Volume: a slider rising from the sound icon; the bottom of the track is mute.
func _volume_x() -> float:
	return VOLUME_X

func _draw_volume() -> void:
	var rail_x := _volume_x()
	var before := get_children()
	var available: bool = _state.get("whisper_available", false)
	var height := VOLUME_SPAN.y - VOLUME_SPAN.x
	var middle := (VOLUME_SPAN.x + VOLUME_SPAN.y) / 2
	var bottom := VOLUME_SPAN.x - 0.025
	var panel_top := VOLUME_SPAN.y + 0.09
	var extra := 0.51 if available else 0.0
	var panel := _quad(Vector2(0.16 + extra, panel_top - bottom), Vector3(rail_x + extra / 2, (panel_top + bottom) / 2, 0.001), Color(PANEL, 0.98), 10)
	panel.material_override.set_shader_parameter("corner_radius", 0.035)
	add_child(panel); _decorations.append(panel)
	_block_rays(panel, panel.mesh.size, 0.05)
	_button(VOLUME, "", Vector2(rail_x, middle), Vector2(0.10, height + 0.04), _enabled("mute") and _state.get("volume_writable", true))
	_buttons.back().base_color = Color(TILE, 0.0)
	_decoration(Vector2(0.012, height), Vector2(rail_x, middle), UiTheme.color("track"))
	_volume_fill = _decoration(Vector2(0.012, height), Vector2(rail_x, middle), ACCENT)
	_volume_fill.material_override.render_priority = 13
	_volume_knob = _decoration(Vector2(0.03, 0.03), Vector2(rail_x, VOLUME_SPAN.x), UiTheme.color("knob"))
	_style_slider_marker(_volume_knob)
	_volume_knob.material_override.set_shader_parameter("corner_radius", 0.015)
	_volume_knob.material_override.render_priority = 14
	_volume_label = _label("", Vector3(rail_x, VOLUME_SPAN.y + 0.038, 0.004), 16)
	if available: _draw_file_audio(rail_x + 0.10, bottom)
	_refresh_volume()
	_raise_quick_popup(before)

func _draw_file_audio(x: float, bottom: float) -> void:
	# Neither the track nor the switch moves when an effect changes.
	var left := x + 0.018
	var width := 0.445
	_decoration(Vector2(0.002, 0.277), Vector2(x - 0.022, bottom + 0.178), UiTheme.color("track"))
	var title := _label(I18n.t("Volume for this video"), Vector3(left, bottom + 0.301, 0.004), TEXT_TITLE)
	title.font = ui_bold_font()
	_glyph(VOLUME_CLOSE, "close", Vector2(left + width - 0.029, bottom + 0.301), 0.055, true, I18n.t("Close"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_tips[VOLUME] = I18n.t("System volume" if _state.get("system_volume", false) else "Volume")
	if _file_volume_names.is_empty():
		for step in range(-FileAudio.LIMIT_STEP, FileAudio.LIMIT_STEP + 1):
			_file_volume_names.append("%.2f×" % FileAudio.multiplier(step))
	var step := int(_state.get("file_volume_step", 0))
	choices.field(null, {"key":"file_volume", "value":step, "slider":true, "unit":"", "value_width":0.104,
		"value_labels":_file_volume_names, "span":Vector3(-FileAudio.LIMIT_STEP, FileAudio.LIMIT_STEP, 1),
		"reset_value":0, "tick":0, "source_uri":_volume_source, "audio_key":str(_state.get("audio_session", 0))},
		Vector2(left + width / 2, bottom + 0.218), width)
	for target in choices.sliders:
		if choices.targets[target].key == "file_volume":
			_file_audio_target = target
			break
	var slider: Dictionary = choices.sliders[_file_audio_target]
	for i in 3:
		var marker := _label(["0.2×", "1×", "5×"][i], Vector3(slider.left + slider.width * i / 2.0, -0.041, 0.006), TEXT_AUX, slider.node)
		marker.modulate = MUTED
		marker.render_priority = 16
	var caption := _label(I18n.t("Quiet sound boost"), Vector3(left, bottom + 0.098, 0.004), TEXT_BODY)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var explanation := _label(I18n.t("Soft voices and noise can sound louder."), Vector3(left, bottom + 0.041, 0.004), TEXT_AUX)
	explanation.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	explanation.modulate = MUTED
	choices.field(null, {"key":"quiet_boost", "value":int(_state.get("audio_whisper", 0)) > 0, "switch":true,
		"choices":[], "hint":"Boosts quiet sounds more than loud ones"}, Vector2(left + width - 0.05, bottom + 0.098), 0.09, 0.05)
	if not str(_state.get("whisper_error", "")).is_empty():
		_tips[int(_buttons.back().target)] = I18n.t("Quiet sound boost unavailable")

func _file_audio_choice(key: String, value: Variant, commit: bool) -> bool:
	if key not in ["file_volume", "quiet_boost"]: return false
	var session := int(_state.get("audio_session", 0))
	var step := int(_state.get("file_volume_step", 0))
	var enabled := int(_state.get("audio_whisper", 0)) > 0
	if key == "file_volume":
		if value.source_uri != _volume_source or int(value.audio_key) != session: return true
		step = int(value.value)
		if not commit and step >= FileAudio.WARNING_STEP and not _volume_breakthrough:
			_volume_breakthrough = true
			whisper_haptic.emit(choices.capture.get("hand", ""))
		if commit: _volume_breakthrough = false
	else:
		enabled = bool(value)
	file_audio_requested.emit(step, enabled, _volume_source, session, commit)
	return true

## Shown level: 0 while muted.
func _volume_level() -> int:
	return 0 if _state.get("muted", false) else roundi(float(_state.get("volume", 100)))

## Silence must be obvious after a restart restores it: a red glyph on a red-tinted disc.
func _style_sound(button: Dictionary) -> void:
	var silent: bool = _volume_level() == 0 and button.enabled
	button.base_color = MUTE_TINT if silent else Color(TILE, 0.0)
	button.node.get_child(1).material_override.albedo_color = MUTE_INK if silent else ((WARNING if int(_state.get("audio_whisper", 0)) > 0 else button.foreground) if button.enabled else MUTED)
	_update_highlights()

func _sound_icon() -> String:
	var level := _volume_level()
	return "mute" if level == 0 else ("volume_low" if level < 50 else "sound")

func _refresh_volume() -> void:
	if not is_instance_valid(_volume_fill): return
	var level := _volume_level()
	var fraction := minf(level / 100.0, 1.0)
	var height := VOLUME_SPAN.y - VOLUME_SPAN.x
	_volume_fill.visible = fraction > 0
	_volume_fill.mesh.size.y = maxf(0.001, height * fraction)
	_volume_fill.position.y = VOLUME_SPAN.x + height * fraction / 2
	_volume_fill.material_override.set_shader_parameter("surface_size", _volume_fill.mesh.size)
	_volume_knob.position.y = VOLUME_SPAN.x + height * fraction
	_volume_label.text = "%d%%" % level
	if _file_audio_target >= 0 and choices.sliders.has(_file_audio_target):
		var slider: Dictionary = choices.sliders[_file_audio_target]
		var step := int(_state.get("file_volume_step", 0))
		if choices.capture.get("target", -1) != _file_audio_target and slider.value != step:
			choices._refresh_slider(_file_audio_target, step)
		slider.knob.material_override.set_shader_parameter("surface_color", WARNING if slider.value >= FileAudio.WARNING_STEP else UiTheme.color("knob"))
	_update_highlights()

func _set_volume_at(y: float) -> void:
	var level := roundi(clampf((y - VOLUME_SPAN.x) / (VOLUME_SPAN.y - VOLUME_SPAN.x), 0.0, 1.0) * 100)
	if level < VOLUME_MUTE: level = 0
	if level == _volume_sent: return
	_volume_sent = level
	volume_requested.emit(float(level), level == 0)
	refresh_values()

## Point on the menu plane (local), even off the track, so a drag past either end clamps.
func _plane_point(origin: Vector3, direction: Vector3, target: int = NONE) -> Variant:
	if target in [DEPTH, VOLUME] and not cinema_world_anchor:
		return project_pointer(origin, direction, Transform3D(Basis.IDENTITY, Vector3(0, 0, control_plane(target).origin.z)))
	var surface := _input_surface(target)
	var plane := global_transform.affine_inverse() * surface.global_transform
	if cinema_world_anchor and target in [DEPTH, VOLUME]:
		for button in _buttons:
			if int(button.target) == target:
				var relative: Transform3D = surface.global_transform.affine_inverse() * button.node.global_transform
				plane *= Transform3D(Basis.IDENTITY, Vector3(0, 0, relative.origin.z))
				break
	return project_pointer(origin, direction, plane)

func refresh_session_controls(force: bool = false) -> void:
	super(force)
	if quest_hybrid and device_status: quest_hybrid.sync_footer(self)

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	var pressed_target := int(ray_hit(origin, direction).get("target", -1)) if tracked else NONE
	if tracked and screen_lock_ui.blocked(pressed_target, hand): return true
	if tracked and space_lock_ui.blocked(pressed_target, hand): return true
	if has_expanded_library() and not _controls_pointer_capture():
		if expanded_library.has_pointer_capture() or (tracked and ray_hit(origin, direction).get("library", false)):
			super.update_pointer(hand, origin, direction, false)
			return expanded_library.press_pointer(hand, origin, direction, tracked)
		var controls_hit := super.ray_hit(origin, direction) if tracked else {}
		# Keep transport and timeline available; opening another popup folds the browser away.
		if not controls_hit.is_empty() and int(controls_hit.target) not in [NONE, 100, 101, 102, 103, 107, 108, SEEK, EYE_SWITCH, FOLLOW, TEMP_PASSTHROUGH, SPACE_LOCK, WATCH]:
			expanded_library.dismiss()
	if not _track_drag.is_empty(): return true
	var held_by: String = choices.capture.get("hand", "")
	if not held_by.is_empty() and held_by != hand and _clearing_slider(choices.capture.get("item", {})):
		# The other hand's trigger brings the menu back for the rest of this hold.
		_adjust_keep_menu = true; _sync_adjust_clear()
	# A visible tab or group header is navigation: one press puts the open list away and goes there.
	if choices.capture.is_empty() and not choices.opened.is_empty() and pressed_target in _tab_targets: choices.reset(); refresh()
	var switch_group := choices.capture.is_empty() and not choices.opened.is_empty() and pressed_target in _group_headers
	if not switch_group and choices.press(hand, origin, direction, tracked):
		var item: Dictionary = choices.capture.get("item", {}) if choices.capture.get("hand", "") == hand and held_by.is_empty() else {}
		if item.get("kind", "") == "choose" and item.get("key", "") in HOLD_CHOICE_KEYS and tracked and ray_hit(origin, direction).get("enabled", false):
			_begin_choice_hold(hand, str(item.key), int(choices.capture.target), false)
		elif _clearing_slider(item):
			_adjust_pressed_ms = Time.get_ticks_msec(); _adjust_seen_ms = _adjust_pressed_ms; _adjust_keep_menu = false
		return true
	if not bookmarks.capture.is_empty(): return true
	for owner in [_adjust_hand, _depth_hand, _volume_hand, _seek_hand, str(_choice_hold.get("hand", ""))]:
		if not owner.is_empty() and owner != hand:
			if owner in [_adjust_hand, _depth_hand] or owner == _choice_hold.get("hand", ""): _adjust_keep_menu = true; _sync_adjust_clear()
			return false
	update_pointer(hand, origin, direction, tracked)
	var hit := ray_hit(origin, direction) if tracked else {}
	var clone_row: bool = clone_panel.opened and not hit.is_empty() and clone_panel.actions.get(int(hit.target), {}).get("operation", "") in ["caption", "original", "clone", "save_name", "use", "preview", "rename_name"]
	if not hit.is_empty() and hit.get("enabled", false) and (clone_row or _audio_ids.has(int(hit.target)) or disc_titles.has_row(int(hit.target)) or _subtitle_ids.has(int(hit.target)) or _subtitle_file_ids.has(int(hit.target))):
		var kind := "clone" if clone_row else ("audio" if _audio_ids.has(int(hit.target)) else ("disc" if disc_titles.has_row(int(hit.target)) else ("files" if _subtitle_file_ids.has(int(hit.target)) else "subtitle")))
		if kind == "subtitle": _subtitle_browsing = true
		_track_drag = {"hand": hand, "target": int(hit.target), "plane": control_plane(int(hit.target)), "point": control_point(hit), "kind": kind,
			"offset": clone_panel.offset if kind == "clone" else (_audio_offset if kind == "audio" else (disc_titles.offset if kind == "disc" else (_subtitle_files_offset if kind == "files" else _subtitle_offset))), "moved": false, "source": str(_state.get("source_uri", ""))}
		return true
	if not hit.is_empty() and hit.get("enabled", false) and _press_quick_icon(hand, int(hit.target)): return true
	if hit.is_empty(): _icon_tap.clear()
	if not hit.is_empty() and bookmarks.press(hand, hit): return true
	if not hit.is_empty() and int(hit.target) == SEEK and _can_seek():
		_seek_hand = hand
		_seek_start = _seek_at(_input_point(hit).x)
		_seek_preview = _seek_start
		_seek_trail = [Vector2i(Time.get_ticks_msec(), _seek_start)]
		_refresh_status()
		return true
	if not hit.is_empty() and hit.get("enabled", false) and not _nudge_row(int(hit.target)).is_empty():
		_end_nudge()
		_nudge = {"hand": hand, "target": int(hit.target), "next_ms": Time.get_ticks_msec() + NUDGE_DELAY_MS, "on": true}
		_nudge_slider(int(hit.target))
		return true
	if not hit.is_empty() and hit.get("enabled", false) and _adjust_rows.has(int(hit.target)):
		if not _adjust_hand.is_empty() and _adjust_hand != hand: return false
		_adjust_hand = hand
		_adjust_target = int(hit.target)
		_adjust_pressed_ms = Time.get_ticks_msec()
		_adjust_seen_ms = _adjust_pressed_ms
		_adjust_keep_menu = false
		_set_adjustment_at(_input_point(hit).x)
		return true
	if not hit.is_empty() and int(hit.target) == DEPTH:
		if not _depth_hand.is_empty() and _depth_hand != hand: return false
		_depth_hand = hand
		_depth_sent = -1
		# Held, the strength rail clears the menu off the picture like a held settings slider.
		_adjust_pressed_ms = Time.get_ticks_msec(); _adjust_seen_ms = _adjust_pressed_ms; _adjust_keep_menu = false
		_set_depth_at(_input_point(hit).y)
		return true
	if not hit.is_empty() and int(hit.target) == VOLUME:
		# The press sets the level; holding the trigger drags it (update_pointer).
		if not _volume_hand.is_empty() and _volume_hand != hand: return false
		_volume_hand = hand
		_volume_breakthrough = false
		_volume_sent = -1
		_set_volume_at(_input_point(hit).y)
		return true
	# A colour preset applies on the press; holding it on clears the menu like a held slider.
	var preset: bool = not hit.is_empty() and hit.get("enabled", false) and _grade_preset_target(int(hit.target))
	var handled := super(hand, origin, direction, tracked)
	if preset and handled: _begin_choice_hold(hand, "grade_preset", int(hit.target), true)
	return handled

func cancel_for_hand_lock(hand: String) -> void:
	# Keep live preview values, but never turn cancellation into a final commit.
	if _adjust_hand == hand:
		_adjust_hand = ""
		_adjust_target = -1
		_restore_after_adjustment()
	if _choice_hold.get("hand", "") == hand:
		_choice_hold.clear(); _restore_after_adjustment()
	if _nudge.get("hand", "") == hand: _nudge.clear()
	if _depth_hand == hand: _depth_hand = ""; _restore_after_adjustment()
	cancel_pointer(hand)

func cancel_pointer(hand: String) -> void:
	if has_expanded_library(): expanded_library.cancel_pointer(hand)
	if _track_drag.get("hand") == hand: _track_drag.clear()
	if _icon_tap.get("hand") == hand: _icon_tap.clear()
	choices.cancel(hand)
	if bookmarks.capture.get("hand", "") == hand: bookmarks.cancel()
	if hand == _seek_hand:
		_seek_hand = ""
		_seek_preview = -1
		_refresh_status(); _refresh_seek_card()
	release_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
	super(hand)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	var on_library: bool = has_expanded_library() and not _controls_pointer_capture() and (expanded_library.has_pointer_capture() or (tracked and pointer_hit(origin, direction).get("library", false)))
	super(hand, origin, direction, tracked and not on_library)
	pip_controls.update()
	if has_expanded_library(): expanded_library.update_pointer(hand, origin, direction, tracked and on_library)
	if _track_drag.get("hand") == hand:
		if not tracked or not visible or _track_drag.source != str(_state.get("source_uri", "")): _track_drag.clear()
		else:
			var drag_point: Variant = project_pointer(origin, direction, _track_drag.plane)
			if drag_point != null:
				var shift := float(drag_point.y) - float(_track_drag.point.y)
				if absf(shift) > 0.018: _track_drag.moved = true
				if _track_drag.moved:
					var next := int(_track_drag.offset) + roundi(shift / (ClonePanel.ROW_PITCH if _track_drag.kind == "clone" else 0.075))
					if _track_drag.kind == "clone": clone_panel.move(next - clone_panel.offset)
					elif _track_drag.kind == "audio": _scroll_audio(next - _audio_offset)
					elif _track_drag.kind == "disc": disc_titles.scroll(next - disc_titles.offset)
					elif _track_drag.kind == "files": _scroll_subtitle_files(next - _subtitle_files_offset)
					else: _scroll_subtitles(next - _subtitle_offset)
	choices.update(hand, origin, direction, tracked)
	if hand == _choice_hold.get("hand", "") or hand == choices.capture.get("hand", ""):
		if tracked and visible: _adjust_seen_ms = Time.get_ticks_msec()
		_sync_adjust_clear()
	bookmarks.update(hand, origin, direction, tracked)
	if hand == _seek_hand:
		if not tracked or not visible or not _can_seek():
			_seek_hand = ""
			_seek_preview = -1
			_refresh_status(); _refresh_seek_card()
		else:
			var seek_point: Variant = _plane_point(origin, direction, SEEK)
			if seek_point != null: _seek_preview = _seek_at(float(seek_point.x))
			_seek_trail.append(Vector2i(Time.get_ticks_msec(), _seek_preview))
			while _seek_trail.size() > 2 and _seek_trail[-1].x - _seek_trail[1].x > SEEK_LATE_MS + SEEK_REST_MS: _seek_trail.remove_at(0)
			if _seek_card_possible(): _refresh_status(); _refresh_seek_card()
	_track_seek_hover(hand, origin, direction, tracked)
	if hand == _volume_hand and (not visible or not tracked): _volume_hand = ""
	# A held − or + repeats only while the ray stays on it.
	if hand == _nudge.get("hand", ""): _nudge["on"] = tracked and visible and int(ray_hit(origin, direction).get("target", NONE)) == int(_nudge.target)
	if hand == _adjust_hand:
		if not visible or not tracked:
			_finish_adjustment()
		else:
			_adjust_seen_ms = Time.get_ticks_msec()
			var adjust_point: Variant = _plane_point(origin, direction, _adjust_target)
			if adjust_point != null: _set_adjustment_at(float(adjust_point.x))
			_sync_adjust_clear()
	if hand == _depth_hand:
		if not visible or not tracked or not _depth_open or not _can_depth():
			_finish_depth_drag()
		else:
			_adjust_seen_ms = Time.get_ticks_msec()
			var depth_point: Variant = _plane_point(origin, direction, DEPTH)
			if depth_point != null: _set_depth_at(float(depth_point.y))
			_sync_adjust_clear()
	if hand != _volume_hand or not tracked or not _volume_open:
		return
	var point: Variant = _plane_point(origin, direction, VOLUME)
	if point != null:
		_set_volume_at(float(point.y))

func release_pointer(hand: String, _origin: Vector3, _direction: Vector3, _tracked: bool) -> void:
	_release_footer(hand, _origin, _direction, _tracked)
	if _nudge.get("hand", "") == hand: _end_nudge()
	if _choice_hold.get("hand", "") == hand:
		_choice_hold.clear(); _sync_adjust_clear()
	if _track_drag.get("hand") == hand:
		var request := _track_drag.duplicate()
		_track_drag.clear()
		if _tracked and visible and not request.moved and request.source == str(_state.get("source_uri", "")) and int(ray_hit(_origin, _direction).get("target", NONE)) == request.target: _activate(int(request.target))
		return
	if has_expanded_library() and expanded_library.has_pointer_capture():
		expanded_library.release_pointer(hand, _origin, _direction, _tracked)
		return
	if _icon_tap.get("hand") == hand:
		if _tracked and visible: _icon_tap.released = true
		else: _icon_tap.clear()
	if choices.capture.get("hand", "") == hand:
		choices.release(hand, _origin, _direction, _tracked); _sync_adjust_clear(); return
	bookmarks.release(hand, _origin, _direction, _tracked)
	if hand == _seek_hand:
		var target := settled_seek(_seek_trail, Time.get_ticks_msec(), _seek_preview, int(_state.get("duration_ms", 0)))
		_seek_hand = ""
		_seek_preview = -1
		_refresh_status(); _refresh_seek_card()
		if _tracked and visible and _can_seek() and target >= 0: seek_requested.emit(target)
	if hand == _adjust_hand: _finish_adjustment()
	if hand == _depth_hand: _finish_depth_drag()
	if hand == _volume_hand:
		_volume_hand = ""

func _bar_key() -> String:
	return str(_state.get("subtitle_search_revision", 0)) + ":" + _bar_content_key()

func _bar_content_key() -> String:
	return str([_quality_on(), _state.get("oversized", false), _state.get("danmaku", {}), _state.get("hand_lock_available", false), _state.get("subtitle_encoding_row", {}), _state.get("audio_play_during_video", false), _state.get("audio_current", ""), _state.get("audio_title", ""), _state.get("audio_paused", true), _state.get("audio_active", false),
		_state.get("narration_voice_kind", "preset"), _state.get("narration_custom_voice", ""), _state.get("narration_personal_voices", []), _state.get("narration_voice_warning", ""), _state.get("narration_preview_status", ""), _state.get("narration_clone_state", {}).get("revision", 0)]) + _base_bar_key()

func _base_bar_key() -> String:
	return str([_state.get("narration_models"), _state.get("listening_speech"), _state.get("listening_model"), _state.get("listening_model_available")]) + str([_state.get("reuse_last_mode", false), _state.get("chroma_requested", false), _state.get("chroma_available", false), _state.get("chroma_recording_blocked", false), _state.get("chroma_preset", "green"), _state.get("subtitle_task", {}), _state.get("subtitle_task_mode"), _state.get("listening_cache_complete"), _state.get("listening_translation_complete")]) + str([_state.get("listening_visible", _state.get("listening_available", false)), _state.get("listening_unavailable_hint", ""), _state.get("listening_available", false), _state.get("listening_enabled", false), _state.get("listening_source", "ja"), _state.get("listening_auto_start", "off"), _state.get("listening_translation_only", true), _state.get("listening_target", ""), _state.get("listening_lead", 12), _state.get("listening_state", "off")]) + str([_state.get("cast", {}), cast_state]) + str([_state.get("screen_scene_locked", false), _state.get("cinema_lights", "auto")]) + _capture_key() + str([_state.get("pip_slots", []), _state.get("pip_count", 0), _state.get("pip_available", true), int(_state.get("audio_whisper", 0)) > 0, _state.get("whisper_error", ""), _state.get("audio_session", 0), _state.get("volume_writable", true), _state.get("whisper_available", false), _state.get("clone_voice", false), _state.get("geometry", 0), _state.get("has_video", false),
		_state.get("spatial_video", false), _state.get("portrait_requested", false), _state.get("subtitle_below_screen", false), _state.get("subtitle_below_available", false), _state.get("error", ""),
		_state.get("subtitle_stereo", false), _state.get("subtitle_eye", 0), _state.get("subtitle_pop_out", SubtitleDepth.DEFAULT_POP_OUT),
		_state.get("subtitle_backdrop", false),
		_state.get("dual_subtitles_available", false), _state.get("dual_subtitles_enabled", false), _state.get("subtitle_edit_secondary", false), _state.get("secondary_subtitle_track", 0), _state.get("secondary_subtitle_delay", 0.0),
		_state.get("source_uri", ""), disc_titles.available(), _subtitle_tracks(), _state.get("subtitle_track", 0), bookmarks.key(), _state.get("audio_options", []), _state.get("audio_track_id", -1), _state.get("audio_delay", 0.0), _state.get("audio_timing_key", ""),
		_state.get(SoundField.KEY), _state.get("surround_available", false), _state.get("surround_error", ""),
		_state.get("subtitle_browse_available", false), _state.get("subtitle_files_available", false), _state.get("subtitle_files_revision", 0), _state.get("subtitle_files_state", "idle"), _state.get("subtitle_file_loading", ""), _state.get("subtitle_file_error", ""), _state.get("subtitle_timing_key", ""),
		_state.get("subtitle_distance", SubtitleDepth.DEFAULT), _state.get("subtitle_follow_view", false), _state.get("subtitle_distance_measured", false), _state.get("subtitle_direction", 0), _state.get("subtitle_position", SubtitleDepth.DEFAULT_POSITION), _state.get("subtitle_horizontal_position", 0.0), _state.get("subtitle_vertical_position", 0.0), _state.get("subtitle_direction", 0), _state.get("subtitle_size", 100), _state.get("subtitle_transparency", 0.0), _state.get("subtitle_style", SubtitleStyle.DEFAULT), _state.get("subtitle_pgs_tint", SubtitleStyle.PGS_DEFAULT), _state.get("subtitle_line", 0), _state.get("subtitle_flat_position", 0), _state.get("subtitle_auto_load", true), _state.get("subtitle_delay", 0.0),
		_state.get("narration_configurable", false), _state.get("narration_available", false), _state.get("narration_enabled", false), _state.get("narration_source", -1), _state.get("narration_sources", []), _state.get("narration_language", "auto"), _state.get("narration_resolved_language", ""), _state.get("narration_voice", ""), _state.get("narration_status", "off"), _state.get("narration_preview_busy", false), _state.get("narration_missing", 0), _state.get("narration_timing", "continuous"), _state.get("narration_delay", 0), _state.get("narration_progress", -1), _state.get("narration_profile", ""), _state.get("narration_voice_origin", "default"), _state.get("narration_line", 0), _state.get("narration_hide_subtitles", true), _state.get("narration_miss_reason", ""), _state.get("narration_language_required", false), _state.get("narration_preview_progress", -1)])

static func settled_seek(trail: Array[Vector2i], now: int, last: int, duration: int) -> int:
	var newest := true
	for index in range(trail.size() - 1, -1, -1):
		var ended := trail[index].x
		if ended > now - SEEK_LET_GO_MS: continue
		if not newest and ended < now - SEEK_LATE_MS: break
		var times: Array[int] = [trail[index].y]
		var first := index
		while first > 0 and trail[first].x > ended - SEEK_REST_MS:
			first -= 1
			times.append(trail[first].y)
		times.sort()
		# Looking further back takes a full rest, or a quick flick would return to where it began.
		# The middle time: the last samples may already belong to the jerk.
		if times[-1] - times[0] <= duration * SEEK_REST and (newest or trail[first].x <= ended - SEEK_REST_MS): return times[times.size() / 2]
		newest = false
	return last

func _seek_at(x: float) -> int:
	return roundi(clampf((x + BAR_SEEK / 2) / BAR_SEEK, 0.0, 1.0) * int(_state.get("duration_ms", 0)))

func _supports_half_layouts() -> bool:
	return true

func _supports_native_passthrough() -> bool:
	return true

func _supports_reuse_last_mode() -> bool:
	return not _state.get("spatial_video", false) and not _state.has("cast")

func _reuse_mode_title() -> String: return VideoModeDefault.TITLE
func _reuse_mode_hint() -> String: return VideoModeDefault.HINT

## Video mode: every projection and stereo layout at once, the current ones lit (no cycling).
## Pressing a lit tile again locks that projection and layout for unnamed new files (a lock on
## the corner of both); pressing a locked one again unlocks.
func _draw_modes() -> void:
	_lit_modes = {}
	var half_choices := _supports_half_layouts()
	var fixed := bool(_state.get("spatial_video", false))
	var lock: Dictionary = _state.get("mode_lock", {})
	var locked := {}
	if not fixed and not lock.is_empty():
		locked[MODE_EAC if lock.get("youtube_eac", false) else MODE_PROJECTION + int(lock.geometry)] = true
		locked[MODE_STEREO + (3 if lock.depth and not half_choices else [0, 1, 4, 5, 6][int(lock.layout)])] = true
	var fisheye := not fixed and int(_state.get("geometry", 0)) == 2
	var native_control := _supports_native_passthrough()
	var reuse_control := _supports_reuse_last_mode()
	var chroma_control := native_control and not fixed
	var chroma_on := chroma_control and bool(_state.get("chroma_requested", false))
	# The lens row sits under the layouts: the panel rises to clear the floating round buttons.
	var top := 0.61 if fisheye else 0.47
	if half_choices: top = 0.465 if fisheye else 0.365
	# Fisheye adds a row of lens angles under the layouts.
	var height := (0.33 if fisheye else 0.24) if half_choices else (0.5 if fisheye else 0.36)
	var centre_y := (0.44 if fisheye else 0.385) if half_choices else top - (0.07 if fisheye else 0.0)
	var reuse_y := centre_y - height / 2.0 + 0.042
	if reuse_control:
		# Keep the shared footer at the video coordinates, including in the photo picker.
		var footer_y := (0.44 - 0.33 / 2.0 if fisheye else 0.385 - 0.24 / 2.0) + 0.042
		var bottom_extension := reuse_y - footer_y
		height += bottom_extension; centre_y -= bottom_extension / 2.0; reuse_y = footer_y
		top += 0.09; height += 0.09; centre_y += 0.045
	if fixed:
		height += 0.08
		centre_y += 0.04
	var projection := 0 if fixed else int(_state.get("geometry", 0))
	var show_eac := half_choices and not fixed and bool(_state.get("eac_available", true))
	if show_eac and _state.get("youtube_eac", false): projection = 4
	var chip_width := _passthrough_chip_width()
	var passthrough_left := PASSTHROUGH_LEFT + (0.2 if show_eac else 0.0)
	var extra := maxf(0.0, passthrough_left + 2.0 * chip_width + 0.01 - 0.58) if chroma_control else 0.0
	# Frame-sequential 3D joins the layouts only for files that can be it (and while it is on).
	var paired_choice: bool = half_choices and not fixed and _state.get("frame_sequential_offered", false)
	var paired: bool = paired_choice and _state.get("frame_sequential", false)
	var width := (1.22 if native_control or reuse_control or paired_choice else 1.06) + extra
	var panel := _quad(Vector2(width, height), Vector3(extra / 2.0, centre_y, 0.001), Color(PANEL, 0.94), 10)
	_pointer_panels.append(panel)
	panel.material_override.set_shader_parameter("corner_radius", 0.04)
	add_child(panel)
	_decorations.append(panel)
	if fixed:
		var badge := _label(I18n.t("Spatial video") + " · MV-HEVC", Vector3(-0.48, top + 0.185, 0.006), 19)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		badge.modulate = ACCENT
		var reason := _label(I18n.t("Mode fixed"), Vector3(0.48, top + 0.185, 0.006), 17)
		reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		reason.modulate = MUTED
		var reason_width := text_width(reason.text, 17)
		_icon("lock", Vector3(0.48 - reason_width - 0.025, top + 0.185, 0.006), 0.028, MUTED)
	var names := ["Flat", "180°", "Fisheye", "360°"]
	var icons := ["screen", "dome", "fisheye", "panorama"]
	var projection_order := [0, 1, 3, 2]
	# Both rows of the video panel start in one column.
	var aligned: bool = cards.on() and native_control and half_choices
	var first_x := -0.5 if paired_choice else -0.48
	for column in projection_order.size():
		var g: int = projection_order[column]
		_mode_tile(MODE_PROJECTION + g, I18n.t(names[g]), icons[g], Vector2((first_x if aligned else -0.48 if native_control else -0.3) + column * 0.2, top + 0.075), projection == g, not fixed)
	if show_eac:
		_mode_tile(MODE_EAC, "YouTube", "cube", Vector2((first_x if aligned else -0.48) + 0.8, top + 0.075), projection == 4)
		_tips[MODE_EAC] = "YouTube 360° (EAC)"
	if chroma_control:
		_decoration(Vector2(0.002, 0.08), Vector2(passthrough_left - 0.05, top + 0.075), Color(MUTED, 0.35))
		_draw_passthrough_modes(top, chip_width, projection in [1, 2], passthrough_left)
	var stereo: bool = fixed or _state.get("stereo", false)
	var depth: bool = _state.get("depth_requested", false)
	var tb: bool = stereo and _state.get("top_bottom", false)
	var half_layout: bool = stereo and _state.get("stereo_half", false)
	var layouts_y := top - (0.04 if half_choices else 0.09)
	var row_x := first_x if aligned else -0.5 if paired_choice else -0.4
	_mode_tile(MODE_STEREO, "2D", "screen", Vector2(row_x, layouts_y), not stereo and not depth, not fixed)
	_mode_tile(MODE_STEREO + 1, I18n.t("Native 3D" if fixed else "3D SBS"), "stereo", Vector2(row_x + 0.2, layouts_y), fixed or (stereo and not tb and not half_layout and not paired), not fixed)
	_mode_tile(MODE_STEREO + 4, I18n.t("3D TB"), "stacked", Vector2(row_x + 0.6 if half_choices else 0.0, layouts_y), not fixed and tb and not half_layout, not fixed)
	if half_choices:
		_mode_tile(MODE_STEREO + 5, I18n.t("Half SBS"), "stereo", Vector2(row_x + 0.4, layouts_y), not fixed and stereo and not tb and half_layout, not fixed)
		_mode_tile(MODE_STEREO + 6, I18n.t("Half TB"), "stacked", Vector2(row_x + 0.8, layouts_y), not fixed and tb and half_layout, not fixed)
	if paired_choice:
		var refused: bool = _state.get("frame_sequential_refused", false)
		_mode_tile(MODE_FS3D, "FS3D", "stereo", Vector2(row_x + 1.0, layouts_y), paired, not refused)
		_lit_modes.erase(MODE_FS3D) # pairing belongs to this file: nothing to lock for the next ones
		if refused: _buttons.back()["hover_disabled"] = true
		_tips[MODE_FS3D] = I18n.t("This file cannot be paired: frame-sequential 3D needs a constant frame rate and at most 1920×1080 per eye.") if refused \
			else I18n.t("Frame-sequential 3D: left and right eye pictures alternate frame by frame. Swap eyes if the depth looks inverted.")
	var controls_y := top - (0.15 if half_choices else 0.09)
	# Photos retain their existing controls; video depth is on the bar, eye order in Settings.
	if not half_choices:
		_mode_tile(MODE_STEREO + 3, I18n.t("Auto 3D"), "depth", Vector2(0.2, controls_y), depth, not stereo and projection == 0 and not _state.get("oversized", false))
		_mode_tile(MODE_STEREO + 2, _caption("eyes"), "eyes", Vector2(0.4, controls_y), false, stereo)
	if fisheye:
		var lens_y := layouts_y - 0.11 if half_choices else controls_y - 0.145
		var lens_height := 0.06 if half_choices else 0.08
		for i in LENS_FOVS.size():
			_button(MODE_LENS + i, "%d°" % LENS_FOVS[i], Vector2((first_x if aligned else -0.4) + i * 0.2, lens_y), Vector2(0.18, lens_height))
			if int(_state.get("fisheye_fov", 180)) == LENS_FOVS[i]:
				_buttons.back().base_color = SELECTED
	if chroma_on: _draw_chroma_panel(Vector2(extra / 2.0 + width / 2.0, centre_y + height / 2.0))
	if reuse_control: _draw_reuse_mode(reuse_y)
	for button in _buttons:
		if locked.has(button.target):
			var half: Vector2 = button.rect.size / 2
			_icon("lock", Vector3(half.x - 0.022, half.y - 0.022, 0.005), 0.026, ACCENT, button.node)

## "Native passthrough" offers two modes right of the projections: Alpha (the video's own mask, 180 and
## fisheye) and ChromaKey. They exclude each other; tapping the lit one turns it off. Hardly anyone
## uses ChromaKey, so its settings open in a side panel only while it is on.
const PASSTHROUGH_LEFT := 0.315
const CHROMA_PANEL_SIZE := Vector2(0.62, 0.48)

func _passthrough_chip_width() -> float:
	return maxf(0.14, maxf(text_width("Alpha", TEXT_AUX), text_width("ChromaKey", TEXT_AUX)) + 0.04)

func _draw_passthrough_modes(top: float, chip_width: float, packed_projection: bool, left: float) -> void:
	var centre_x := left + chip_width + 0.005
	var heading := _label(_fit_title(I18n.t("Native passthrough"), "", 2.0 * chip_width + 0.01, TEXT_BODY), Vector3(centre_x, top + 0.104, 0.004), TEXT_BODY)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var chips_y := top + 0.047
	var alpha_enabled := packed_projection and bool(_state.get("has_video", false)) and bool(_state.get("packed_mask_available", false))
	_button(MODE_PACKED, "Alpha", Vector2(left + chip_width / 2.0, chips_y), Vector2(chip_width, 0.046), alpha_enabled)
	set_label_size(_buttons.back().node.get_child(0), TEXT_AUX)
	if alpha_enabled and bool(_state.get("packed_mask", false)): _buttons.back().base_color = SELECTED
	_tips[MODE_PACKED] = I18n.t("Use the video's own Alpha mask" if alpha_enabled else "Requires full side-by-side video")
	var chroma_enabled := bool(_state.get("chroma_available", false))
	_button(MODE_CHROMA, "ChromaKey", Vector2(left + chip_width * 1.5 + 0.01, chips_y), Vector2(chip_width, 0.046), chroma_enabled)
	set_label_size(_buttons.back().node.get_child(0), TEXT_AUX)
	if bool(_state.get("chroma_requested", false)): _buttons.back().base_color = SELECTED
	_tips[MODE_CHROMA] = I18n.t("Stop recording to change passthrough" if _state.get("chroma_recording_blocked", false) else "Chroma key passthrough")

## The video mode popup again, as the eyedropper found it.
func open_modes() -> void:
	_mode_open = true
	refresh()

## Opens beside the mode panel, top edges aligned: the colour to take out, then the three keying sliders.
func _draw_chroma_panel(top_right: Vector2) -> void:
	var size := CHROMA_PANEL_SIZE
	var centre := Vector2(top_right.x + 0.02 + size.x / 2.0, top_right.y - size.y / 2.0)
	var panel := _quad(size, Vector3(centre.x, centre.y, 0.001), Color(PANEL, 0.94), 10)
	_pointer_panels.append(panel)
	panel.material_override.set_shader_parameter("corner_radius", 0.04)
	add_child(panel)
	_decorations.append(panel)
	var available := bool(_state.get("chroma_available", false))
	var current := str(_state.get("chroma_preset", "green"))
	var limits: Vector2 = ChromaMemory.similarity_limits(current)
	var picked: Variant = _state.get("chroma_picked")
	var y := centre.y + size.y / 2.0 - 0.06
	var colors := [[MODE_CHROMA_GREEN, "Green screen", Color(0.0, 0.8, 0.25)], [MODE_CHROMA_BLUE, "Blue screen", Color(0.0, 0.35, 1.0)],
		[MODE_CHROMA_BLACK, "Black backdrop", Color.BLACK], [MODE_CHROMA_PICK, "Pick a color", picked]]
	for i in colors.size():
		var target: int = colors[i][0]
		var usable := available and (target != MODE_CHROMA_PICK or bool(_state.get("chroma_active", false)))
		_button(target, _fit_title(I18n.t(colors[i][1]), "", 0.18, TEXT_BODY), Vector2(centre.x + (0.14 if i % 2 == 1 else -0.14), y - 0.078 * (i / 2)), Vector2(0.27, 0.07), usable)
		var node: MeshInstance3D = _buttons.back().node
		node.get_child(0).position.x = 0.02
		if MODE_CHROMA_COLORS[target] == current: _buttons.back().base_color = SELECTED
		if colors[i][2] == null:
			_icon("eyedropper", Vector3(-0.095, 0, 0.004), 0.034, UiTheme.color("label"), node)
			continue
		# A thin light edge keeps a dark colour visible on the dark button.
		for layer in [[0.034, MUTED, 13, 0.009], [0.030, colors[i][2], 14, 0.008]]:
			var swatch := _quad(Vector2.ONE * layer[0], Vector3(-0.095, 0, 0.004), layer[1], layer[2])
			swatch.material_override.set_shader_parameter("corner_radius", layer[3])
			node.add_child(swatch)
		if target == MODE_CHROMA_PICK: # still the eyedropper: another tap picks again
			_icon("eyedropper", Vector3(-0.095, 0, 0.006), 0.024, Color.BLACK if colors[i][2].get_luminance() > 0.4 else Color.WHITE, node).material_override.render_priority = 15
	_tips[MODE_CHROMA_PICK] = I18n.t("Point at the film's background to take its color out")
	y -= 0.078
	var geometry := {
		"title_x": centre.x - 0.285, "title_size": TEXT_BODY,
		"value_x": centre.x + 0.005, "value_size": TEXT_AUX,
		"left": centre.x + 0.03, "width": 0.18, "hit": 0.05, "height": 0.06,
		"thickness": 0.007, "knob": 0.021, "reset_x": centre.x + 0.26, "reset_size": 0.046
	}
	var rows := [[MODE_CHROMA_SIMILARITY, "chroma_similarity", "Similarity", Vector3(limits.x * 100.0, limits.y * 100.0, 1.0)],
		[MODE_CHROMA_SMOOTHNESS, "chroma_smoothness", "Edge smoothness", Vector3(1.0, 35.0, 1.0)],
		[MODE_CHROMA_DESPILL, "chroma_despill", "Despill", Vector3(0.0, 100.0, 1.0)]]
	for row in rows:
		y -= 0.095
		_adjustment_row(row[0], row[1], _fit_title(I18n.t(row[2]), "", 0.2, TEXT_BODY), row[3], y, geometry)
	_refresh_adjustments()

func _draw_reuse_mode(y: float) -> void:
	var on := bool(_state.get("reuse_last_mode", false))
	_decoration(Vector2(1.08, 0.001), Vector2(0, y + 0.042), Color(MUTED, 0.25))
	var recheck := str(_state.get("mode_match", ""))
	var inset := 0.0
	if not recheck.is_empty():
		inset = 0.14
		var label := "Checking…" if recheck == "Checking video frames" else "Retry detection" if recheck == "No clear match" else "Recheck"
		_button(MODE_RECHECK, _fit_title(I18n.t(label), "", 0.23, TEXT_BODY), Vector2(-0.41, y),
			Vector2(0.26, 0.06), recheck != "Checking video frames")
		_tips[MODE_RECHECK] = I18n.t("Check the current frames again. A clear match replaces this video's saved mode.")
	# Keep the original switch and caption anchors. Only the hit area on the left changes.
	_button(MODE_REUSE, "", Vector2(inset, y), Vector2(1.08 - 2.0 * inset, 0.066))
	var button: Dictionary = _buttons.back()
	button.base_color = Color(TILE, 0.0)
	var caption: Label3D = button.node.get_child(0)
	caption.text = _fit_title(I18n.t(_reuse_mode_title()), "", 0.9 - 2.0 * inset, TEXT_BODY)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	caption.position.x = 0.39 - inset
	set_label_size(caption, TEXT_BODY)
	if cards.on():
		choices._switch_pill(button.node, 0.465 - inset, on)
		_tips[MODE_REUSE] = I18n.t(_reuse_mode_hint())
		return
	var rail := _quad(Vector2(0.09, 0.038), Vector3(0.465 - inset, 0, 0.004), SELECTED if on else TILE, 13)
	rail.material_override.set_shader_parameter("corner_radius", 0.019)
	button.node.add_child(rail)
	var knob := _quad(Vector2(0.028, 0.028), Vector3(0.024 if on else -0.024, 0, 0.002), ACCENT if on else MUTED, 14)
	knob.material_override.set_shader_parameter("corner_radius", 0.014)
	rail.add_child(knob)
	_tips[MODE_REUSE] = I18n.t(_reuse_mode_hint())

func _mode_tile(target: int, text: String, icon: String, centre: Vector2, current: bool, enabled: bool = true) -> void:
	var height := (0.08 if target in [MODE_STEREO + 2, MODE_STEREO + 3] else 0.1) if _supports_half_layouts() else 0.13
	_button(target, text, centre, Vector2(0.18, height), enabled, icon)
	if current:
		_buttons.back().base_color = SELECTED
		if enabled:
			_lit_modes[target] = true
			if cards.on(): _style_face(_buttons.back().node, Finish.CURRENT_CHOICE)
		else:
			_buttons.back()["fixed_current"] = true
			_buttons.back().node.get_child(0).modulate = _buttons.back().foreground
			_buttons.back().node.get_child(1).material_override.albedo_color = ACCENT

## One line of the five modes, icon before name.
func _draw_playback_modes(y: float) -> void:
	var current: String = _state.get("playback_mode", "single")
	var shown := PLAYBACK_MODES.filter(func(mode: String) -> bool: return _cast_allowed(mode))
	cards.plate(y)
	var width: float = (cards.right - cards.left - cards.PAD) / shown.size()
	for index in shown.size():
		var mode: String = shown[index]
		var target := PLAYBACK_MODE_BUTTON + PLAYBACK_MODES.find(mode)
		_button(target, I18n.t(PLAYBACK_NAMES[mode]), Vector2(cards.left + cards.PAD * 0.5 + width * (index + 0.5), y), Vector2(width, 0.06), _enabled("loop"), PLAYBACK_MODE_ICONS[mode])
		var button: Dictionary = _buttons.back()
		_tips[target] = I18n.t(PLAYBACK_MODE_TIPS[mode])
		if mode == current: button.base_color = SELECTED
		cards.lead_icon(button)
	cards.segments(shown.size())

func _draw_panel() -> void:
	_settings_drawn = _settings_key()
	if section == 2:
		if str(_state.get("error", "")).is_empty(): _draw_info_panel()
		else: _draw_failure_panel()
		return
	match _settings_tab():
		DEPTH_GROUP: _draw_depth_page()
		ALPHA_GROUP: _draw_alpha_page()
		_: _draw_playback_page()
	_panel_status = _label(_status_text(), Vector3(0, POPUP_BOTTOM + 0.024, 0.004), TEXT_AUX)
	_panel_status.modulate = MUTED

func _depth_operations() -> Array:
	# Steady edges is for edge stretching only: with the layered fill its row leaves, title and all.
	return DEPTH_GROUP_SETTINGS.filter(func(key: String) -> bool: return _cast_allowed(key) and (key != "depth_edge_steady" or _state.get("depth_render", "stretch") == "stretch") and (key != DepthFullSize.KEY or DepthFullSize.applies(_state.get("media_format"))))

func _has_depth_settings() -> bool:
	return _cast_allowed(DepthPosition.KEY) or _cast_allowed(DepthForeground.KEY) or not _depth_operations().is_empty()

## A setting of the playback settings as a row: what is short shares its line.
func _operation_row(operation: String) -> Array:
	var index: int = OPERATIONS[1].find(operation)
	var choice := _setting_choices(operation)
	var draw := func(y: float) -> void:
		if choice.is_empty(): _field_row(HEADINGS[index], choice, y)
		else: cards.setting(I18n.t(HEADINGS[index]), choice, y)
	return [draw, 2]

func _slider_row(target: int, key: String, title: String, span: Vector3, tick: float, caption: String, tip: String = "") -> Array:
	return [func(y: float) -> void:
		_adjustment_row(target, key, title, span, y)
		_slider_tick(target, tick, caption, y)
		if not tip.is_empty(): _tips[target] = I18n.t(tip), 1]

## What is used while watching. The two effects with many rows each have a tab of their own.
func _draw_playback_page() -> void:
	if danmaku_panel.opened:
		danmaku_panel.draw()
		return
	if setting_skip_range():
		_draw_skip_page()
		return
	var rows := []; var links := []
	for operation: String in OPERATIONS[1]:
		if operation in DEPTH_GROUP_SETTINGS or (operation not in SWITCH_SETTINGS and not _cast_allowed(operation)): continue
		if operation == "stereo_view" and not _state.get("stereo", false): continue
		if operation not in ["color_grade", "stereo_view"]:
			rows.append(_operation_row(operation))
			if operation == "seek_mode": rows.back()[1] = 1 # both of its choices stay on show
			continue
		var index: int = OPERATIONS[1].find(operation)
		links.append([func(y: float) -> void: cards.link(SETTINGS_TILE + index, I18n.t(HEADINGS[index]), y, _caption(operation), "next", _enabled(operation)), 2])
	if _skip_state().get("available", false):
		links.append([func(y: float) -> void: cards.link(SKIP_RANGE, I18n.t("Skip intro and outro"), y, _skip_caption()), 2])
	if _state.get("danmaku", {}).get("api", false):
		links.append([func(y: float) -> void: cards.link(danmaku_panel.CHANGE, I18n.t("Danmaku source and timing"), y, danmaku_panel.line(_state.danmaku).text), 1])
	rows = links + rows
	if _cast_allowed("playback_speed"): rows.append(_slider_row(453, "playback_speed", "Playback speed", Vector3(0.25, 3.0, 0.05), 1.0, "1×"))
	var y := _settings_page()
	if _cast_allowed("loop"):
		_draw_playback_modes(y)
		cards.close()
		y -= SETTINGS_ROW + cards.GAP
	var first := y + SETTINGS_ROW * 0.5
	cards.pitch = cards.fit_pitch(rows, first - POPUP_BOTTOM - 0.045, SETTINGS_ROW)
	cards.flow(rows, first - cards.pitch * 0.5)
	_finish_settings_page()

func _skip_state() -> Dictionary: return _state.get("skip_range", {})

func setting_skip_range() -> bool:
	return _skip_open and _settings_open() and section == 1 and _adjustment.is_empty() and not _subtitle_open and _skip_state().get("available", false)

func _skip_caption() -> String:
	if not _skip_state().get("enabled", false): return I18n.t("Off")
	return _time(int(_state.get(SkipRange.INTRO, 0)) * 1000) + " / " + _time(int(_state.get(SkipRange.OUTRO, 0)) * 1000)

## The time line under the page shows both ends move.
func _draw_skip_page() -> void:
	var top := _settings_frame()
	var skip := _skip_state()
	_settings_heading("Skip intro and outro", top, SKIP_RANGE)
	cards.open(-0.51, 0.51, SETTINGS_ROW)
	var span := Vector3(0, SkipRange.LONGEST_S, 1)
	var rows := [[func(y: float) -> void: _field_row(SkipRange.SCOPES[skip.get("scope", "video")], {"key": SkipRange.SWITCH, "value": skip.get("enabled", false),
			"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}, y), 1],
		[func(y: float) -> void: _adjustment_row(SKIP_INTRO, SkipRange.INTRO, "Intro", span, y), 1],
		[func(y: float) -> void: _adjustment_row(SKIP_OUTRO, SkipRange.OUTRO, "Outro", span, y), 1]]
	for end: Array in [[SKIP_INTRO_HERE, "Intro ends here", "intro_here", "Only within the first %d minutes"], [SKIP_OUTRO_HERE, "Outro starts here", "outro_here", "Only within the last %d minutes"]]:
		rows.append([func(y: float) -> void:
			var able: bool = int(skip.get(end[2], -1)) >= 0
			cards.link(end[0], I18n.t(end[1]), y, "", "", able)
			if not able: _tips[end[0]] = I18n.t(end[3]) % (SkipRange.LONGEST_S / 60), 2])
	cards.flow(rows, top - SETTINGS_HEAD - SETTINGS_ROW * 0.5)
	_finish_settings_page()

func _draw_depth_page() -> void:
	var rows := []; var lists := []; var wide := []
	for operation: String in _depth_operations():
		var choice := _setting_choices(operation)
		if operation == "depth_render": wide.append([_operation_row(operation)[0], 1])
		elif choice.is_empty() or not ChoiceFields.toggle_options(choice).is_empty(): rows.append(_operation_row(operation))
		else: lists.append([func(y: float) -> void: cards.setting(I18n.t(HEADINGS[OPERATIONS[1].find(operation)]), choice.merged({"dropdown": true}, true), y), 2])
	if rows.size() % 2 == 1 and not lists.is_empty(): rows[-1][1] = 1 # switches and lists keep to their own lines
	rows = wide + rows + lists
	if _cast_allowed(DepthPosition.KEY): rows.append(_slider_row(DEPTH_POSITION, DepthPosition.KEY, DepthPosition.TITLE, DepthPosition.LIMITS, 0, "0", DepthPosition.HINT))
	if _cast_allowed(DepthForeground.KEY): rows.append(_slider_row(DEPTH_FOREGROUND, DepthForeground.KEY, DepthForeground.TITLE, DepthForeground.LIMITS, 0, "0", DepthForeground.HINT))
	var first := _settings_page() + SETTINGS_ROW * 0.5
	cards.pitch = cards.fit_pitch(rows, first - POPUP_BOTTOM - 0.045, SETTINGS_ROW) # every row above the status line
	cards.flow(rows, first - cards.pitch * 0.5)
	_finish_settings_page()

## The cut-out's edge, then where it stands while it stands on its own: those rows come and go below the rest.
func _draw_alpha_page() -> void:
	if _alpha_tuning:
		_draw_alpha_tuning()
		return
	var rows := []
	rows.append([func(y: float) -> void: _adjustment_row(455, "alpha_feather", "Alpha feather", Vector3(0, 100, 1), y), 1])
	rows.append([func(y: float) -> void: _adjustment_row(456, "alpha_shrink", "Alpha edge shrink", Vector3(0, 100, 1), y), 1])
	const Edge := preload("res://scripts/alpha_edge.gd")
	rows.append([func(y: float) -> void: _field_row("Cut-out interpolation", {"key": "alpha_mask_blend", "value": _state.get("alpha_mask_blend", true),
		"choices": [{"value": false, "label": "Off", "hint": Edge.MASK_BLEND_OFF_HINT}, {"value": true, "label": "On", "hint": Edge.MASK_BLEND_ON_HINT}]}, y), 2])
	rows.append([func(y: float) -> void: cards.link(ALPHA_TUNING, I18n.t("Rendering and performance"), y), 2])
	if _state.get("flat_passthrough_requested", false):
		rows.append([func(y: float) -> void: _adjustment_row(457, "portrait_distance", "Passthrough distance", Vector3(Surface.DISTANCE_LIMITS.x, Surface.DISTANCE_LIMITS.y, 0.1), y), 1])
		rows.append([func(y: float) -> void: _adjustment_row(PORTRAIT_SIZE, "portrait_scale", "Passthrough size", Vector3(Surface.SCALE_LIMITS.x * 100, Surface.SCALE_LIMITS.y * 100, 5), y), 1])
	if _state.get("portrait_requested", false):
		for setting in [["Automatic distance", "portrait_auto"], ["Detailed depth", "portrait_enhanced"]]:
			rows.append([func(y: float) -> void: _field_row(setting[0], {"key": setting[1], "value": _state.get(setting[1], false),
				"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}, y), 2])
	cards.flow(rows, _settings_page())
	_finish_settings_page()

func _draw_alpha_tuning() -> void:
	var top := _settings_frame()
	_settings_heading("Rendering and performance", top, ALPHA_TUNING)
	cards.open(-0.51, 0.51, SETTINGS_ROW)
	cards.flow([_slider_row(454, "alpha_fps", "Alpha passthrough FPS limit", Vector3(10, 60, 1), 30, "30", "Headset performance limits keep the cut-out a little behind the picture"),
		[func(y: float) -> void: _field_row(MatteBackend.TITLE, MatteBackend.choice(str(_state.get(MatteBackend.KEY, MatteBackend.GPU))), y), 1],
		[func(y: float) -> void: _field_row(MatteModel.TITLE, MatteModel.choice(str(_state.get(MatteModel.KEY, MatteModel.LITE))), y), 1]], top - SETTINGS_HEAD - SETTINGS_ROW * 0.5)
	_finish_settings_page()

## A setting with its choices, controlled like a row of the settings pages.
func _field_row(title: String, choice: Dictionary, y: float) -> void:
	if not choice.is_empty():
		cards.setting(I18n.t(title), choice, y)
		return
	cards.plate(y)
	cards.title(I18n.t(title), y).modulate = MUTED

## What the info page shows; the picture viewer's menu shows a picture's.
func _info_page() -> Dictionary:
	return MediaInfoPage.video_page(_state)

## Info: the file's name and folder, then grouped cards (media_info_page.gd).
func _draw_info_panel() -> void:
	_settings_drawn = _settings_key()
	var page := _info_page()
	var body := MediaInfoPage.body_height(page)
	var top := _settings_frame(maxf(SETTINGS_HEIGHT, 0.205 + body + 0.03))
	_draw_settings_tabs(top - 0.055)
	var left := -POPUP_WIDTH / 2 + 0.035
	var name := _label(_fit_title(str(page.get("title", "")), "", POPUP_WIDTH - 0.17, 20), Vector3(left, top - 0.13, 0.004), 20)
	name.font = ui_bold_font(); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var place := _label(_fit_title(str(page.get("place", "")), "", POPUP_WIDTH - 0.17, 15), Vector3(left, top - 0.168, 0.004), 15)
	place.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; place.modulate = MUTED
	_glyph(INFO_REFRESH, "refresh", Vector2(POPUP_WIDTH / 2 - 0.05, top - 0.145), 0.05, _enabled("capabilities"), I18n.t("Refresh device info"))
	var live := MediaInfoPage.draw(self, page, left, top - 0.205, POPUP_WIDTH - 0.07)
	_info_live = live

## The one USB step a failure offers: PICO's takeover of a system-held disk, or reopening the
## disk from Local files after its session changed. Empty when neither applies.
func _usb_action() -> String:
	if _state.get("usb_takeover_offer", false): return "Open directly"
	if _state.get("usb_reconnect_offer", false): return "Local files"
	return ""

func _draw_failure_panel() -> void:
	_settings_drawn = _settings_key()
	var identity := str([_state.get("source_uri", ""), _state.get("error", ""), _state.get("error_report", {})])
	if identity != _error_identity: _error_details_open = false
	_error_identity = identity
	var summary := _info_text()
	var detail := PlaybackErrors.details(_state.get("error_report", {}))
	var usb_action := _usb_action()
	var takeover := not usb_action.is_empty()
	var button_offset := 0.14 + _error_text_height(summary, 19) + 0.058 + 0.075 + (0.075 if takeover else 0.0)
	var detail_offset := button_offset + 0.058
	var height := detail_offset + _error_text_height(detail, 14) + 0.055 if _error_details_open else button_offset + 0.093
	var top := _settings_frame(height)
	_label(I18n.t("Playback failed"), Vector3(0, top - 0.055, 0.004), 19)
	_glyph(SETTINGS_CLOSE, "close", Vector2(0.47, top - 0.055), 0.055, true, I18n.t("Close"))
	_info = _label(summary, Vector3(-0.49, top - 0.14, 0.004), 19)
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_info.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_info.width = 0.98 / _info.pixel_size
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if takeover:
		_button(USB_TAKEOVER, I18n.t(usb_action), Vector2(0, top - button_offset + 0.15), Vector2(0.98, 0.065), true, "usb", true)
	var entry := _failure_log()
	_button(FAILURE_LOG, entry.text, Vector2(0, top - button_offset + 0.075), Vector2(0.98, 0.065), entry.get("enabled", true), entry.icon)
	if entry.has("tip"): _tips[FAILURE_LOG] = entry.tip
	_button(ERROR_DETAILS, I18n.t("Error details") + ("  ▾" if _error_details_open else "  ▸"), Vector2(0, top - button_offset), Vector2(0.98, 0.065))
	if _error_details_open:
		var info := _label(detail, Vector3(-0.49, top - detail_offset, 0.004), 14)
		info.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		info.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		info.width = 0.98 / info.pixel_size
		info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	choices.finish()

## The failure log row as its upload goes: send, busy, the code to quote, or saving it when sending failed.
func _failure_log() -> Dictionary:
	var upload: Dictionary = _state.get("diagnostic_upload", {})
	if upload.has("busy"):
		return {"text": I18n.t("Uploading…" if upload.busy == "upload" else "Saving…"), "icon": "cloud", "enabled": false}
	if upload.has("code"):
		return {"text": I18n.t("Uploaded · code %s") % str(upload.code), "icon": "check", "tip": I18n.t("Quote this code when contacting %s") % DiagnosticLog.SUPPORT_EMAIL}
	if upload.has("path"):
		return {"text": I18n.t("Saved to %s") % str(upload.path).get_base_dir(), "icon": "check", "tip": I18n.t(DiagnosticLog.SAVE_TIP)}
	if upload.has("save_error"):
		return {"text": str(upload.save_error), "icon": "save", "action": "diagnostic_save", "tip": I18n.t(DiagnosticLog.SAVE_TIP)}
	if upload.has("error"):
		return {"text": str(upload.error) + " · " + I18n.t("Save log"), "icon": "save", "action": "diagnostic_save", "tip": I18n.t(DiagnosticLog.SAVE_TIP)}
	return {"text": I18n.t("Send log"), "icon": "cloud", "action": "diagnostic_upload", "tip": I18n.t(DiagnosticLog.UPLOAD_TIP)}

func _error_text_height(text: String, logical_size: int) -> float:
	return ui_font().get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, 0.98 / TEXT_PIXEL_SIZE,
		logical_size * TEXT_RASTER_SCALE, -1, TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y * TEXT_PIXEL_SIZE

func _picture_switch(title: String, key: String, value: bool, hint: String, y: float, enabled: bool = true) -> Label3D:
	cards.setting(I18n.t(title), {"key": key, "value": value, "switch": true, "choices": [], "hint": hint, "enabled": enabled}, y)
	return cards.named

## The mode is on and working on the film on show.
func _quality_on() -> bool:
	return _state.get("picture_quality", false) and _state.get("picture_quality_available", false)

func _perspective_on() -> bool:
	return _quality_on() and _state.get("picture_perspective", false) and _state.get("picture_perspective_blocker", "hidden") == ""

func _picture_quality_switch(y: float) -> void:
	var available: bool = _state.get("picture_quality_available", false)
	var on: bool = available and _state.get("picture_quality", false)
	_picture_switch("Picture quality mode", "picture_quality", on, PICTURE_QUALITY_HINT, y, available)
	if not available:
		var toggle: Dictionary = _buttons.back()
		toggle.enabled = false
		toggle["hover_disabled"] = true
		_tips[toggle.target] = I18n.t(PICTURE_QUALITY_BLOCKERS.get(str(_state.get("picture_quality_blocker", "")), PICTURE_QUALITY_BLOCKERS.source))

## The rows of each tab, for cards.flow.
func _picture_quality_rows() -> Array:
	var on: bool = _state.get("picture_quality_available", false) and _state.get("picture_quality", false)
	var rows := [[func(y: float) -> void:
		_adjustment_row(PICTURE_SHARPNESS, "picture_sharpness", "Sharpness", Vector3(0, 200, 5), y)
		if not on: _lock_row(PICTURE_SHARPNESS), 1]]
	var fits: bool = _state.get("picture_upscale_available", true)
	var sizes: Dictionary = _state.get("picture_upscale_sizes", {})
	var source: Vector2i = sizes.get("source", Vector2i.ZERO)
	# Stopped for the load, it shows off and stays open: a level chosen again (after easing the load) retries.
	var stopped := str(_state.get("picture_upscale_blocker", "")) == "load"
	var levels: Array = [{"value": 0, "label": "Off", "hint": PICTURE_UPSCALE_STOPPED if stopped else PICTURE_UPSCALE_HINT}]
	for level in [1, 2]:
		var target: Vector2i = sizes.get("moderate" if level == 1 else "maximum", Vector2i.ZERO)
		levels.append({"value": level, "label": "Balanced" if level == 1 else "Maximum",
			"hint": PICTURE_UPSCALE_STOPPED if stopped else I18n.t(PICTURE_UPSCALE_LEVELS[level]) % [source.x, source.y, target.x, target.y] if source.x > 0 and target.x > source.x else PICTURE_UPSCALE_HINT})
	var full := I18n.t(PICTURE_UPSCALE_FULL[bool(sizes.get("vr", false))]) % [source.x, source.y] if on and not fits else ""
	# Anime4K enlarges and cleans the picture in their place.
	var replaced := I18n.t(PICTURE_ANIME4K_REPLACES) if on and _anime4k_on() else ""
	# Keep the original reason when the file itself rules out enlargement or interpolation.
	var correction := I18n.t("Unavailable while Perspective correction is on. Turn it off in Plugins first.") if _perspective_on() else ""
	rows.append(_picture_choice("Super resolution", "picture_upscale", 0 if stopped else int(_state.get("picture_upscale", 0)), levels, on,
		replaced if not replaced.is_empty() else full if not fits else correction))
	if on and fits and replaced.is_empty() and correction.is_empty() and int(_state.get("picture_upscale", 0)) > 0:
		rows.append([func(y: float) -> void:
			_picture_switch("Lock super resolution", "picture_upscale_locked", _state.get("picture_upscale_locked", false),
				"Applies to every video: super resolution stays on even if the frame rate drops.", y), 1])
	rows.append(_picture_choice("Denoise", "picture_denoise", int(_state.get("picture_denoise", 0)),
		[{"value": 0, "label": "Off"}, {"value": 1, "label": "Low"}, {"value": 2, "label": "Medium"}, {"value": 3, "label": "High"}].map(
			func(option): option["hint"] = PICTURE_DENOISE_HINT; return option), on, replaced if not replaced.is_empty() else correction))
	var blocker := str(_state.get("picture_interpolation_blocker", ""))
	# Stopped for the load, it shows off and stays open: turned on again (after easing the load), it retries.
	var hint := PICTURE_INTERPOLATION_STOPPED if blocker == "load" else PICTURE_INTERPOLATION_HINT
	rows.append(_picture_choice("Frame interpolation (Beta)", "picture_interpolation", 1 if _state.get("picture_interpolation", false) and blocker.is_empty() else 0,
		[{"value": 0, "label": "Off", "hint": hint}, {"value": 1, "label": "On", "hint": hint}],
		on, I18n.t(PICTURE_INTERPOLATION_BLOCKERS[blocker]) if on and blocker != "load" and PICTURE_INTERPOLATION_BLOCKERS.has(blocker) else correction, 2))
	if _show_interpolation_caption():
		rows.append([func(y: float) -> void:
			_picture_switch("Limit to 60 fps", "picture_interpolation_limit", _state.get("picture_interpolation_limit", true),
				PICTURE_INTERPOLATION_LIMIT_HINT, y), 2])
		rows.append([func(y: float) -> void:
			_interpolation_label = _label(_interpolation_caption(), Vector3(cards.left + cards.PAD, y - 0.002, 0.004), TEXT_AUX)
			_interpolation_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT, 1, 0.040])
	return rows

func _show_interpolation_caption() -> bool:
	return _state.get("picture_quality_available", false) and _state.get("picture_quality", false) \
		and not _perspective_on() and _state.get("picture_interpolation", false) and _state.get("picture_interpolation_blocker", "") in ["", "load"]

func _interpolation_caption() -> String:
	if _state.get("picture_interpolation_blocker", "") == "load": return I18n.t("Frame interpolation stopped")
	var caption := str(_state.get("interpolation_caption", ""))
	return I18n.t("Waiting for frame interpolation…") if caption.is_empty() else caption

func _anime4k_on() -> bool:
	return _state.get("picture_anime4k", false) and str(_state.get("picture_anime4k_blocker", "")).is_empty()

func _mono_on() -> bool:
	return _state.get("picture_mono", false) and _state.get("picture_quality_available", false) and _state.get("picture_quality", false)

## On compatible VR180 videos, show the correction above the two general plugins.
func _picture_plugin_rows() -> Array:
	var rows := _picture_anime4k_rows() + _picture_mono_rows()
	if _state.get("picture_perspective_blocker", "hidden") != "hidden":
		rows.push_front([_picture_perspective_switch, 1])
	return rows

func _picture_perspective_switch(y: float) -> void:
	var blocker := str(_state.get("picture_perspective_blocker", ""))
	var reason := ""
	if blocker == "compatible": # whatever else is in the way, this one stays
		reason = I18n.t(PICTURE_ANIME4K_BLOCKERS.compatible)
	elif not _state.get("picture_quality_available", false):
		reason = I18n.t(PICTURE_QUALITY_BLOCKERS.get(str(_state.get("picture_quality_blocker", "")), PICTURE_QUALITY_BLOCKERS.source))
	elif PICTURE_PERSPECTIVE_CONFLICTS.has(blocker):
		reason = I18n.t("Turn off %s to use perspective correction.") % I18n.t(PICTURE_PERSPECTIVE_CONFLICTS[blocker])
	elif blocker == "offset":
		reason = I18n.t("Reset the horizontal and vertical offsets to use perspective correction.")
	elif not blocker.is_empty():
		reason = I18n.t("Perspective correction is unavailable in this playback mode.")
	# A dormant preference must not look active or make the next press turn it off.
	var usable := reason.is_empty()
	var selected := _perspective_on()
	var heading := _picture_switch("Perspective correction", "picture_perspective", selected, PICTURE_PERSPECTIVE_HINT, y, usable)
	var button: Dictionary = _buttons.back()
	if not _quality_on(): button["tip_below"] = true
	if not usable:
		_grey_choice(button, reason + "\n" + I18n.t(PICTURE_PERSPECTIVE_HINT))
		heading.modulate = MUTED
	elif not _quality_on():
		_tips[button.target] = I18n.t("Also turns on Picture quality mode.") + "\n" + I18n.t(PICTURE_PERSPECTIVE_HINT)

## Monochrome film's switch, its style and grain. It runs wherever the mode does.
func _picture_mono_rows() -> Array:
	var on: bool = _state.get("picture_quality_available", false) and _state.get("picture_quality", false)
	var enabled: bool = _state.get("picture_mono", false)
	var rows := [[func(y: float) -> void:
		var heading := _picture_switch("Monochrome film", "picture_mono", enabled, PICTURE_MONO_HINT, y, on)
		if on: return
		_grey_choice(_buttons.back(), I18n.t(PICTURE_LOCKED_HINT))
		heading.modulate = MUTED, 1]]
	if not enabled: return rows
	rows.append(_picture_choice("Style", "picture_mono_style", int(_state.get("picture_mono_style", 0)), range(PICTURE_MONO_STYLES.size()).map(
		func(index): return {"value": index, "label": PICTURE_MONO_STYLES[index], "hint": PICTURE_MONO_STYLE_HINTS[index]}), on, "", 2))
	rows.append(_picture_choice("Grain", "picture_mono_grain", int(_state.get("picture_mono_grain", 1)), range(PICTURE_MONO_GRAINS.size()).map(
		func(index): return {"value": index, "label": PICTURE_MONO_GRAINS[index], "hint": PICTURE_MONO_GRAIN_HINT}), on, "", 2))
	return rows

## Anime4K's switch, its mode and level. A level too heavy for this video's resolution is greyed with
## that reason; the rows are when it cannot run on this video.
func _picture_anime4k_rows() -> Array:
	var on: bool = _state.get("picture_quality_available", false) and _state.get("picture_quality", false)
	var enabled: bool = _state.get("picture_anime4k", false)
	var blocker := str(_state.get("picture_anime4k_blocker", ""))
	var unavailable := I18n.t(PICTURE_ANIME4K_BLOCKERS[blocker]) if on and PICTURE_ANIME4K_BLOCKERS.has(blocker) else ""
	var rows := [[func(y: float) -> void:
		var heading := _picture_switch("Anime4K", "picture_anime4k", enabled, PICTURE_ANIME4K_HINT, y, on and (enabled or unavailable.is_empty()))
		if on and (enabled or unavailable.is_empty()): return
		_grey_choice(_buttons.back(), I18n.t(PICTURE_LOCKED_HINT) if not on else unavailable)
		heading.modulate = MUTED, 1]]
	if not enabled: return rows
	var usable := on and unavailable.is_empty()
	var tiers: Array = _state.get("picture_anime4k_tiers", [])
	rows.append(_picture_choice("Mode", "picture_anime4k_mode", int(_state.get("picture_anime4k_mode", 1)), range(PICTURE_ANIME4K_MODES.size()).map(
		func(index): return {"value": index + 1, "label": PICTURE_ANIME4K_MODES[index], "hint": PICTURE_ANIME4K_HINTS[index]}), on, unavailable, 2,
		{2: I18n.t(PICTURE_ANIME4K_C_SIZE)} if usable and blocker == "c_size" else {}))
	var heavy := {}
	if usable:
		for tier in mini(tiers.size(), PICTURE_ANIME4K_TIERS.size()):
			if not tiers[tier]: heavy[tier] = I18n.t(PICTURE_ANIME4K_TOO_HEAVY)
	rows.append(_picture_choice("Level", "picture_anime4k_tier", int(_state.get("picture_anime4k_tier", 1)), range(PICTURE_ANIME4K_TIERS.size()).map(
		func(tier): return {"value": tier, "label": PICTURE_ANIME4K_TIERS[tier], "hint": PICTURE_ANIME4K_TIER_HINT}), on, unavailable, 2, heavy))
	return rows

## One option of a choice row greyed, with its reason as the tooltip.
func _grey_choice(button: Dictionary, reason: String) -> void:
	button.enabled = false
	button["hover_disabled"] = true
	quiet(button)
	_tips[button.target] = reason

## The words and icons of a control that waits for something else.
func quiet(button: Dictionary) -> void:
	for child in button.node.get_children():
		if child is Label3D: child.modulate = MUTED
		elif child is MeshInstance3D and child.material_override is StandardMaterial3D: child.material_override.albedo_color = Color(MUTED, 0.6)

## One of the mode's choices as a row for cards.flow: locked with the mode off, and greyed with a
## reason (unavailable) when this video has no use for it. [refused] greys single choices, by index.
func _picture_choice(title: String, key: String, value: int, options: Array, on: bool, unavailable: String, columns: int = 1, refused: Dictionary = {}) -> Array:
	for index in refused: options[index].merge({"disabled": true, "hint": refused[index]}, true)
	return [func(y: float) -> void:
		var first := _buttons.size()
		var usable := on and unavailable.is_empty()
		cards.setting(I18n.t(title), {"key": key, "value": value, "choices": options, "enabled": usable}, y)
		if usable: return
		for button in _buttons.slice(first): _grey_choice(button, I18n.t(PICTURE_LOCKED_HINT) if not on else unavailable)
		if on: cards.named.modulate = MUTED
		else: cards.lock(cards.named), columns]

## A slider that waits for picture quality mode: its value stays on show, without a knob to take.
func _lock_row(target: int, reason: String = PICTURE_LOCKED_HINT) -> void:
	var row: Dictionary = _adjust_rows[target]
	row.button.enabled = false
	row.button["hover_disabled"] = true
	row.knob.visible = false
	row.label.modulate = MUTED
	row.fill.material_override.set_shader_parameter("surface_color", MUTED)
	cards.lock(row.heading, row)
	_tips[target] = I18n.t(reason)
	if row.has("reset"):
		row.reset.enabled = false
		row.reset.node.visible = false

func _grade_locked(key: String) -> bool:
	return key in EYE_BUFFER_GRADES and _state.get("grade_curves_locked", false)

func _grade_lock_reason() -> String:
	if _state.get("picture_quality_available", false): return PICTURE_LOCKED_HINT
	return PICTURE_QUALITY_BLOCKERS.get(str(_state.get("picture_quality_blocker", "")), PICTURE_QUALITY_BLOCKERS.source)

## A row that folds the settings beneath it.
func _group_header(target: int, title: String, expanded: bool, y: float, icon: String = "", preview_keys: Array = [], width: float = 1.02, brief: String = "") -> void:
	_group_headers.append(target)
	if cards.on():
		cards.link(target, I18n.t(title), y, " · ".join(preview_keys.map(func(key: String) -> String: return I18n.t(key))), "next", true, icon)
		return
	var edge := width / 2
	_button(target, "", Vector2(0, y), Vector2(width, 0.06))
	var node: MeshInstance3D = _buttons.back().node
	var caption := _label(I18n.t(title), Vector3(0.01 - edge, 0, 0.004), TEXT_BODY, node)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if not icon.is_empty():
		caption.position.x = 0.073 - edge
		caption.font = ui_bold_font()
		_icon(icon, Vector3(0.032 - edge, 0, 0.004), 0.036, ACCENT if expanded else MUTED, node)
		if expanded: caption.modulate = ACCENT
	if not expanded and not preview_keys.is_empty():
		var options := PackedStringArray()
		for key in preview_keys: options.append(I18n.t(key))
		var right := edge - 0.075
		var available := right - _caption_box(caption, CAPTION_GROW).end.x - 0.025
		var summary := " · ".join(options)
		if not brief.is_empty() and text_width(summary, TEXT_AUX) > available: summary = I18n.t(brief)
		var preview := _label(_fit_title(summary, "", available, TEXT_AUX), Vector3(right, 0, 0.004), TEXT_AUX, node)
		preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		preview.modulate = MUTED
	_icon("chevron_down" if expanded else "next", Vector3(edge - 0.035, 0, 0.004), 0.034, MUTED, node)

## Settings tiles drawn with a choice field keep their value label empty: the field shows the value.
func _choice_tile(target: int) -> bool:
	if target < SETTINGS_TILE or target >= SETTINGS_TILE + OPERATIONS[1].size(): return false
	return not _setting_choices(OPERATIONS[1][target - SETTINGS_TILE]).is_empty()

func _settings_key() -> String:
	return str([_state.get("cast", {}), _state.get("disc_menu_session", false)]) + str([_state.get("source_uri", ""), _state.get("has_video", false),
		_state.get("portrait_requested", false), _state.get("alpha_requested", false), _state.get("flat_passthrough_requested", false), _state.get("portrait_auto", true), _state.get("portrait_enhanced", false),
		_state.get("playback_mode", "single"), _state.get("seek_mode", "speed"), _state.get("hdr_to_sdr", HdrToSdr.ON), _state.get("depth_render", "stretch"), _state.get(DepthEyes.KEY, DepthEyes.DEFAULT), _state.get("depth_edge_steady", DepthEdgeSteady.DEFAULT), _state.get("depth_edge_fade", DepthEdgeFade.DEFAULT), _state.get(DepthMotion.KEY, DepthMotion.DEFAULT), _state.get(DepthFullSize.KEY, DepthFullSize.DEFAULT), DepthFullSize.applies(_state.get("media_format")), _state.get(DepthModel.KEY, DepthModel.OWN), _state.get(DepthBackend.KEY, DepthBackend.GPU), _state.get("depth_text_protection", true), _state.get("stereo", false), _state.get("geometry", 0),
		_state.get("show_status_info", true), _state.get("show_fps", false), _state.get("alpha_keep_background", false), _state.get("viewing_eye", 0), _state.get("swap_eyes", false), _state.get("stereo_focus_mode", 0), _state.get("subtitle_follow_view", false),
		_state.get("spatial_metadata", {}), _state.get("spatial_auto_disparity", true),
		_state.get("auto_vertical_available", false), _state.get("auto_vertical", false),
		_state.get("immersive_adjustment_gauges", true), _state.get("immersive_alignment_hand", "right_hand"), _state.get("grip_stereo_axis", "stereo_size"), _state.get("space_lock", false), _state.get("video_auto_3d", false),
		_state.get("recenter_with_head", false), _state.get("insta360_steady_available", false), _state.get("insta360_steady", true),
		_state.get("screen_edit_locked", false), _state.get("screen_default_locked", false), _state.get("screen_cinema", false), _state.get("screen_scene_locked", false), _state.get("screen_scene_curve", true), _state.get("cinema_lights", "auto"),
		_state.get("grip_rotation", false),
		_state.get("cottage_film_limits", {}), _state.get("cabin_distance_range", Vector3.ZERO), _state.get("screen_scene_free", false), _state.get("screen_scene_picture", true), _state.get("screen_scene_turns", false), _state.get("screen_curve_modes_available", false), _state.get("screen_curve_mode", "horizontal"),
		_state.get("video_aspect_preset", "original"), _state.get("video_aspect_locked", false), _state.get("depth_requested", false), trim_panel.key(),
		_state.get("error", ""), _state.get("error_report", {}), _state.get("usb_takeover_offer", false), _state.get("usb_reconnect_offer", false), _state.get("diagnostic_upload", {}), _alpha_expanded, _alpha_tuning, _depth_expanded,
		_skip_open, _skip_state().get("available", false), _skip_state().get("enabled", false), _skip_state().get("scope", ""), int(_skip_state().get("intro_here", -1)) >= 0, int(_skip_state().get("outro_here", -1)) >= 0,
		_state.get("picture_quality", false), _state.get("picture_quality_available", false), _state.get("picture_quality_supported", false),
		_state.get("picture_quality_blocker", ""), _state.get("picture_upscale", 0), _state.get("picture_upscale_locked", false), _state.get("picture_upscale_blocker", ""), _state.get("picture_denoise", 0), _state.get("picture_upscale_available", true),
		_state.get("picture_interpolation", false), _state.get("picture_interpolation_limit", true), _state.get("picture_interpolation_blocker", ""),
		_state.get("picture_upscale_sizes", {})]) + (MediaInfoPage.page_key(_info_page()) if section == 2 else "")

func _setting_choices(operation: String) -> Dictionary:
	if not _enabled(operation): return {}
	match operation:
		"alpha_keep_background":
			return {"key": "alpha_keep_background", "value": _state.get("alpha_keep_background", false),
				"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}
		"show_status_info":
			return {"key": "show_status_info", "value": _state.get("show_status_info", true),
				"hint": "Show subtitle, narration and loading status in the upper left.",
				"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}
		"show_fps":
			return {"key": "show_fps", "value": _state.get("show_fps", false),
				"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}
		"video_auto_3d":
			return VideoAuto3D.choice(bool(_state.get("video_auto_3d", false)))
		# The same global choice as Settings > Video.
		"hdr_to_sdr":
			return HdrToSdr.choice(str(_state.get("hdr_to_sdr", HdrToSdr.ON)))
		"seek_mode":
			return {"key": "seek_mode", "value": _state.get("seek_mode", "speed"), "choices": [
				{"value": "speed", "label": "Speed", "hint": "Faster jumps, less precise"},
				{"value": "exact", "label": "Precise", "hint": "Accurate jumps, may take longer"}]}
		# The same global choice as Settings > Video; it applies to every video, never to photos.
		"depth_text_protection":
			if not _enabled(operation): return {}
			return {"key": "depth_text_protection", "value": _state.get("depth_text_protection", true), "choices": [
				{"value": false, "label": "Off", "hint": "Protects burned-in subtitles from distortion during 2D-to-3D conversion."},
				{"value": true, "label": "On", "hint": "Protects burned-in subtitles from distortion during 2D-to-3D conversion."}]}
		"depth_edge_steady":
			# With Fill gaps the snapped steps follow picture texture and shred (photo_fill_sheet.py): stretch only.
			if _state.get("depth_render", "stretch") != "stretch": return {}
			return DepthEdgeSteady.choice(bool(_state.get("depth_edge_steady", DepthEdgeSteady.DEFAULT)))
		"depth_edge_fade":
			return DepthEdgeFade.choice(bool(_state.get("depth_edge_fade", DepthEdgeFade.DEFAULT)))
		"depth_eyes":
			return DepthEyes.choice(_state.get(DepthEyes.KEY, DepthEyes.DEFAULT))
		"depth_motion":
			return DepthMotion.choice(_state.get(DepthMotion.KEY, DepthMotion.DEFAULT))
		"depth_full_size":
			if not DepthFullSize.applies(_state.get("media_format")): return {}
			return DepthFullSize.choice(bool(_state.get(DepthFullSize.KEY, DepthFullSize.DEFAULT)))
		"depth_model":
			return DepthModel.choice(str(_state.get(DepthModel.KEY, DepthModel.OWN)))
		"depth_backend":
			return DepthBackend.choice(str(_state.get(DepthBackend.KEY, DepthBackend.GPU)))
		"depth_render":
			return {"key": "depth_render", "value": _state.get("depth_render", "stretch"), "choices": [
				{"value": "fill", "label": "Layered fill", "hint": "Fills the background behind moving edges"},
				{"value": "stretch", "label": "Stretch edges", "hint": "Stretches edges, like spatial photos"}]}
		"audio":
			if not _enabled("audio") or _state.get("audio_options", []).is_empty(): return {}
			return {"key": "audio_track", "value": _state.get("audio_track_id", -1), "choices": _state.get("audio_options", [])}
	return {}

func _ready() -> void:
	super()
	choices.changed.connect(func(key, value):
		if _file_audio_choice(key, value, true): return
		if key in ["trim_x","trim_y"]: return
		if not clone_panel.sample.choose(key, value): setting_requested.emit(key, value))
	choices.previewed.connect(func(key, value):
		if _file_audio_choice(key, value, false): return
		if not trim_panel.preview(key, value): adjustment_requested.emit(key, value))

func _seek_bar(y: float) -> void:
	_button(SEEK, "", Vector2(0, y), Vector2(BAR_SEEK + 0.06, 0.05), _can_seek())
	_buttons.back().base_color = Color(TILE, 0.0) # the track itself is the visible part
	_decoration(Vector2(BAR_SEEK, 0.007), Vector2(0, y), UiTheme.color("track"))
	_progress = _decoration(Vector2(BAR_SEEK, 0.007), Vector2(0, y), ACCENT)
	_thumb = _decoration(Vector2(0.023, 0.023), Vector2(0, y), UiTheme.color("knob"))
	_style_slider_marker(_thumb)
	_skip_marks.clear()
	for index in 2:
		var part := _decoration(Vector2(0.01, 0.007), Vector2(0, y), PANEL.lerp(UiTheme.color("track"), 0.35))
		part.material_override.render_priority = 13
		var tick := _decoration(Vector2(0.0035, 0.021), Vector2(0, y), UiTheme.color("knob"))
		tick.material_override.render_priority = 13
		_skip_marks.append([part, tick])
	_seek_origin = _decoration(Vector2(0.006, 0.021), Vector2(0, y), MUTED)
	_seek_origin.material_override.render_priority = 14
	_progress.material_override.render_priority = 13
	_thumb.material_override.render_priority = 14
	_elapsed = _label("", Vector3(-BAR_SEEK / 2 - 0.035, y, 0.004), 16)
	_elapsed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_duration = _label("", Vector3(BAR_SEEK / 2 + 0.035, y, 0.004), 16)
	_duration.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_refresh_progress()

func _can_seek() -> bool:
	if not _cast_allowed("seek"): return false
	return _state.get("has_video", false) and int(_state.get("duration_ms", 0)) > 0

func _refresh_progress() -> void:
	if not is_instance_valid(_progress): return
	var duration := maxi(0, int(_state.get("duration_ms", 0)))
	var feedback: Dictionary = _state.get("seek_feedback", {})
	var position := clampi(_seek_preview if _seek_preview >= 0 else int(feedback.get("target_ms", _state.get("position_ms", 0))), 0, duration)
	# Playback moves the bar with the elapsed text, a whole second at a time: every status update moved
	# the thumb a fraction of a pixel and repainted the menu layers four times a second.
	if _seek_preview < 0 and feedback.is_empty() and position < duration: position -= position % 1000
	var fraction := float(position) / duration if duration > 0 else 0.0
	# A film whose opening and ending are skipped runs from one tick to the other.
	var begins := _refresh_skip_marks(duration)
	var filled := maxf(0.0, BAR_SEEK * (fraction - begins))
	_progress.visible = filled > 0
	var width := maxf(0.001, filled)
	if not is_equal_approx(_progress.mesh.size.x, width):
		_progress.mesh.size.x = width
		_progress.material_override.set_shader_parameter("surface_size", _progress.mesh.size)
	_progress.position.x = BAR_SEEK * (begins - 0.5) + filled / 2
	_thumb.position.x = BAR_SEEK * (fraction - 0.5)
	_thumb.visible = _can_seek()
	_elapsed.text = _time(position)
	_duration.text = I18n.t("Live") if _state.has("cast") and duration <= 0 else _time(duration) if duration > 0 else "--:--"
	_seek_origin.visible = not feedback.is_empty() and _seek_preview < 0
	if _seek_origin.visible:
		_seek_origin.position.x = -BAR_SEEK / 2 + BAR_SEEK * clampf(float(feedback.origin_ms) / maxf(1.0, duration), 0.0, 1.0)
		_seek_origin.material_override.set_shader_parameter("surface_color", Color(MUTED, float(feedback.alpha)))

## Returns where the film begins, as a share of the line.
func _refresh_skip_marks(duration: int) -> float:
	var skip := _skip_state()
	var shown: bool = skip.get("active", false) and duration > 0
	var ends := [float(skip.get("start_ms", 0)) / duration, float(skip.get("end_ms", duration)) / duration] if shown else [0.0, 1.0]
	for index in _skip_marks.size():
		var length: float = ends[0] if index == 0 else 1.0 - ends[1]
		var part: MeshInstance3D = _skip_marks[index][0]; var tick: MeshInstance3D = _skip_marks[index][1]
		part.visible = length > 0.0; tick.visible = part.visible
		if not part.visible: continue
		var width := maxf(0.001, BAR_SEEK * length)
		if not is_equal_approx(part.mesh.size.x, width):
			part.mesh.size.x = width
			part.material_override.set_shader_parameter("surface_size", part.mesh.size)
		part.position.x = BAR_SEEK * (length * 0.5 - 0.5 if index == 0 else 0.5 - length * 0.5)
		tick.position.x = BAR_SEEK * (ends[index] - 0.5)
	return ends[0]

func _read_video_caption() -> void:
	_video_caption = MediaInfoPage.video_bar_caption(_state)
	_video_sizes = MediaInfoPage.video_bar_caption(_state, false)

## Reuse the chapter line and its smaller position above bookmark endpoints. A pointed chapter
## or a transient message has the line to itself. Never shorten a chapter to fit video details.
func _refresh_status() -> void:
	if not is_instance_valid(_status): return
	var text := _seek_status()
	var transient := not text.is_empty()
	var marked: bool = not _state.get("bookmarks", []).is_empty()
	var size := 14 if marked else TEXT_TITLE
	if not transient:
		text = _chapter_caption()
		if not _video_caption.is_empty() and _pointed_position() < 0:
			var chapter := text
			# Beside a long chapter the name of what enlarged the picture goes before the sizes do.
			for caption in [_video_caption, _video_sizes]:
				var combined: String = caption if chapter.is_empty() else chapter + "     ·     " + caption
				var compact := 14 if marked else TEXT_BODY
				var width := text_width(combined, compact)
				if not marked and width > BAR_SEEK:
					compact = TEXT_AUX
					width = text_width(combined, compact)
				if width > BAR_SEEK: continue
				text = combined
				size = compact
				break
	if _status.font_size != size * TEXT_RASTER_SCALE: set_label_size(_status, size)
	_status.text = text
	_status.visible = not text.is_empty()
	_status.modulate = ACCENT if transient else UiTheme.color("label")
	if transient: _status.modulate.a = 1.0 if _listening_preparing() else float(_state.get("seek_feedback", {}).get("alpha", 1.0))

## Dragging the bar names the chapter under the pointer; otherwise the one being played.
func _chapter_caption() -> String:
	var points: Array = _state.get("timeline_points", [])
	if points.is_empty() or not _state.get("has_video", false): return ""
	var position := _pointed_position()
	if position < 0: position = int(_state.get("position_ms", 0))
	# Fitting measures the text; the chapter changes far less often than the position.
	var title := str(TimelinePoints.at(points, position).get("title", ""))
	if title != _chapter_fit[0]: _chapter_fit = [title, _fit_title(title, "", 0.9, 20)]
	return _chapter_fit[1]

## The bar position under a dragging or resting ray; -1 when no ray is on the bar.
func _pointed_position() -> int:
	if _seek_preview >= 0: return _seek_preview
	return int(_seek_hover.values()[0]) if not _seek_hover.is_empty() else -1

## Only a video with chapters or one played from a media server can have a still to show;
## every other video skips the hover tracking altogether.
func _seek_card_possible() -> bool:
	return not _state.get("timeline_points", []).is_empty() or str(_state.get("source_uri", "")).begins_with("medialib://")

func _track_seek_hover(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	var pointed := -1
	if tracked and visible and _seek_hand.is_empty() and int(_hover.get(hand, NONE)) == SEEK and _can_seek() and _seek_card_possible():
		var point: Variant = _plane_point(origin, direction, SEEK)
		if point != null: pointed = _seek_at(float(point.x)); pointed -= pointed % 1000
	if pointed == int(_seek_hover.get(hand, -1)): return
	if pointed < 0: _seek_hover.erase(hand)
	else: _seek_hover[hand] = pointed
	_refresh_status(); _refresh_seek_card()

## The still for the pointed position where the server prepared them; otherwise the still of the
## chapter under the pointer. With neither there is no card.
func _refresh_seek_card() -> void:
	var position := _pointed_position()
	var texture: Texture2D = null
	if position >= 0 and is_instance_valid(_progress) and _seek_card_possible():
		if not point_pictures.arrived.is_connected(_refresh_seek_card): point_pictures.arrived.connect(_refresh_seek_card)
		var uri := str(_state.get("source_uri", "")); var eye: Dictionary = point_pictures.eye(_state)
		texture = point_pictures.preview(uri, position, eye)
		var picture: Variant = TimelinePoints.at(_state.get("timeline_points", []), position).get("image")
		if texture == null and picture is Dictionary: texture = point_pictures.texture(uri, picture, eye)
	_seek_card.show(self, texture, position, int(_state.get("duration_ms", 0)), _state.get("mirror_axes", Vector2i.ZERO))

func _seek_status() -> String:
	if not _favorite_notice.is_empty(): return I18n.t(_favorite_notice)
	var feedback: Dictionary = _state.get("seek_feedback", {})
	var caption := str(_state.get("loading_caption", ""))
	var points: Array = _state.get("timeline_points", [])
	if feedback.is_empty(): return caption
	var text := "%s → %s   %s" % [SeekFeedback.time(feedback.origin_ms), SeekFeedback.time(feedback.target_ms), SeekFeedback.offset(feedback.delta_ms)]
	var chapter := str(TimelinePoints.at(points, int(feedback.target_ms)).get("title", ""))
	if not chapter.is_empty(): text += "   " + _fit_title(chapter, "", 0.45, 20)
	if feedback.phase == "waiting" or (_listening_preparing() and not caption.is_empty()): text += " · " + (caption if not caption.is_empty() else "…")
	return text

func _time(milliseconds: int) -> String:
	var seconds := maxi(0, milliseconds / 1000)
	return "%d:%02d:%02d" % [seconds / 3600, (seconds / 60) % 60, seconds % 60] if seconds >= 3600 else "%02d:%02d" % [seconds / 60, seconds % 60]

func _activate_hit(hit: Dictionary) -> void:
	if screen_lock_ui.blocked(int(hit.target), str(hit.get("hand", ""))): return
	if space_lock_ui.blocked(int(hit.target), str(hit.get("hand", ""))): return
	if int(hit.target) == SEEK:
		if _can_seek():
			var fraction := clampf((float(hit.point.x) + BAR_SEEK / 2) / BAR_SEEK, 0.0, 1.0)
			seek_requested.emit(roundi(fraction * int(_state.duration_ms)))
	else:
		super._activate_hit(hit)

func _activate(target: int) -> void:
	_consume_sample_control(target)
	if screen_lock_ui.blocked(target): return
	if space_lock_ui.blocked(target): return
	if danmaku_panel.activate(target): return
	if trim_panel.activate(target): return
	if target == VOLUME_CLOSE and _volume_open:
		_volume_open = false
		_volume_hand = ""
		refresh()
		return
	if section == 0 and _subtitle_open and target == SUBTITLE_CACHE_DELETE:
		setting_requested.emit("listening_cache_delete", true); refresh(); return
	if section == 0 and _subtitle_open and target in [SUBTITLE_GENERATE, SUBTITLE_TASK_CANCEL, SUBTITLE_TASKS]:
		setting_requested.emit("listening_generate" if target == SUBTITLE_GENERATE else ("listening_cancel" if target == SUBTITLE_TASK_CANCEL else "subtitle_tasks_open"), _state.get("subtitle_task", {}).get("id", ""))
		refresh(); return
	var cast_action := CastPanel.action(target)
	if not cast_action.is_empty(): cast_requested.emit(cast_action); return
	if target >= DANMAKU_OPEN and target <= DANMAKU_OUTSIDE:
		var state: Dictionary = _state.get("danmaku", {})
		if not state.get("available", false) or target == DANMAKU_TRANSPARENCY: return
		if target == DANMAKU_OPEN:
			var opened := _danmaku_open
			_reset_navigation()
			_danmaku_open = not opened
		elif _danmaku_open:
			if target == DANMAKU_TOGGLE: setting_requested.emit("danmaku_enabled", not state.enabled)
			elif target < DANMAKU_DENSITY: setting_requested.emit("danmaku_mode", target - DANMAKU_MODE)
			elif target < DANMAKU_COVER: setting_requested.emit("danmaku_density", target - DANMAKU_DENSITY)
			elif target == DANMAKU_COVER: setting_requested.emit("danmaku_cover_screen", not state.cover_screen)
			else: setting_requested.emit("danmaku_outside_only", not state.get("outside_only", false))
		refresh()
		return
	if _danmaku_open and choices.action(target): return
	if _danmaku_open and target == SLIDER_RESET_BASE + DANMAKU_TRANSPARENCY:
		_activate_slider_reset(target); return
	_danmaku_open = false
	if target == PICTURE_OPEN:
		if not _state.get("has_video", false) or not _cast_allowed("color_grade"): return
		var was_open := _adjustment == "picture"
		_reset_navigation()
		if not was_open: _open_picture_controls()
		else: refresh()
		return
	if target == PIP:
		if not _state.get("has_video", false) or not _state.get("pip_available", true): return
		var opened := _pip_open
		_reset_navigation(); _pip_open = not opened; refresh(); return
	if target == PIP_ADD:
		var slot := PipControls.next_slot(_state)
		if slot > 0: action_requested.emit("pip_slot_%d" % slot)
		refresh(); return
	if target > PIP_CLOSE and target <= PIP_CLOSE + 3:
		var slot := target - PIP_CLOSE
		if PipControls.active_slots(_state).has(slot): action_requested.emit("pip_slot_%d" % slot)
		refresh(); return
	if target >= PIP_COUNT and target <= PIP_COUNT + 3:
		if target == PIP_COUNT:
			_pip_open = false; action_requested.emit("pip_count_0")
		elif PipControls.active_slots(_state).has(target - PIP_COUNT): action_requested.emit("pip_slot_%d" % (target - PIP_COUNT))
		refresh(); return
	_pip_open = false
	if target in [ALPHA_GROUP, DEPTH_GROUP]:
		_open_settings_tab(target); return
	if target == ALPHA_TUNING:
		choices.reset(); _alpha_tuning = not _alpha_tuning
		refresh(); return
	if target == SKIP_RANGE:
		choices.reset(); _finish_adjustment(); _skip_open = not _skip_open
		refresh(); return
	if target in [SKIP_INTRO_HERE, SKIP_OUTRO_HERE]:
		_finish_adjustment()
		setting_requested.emit(SkipRange.HERE, SkipRange.INTRO if target == SKIP_INTRO_HERE else SkipRange.OUTRO)
		refresh_values(); return
	if target == SPACE_LOCK:
		action_requested.emit("space_lock"); return
	if target == WATCH:
		action_requested.emit("wrist_watch_toggle"); return
	if target == HAND_LOCK:
		action_requested.emit("hand_lock_toggle"); return
	if _adjustment == "bar_transparency" and target in [BAR_DONE, SETTINGS_CLOSE, 400]:
		_finish_adjustment(); _adjustment = ""; adjustment_committed.emit()
		action_requested.emit("bar_appearance_done"); refresh(); return
	if target == CAPTURE:
		if not _state.get("capture", {}).get("available", false): return
		_reset_navigation(); _capture_open = true; _capture_leave_ms = Time.get_ticks_msec(); refresh(); return
	if target in [CAPTURE_PICTURE, CAPTURE_RECORD]:
		action_requested.emit("capture_screenshot" if target == CAPTURE_PICTURE else "capture_record")
		refresh(); return
	if target == MUSIC_OPEN and _state.get("audio_play_during_video", false):
		action_requested.emit("music_open"); return
	if clone_panel.opened:
		if target == 107: clone_panel.close(); return
		if clone_panel.activate(target): return
		if choices.action(target): return
		return
	if _subtitle_open and target in [NARRATION_CLONE_START, NARRATION_VOICES]:
		if not _narration_on() or _state.get("narration_voice_kind", "preset") != "custom" or not _state.get("narration_clone_supported", false): return
		clone_panel.open(target == NARRATION_VOICES); return
	if target == DEPTH_BOOST:
		if not _depth_hand.is_empty() or not _depth_open or not _can_depth() or not _depth_boost_available(): return
		_depth_boost = not _depth_boost
		if not _depth_boost and _state.get("depth_requested", false) and float(_state.get("depth_strength", 0.0)) > DepthStrength.VIDEO_NORMAL:
			depth_strength_requested.emit(DepthStrength.VIDEO_NORMAL)
			depth_strength_committed.emit()
		refresh()
		return
	if target == FAVORITE:
		favorite_requested.emit(); _refresh_action(); return
	if target == ERROR_OPEN and not str(_state.get("error", "")).is_empty():
		show_playback_error()
		return
	if target == SETTINGS_CLOSE and _failure_open:
		_failure_open = false; _error_details_open = false; refresh()
		return
	if target == FAILURE_LOG and _failure_open:
		var entry := _failure_log()
		if entry.has("action"): action_requested.emit(entry.action)
		return
	if target == USB_TAKEOVER and not _usb_action().is_empty():
		_failure_open = false; _error_details_open = false
		action_requested.emit("usb_takeover" if _state.get("usb_takeover_offer", false) else "usb_reconnect"); return
	if target == ERROR_DETAILS and (_failure_open or section == 2) and not str(_state.get("error", "")).is_empty():
		_error_details_open = not _error_details_open
		refresh()
		return
	if _activate_footer(target): return
	if _activate_slider_reset(target): return
	if _activate_depth_off(target): return
	if _state.get("spatial_video", false) and (target in range(MODE_PROJECTION, MODE_EAC + 1) \
		or target in [MODE_STEREO, MODE_STEREO + 1, MODE_STEREO + 3, MODE_STEREO + 4, MODE_STEREO + 5, MODE_STEREO + 6, MODE_FS3D] \
		or target in range(MODE_LENS, MODE_LENS + LENS_FOVS.size()) or target == MODE_PACKED \
		or target in [MODE_CHROMA, MODE_CHROMA_GREEN, MODE_CHROMA_BLUE, MODE_CHROMA_SIMILARITY, MODE_CHROMA_SMOOTHNESS, MODE_CHROMA_DESPILL, MODE_CHROMA_BLACK, MODE_CHROMA_PICK]): return
	if choices.action(target): return
	if target >= EYE_BUFFER_NOTE and target < EYE_BUFFER_NOTE + 1000: return
	bookmarks.reset()
	if _settings_popup() and _settings_open() and (target in [11, SETTINGS_CLOSE, MODE, DiscPanel.BUTTON] or _bar_target(target)):
		trim_panel.cancel()
		# The bar under the popup: its settings button and close fold settings away; other
		# controls fold it away and act, like the subtitle and video mode popups.
		_finish_adjustment()
		choices.reset()
		section = 0
		_failure_open = false
		_error_details_open = false
		_adjustment = ""
		# Redraw as the bar first: choice fields keyed by section start fresh before the action.
		refresh()
		if target in [11, SETTINGS_CLOSE]:
			return
	if target in [11, 12, PLAYBACK_SETTINGS, SCREEN_SETTINGS]:
		# The bar's button returns to the tab it was left on.
		_open_settings_tab(target if target != 11 else _settings_left if _settings_tabs().any(func(tab: Array) -> bool: return tab[0] == _settings_left) else PLAYBACK_SETTINGS)
		return
	if section == 0 and target == DiscPanel.BUTTON:
		_audio_open = false; _subtitle_open = false; _mode_open = false; _volume_open = false; _volume_hand = ""
		_close_depth_slider(); choices.reset()
	if section == 0 and disc_titles.activate(target): return
	if section == 0 and target == 111:
		if not _enabled("audio"): return
		_audio_open = not _audio_open; _audio_source = str(_state.get("source_uri", "")); choices.reset()
		choices.offset = 0; choices.scroll = 0.0
		_subtitle_open = false; _mode_open = false; _volume_open = false; _volume_hand = ""
		_close_depth_slider()
		refresh()
		return
	if section == 0 and _audio_open:
		if target == AUDIO_CLOSE: _audio_open = false; choices.reset(); refresh(); return
		if target in [AUDIO_UP, AUDIO_DOWN]: _scroll_audio(-4 if target == AUDIO_UP else 4); return
		if _audio_ids.has(target): setting_requested.emit("audio_track", _audio_ids[target]); refresh(); return
	if section == 0 and _subtitle_open and target in [NARRATION_RETRY, NARRATION_PREVIEW]:
		if target == NARRATION_PREVIEW: setting_requested.emit("narration_preview", true)
		else: setting_requested.emit("narration_retry", true)
		refresh(); return
	if target == SPEED_RESET and section == 1 and _adjustment.is_empty():
		adjustment_requested.emit("playback_speed", 1.0)
		adjustment_committed.emit()
		refresh_values()
		return
	if section == 1 and _adjustment.is_empty() and target >= PLAYBACK_MODE_BUTTON and target < PLAYBACK_MODE_BUTTON + PLAYBACK_MODES.size():
		var mode: String = PLAYBACK_MODES[target - PLAYBACK_MODE_BUTTON]
		if _enabled("loop") and _cast_allowed(mode):
			setting_requested.emit("playback_mode", mode)
			refresh_values()
		return
	if not _adjustment.is_empty():
		_activate_adjustment(target)
		return
	if section == 1 and target >= SETTINGS_TILE and target < SETTINGS_TILE + OPERATIONS[1].size() and OPERATIONS[1][target - SETTINGS_TILE] in ["color_grade", "stereo_view"]:
		if not _enabled(OPERATIONS[1][target - SETTINGS_TILE]): return
		if OPERATIONS[1][target - SETTINGS_TILE] == "color_grade":
			_open_picture_controls(); return
		_adjustment = "stereo_view"
		refresh()
		return
	if section == 0 and target == 110:
		if not _enabled("subtitles"): return
		_subtitle_open = not _subtitle_open
		_set_subtitle_detail(_default_subtitle_detail() if _subtitle_open else "")
		_subtitle_browsing = false
		_subtitle_offset = 0
		_subtitle_files_open = false; _subtitle_files_offset = 0
		_subtitle_scroll = 0.0
		_mode_open = false
		_volume_open = false
		_volume_hand = ""
		_close_depth_slider()
		if _subtitle_open and _state.get("subtitle_files_available", false): subtitle_files_requested.emit()
		refresh()
		return
	if section == 0 and _subtitle_open:
		if target == SUBTITLE_BROWSE and _state.get("subtitle_browse_available", false):
			subtitle_browse_requested.emit(); return
		if target == SUBTITLE_CLOSE:
			_subtitle_open = false
			choices.reset()
			refresh()
			return
		if target in [SUBTITLE_DUAL, SUBTITLE_PRIMARY, SUBTITLE_SECONDARY]:
			choices.reset(); _subtitle_offset = 0; _subtitle_scroll = 0.0
			_subtitle_browsing = false
			if target == SUBTITLE_DUAL: setting_requested.emit("dual_subtitles", not bool(_state.get("dual_subtitles_enabled", false)))
			else: setting_requested.emit("subtitle_edit_secondary", target == SUBTITLE_SECONDARY)
			refresh(); return
		if target == SUBTITLE_AUTO:
			setting_requested.emit("subtitle_auto_load", not bool(_state.get("subtitle_auto_load", true)))
			refresh()
			return
		if _subtitle_appearance_open and target in _group_headers:
			choices.reset()
			_subtitle_section = SUBTITLE_COMMON if _subtitle_section == target else target
			refresh(); return
		if _subtitle_detail == "search" and search_panel.activate(target): return
		if target in [SUBTITLE_LISTENING, SUBTITLE_NARRATION, SUBTITLE_APPEARANCE, SubtitleSearchPanel.ENTRY]:
			var group: String = {SUBTITLE_LISTENING: "listening", SUBTITLE_NARRATION: "narration", SUBTITLE_APPEARANCE: "appearance", SubtitleSearchPanel.ENTRY: "search"}[target]
			if group == _subtitle_detail_group() or not _subtitle_groups().any(func(item): return item.group == group and item.enabled): return
			_set_subtitle_detail(group)
			refresh(); return
		if target in [SPEECH_OPEN, SPEECH_BACK]:
			if target == SPEECH_BACK and choices.back(): return
			choices.reset()
			_speech_open = target == SPEECH_OPEN
			if not _speech_open: setting_requested.emit("listening_model", "dismiss")
			refresh(); return
		if target == SUBTITLE_FILES:
			if not _has_other_subtitles(): return
			_subtitle_files_open = not _subtitle_files_open
			refresh(); return
		if target == SUBTITLE_FILES_RETRY:
			subtitle_files_requested.emit(); refresh(); return
		if target in [SUBTITLE_FILES_UP, SUBTITLE_FILES_DOWN]:
			_scroll_subtitle_files(-SUBTITLE_ROWS if target == SUBTITLE_FILES_UP else SUBTITLE_ROWS); return
		if _subtitle_file_ids.has(target):
			subtitle_file_requested.emit(str(_subtitle_file_ids[target])); refresh(); return
		if target in [SUBTITLE_UP, SUBTITLE_DOWN]:
			_scroll_subtitles(-SUBTITLE_ROWS if target == SUBTITLE_UP else SUBTITLE_ROWS)
			return
		if _subtitle_ids.has(target):
			_subtitle_browsing = true
			if _subtitle_ids[target] is String: search_panel.send({"action": "select", "uri": _subtitle_ids[target]})
			elif _state.get("subtitle_edit_secondary", false): secondary_subtitle_requested.emit(int(_subtitle_ids[target]))
			else: subtitle_requested.emit(int(_subtitle_ids[target]))
			refresh()
			return
		_subtitle_open = false
		refresh()
	_subtitle_open = false
	if section == 0 and target == 112:
		section = 0
		_toggle_depth_slider()
		return
	_close_depth_slider()
	if target not in [MODE, MODE_PACKED, MODE_REUSE, MODE_RECHECK, MODE_CHROMA, MODE_CHROMA_GREEN, MODE_CHROMA_BLUE, MODE_CHROMA_SIMILARITY, MODE_CHROMA_SMOOTHNESS, MODE_CHROMA_DESPILL, MODE_CHROMA_BLACK, MODE_CHROMA_PICK] \
		and (target < MODE_PROJECTION or target >= MODE_LENS + LENS_FOVS.size()):
		_mode_open = false
	if target != 109:
		_volume_open = false
	if target == CLOSE:
		dismiss()
	elif section == 0 and target == 109:
		_volume_open = not _volume_open
		refresh()
	elif target == MODE:
		_mode_open = not _mode_open
		refresh()
	elif target == MODE_RECHECK:
		if _state.get("mode_match", "") in ["Recheck current video", "No clear match"]:
			action_requested.emit("match_retry")
	elif target == MODE_REUSE:
		if not _supports_reuse_last_mode(): return
		setting_requested.emit("reuse_last_mode", not bool(_state.get("reuse_last_mode", false)))
		refresh()
	elif target == MODE_CHROMA:
		if not _supports_native_passthrough() or not _state.get("chroma_available", false): return
		action_requested.emit("chroma_key")
		refresh()
	elif target == MODE_CHROMA_PICK:
		if not _supports_native_passthrough() or not _state.get("chroma_active", false): return
		action_requested.emit("chroma_pick") # the menus step aside for it
		if visible: refresh()
	elif MODE_CHROMA_COLORS.has(target):
		if not _supports_native_passthrough() or not _state.get("chroma_requested", false): return
		setting_requested.emit("chroma_preset", MODE_CHROMA_COLORS[target])
		refresh()
	elif _lit_modes.has(target):
		action_requested.emit("lock_mode")
		refresh()
	elif target >= MODE_PROJECTION and target <= MODE_EAC:
		action_requested.emit("projection_%d" % (target - MODE_PROJECTION))
		refresh()
	elif target == MODE_STEREO or target == MODE_STEREO + 1:
		action_requested.emit("stereo_sbs" if target == MODE_STEREO + 1 else "stereo_2d")
		refresh()
	elif target == MODE_STEREO + 2:
		action_requested.emit("eyes")
		refresh()
	elif target == MODE_STEREO + 4:
		action_requested.emit("stereo_tb")
		refresh()
	elif target == MODE_STEREO + 5 or target == MODE_STEREO + 6:
		action_requested.emit("stereo_half_sbs" if target == MODE_STEREO + 5 else "stereo_half_tb")
		refresh()
	elif target == MODE_FS3D:
		if _state.get("frame_sequential_offered", false) and not _state.get("frame_sequential_refused", false) \
			and not _state.get("frame_sequential", false):
			action_requested.emit("stereo_fs3d")
		refresh()
	elif target >= MODE_LENS and target < MODE_LENS + LENS_FOVS.size():
		action_requested.emit("fov_%d" % LENS_FOVS[target - MODE_LENS])
		refresh()
	elif target == MODE_PACKED:
		if not _supports_native_passthrough() or not _state.get("packed_mask_available", false) \
			or int(_state.get("geometry", 0)) not in [1, 2]: return
		action_requested.emit("packed_mask")
		refresh()
	elif target == MODE_STEREO + 3:
		if not _state.get("stereo", false):
			action_requested.emit("depth")
		refresh()
	elif target == INFO_REFRESH:
		if _enabled("capabilities"): action_requested.emit("capabilities")
	elif _bar_target(target) or (section != 0 and target >= SETTINGS_TILE and target < SETTINGS_TILE + OPERATIONS[section].size()):
		var operation: String = OPERATIONS[0][target - 100] if _bar_target(target) else OPERATIONS[section][target - SETTINGS_TILE]
		if not _enabled(operation):
			return
		if operation == "recent":
			recent_requested.emit()
		else:
			action_requested.emit(operation)
			if section == 0 and operation == "stop":
				refresh()
			else:
				_refresh_action()

## Only the compact floating row gets extra ray tolerance; meshes stay unchanged.
## Expanded music controls and panel controls keep their own tighter spacing.
## The 0.14 centre pitch leaves a 0.04 dead zone between these 0.10 hit areas.
func _expand_bar_action_hits() -> void:
	for button in _buttons:
		var node: Node3D = button.node
		if node.get_parent() != self or not is_equal_approx(node.position.y, 0.215): continue
		if not button.rect.size.is_equal_approx(Vector2(0.08, 0.08)): continue
		button.rect = Rect2(button.rect.get_center() - Vector2(0.05, 0.05), Vector2(0.10, 0.10))

func _draw_favorite(position: Vector2) -> void:
	if not favorite_provider.is_valid(): return
	var favorite: Dictionary = favorite_provider.call()
	_round(FAVORITE, "lock" if favorite.get("locked", false) else ("star_filled" if favorite.get("selected", false) else "star"), position, 0.08,
		favorite.get("enabled", false), favorite.get("selected", false), I18n.t("Unlock favorites" if favorite.get("locked", false) else ("Remove favorite" if favorite.get("selected", false) else "Add favorite")))

func _capture_key() -> String:
	var value: Dictionary = _state.get("capture", {})
	return str([value.get("available", false), value.get("ready", false), value.get("recording", false), value.get("paused", false), value.get("picture_busy", false), value.get("clip_busy", false), value.get("pip", false), _capture_open])

func _capture_popup_allowed() -> bool:
	return not _pip_open and not _danmaku_open and section == 0 and _adjustment.is_empty() and not _mode_open and not _subtitle_open and not _audio_open and not disc_titles.opened and not _volume_open and not _depth_open and not bookmarks.opened and not _failure_open

func _capture_hover_allowed() -> bool:
	return _capture_popup_allowed()

func _process_capture_hover() -> void:
	if not visible: return
	var value: Dictionary = _state.get("capture", {})
	if not value.get("available", false): _capture_open = false; return
	var now := Time.get_ticks_msec()
	var hovered := _hover.values().any(func(target): return target in [CAPTURE, CAPTURE_PICTURE, CAPTURE_RECORD])
	if hovered:
		_capture_leave_ms = now
		if _capture_hover_ms == 0: _capture_hover_ms = now
	else: _capture_hover_ms = 0
	var opened: bool = _capture_hover_allowed() and (value.get("recording", false) or (hovered and now - _capture_hover_ms >= 150) or (_capture_open and now - _capture_leave_ms < 500))
	if opened != _capture_open:
		_capture_open = opened; refresh()
	if is_instance_valid(_capture_time):
		_capture_time.text = preload("res://scripts/capture_overlay.gd").clock_text(int(value.get("duration_ms", 0))) if value.get("recording", false) else (I18n.t("Saving…") if value.get("clip_busy", false) else "")

func _draw_capture_action() -> void:
	_capture_time = null
	var value: Dictionary = _state.get("capture", {})
	if not value.get("available", false): return
	var recording := bool(value.get("recording", false))
	_round(CAPTURE, "camera_recording" if recording else "camera", Vector2(0.42, 0.215), 0.08, true, recording)
	if recording: _buttons.back().node.get_child(1).material_override.albedo_color = UiTheme.color("record")
	if not _capture_popup_allowed() or not (_capture_open or recording): return
	var panel := _quad(Vector2(0.25, 0.17), Vector3(0.42, 0.36, 0.001), Color(PANEL, 0.98), 10)
	add_child(panel); _decorations.append(panel); _block_rays(panel, Vector2(0.25, 0.17))
	_draw_capture_buttons(value, recording)

func _draw_capture_buttons(value: Dictionary, recording: bool) -> void:
	_glyph(CAPTURE_PICTURE, "camera", Vector2(0.36, 0.33), 0.075, value.get("ready", false) and not value.get("picture_busy", false), I18n.t("Take screenshot"))
	var record_hint := "Record with picture in picture · up to 4K/30 · B to stop" if value.get("pip", false) else "Record source clip · B to stop"
	_glyph(CAPTURE_RECORD, "stop" if recording else "record", Vector2(0.48, 0.33), 0.075, recording or (value.get("ready", false) and not value.get("clip_busy", false)), I18n.t("Stop recording · B" if recording else record_hint))
	_buttons.back().node.get_child(1).material_override.albedo_color = UiTheme.color("record")
	_capture_time = _label(preload("res://scripts/capture_overlay.gd").clock_text(int(value.get("duration_ms", 0))) if recording else "", Vector3(0.42, 0.41, 0.008), 16)

func show_favorite_feedback(message: String) -> void:
	_favorite_notice = message; _favorite_notice_until = Time.get_ticks_msec() + 2500
	_refresh_status()

func _update_highlights() -> void:
	super._update_highlights()
	if _depth_busy:
		_depth_busy.visible = _depth_preparing()
	if is_instance_valid(_matte_busy):
		_matte_busy.visible = _matte_preparing()
	if _narration_busy: _narration_busy.visible = _narration_preparing() or _listening_preparing()
	_update_subtitle_status()
	for button in _buttons:
		if button.target == 110:
			var active: bool = button.enabled and (int(_state.get("subtitle_track", 0)) != 0 or _state.get("listening_enabled", false))
			_state_ink(button, (WARNING if str(_state.get("narration_status", "")) in ["model_missing", "model_error", "timeline_error", "speech_error", "line_missing"] else ACCENT) if _narration_on() or active else (button.foreground if button.enabled else MUTED))
		if button.target == _depth_icon_target() and button.enabled:
			var active: bool = _state.get("depth_requested", false) or _state.get("native_stereo", false)
			_state_ink(button, ACCENT if active else button.foreground)
		if button.target == 111:
			_state_ink(button, ACCENT if _audio_open else (button.foreground if button.enabled else MUTED))
		if button.has("on_mark"):
			var ink: Color = button.foreground if button.base_color == ACCENT else ACCENT
			_state_ink(button, ink)
			button.on_mark.material_override.albedo_color = _ink_over(button, ink)

## Marks a function that is on: the icon takes the accent, with a dot beneath it. The face is left to
## the ray, so a button that is on never looks like the one being pointed at.
func _mark_active(button: Dictionary) -> void:
	if not button.enabled or button.has("on_mark"): return
	var icon: MeshInstance3D = button.node.get_child(1)
	button["on_mark"] = _icon("record", icon.position - Vector3(0, icon.mesh.size.y * 0.5 + 0.0075, 0), 0.014, ACCENT, button.node)
	button.on_mark.set_meta("own_ink", true)

func _state_ink(button: Dictionary, ink: Color) -> void:
	var icon: MeshInstance3D = button.node.get_child(1)
	icon.set_meta("own_ink", true)
	icon.material_override.albedo_color = _ink_over(button, ink)

## A caption set to [size], scaled down just enough to keep the usual padding when a translation
## runs longer than its button (Japanese "Reset page"); see _fit_label for how far.
func _fit_caption(button: Dictionary, size: int) -> void:
	var caption: Label3D = button.node.get_child(0)
	set_label_size(caption, size)
	var whole := caption.text
	if _fit_label(caption, button.rect.size.x - 0.025): button["whole_caption"] = whole

func _surface_color(button: Dictionary, color: Color) -> Color:
	if button.has("card_row") and not button.enabled: return button.base_color
	var hovered: bool = highlighted_targets().has(button.target)
	# A current choice that cannot be pressed keeps its selected colour: neither dimmed nor hovered.
	if button.get("fixed_current", false): return button.base_color
	if button.target == 110 and not hovered and button.enabled and (int(_state.get("subtitle_track", 0)) != 0 or _state.get("listening_enabled", false)):
		return SELECTED
	if button.target == 10 + section and not hovered: return UiTheme.color("selected")
	if button.target == 104 and button.enabled and not hovered and _state.get("alpha_requested", false): return UiTheme.color("selected")
	if button.target == _depth_icon_target() and button.enabled:
		var active: bool = _state.get("depth_requested", false) or _state.get("native_stereo", false)
		if hovered: return color if active else _hover_fill(button, UiTheme.color("muted_hover"))
		return SELECTED if active else button.base_color
	if button.target == DEPTH_OFF and button.enabled: return _hover_fill(button, UiTheme.color("danger_hover")) if hovered else button.base_color
	if button.target == 111 and button.enabled and not hovered and _audio_open: return SELECTED
	return color

func _narration_on() -> bool:
	return NarrationSettings.FEATURE_ENABLED and _state.get("narration_enabled", false)

func _narration_preparing() -> bool:
	return _narration_on() and str(_state.get("narration_status", "off")) in ["loading", "verifying", "model_loading", "preparing", "preview_buffering", "subtitle_loading"]

func _listening_preparing() -> bool:
	return _state.get("listening_enabled", false) and str(_state.get("listening_state", "off")) in ["preparing", "catching_up"]

func _listening_status_text() -> String:
	if _state.has("listening_status_caption"): return str(_state.listening_status_caption)
	var caption := str(_state.get("listening_caption", ""))
	return caption if not caption.is_empty() else I18n.t(Listening.status_label(str(_state.get("listening_state", "off"))))

func _depth_preparing() -> bool:
	return _enabled("depth") and _state.get("depth_requested", false) 		and not _state.get("depth_enabled", false) and str(_state.get("depth_error", "")).is_empty()

## A video's portrait_requested only says a flat picture is being cut out; alpha_enabled says it shows.
func _matte_preparing() -> bool:
	return _state.get("alpha_requested", false) and not _state.get("alpha_enabled", false) and str(_state.get("error", "")).is_empty()

## Rotating arc over a round icon; animated by the shader clock, so it costs no per-frame script.
func _busy_ring(parent: Node3D, diameter: float) -> MeshInstance3D:
	return preload("res://scripts/ui_busy_ring.gd").create(parent,diameter,ACCENT)

func _enabled(operation: String) -> bool:
	if operation in SWITCH_SETTINGS: return true
	if not _cast_allowed(operation): return false
	var has_video: bool = _state.get("has_video", false)
	match operation:
		"play", "loop", "stop": return has_video
		"previous_video", "next_video": return has_video and _state.get("has_" + operation, false)
		# The video's own mask replaces live passthrough matting: one passthrough control at a time.
		"alpha": return has_video and not _state.get("packed_mask", false) and not _state.get("oversized", false) and (_state.get("spatial_video", false) or int(_state.get("geometry", 0)) in [0, 1, 2, 3])
		"eyes", "stereo_view": return has_video and _state.get("stereo", false)
		"volume_down", "volume_up": return has_video and _state.get("audio_available", false) and _state.get("volume_writable", true)
		"mute": return has_video and _state.get("audio_available", false)
		"audio", "color_grade": return has_video
		"clone_voice": return has_video and _state.get("clone_voice", false)
		"depth": return has_video and not _state.get("oversized", false) and not _state.get("spatial_video", false) and int(_state.get("geometry", 0)) == 0 and not _state.get("stereo", false)
		"depth_strength": return _can_depth()
		"depth_render": return has_video
		"depth_edge_steady": return has_video and _state.get("depth_render", "stretch") == "stretch"
		"depth_edge_fade", "depth_eyes": return has_video
		"depth_motion": return has_video
		"depth_full_size": return has_video and DepthFullSize.applies(_state.get("media_format"))
		"depth_model", "depth_backend": return has_video
		"depth_text_protection": return false
		"subtitles": return has_video
		"capabilities": return _state.get("capabilities_available", false)
		"screen_curve", "screen_distance": return has_video and int(_state.get("geometry", 0)) == 0
		"subtitle_distance": return _immersive_subtitles()
	return true

func _pausable() -> bool:
	return _state.get("playing", false) and _state.get("playback_state", "") != "ended"

## Standing still, the button points the way the film goes on.
func _play_icon() -> String:
	return "pause" if _pausable() else ("play_back" if _state.get("reversing", false) else "play")

func _play_tip() -> String:
	return I18n.t("Pause" if _pausable() else ("Reverse playback" if _state.get("reversing", false) else "Play"))

func _caption(operation: String) -> String:
	return I18n.t(_caption_text(operation))

## English caption; [_caption] shows it in the current language.
func _caption_text(operation: String) -> String:
	match operation:
		"open_file": return "Open"
		"recent": return "Library"
		"play": return "Pause" if _pausable() else "Play"
		# Live AI matting, unlike the video's own mask in the mode panel.
		"alpha": return "AI portrait passthrough"
		"previous_video": return "Previous video"
		"next_video": return "Next video"
		"seek_mode": return "Precise" if _state.get("seek_mode", "speed") == "exact" else "Speed"
		"depth_text_protection": return "On" if _state.get("depth_text_protection", true) else "Off"
		"video_auto_3d": return "On" if _state.get("video_auto_3d", false) else "Off"
		"depth_edge_steady": return "On" if _state.get("depth_edge_steady", DepthEdgeSteady.DEFAULT) else "Off"
		"depth_edge_fade": return "On" if _state.get("depth_edge_fade", DepthEdgeFade.DEFAULT) else "Off"
		"depth_eyes": return DepthEyes.caption(_state.get(DepthEyes.KEY, DepthEyes.DEFAULT))
		"depth_motion": return DepthMotion.caption(_state.get(DepthMotion.KEY, DepthMotion.DEFAULT))
		"depth_full_size": return "On" if _state.get(DepthFullSize.KEY, DepthFullSize.DEFAULT) else "Off"
		"depth_model": return DepthModel.caption(str(_state.get(DepthModel.KEY, DepthModel.OWN)))
		"depth_backend": return DepthBackend.caption(str(_state.get(DepthBackend.KEY, DepthBackend.GPU)))
		"hdr_to_sdr": return "Off" if _state.get("hdr_to_sdr", HdrToSdr.ON) == HdrToSdr.OFF else "On"
		"depth_render": return "Layered fill" if _state.get("depth_render", "stretch") == "fill" else "Stretch edges"
		"stop": return "Close video"
		"stereo":
			if _state.get("frame_sequential", false): return "FS3D"
			return ("TB" if _state.get("top_bottom", false) else "SBS") if _state.get("stereo", false) else "2D"
		"stereo_view": return StereoView.MODES[clampi(int(_state.get("viewing_eye", 0)), 0, 2)]
		"eyes":
			if _state.get("top_bottom", false): return "B / T" if _state.get("swap_eyes", false) else "T / B"
			return "R / L" if _state.get("swap_eyes", false) else "L / R"
		"projection": return str(_state.get("projection", "Flat"))
		"quality": return str(_state.get("profile", "320x320"))
		"recenter": return "Recenter"
		"volume_down": return "-10%"
		"volume_up": return "+10%"
		"mute": return "Unmute" if _state.get("muted", false) else "Mute"
		"audio": return str(_state.get("audio_track", "Auto"))
		"clone_voice": return "Dubbing"
		"depth_strength": return _depth_caption()
		"subtitles": return "Subtitles"
		"capabilities": return "Refresh device info"
		"subtitle_distance": return "%.1f m · %+.0f°" % [float(_state.get("subtitle_distance", 5.0)), float(_state.get("subtitle_position", SubtitleDepth.DEFAULT_POSITION))]
		"screen_distance": return "%.1f m" % float(_state.get("screen_distance", Surface.SCREEN_DISTANCE))
		"color_grade": return str(_state.get("color_grade", {}).get("preset", "Original"))
		"screen_curve": return _curve_caption(float(_state.get("screen_curve", 0.0)))
	return operation

func _status_text() -> String:
	if not str(_state.get("error", "")).is_empty():
		return I18n.t("Playback failed")
	if not str(_state.get("loading_caption", "")).is_empty(): return str(_state.loading_caption)
	if not _state.get("has_video", false): return I18n.t("No video selected")
	if section == 1:
		if _state.get("depth_text_protection", true) and not str(_state.get("text_protection_error", "")).is_empty(): return I18n.t("3D text protection unavailable")
		if not str(_state.get("portrait_depth_status", "")).is_empty(): return str(_state.portrait_depth_status)
		return _playback_summary()
	# A model's first use on this install compiles it first, a much longer wait than later starts.
	var first_use: bool = _state.get("model_cold", false)
	if _state.get("alpha_requested", false): return I18n.t("Alpha on" if _state.get("alpha_enabled", false) else ("First use: preparing the model" if first_use else "Preparing Alpha"))
	if _state.get("depth_requested", false):
		if not str(_state.get("depth_error", "")).is_empty(): return I18n.t("3D unavailable")
		return I18n.t("3D on" if _state.get("depth_enabled", false) else ("First use: preparing the model" if first_use else "Preparing 3D"))
	return I18n.t(str(_state.get("playback_state", "Ready")).capitalize())

func _playback_summary() -> String:
	return "%d%% · %s · %s %s" % [int(_state.get("volume", 100)), I18n.t("Muted" if _state.get("muted", false) else "Sound on"),
		I18n.t("Subtitles"), _subtitle_name()]

func _subtitle_name() -> String:
	if _state.get("listening_enabled", false): return I18n.t("Live captions")
	return I18n.t("Off") if int(_state.get("subtitle_track", 0)) == 0 else I18n.t("On")

## The failure page's summary: the file's name, then what went wrong. The info page itself is
## media_info_page.gd.
func _info_text() -> String:
	return _fit_title(str(_state.get("title", "")), "") + "\n\n" + str(_state.get("error", ""))

func _finish_adjustment() -> void:
	if _adjust_hand.is_empty(): return
	_adjust_hand = ""
	_adjust_target = -1
	_restore_after_adjustment()
	adjustment_committed.emit()

## A held picture slider clears the menu off the picture and keeps its own row: the change shows
## on the whole picture while the hand is still on the knob. A tap is over before the menu leaves.
const ADJUST_CLEAR_MS := 250
## Only sliders whose every step shows on the picture itself: its colours and sharpness, its depth
## and stereo alignment, its matte and its shape. Placing the screen, playback pace and the menu's
## own look keep the menu.
const ADJUST_CLEAR_KEYS := ["picture_sharpness", "alpha_feather", "alpha_shrink", "stereo_horizontal", "stereo_vertical", "stereo_size", "stereo_focus",
	"screen_curve", "video_aspect_factor", "edge_feather_strength",
	"chroma_similarity", "chroma_smoothness", "chroma_despill"]
## The menu comes back when the held hand's ray has not been routed here for this long.
const ADJUST_CLEAR_LOST_MS := 400
var _adjust_pressed_ms := 0
var _adjust_seen_ms := 0
## Another hand pressed during the hold: the menu stays for the rest of it.
var _adjust_keep_menu := false
var _adjust_cleared: Array[int] = []
## Everything the held slider clears, gathered once per redraw.
var _adjust_clearing: Array[Node3D] = []
var _adjust_cleared_generation := -1
## The strength rail's own nodes (_draw_depth): a held rail keeps them.
var _depth_rail_nodes: Array[Node3D] = []

## Picture choices held the same way: the option under the trigger applies once the hold is long
## enough, and the menu clears down to its row until the release. A tap stays a plain choice.
const HOLD_CHOICE_KEYS := ["picture_upscale", "picture_denoise", "picture_interpolation", "picture_interpolation_limit", "picture_anime4k_mode", "picture_anime4k_tier",
	"picture_mono_style", "picture_mono_grain",
	# Subtitle options that change how the captions look or sit on the picture.
	"subtitle_follow_view", "subtitle_direction", "subtitle_style", "subtitle_pgs_tint", "subtitle_line", "subtitle_below_screen", "subtitle_eye", "subtitle_backdrop",
	"depth_edge_steady", "depth_edge_fade", "depth_eyes"]
## Subtitle sliders that move or restyle the captions on the picture clear the menu the same way.
const HOLD_SUBTITLE_KEYS := ["subtitle_horizontal_position", "subtitle_vertical_position", "subtitle_position", "subtitle_distance",
	"subtitle_flat_position", "subtitle_size", "subtitle_transparency", "subtitle_pop_out"]
const GRADE_PRESET_BASE := 410
## {hand, key, target, applied}: key is a HOLD_CHOICE_KEYS field or "grade_preset".
var _choice_hold: Dictionary = {}

func _clears_menu(key: String) -> bool:
	return Grade.DEFAULTS.has(key) or key in [DepthPosition.KEY, DepthForeground.KEY] or key in ADJUST_CLEAR_KEYS or key in Surface.ImmersiveAdjustments.KEYS

func _clearing_slider(item: Dictionary) -> bool:
	return (item.get("kind", "") == "slider" and item.key in HOLD_SUBTITLE_KEYS) \
		or (item.get("kind", "") == "range_slider" and item.key in ["trim_x","trim_y"])

func _grade_preset_target(target: int) -> bool:
	return target >= GRADE_PRESET_BASE and target < GRADE_PRESET_BASE + Grade.PRESETS.size()

## Starts a held choice after its press: the press time and ray share the slider hold's clocks.
func _begin_choice_hold(hand: String, key: String, target: int, applied: bool) -> void:
	_choice_hold = {"hand": hand, "key": key, "target": target, "applied": applied}
	_adjust_pressed_ms = Time.get_ticks_msec()
	_adjust_seen_ms = _adjust_pressed_ms
	_adjust_keep_menu = false

## A held field option applies when the hold is long enough; a release first leaves it to the tap.
func _apply_held_choice() -> void:
	if _choice_hold.is_empty() or _choice_hold.applied: return
	var capture: Dictionary = choices.capture
	if capture.get("hand", "") != _choice_hold.hand or int(capture.get("target", -1)) != int(_choice_hold.target) or capture.get("moved", false) \
		or not press_held.is_valid() or not press_held.call(_choice_hold.hand):
		_choice_hold.clear(); return
	if Time.get_ticks_msec() - _adjust_pressed_ms < ADJUST_CLEAR_MS: return
	_choice_hold.applied = true
	choices.action(int(_choice_hold.target))

## What a hold keeps on show, with its hand; empty while nothing held clears the menu.
func _menu_hold() -> Dictionary:
	if not _depth_hand.is_empty():
		var rail := _depth_rail_nodes.filter(func(node): return is_instance_valid(node))
		return {"hand": _depth_hand, "keep": rail} if _depth_open and not rail.is_empty() else {}
	if not _adjust_hand.is_empty():
		var row: Dictionary = _adjust_rows.get(_adjust_target, {})
		if row.is_empty() or not _clears_menu(str(row.key)) or not is_instance_valid(row.button.node): return {}
		return {"hand": _adjust_hand, "keep": [row.button.node, row.heading, row.label, row.track, row.fill, row.knob]}
	var slider: Dictionary = choices.capture.get("item", {})
	if _clearing_slider(slider):
		# Its rail, fill, knob and value ride on the slider's own button, found again after a redraw.
		for button in _buttons:
			var item: Dictionary = choices.targets.get(int(button.target), {})
			if item.get("kind", "") == slider.kind and item.get("key", "") == slider.key: return {"hand": str(choices.capture.hand), "keep": [button.node]}
		return {}
	if not _choice_hold.get("applied", false): return {}
	var keep: Array = []
	for button in _buttons:
		var target := int(button.target)
		var item: Dictionary = choices.targets.get(target, {})
		if (_choice_hold.key == "grade_preset" and _grade_preset_target(target)) or (item.get("kind", "") in ["choose", "open"] and item.get("key", "") == _choice_hold.key): # its options, or the field its list closed into
			keep.append(button.node)
	return {"hand": _choice_hold.hand, "keep": keep} if not keep.is_empty() else {}

## The one place that decides: the menu is cleared only while every condition holds this frame,
## and comes back the frame one fails. Runs every frame, on each ray update and before a redraw,
## so no path that ends or loses a drag has to remember to restore it.
func _sync_adjust_clear() -> void:
	var hold := _menu_hold()
	var now := Time.get_ticks_msec()
	if not is_visible_in_tree() or _adjust_keep_menu or hold.is_empty() \
		or now - _adjust_pressed_ms < ADJUST_CLEAR_MS or now - _adjust_seen_ms > ADJUST_CLEAR_LOST_MS \
		or not press_held.is_valid() or not press_held.call(hold.hand):
		_restore_after_adjustment()
		return
	# A redraw under the held slider brings new nodes: they leave as well.
	if _adjust_cleared_generation != _buttons_generation:
		_adjust_cleared_generation = _buttons_generation
		# Only what a redraw builds, plus the panel and its footer: their visibility is nobody's state.
		# Parts with a life of their own (the attached library, pointers, tooltips) are left alone.
		var owned := {_backdrop: true, device_status: true}
		for button in _buttons: owned[button.node] = true
		for node in _labels + _decorations: owned[node] = true
		for node in hold.keep: owned.erase(node)
		_adjust_clearing.clear()
		_collect_owned(self, owned)
	# Value refreshes show fills, resets, the seek thumb and the like again: they leave each frame.
	var changed := false
	for node in _adjust_clearing:
		if not is_instance_valid(node) or not node.visible: continue
		node.visible = false
		var id := node.get_instance_id()
		if not _adjust_cleared.has(id): _adjust_cleared.append(id)
		changed = true
	if changed: composition_layout_changed.emit()

func _collect_owned(parent: Node, owned: Dictionary) -> void:
	for child in parent.get_children():
		if child is Node3D and _popup_surfaces.has(child): _collect_owned(child, owned)
		elif owned.has(child): _adjust_clearing.append(child)

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED: _sync_adjust_clear()

func _restore_after_adjustment() -> void:
	_adjust_cleared_generation = -1
	_adjust_clearing.clear()
	if _adjust_cleared.is_empty(): return
	for id in _adjust_cleared:
		var node := instance_from_id(id) as Node3D
		if node: node.visible = true
	_adjust_cleared.clear()
	# A part a refresh hid while it was cleared came back with the rest: the next pass settles it.
	_refresh_ms = 0
	composition_layout_changed.emit()

## The settings gear opens the Playback tab.
func _draw_settings_tabs(y: float) -> void:
	_tab_strip(_settings_tabs().map(func(tab: Array) -> Array: return [tab[0], tab[1], tab[0] == _settings_tab(), true]), -0.51, 0.425, y)
	for button in _buttons:
		if button.target not in [DEPTH_GROUP, ALPHA_GROUP]: continue
		var running: bool = _state.get("depth_requested", false) if button.target == DEPTH_GROUP else _alpha_running()
		_tab_dot(button, running)
		_tips[button.target] = I18n.t("2D to 3D" if button.target == DEPTH_GROUP else "AI passthrough") + " · " + I18n.t("On" if running else "Off")
	_glyph(SETTINGS_CLOSE, "close", Vector2(0.47, y), 0.055, true, I18n.t("Close"))

func _alpha_running() -> bool:
	return _state.get("alpha_requested", false) or _state.get("portrait_requested", false)

## Opens a page of rows under the tabs; returns the height of its first line.
func _settings_page() -> float:
	var top := _settings_frame()
	_draw_settings_tabs(top - 0.055)
	cards.open(-0.51, 0.51, SETTINGS_ROW)
	return top - SETTINGS_HEAD - SETTINGS_ROW * 0.5

func _finish_settings_page() -> void:
	cards.close()
	_refresh_adjustments()
	# Choice lists share this settings surface; keep them on it.
	choices.bounds = Vector2(POPUP_BOTTOM + 0.015, POPUP_BOTTOM + SETTINGS_HEIGHT - 0.01)
	choices.finish()

func _slider_tick(target: int, value: float, label: String, y: float) -> void:
	var row: Dictionary = _adjust_rows[target]
	var fraction := VideoAspect.slider_fraction(value) if row.key == "video_aspect_factor" else inverse_lerp(row.span.x, row.span.y, value)
	var x: float = row.left + fraction * row.width
	var tick := _decoration(Vector2(0.003, 0.02), Vector2(x, y), UiTheme.color("knob"))
	_style_slider_marker(tick)
	if cards.on():
		# The value is on the row; only words name what an end of the track means.
		if not label.lstrip("+-−").left(1).is_valid_int(): _label(label, Vector3(x, y + 0.023, 0.004), 14).modulate = MUTED
		return
	_label(label, Vector3(x, y + 0.03, 0.004), 11)

func _draw_screen_settings() -> void:
	_settings_drawn = _settings_key()
	if trim_panel.editing():
		trim_panel.draw()
		return
	if not _state.get("has_video", false):
		_draw_screen_rotation(_settings_page(), false)
		_finish_settings_page()
		return
	var immersive := int(_state.get("geometry", 0)) != 0
	_draw_screen_page(_immersive_screen_groups() if immersive else _flat_screen_groups(), immersive)

## Placement is on the first page, every other group opens a page of its own.
func _draw_screen_page(groups: Dictionary, immersive: bool) -> void:
	var main: int = VR_VIEW_GROUP if immersive else SCREEN_PLACEMENT_GROUP
	if _expanded_screen_group != main and groups.has(_expanded_screen_group):
		var group: Dictionary = groups[_expanded_screen_group]
		var page_top := _settings_frame() # as high as the tabs it came from: the way back stays put
		_settings_heading(group.title, page_top, _expanded_screen_group)
		if not immersive: screen_lock_ui.header(Vector2(cards.right - 0.114, page_top - 0.055))
		cards.open(-0.51, 0.51, SCREEN_ROW)
		group.draw.call(page_top - SETTINGS_HEAD - SCREEN_ROW * 0.5)
		_finish_settings_page()
		return
	var rows := []
	if not immersive: rows.append([screen_lock_ui.row, 2])
	if groups.has(main): rows.append_array(groups[main].rows)
	# The pages behind this one stay at the panel's foot, however many rows the screen has.
	var foot := POPUP_BOTTOM + 0.024 + SETTINGS_ROW * 0.5
	var first := _settings_page() + SETTINGS_ROW * 0.5
	cards.pitch = cards.fit_pitch(rows, first - foot - SETTINGS_ROW * 0.5 - cards.GAP, SETTINGS_ROW)
	cards.flow(rows, first - cards.pitch * 0.5)
	cards.pitch = SETTINGS_ROW
	cards.close()
	var links := []
	for target: int in groups:
		if target == main: continue
		var group: Dictionary = groups[target]
		links.append([func(at: float) -> void: _group_header(target, group.title, false, at, group.icon, _screen_group_value(target)), 3])
	if immersive: links.append([_draw_immersive_reset, 3])
	cards.flow(links, foot)
	_finish_settings_page()

## What a closed group says about itself: the state of the one setting it is about, or nothing.
func _screen_group_value(target: int) -> Array:
	match target:
		VR_RECENTER_GROUP: return ["Recenter to head pose" if _state.get("recenter_with_head", false) else "Level recenter"]
		SCREEN_RECENTER_GROUP: return ["Saved settings" if _state.get("screen_default_locked", false) else "Latest settings"]
	return []

func _flat_screen_groups() -> Dictionary:
	var groups := {}
	var limits: Dictionary = _state.get("cottage_film_limits", {})
	var fixed := limits.is_empty() and CinemaFeature.enabled() and bool(_state.get("screen_scene_locked", false))
	var cabin: Vector3 = _state.get("cabin_distance_range", Vector3.ZERO)
	var free_screen := limits.is_empty() and not fixed
	var upright := free_screen and bool(_state.get("screen_cinema", false))
	if free_screen:
		groups[SCREEN_PLACEMENT_GROUP] = {"rows": _placement_rows(upright)}
	elif fixed and _state.get("screen_scene_free", false):
		var distances: Vector2 = _state.free_screen_range
		var sizes: Vector2 = _state.free_screen_size
		groups[SCREEN_PLACEMENT_GROUP] = {"rows": _bounded_rows({"near":distances.x,"far":distances.y,"minimum":sizes.x,"maximum":sizes.y})}
	elif fixed:
		# In a cinema only the picture inside the wall scales. The beach resizes the wall itself.
		var rows := []
		if _state.get("screen_scene_picture", true):
			rows.append([func(y: float) -> void: _adjustment_row(CINEMA_PICTURE_SIZE, "cinema_picture_size", "Picture size", Vector3(40, 100, 5), y), 1])
		if cabin != Vector3.ZERO:
			rows.append([func(y: float) -> void: _adjustment_row(450, "cabin_screen_distance", "Screen distance", cabin, y), 1])
		if not rows.is_empty(): groups[SCREEN_PLACEMENT_GROUP] = {"rows": rows}
	else:
		groups[SCREEN_PLACEMENT_GROUP] = {"rows": _bounded_rows(limits)}

	var curve := free_screen or bool(_state.get("screen_scene_curve", true))
	var modes := free_screen and not upright and bool(_state.get("screen_curve_modes_available", false))
	var ratio := "Per-eye ratio" if _state.get("stereo", false) or _state.get("depth_requested", false) else "Video ratio"
	groups[SCREEN_SHAPE_GROUP] = {"title": "Ratio & curve" if curve else ratio, "icon": "aspect",
		"height": (2 + int(curve) + int(modes) + int(not trim_panel.state().is_empty())) * SCREEN_ROW, "draw": _draw_screen_shape.bind(curve, modes)}

	var turns := bool(_state.get("screen_scene_turns", false))
	var rotate := (not fixed or cabin != Vector3.ZERO or turns) and _cast_allowed("screen_rotation")
	var wrist: bool = rotate and (not fixed or turns) and not upright and (not free_screen or not _state.get("portrait_requested", false))
	var mirror := not bool(_state.get("disc_menu_session", false))
	if rotate or mirror:
		groups[SCREEN_ROTATION_GROUP] = {"title": "Rotation & flip" if rotate and mirror else "Rotation" if rotate else "Flip picture",
			"icon": "photo_rotate" if rotate else "mirror_horizontal",
			"height": (2 * int(rotate) + int(wrist) + int(mirror)) * SCREEN_ROW, "draw": _draw_screen_orientation.bind(rotate, wrist, mirror)}
	if free_screen:
		groups[SCREEN_RECENTER_GROUP] = {"title": "Recenter settings", "icon": "recenter",
			"height": 2 * SCREEN_ROW, "draw": _draw_screen_recenter}
	return groups

func _bounded_rows(limits: Dictionary) -> Array:
	return [[func(y: float) -> void: _adjustment_row(450, "screen_distance", "Screen distance", Vector3(limits.near, limits.far, 0.1), y), 1],
		[func(y: float) -> void: _adjustment_row(451, "screen_scale", "Screen size", Vector3(limits.minimum, maxf(limits.minimum + 0.01, limits.maximum), 5), y), 1]]

func _placement_rows(upright: bool) -> Array:
	const UPRIGHT_TIP := "Keeps the screen perpendicular to the floor. Its bottom edge stays in place when you resize it. Push or pull to adjust its distance."
	var rows := [[func(y: float) -> void: _on_off_row(SCREEN_CINEMA, SCREEN_CINEMA_OFF, "Upright screen", upright, y, UPRIGHT_TIP), 2]]
	if upright: rows.append_array([[_draw_screen_presets, 1, 0.092], [_draw_eye_level, 2]])
	if _state.get("spatial_video", false) and _state.get("spatial_metadata", {}).has("horizontal_fov_degrees"):
		rows.append([func(y: float) -> void: cards.link(SPATIAL_FOV, I18n.t("Match spatial video capture FOV"), y, "", "", bool(_state.get("spatial_fov_available", false))), 2])
	rows.append([func(y: float) -> void: _adjustment_row(450, "screen_distance", "Screen distance", Vector3(Surface.DISTANCE_LIMITS.x, Surface.DISTANCE_LIMITS.y, 0.1), y), 1])
	rows.append([_draw_screen_push, 2])
	rows.append([func(y: float) -> void:
		_adjustment_row(451, "screen_scale", "Screen size", Vector3(Surface.SCALE_LIMITS.x * 100, float(_state.get("screen_scale_limit", Surface.SCALE_LIMITS.y)) * 100, 5), y)
		# The measured size reads as the second line of the row's name.
		_measurement_drop = minf(0.018, cards.pitch * 0.22) # closer together where the rows are low
		_screen_measurement = _label("", Vector3(cards.left + cards.PAD, y - _measurement_drop, 0.004), TEXT_AUX)
		_screen_measurement.modulate = MUTED
		_screen_measurement.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT, 1])
	return rows

func _draw_screen_presets(y: float) -> void:
	cards.plate(y)
	for index in ScreenPresets.ITEMS.size():
		var preset: Dictionary = ScreenPresets.ITEMS[index]
		_button(SCREEN_PRESET + index, I18n.t(preset.title) + "\n" + preset.detail, Vector2(-0.3675 + index * 0.245, y), Vector2(0.233, 0.060))
		set_label_size(_buttons.back().node.get_child(0), 14)
		_buttons.back()["fill"] = cards.fill(); _buttons.back().base_color = cards.fill()
		cards.lift(_buttons.back())
		_tips[SCREEN_PRESET + index] = I18n.t("Apply size, distance and upright placement while preserving video proportions. Choose Save current settings to restore this setup when recentering.")

func _draw_eye_level(y: float) -> void:
	_row_name("Eye level", y)
	for index in EYE_LEVELS.size():
		_button(SCREEN_EYE_LEVEL + index, I18n.t(["Cinema view", "Centered"][index]), Vector2(index * 0.17, y), Vector2(0.16, 0.05))
		_tips[SCREEN_EYE_LEVEL + index] = I18n.t("Cinema view places your eyes about one-third up the screen; Centered aligns them with its center. You can also hold Grip and drag to adjust the height.")
	_end_segments(EYE_LEVELS.size())

func _draw_screen_push(y: float) -> void:
	_row_name("When pushed away", y)
	for index in 2:
		_button(SCREEN_PUSH + index, I18n.t(["Gets smaller", "Gets larger"][index]), Vector2(index * 0.17, y), Vector2(0.16, 0.05))
		_tips[SCREEN_PUSH + index] = I18n.t("Gets smaller: like a real screen carried away. Gets larger: like a bigger cinema screen farther off; pulling it back returns its size. For videos and pictures.")
	_end_segments(2)

func _mark_screen_push(button: Dictionary) -> void:
	if button.target in [SCREEN_PUSH, SCREEN_PUSH + 1]: _mark_choice(button, (button.target == SCREEN_PUSH + 1) == bool(_state.get("screen_push_grows", false)))

## Joins the choices drawn last at the end of their row.
func _end_segments(count: int, most: float = 0.44) -> void:
	var width := minf(most, (cards.right - cards.left) * 0.64)
	cards.segments(count, width, cards.right - cards.PAD - width * 0.5)
	for button in _buttons.slice(-count): _fit_caption(button, TEXT_BODY)

func _draw_screen_shape(y: float, curve: bool, modes: bool) -> void:
	_draw_video_aspect(y)
	y -= 2 * SCREEN_ROW
	if not trim_panel.state().is_empty():
		trim_panel.row(y)
		y -= SCREEN_ROW
	if modes:
		_draw_curve_mode(y)
		y -= SCREEN_ROW
	if curve: _draw_curve_slider(y)

func _draw_screen_orientation(y: float, rotate: bool, wrist: bool, mirror: bool) -> void:
	if rotate:
		_draw_screen_rotation(y, true)
		y -= 2 * SCREEN_ROW
	if wrist:
		_draw_grip_rotation(y)
		y -= SCREEN_ROW
	if mirror: _draw_mirror(y)

func _draw_screen_recenter(y: float) -> void:
	_row_name("When recentering", y)
	for option in [{"target": SCREEN_AUTO_DEFAULT, "label": "Latest settings", "locked": false}, {"target": SCREEN_SET_DEFAULT, "label": "Saved settings", "locked": true}]:
		_button(option.target, I18n.t(option.label), Vector2(0.16 + (0.1685 if option.locked else -0.1685), y), Vector2(0.323, 0.055))
		_buttons.back().base_color = SELECTED if bool(_state.get("screen_default_locked", false)) == option.locked else TILE
	_end_segments(2)
	_tips[SCREEN_AUTO_DEFAULT] = I18n.t("Recenter keeps the latest screen size, distance and height.")
	_tips[SCREEN_SET_DEFAULT] = I18n.t("Recenter restores the saved screen size, distance and height.")
	y -= SCREEN_ROW
	cards.link(ScreenLockMenu.SAVE, I18n.t("Save current settings"), y, "", "save")
	_tips[ScreenLockMenu.SAVE] = I18n.t("Recenter restores the saved screen size, distance and height.")

## The name of a row whose control is drawn beside it, on the row's own surface.
func _row_name(title: String, y: float) -> void:
	cards.plate(y)
	cards.title(I18n.t(title), y)

## An on/off setting: the row is its switch.
func _on_off_row(on_target: int, off_target: int, title: String, value: bool, y: float, tip: String) -> void:
	var row: Dictionary = cards.toggle(on_target, off_target, I18n.t(title), value, y)
	_tips[row.target] = I18n.t(tip)

func _draw_mirror(y: float, title_x: float = -0.50) -> void:
	if cards.on(): _row_name("Flip picture", y)
	else: _label(I18n.t("Flip picture"), Vector3(title_x, y, 0.004), TEXT_BODY).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_mirror_state = _label("", Vector3(cards.right - 0.34 if cards.on() else -.12, y, .004), TEXT_BODY)
	if cards.on(): _mirror_state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for axis in 2:
		var target := MIRROR_HORIZONTAL if axis == 0 else MIRROR_VERTICAL
		var icon := "mirror_horizontal" if axis == 0 else "mirror_vertical"
		_button(target, "", Vector2(cards.right - 0.255 + axis * 0.115 if cards.on() else .10 + axis * .115, y), Vector2(.105, .049), true, icon)
		_buttons.back()["fill"] = cards.fill()
		cards.lift(_buttons.back())
		_tips[target] = I18n.t("Flip horizontally" if axis == 0 else "Flip vertically")
	var g := _slider_geometry()
	_glyph(MIRROR_RESET, "reset" if cards.on() else "refresh", Vector2(g.reset_x, y), g.reset_size, false, I18n.t("Reset flip"))

func _refresh_mirror() -> void:
	if not is_instance_valid(_mirror_state): return
	var axes: Vector2i = _state.get("mirror_axes", Vector2i.ZERO)
	_mirror_state.text = I18n.t(MIRROR_STATES[axes.x + 2 * axes.y])
	for button in _buttons:
		if button.target in [MIRROR_HORIZONTAL, MIRROR_VERTICAL]:
			button.base_color = SELECTED if axes[button.target - MIRROR_HORIZONTAL] else button.get("fill", TILE)
		if button.target == MIRROR_RESET:
			button.enabled = axes != Vector2i.ZERO
			if cards.on(): button.node.visible = button.enabled
			button.node.get_child(1).material_override.albedo_color = ACCENT if button.enabled else MUTED

func _activate_mirror(target: int) -> void:
	var axes: Vector2i = _state.get("mirror_axes", Vector2i.ZERO)
	if target == MIRROR_RESET: axes = Vector2i.ZERO
	elif target == MIRROR_HORIZONTAL: axes.x = 1 - axes.x
	else: axes.y = 1 - axes.y
	adjustment_requested.emit("picture_mirror", axes)

func _draw_screen_rotation(y: float, flat: bool) -> void:
	_adjustment_row(452, "screen_rotation", "Screen rotation", Vector3(-180, 180, 1), y)
	if flat: _tips[452] = I18n.t("Point at the screen's lower-left corner to show the curved arrows; hold either end to keep turning, or drag to rotate, then release to snap to the nearest 90°.")
	_slider_tick(452, 0, "0°", y)
	_inline_reset(ROTATION_RESET, "Straighten", "screen_rotation", 0.0, y)
	if flat:
		if cards.on(): cards.plate(y - SCREEN_ROW)
		for index in ROTATION_ANGLES.size():
			var angle: float = ROTATION_ANGLES[index]
			_button(ROTATION_PRESET + index, "%+.0f°" % angle if angle in [-90.0, 90.0] else "%.0f°" % angle, Vector2(-0.375 + index * 0.25, y - SCREEN_ROW), Vector2(0.235, 0.05))
			set_label_size(_buttons.back().node.get_child(0), TEXT_BODY)
		cards.segments(ROTATION_ANGLES.size(), 1.02 - cards.PAD * 2.0, 0.0)

func _draw_grip_rotation(y: float, photo: bool = false) -> void:
	if cards.on():
		_on_off_row(GRIP_ROTATION_ON, GRIP_ROTATION_OFF, GRIP_ROTATION_TITLE, bool(_state.get("grip_rotation", false)), y, GRIP_ROTATION_TIP)
		return
	var title := _label(I18n.t(GRIP_ROTATION_TITLE), Vector3(-0.475 if photo else -0.50, y, 0.004), TEXT_BODY)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	for enabled in [false, true]:
		var target := GRIP_ROTATION_ON if enabled else GRIP_ROTATION_OFF
		var x := (0.275 if enabled else 0.055) if photo else 0.16 + (0.1685 if enabled else -0.1685)
		_button(target, I18n.t("On" if enabled else "Off"), Vector2(x, y), Vector2(0.20, 0.075) if photo else Vector2(0.323, 0.055))
		set_label_size(_buttons.back().node.get_child(0), TEXT_BODY)
		if enabled == bool(_state.get("grip_rotation", false)): _buttons.back().base_color = SELECTED
		_tips[target] = I18n.t(GRIP_ROTATION_TIP)

func _rotation_caption(value: float) -> String:
	var angle := snappedf(value, 0.1)
	if is_zero_approx(angle): return "0°"
	return ("%+.0f°" if is_equal_approx(angle, roundf(angle)) else "%+.1f°") % angle

func _draw_curve_mode(y: float) -> void:
	var choice := {"key": "screen_curve_mode", "value": _state.get("screen_curve_mode", "horizontal"), "compact": true, "choices": [
		{"value": "horizontal", "label": "Left/right"}, {"value": "vertical", "label": "Up/down"},
		{"value": "spherical", "label": "Spherical"}]}
	cards.setting(I18n.t("Curve mode"), choice, y)

func _curve_tick_values() -> Array:
	var values: Array = _state.get("screen_curve_ticks", Surface.CURVES).duplicate()
	var maximum := float(_state.get("screen_curve_max", Surface.MAX_CURVE))
	if not is_equal_approx(float(values.back()), maximum): values.append(maximum)
	return values

func _curve_caption(value: float) -> String:
	return "%.0f°" % value if is_equal_approx(value, roundf(value)) else "%.1f°" % value

func _draw_curve_slider(y: float, title: String = "Screen curve") -> void:
	_adjustment_row(SCREEN_CURVE_SLIDER, "screen_curve", title, Vector3(0.0, float(_state.get("screen_curve_max", Surface.MAX_CURVE)), 0.1), y)
	if _state.get("screen_curve_modes_available", false) and _state.get("screen_curve_mode", "horizontal") == "spherical":
		_tips[SCREEN_CURVE_SLIDER] = I18n.t("Sphere angle is measured along the screen diagonal.")
	var row: Dictionary = _adjust_rows[SCREEN_CURVE_SLIDER]
	row["ticks"] = []
	for value in _curve_tick_values():
		var x: float = row.left + row.width * value / row.span.y
		var marker := _decoration(Vector2(0.003, 0.02), Vector2(x, y), UiTheme.color("knob"))
		_style_slider_marker(marker)
		var caption := _label(_curve_caption(value), Vector3(x, y + 0.03, 0.004), 11)
		caption.visible = not cards.on()
		row.ticks.append({"marker": marker, "label": caption})

func _draw_video_aspect(y: float) -> void:
	var stereo: bool = _state.get("stereo", false) or _state.get("depth_requested", false)
	_row_name("Per-eye ratio" if stereo else "Video ratio", y)
	var locked: bool = _state.get("video_aspect_locked", false)
	_button(VIDEO_ASPECT_LOCK, "", Vector2(cards.right - cards.PAD - 0.40, y), Vector2(0.06, 0.050), true, "lock" if locked else "unlock", locked)
	if not locked: _buttons.back().base_color = cards.fill()
	_tips[VIDEO_ASPECT_LOCK] = I18n.t("Ratio kept for the next videos" if locked else "Keep this ratio for the next videos")
	choices.field(null, {"key": "video_aspect_preset", "value": _state.get("video_aspect_preset", "original"),
		"choices": VideoAspect.choices(), "width": 0.36}, Vector2(cards.right - cards.PAD - 0.18, y), 0.36, 0.052) # the list hangs under its field, clear of the lock
	_adjustment_row(VIDEO_ASPECT_FACTOR, "video_aspect_factor", "Ratio adjustment", VideoAspect.LIMITS, y - SCREEN_ROW)
	for factor in [0.5, 1.0, 2.0]: _slider_tick(VIDEO_ASPECT_FACTOR, factor, "%.2f×" % factor, y - SCREEN_ROW)

func _draw_adjustments() -> void:
	if _adjustment == "bar_transparency":
		var top := _settings_frame(0.27)
		_label(I18n.t("Control bar transparency"), Vector3(0, top - 0.05, 0.004), TEXT_TITLE).font = ui_bold_font()
		_adjustment_row(BAR_TRANSPARENCY, "bar_transparency", "Transparency", Vector3(0, 80, 1), top - 0.125)
		_button(BAR_DONE, I18n.t("Done"), Vector2(0, top - 0.215), Vector2(0.24, 0.055))
		_refresh_adjustments()
		return
	if _adjustment == "screen":
		_draw_screen_settings()
		return
	if _adjustment == "stereo_view":
		_draw_stereo_view()
		return

func _immersive_screen_groups() -> Dictionary:
	var stereo: bool = _state.get("stereo", false)
	var mirror := not bool(_state.get("disc_menu_session", false))
	return {
		VR_VIEW_GROUP: {"rows": _immersive_view_rows()},
		VR_ORIENTATION_GROUP: {"title": "Rotation & alignment" if stereo else ("Rotation & flip" if mirror else "Screen rotation"), "icon": "photo_rotate",
			"height": (1 + int(stereo) + int(mirror)) * SCREEN_ROW, "draw": _draw_immersive_orientation.bind(stereo, mirror)},
		VR_RECENTER_GROUP: {"title": "Recenter mode", "icon": "recenter", "height": 1.65 * SCREEN_ROW, "draw": _draw_immersive_recenter},
	}

## Only for an Insta360 recording that kept its camera's motion.
func _draw_steady(y: float) -> void:
	_field_row("Stabilization", {"key": "insta360_steady", "value": _state.get("insta360_steady", true),
		"choices": [{"value": true, "label": "On", "hint": "Keep the horizon level and the view still while the camera turns, using the motion it recorded."},
			{"value": false, "label": "Off", "hint": "Show the picture as the camera was held: it turns when the camera turns."}]}, y)

func _draw_immersive_recenter(y: float) -> void:
	cards.plate(y)
	choices.field(null, {"key": "recenter_with_head", "value": _state.get("recenter_with_head", false),
		"choices": [{"value": false, "label": "Level recenter", "hint": "Center the video without tilting it sideways."},
			{"value": true, "label": "Recenter to head pose", "hint": "Match your head tilt once, then keep the video steady."}]},
		Vector2(0, y), 1.02 - cards.PAD * 2.0, 0.052)
	var note := _label(I18n.t("Restarting the player restores level recentering."), Vector3(0, y - 0.065, 0.004), TEXT_AUX)
	note.modulate = MUTED

func _draw_space_lock(y: float) -> void:
	_on_off_row(VR_SPACE_LOCK_ON, VR_SPACE_LOCK_OFF, "Space lock", bool(_state.get("space_lock", false)), y, "The picture stays where it is as your head moves. Position and depth / zoom pause while it is on; recenter to lock again where you are.")

func _draw_lock_distance(y: float) -> void:
	_adjustment_row(VR_SPACE_LOCK_DISTANCE, "space_lock_distance", "Lock distance", Vector3(Surface.SpaceLock.MIN_RADIUS, Surface.SpaceLock.MAX_RADIUS, 0.05), y)
	_tips[VR_SPACE_LOCK_DISTANCE] = I18n.t("Sets how sensitive space lock is: how far away the locked picture behaves. Nearer is more sensitive, so the picture changes more as your head moves; very near, it bends.")
	_slider_tick(VR_SPACE_LOCK_DISTANCE, Surface.SpaceLock.MIN_RADIUS, I18n.t("Sensitive"), y)
	_slider_tick(VR_SPACE_LOCK_DISTANCE, 1.0, "1 m", y)
	_slider_tick(VR_SPACE_LOCK_DISTANCE, Surface.SpaceLock.MAX_RADIUS, I18n.t("Gentle"), y)

func _immersive_view_rows() -> Array:
	const GAUGES_TIP := "Show value gauges and centre markers while adjusting VR video. Applies to all videos."
	var rows := [[_draw_steady, 1]] if _state.get("insta360_steady_available", false) else []
	return rows + [[_draw_space_lock, 2],
		[func(y: float) -> void: _on_off_row(VR_GAUGES_ON, VR_GAUGES_OFF, "Show adjustment guides", bool(_state.get("immersive_adjustment_gauges", true)), y, GAUGES_TIP), 2],
		[_draw_lock_distance, 1], [_draw_immersive_slider.bind(0), 1], [_draw_immersive_slider.bind(1), 1], [_draw_immersive_slider.bind(2), 1]]

func _draw_immersive_slider(y: float, index: int) -> void:
	var row: Array = [[VR_HORIZONTAL, "view_horizontal", "Horizontal position"], [VR_VERTICAL, "view_vertical", "Vertical position"], [VR_ZOOM, "view_zoom", "Depth / zoom"]][index]
	var span := Surface.ImmersiveAdjustments.limits(row[1]) * 100.0
	_adjustment_row(row[0], row[1], row[2], Vector3(span.x, span.y, 0.1), y)
	_slider_tick(row[0], 0.0, "0", y)
	# The tips follow Settings → Controls, where the two grip + stick jobs can trade hands.
	_tips[row[0]] = I18n.t(({
		"view_horizontal": "Hold left Grip and move the left stick left / right to adjust horizontal position. Center the stick before changing axes.",
		"view_vertical": "Hold left Grip and move the left stick up / down to adjust vertical position. Center the stick before changing axes.",
		"view_zoom": "Hold right Grip and move the right stick up / down to adjust depth / zoom. Center the stick before changing axes."
	} if _state.get("immersive_alignment_hand", "right_hand") != "left_hand" else {
		"view_horizontal": "Hold right Grip and move the right stick left / right to adjust horizontal position. Center the stick before changing axes.",
		"view_vertical": "Hold right Grip and move the right stick up / down to adjust vertical position. Center the stick before changing axes.",
		"view_zoom": "Hold left Grip and move the left stick up / down to adjust depth / zoom. Center the stick before changing axes."
	})[row[1]])
	if _state.get("space_lock", false): _tips[row[0]] = I18n.t("Space lock is on: your head's position sets this.")

func _draw_immersive_orientation(y: float, stereo: bool, mirror: bool) -> void:
	if stereo:
		var swapped_hands: bool = _state.get("immersive_alignment_hand", "right_hand") == "left_hand"
		_adjustment_row(ALIGNMENT_HORIZONTAL, "stereo_horizontal", "Stereo horizontal alignment", StereoView.HORIZONTAL, y)
		_horizontal_alignment_ticks(y)
		_adjust_rows[ALIGNMENT_HORIZONTAL].button.enabled = int(_state.get("viewing_eye", 0)) == 0
		_adjust_rows[ALIGNMENT_HORIZONTAL].button["hover_disabled"] = true
		_tips[ALIGNMENT_HORIZONTAL] = _alignment_tip(swapped_hands)
		y -= SCREEN_ROW
	_adjustment_row(452, "screen_rotation", "Screen rotation", Vector3(-90, 90, 1), y)
	_tips[452] = I18n.t("Screen rotation has no controller shortcut. Point at this slider and hold the trigger to drag; Straighten restores 0 degrees.")
	_slider_tick(452, 0.0, "0°", y)
	_inline_reset(ROTATION_RESET, "Straighten", "screen_rotation", 0.0, y)
	if mirror: _draw_mirror(y - SCREEN_ROW)

func _alignment_tip(swapped_hands: bool) -> String:
	if _state.get("grip_stereo_axis", "stereo_size") != "stereo_horizontal":
		return I18n.t("Adjust the horizontal offset between the two views. Available only when viewing with both eyes.")
	return I18n.t("Hold left Grip and move the left stick left / right to adjust stereo horizontal alignment. Available only for stereo video viewed with both eyes. Center the stick before changing axes." if swapped_hands
		else "Hold right Grip and move the right stick left / right to adjust stereo horizontal alignment. Available only for stereo video viewed with both eyes. Center the stick before changing axes.")

func _size_tip() -> String:
	if space_lock_ui.active(): return I18n.t("Space lock pauses stereo size.")
	if _state.get("grip_stereo_axis", "stereo_size") != "stereo_size":
		return I18n.t("Move right to make objects look bigger in this video.")
	return I18n.t("Hold left Grip and move the left stick left to reduce stereo size or right to increase it for this video." if _state.get("immersive_alignment_hand", "right_hand") == "left_hand"
		else "Hold right Grip and move the right stick left to reduce stereo size or right to increase it for this video.")

func _draw_immersive_reset(y: float) -> void:
	# Locked, position and size stay as they are: only the alignment is left to reset, where the stick has it.
	var paused: bool = _state.get("space_lock", false) and _state.get("grip_stereo_axis", "stereo_size") != "stereo_horizontal"
	cards.link(VR_RESET, I18n.t("Reset VR adjustments"), y, "", "reset", not paused)
	if paused:
		_buttons.back()["hover_disabled"] = true
		_tips[VR_RESET] = I18n.t("Space lock is on: your head's position sets this.")
		return
	_tips[VR_RESET] = I18n.t("Hold either Grip and press the same controller's stick to reset horizontal position, vertical position, depth / zoom and stereo horizontal alignment."
		if _state.get("grip_stereo_axis", "stereo_size") == "stereo_horizontal" else "Hold either Grip and press the same stick to reset position, depth / zoom and stereo size.")

func _horizontal_alignment_ticks(y: float) -> void:
	for value in [StereoView.HORIZONTAL.x, 0.0, StereoView.HORIZONTAL.y]:
		_slider_tick(ALIGNMENT_HORIZONTAL, value, "%+.0f%%" % value if value != 0.0 else "0", y)

## Which eye beside the title, then size and focus, then the alignment.
func _draw_stereo_view() -> void:
	const LOCKED_TIP := "Space lock keeps the focus it locked with. Recenter to lock again with the current focus."
	_settings_drawn = _settings_key()
	var mode := int(_state.get("viewing_eye", 0))
	var able := _enabled("stereo_view")
	var both := mode == 0
	var rows := [[func(y: float) -> void: cards.link(EYE_SWAP, I18n.t("Swap eyes"), y, _caption("eyes"), "eyes", _enabled("eyes")), 3]]
	if both:
		if _state.get("spatial_video", false) and _state.get("spatial_metadata", {}).has("horizontal_disparity"):
			rows.append([func(y: float) -> void: cards.toggle(SPATIAL_DISPARITY, SPATIAL_DISPARITY, I18n.t("Source disparity"), bool(_state.get("spatial_auto_disparity", true)), y), 3])
		rows.append([func(y: float) -> void: cards.link(ALIGNMENT_RESET, I18n.t("Reset alignment"), y, "", "reset", able), 3])
		var show_size := able and StereoView.supports_size(int(_state.get("geometry", 0)))
		if show_size: rows.append(_slider_row(STEREO_SIZE, "stereo_size", "Stereo size", StereoView.SIZE, 0.0, "0", _size_tip()))
		# Immersive spheres only: the focus choice, and the distance slider while it is manual.
		if int(_state.get("geometry", 0)) != 0:
			# Space lock freezes the focus it locked with; recentering takes the current one.
			var space_locked: bool = _state.get("space_lock", false)
			var focus_mode := int(_state.get("stereo_focus_mode", 0))
			rows.append([func(y: float) -> void:
				_row_name("Stereo focus", y)
				if space_locked: cards.lock(cards.named)
				for i in FOCUS_MODES.size():
					_button(STEREO_FOCUS_MODE + i, I18n.t(FOCUS_MODES[i]), Vector2(0.10 + i * 0.16, y), Vector2(0.15, 0.055), able and not space_locked)
					if focus_mode == i: _buttons.back().base_color = SELECTED
					if space_locked:
						_buttons.back()["hover_disabled"] = true
						_tips[STEREO_FOCUS_MODE + i] = I18n.t(LOCKED_TIP)
				_end_segments(FOCUS_MODES.size(), 0.50)
				if not space_locked: _tips[STEREO_FOCUS_MODE + 1] = I18n.t("Whatever you look at stays steady as your head moves."), 1])
			if focus_mode == 2:
				rows.append([func(y: float) -> void:
					_adjustment_row(STEREO_FOCUS, "stereo_focus", "Focus distance", FOCUS_SPAN, y)
					_tips[STEREO_FOCUS] = I18n.t("Things at this distance stay steady as your head moves.")
					if space_locked:
						_adjust_rows[STEREO_FOCUS].button.enabled = false
						_adjust_rows[STEREO_FOCUS].button["hover_disabled"] = true
						_tips[STEREO_FOCUS] = I18n.t(LOCKED_TIP), 1])
		if _state.get("auto_vertical_available", false):
			rows.append([func(y: float) -> void:
				cards.toggle(AUTO_VERTICAL, AUTO_VERTICAL, I18n.t("Auto vertical alignment"), bool(_state.get("auto_vertical", false)), y)
				_tips[AUTO_VERTICAL] = I18n.t("Reduce double images by automatically aligning the left and right views vertically."), 1])
		var horizontal := StereoView.HORIZONTAL
		if show_size: horizontal.z = StereoView.FINE_STEP
		rows.append([func(y: float) -> void:
			_adjustment_row(ALIGNMENT_HORIZONTAL, "stereo_horizontal", "Horizontal alignment", horizontal, y)
			_horizontal_alignment_ticks(y)
			_tips[ALIGNMENT_HORIZONTAL] = _alignment_tip(_state.get("immersive_alignment_hand", "right_hand") == "left_hand"), 1])
		rows.append(_slider_row(ALIGNMENT_VERTICAL, "stereo_vertical", "Vertical alignment", StereoView.VERTICAL, 0.0, "0"))
	var top := _settings_frame()
	_settings_heading("Stereo viewing", top)
	for i in StereoView.MODES.size():
		_button(VIEWING_EYE + i, I18n.t(StereoView.MODES[i]), Vector2(-0.05 + i * 0.19, top - 0.055), Vector2(0.18, 0.052), able)
		if mode == i: _buttons.back().base_color = SELECTED
	cards.segments(StereoView.MODES.size(), 0.57, 0.135)
	for button in _buttons.slice(-StereoView.MODES.size()): _fit_caption(button, TEXT_BODY)
	cards.open(-0.51, 0.51, SETTINGS_ROW)
	cards.pitch = cards.fit_pitch(rows, top - SETTINGS_HEAD - POPUP_BOTTOM - 0.025, SETTINGS_ROW)
	var y: float = cards.flow(rows, top - SETTINGS_HEAD - cards.pitch * 0.5)
	cards.close()
	if not both: _label(I18n.t("Same view in both eyes"), Vector3(0, y + 0.01, 0.004), TEXT_AUX).modulate = MUTED
	_refresh_adjustments()

## Slider track in the settings popup: from SLIDER_LEFT, SLIDER_WIDTH wide.
const SLIDER_LEFT := 0.02
const SLIDER_WIDTH := 0.40

func _adjustment_row(target: int, key: String, title: String, span: Vector3, y: float, geometry: Dictionary = {}) -> void:
	var g := geometry if not geometry.is_empty() else _slider_geometry()
	# Sliders with fine adjustments give up both ends of the track to − and +.
	var nudge := (key == "stereo_size" or key in SkipRange.LENGTHS or (_adjustment == "screen" and key in NUDGE_KEYS)) and geometry.is_empty() and not editing_picture()
	if nudge:
		g = g.duplicate()
		g.left += 0.080; g.width -= 0.16; g.hit = 0.024 # the knob can be taken at either end, short of the buttons
	var card: bool = g.get("card", false)
	if card: cards.plate(y)
	var heading_text := _fit_title(I18n.t(title), "", 0.18, g.title_size) if editing_picture() and not card else I18n.t(title)
	var noted := _leaves_layer(key)
	var room: float = g.left - g.title_x - (0.105 if nudge else 0.03) - (0.044 if noted else 0.0)
	var heading := _label(heading_text, Vector3(g.title_x, y, 0.004), g.title_size)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if card and (key != "stereo_horizontal" or text_width(heading_text, g.title_size) <= room): cards.put(heading, heading_text, room)
	elif key in ["portrait_distance", "portrait_scale"] or title == "Stereo horizontal alignment":
		heading.width = minf(0.34, room if card else 1.0) / heading.pixel_size
		heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	elif g.value_x < g.left:
		# The value stands between the name and the slider.
		_fit_label(heading, g.value_x - g.title_x - text_width("100%", g.value_size) - 0.006)
	if noted:
		var name_width := heading.font.get_string_size(heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1, heading.font_size).x * heading.pixel_size
		_eye_buffer_note(target, Vector2(g.title_x + name_width + 0.026, y), null, 0.034)
	var value := _label("", Vector3(g.value_x, y, 0.004), g.value_size)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var left: float = g.left
	var width: float = g.width
	var centre := left + width / 2
	_button(target, "", Vector2(centre, y), Vector2(width + g.hit, g.height))
	_buttons.back().enabled = key == "bar_transparency" or _state.get("has_video", false)
	_buttons.back().base_color = Color(TILE, 0)
	var track := _decoration(Vector2(width, g.thickness), Vector2(centre, y), UiTheme.color("track") if card else MUTED)
	var fill := _decoration(Vector2(width, g.thickness), Vector2(centre, y), ACCENT)
	fill.material_override.render_priority = 13
	var knob := _decoration(Vector2.ONE * g.knob, Vector2(left, y), UiTheme.color("knob"))
	_style_slider_marker(knob)
	knob.material_override.render_priority = 14
	_adjust_rows[target] = {"key": key, "span": span, "label": value, "fill": fill, "knob": knob, "button": _buttons.back(),
		"left": left, "width": width, "heading": heading, "track": track, "card": card}
	var default_value: Variant = _adjustment_default(key)
	# Rotation retains its named reset; settings sliders share the right-hand reset column.
	if default_value != null and key != "screen_rotation":
		_glyph(SPEED_RESET if key == "playback_speed" else SLIDER_RESET_BASE + target, "reset" if card else "refresh", Vector2(g.reset_x, y), g.reset_size, false, I18n.t("Restore 1×" if key == "playback_speed" else "Reset"))
		var reset: Dictionary = _buttons.back()
		reset["reset_slider"] = target
		reset["reset_value"] = float(default_value)
		_adjust_rows[target]["reset"] = reset
	if nudge:
		var ends: Array[Dictionary] = []
		for up in [false, true]:
			_glyph((NUDGE_UP if up else NUDGE_DOWN) + target, "plus" if up else "minus", Vector2(left + width + 0.050 if up else left - 0.050, y), 0.050, _adjust_rows[target].button.enabled)
			_buttons.back()["fill"] = cards.fill(); _buttons.back().base_color = cards.fill()
			cards.lift(_buttons.back())
			ends.append(_buttons.back())
		_adjust_rows[target]["nudges"] = ends

## The slider row a − or + button belongs to.
func _nudge_row(target: int) -> Dictionary:
	for base in [NUDGE_UP, NUDGE_DOWN]:
		if target >= base and _adjust_rows.has(target - base) and _adjust_rows[target - base].has("nudges"): return _adjust_rows[target - base]
	return {}

func _nudge_slider(target: int) -> bool:
	var row := _nudge_row(target)
	if row.is_empty() or not row.button.enabled: return false
	var current := float(row.get("value", row.span.x))
	var up := target >= NUDGE_UP
	var value: float
	if row.key == "stereo_size" or row.key in SkipRange.LENGTHS:
		value = clampf(current + (row.span.z if up else -row.span.z), row.span.x, row.span.y)
	else:
		value = ScreenPresets.nudged(current, up, row.span, row.key in ["screen_distance", "cabin_screen_distance"])
	if is_equal_approx(value, current): return false
	adjustment_requested.emit(row.key, value)
	refresh_values()
	return true

func _repeat_nudge() -> void:
	if _nudge.is_empty(): return
	# press_held: a pinch, by hand or by eye, repeats as a trigger does.
	if not visible or not press_held.is_valid() or not press_held.call(_nudge.hand):
		_end_nudge(); return
	var now := Time.get_ticks_msec()
	if not _nudge.get("on", true) or now < int(_nudge.next_ms): return
	_nudge.next_ms = now + NUDGE_REPEAT_MS
	_nudge_slider(int(_nudge.target))

func _end_nudge() -> void:
	if _nudge.is_empty(): return
	_nudge.clear()
	adjustment_committed.emit()

## A grade value the compositor layer cannot carry: gamma and saturation, or any grade when the
## runtime lacks colour scale/bias.
func _leaves_layer(key: String) -> bool:
	if not Grade.DEFAULTS.has(key) or _grade_locked(key): return false
	# Picture quality mode carries the whole grade on the layer; while off it locks what the layer cannot.
	if _state.get("picture_quality_available", false) and (_state.get("picture_quality", false) or key in EYE_BUFFER_GRADES): return false
	return key in EYE_BUFFER_GRADES or not _state.get("grade_on_layer", true)

## Each colour's sliders start elsewhere (file_chroma_key_memory.gd).
func _chroma_default(name: String) -> float:
	var values: Dictionary = _state.get("chroma_defaults", {})
	return float(values.get(name, ChromaMemory.defaults()[name])) * 100.0

func _adjustment_default(key: String) -> Variant:
	if key == "cabin_screen_distance": return _state.cabin_distance_range.y
	if key == "cinema_picture_size" and _state.get("cabin_distance_range", Vector3.ZERO) != Vector3.ZERO: return 85.0
	if key == "cinema_picture_size": return 100.0
	if key in ["screen_distance", "screen_scale"] and _state.get("screen_scene_turns", false): return snappedf(_state[key + "_default"], .1)
	if key in [DepthPosition.KEY, DepthForeground.KEY]: return 0.0
	if key in SkipRange.LENGTHS: return 0.0
	if key == "bar_transparency": return 14.0
	if key == "danmaku_transparency": return 0.0
	if key == "picture_sharpness": return 50.0
	if Grade.DEFAULTS.has(key): return Grade.DEFAULTS[key]
	return {"screen_distance": Surface.SCREEN_DISTANCE, "screen_scale": 100.0, "video_aspect_factor": 1.0,
		"screen_curve": 0.0,
		"view_horizontal": 0.0, "view_vertical": 0.0, "view_zoom": 0.0,
		"screen_rotation": 0.0, "playback_speed": 1.0, "alpha_fps": float(_state.get("alpha_fps_default", 30)), "alpha_feather": 100.0, "alpha_shrink": 40.0,
		"chroma_similarity": _chroma_default("similarity"), "chroma_smoothness": _chroma_default("smoothness"), "chroma_despill": _chroma_default("despill"),
		"stereo_horizontal": 0.0, "stereo_vertical": 0.0, "stereo_size": 0.0, "stereo_focus": FOCUS_DEFAULT, "space_lock_distance": 1.0}.get(key)

func _activate_slider_reset(target: int) -> bool:
	for button in _buttons:
		if button.target != target or not button.has("reset_slider"): continue
		if button.enabled and _adjust_rows.has(button.reset_slider):
			_finish_adjustment()
			adjustment_requested.emit(str(_adjust_rows[button.reset_slider].key), button.reset_value)
			adjustment_committed.emit()
			refresh_values()
		return true
	return false

func _activate_depth_off(target: int) -> bool:
	if target != DEPTH_OFF: return false
	refresh_values()
	if _can_depth() and _state.get("depth_requested", false) and _buttons.any(func(button): return button.target == target and button.enabled):
		action_requested.emit("depth")
		depth_strength_committed.emit()
		_close_depth_slider()
		refresh()
	return true

## The grade has something to apply to: the video, or in the photo menu the image on show.
func _grade_target_ready() -> bool:
	return _state.get("has_video", false)

func _grade_page_needs_reset() -> bool:
	var values: Dictionary = _state.get("grade_values", Grade.DEFAULTS)
	return _grade_target_ready() and Grade.PAGES[_grade_page].any(func(key): return not is_equal_approx(float(values.get(key, Grade.DEFAULTS[key])), Grade.DEFAULTS[key]))

func _refresh_slider_resets() -> void:
	for row in _adjust_rows.values():
		var ends: Array = row.get("nudges", [])
		for index in ends.size():
			var at := float(row.get("value", row.span.x))
			_set_button_enabled(ends[index], row.button.enabled and (at < row.span.y - 0.0001 if index == 1 else at > row.span.x + 0.0001))
		if not row.has("reset"): continue
		var button: Dictionary = row.reset
		button.enabled = row.button.enabled and not is_equal_approx(float(row.get("value", button.reset_value)), button.reset_value)
		button.node.get_child(1).material_override.albedo_color = ACCENT if button.enabled else MUTED
		if row.get("card", false): button.node.visible = button.enabled

func _inline_reset(target: int, title: String, key: String, default_value: float, y: float) -> void:
	if cards.on(): _glyph(target, "reset", Vector2(_slider_geometry().reset_x, y), 0.05)
	else: _button(target, "", Vector2(-0.215, y), Vector2(0.17, 0.05))
	var button: Dictionary = _buttons.back()
	button["reset_key"] = key
	button["reset_value"] = default_value
	button["reset_caption"] = "" if cards.on() else _fit_title(I18n.t(title), "", 0.15, TEXT_BODY)
	set_label_size(button.node.get_child(0), TEXT_BODY)
	_tips[target] = I18n.t(title)

func _refresh_spatial_fov() -> void:
	for button in _buttons:
		if button.target == SPATIAL_FOV:
			button.enabled = bool(_state.get("spatial_fov_available", false))
			button.node.get_child(0).modulate = button.foreground if button.enabled else MUTED

func _mark_choice(button: Dictionary, current: bool) -> void:
	if button.has("segment"): cards.face(button, current)
	else: button.base_color = SELECTED if current else TILE

## Where [value] stands on a row's track.
func _row_fraction(row: Dictionary, value: float) -> float:
	var fraction := clampf((value - row.span.x) / (row.span.y - row.span.x), 0, 1)
	if row.key == "subtitle_distance": fraction = SubtitleDepth.slider_fraction(value)
	if row.key == "video_aspect_factor": fraction = VideoAspect.slider_fraction(value)
	if row.key in Grade.INVERTED: fraction = Grade.slider_fraction(row.key, value)
	if _adjustment == "screen" and row.key in ["screen_distance", "screen_scale"]: fraction = ScreenPresets.slider_fraction(value, row.span)
	if row.key in ["portrait_distance", "portrait_scale"]: fraction = ScreenPresets.slider_fraction(value, row.span)
	return fraction

## Where a setting that reaches both ways rests; the others start at the left end.
func _rest_fraction(row: Dictionary) -> float:
	if row.span.x < 0.0 and row.span.y > 0.0: return _row_fraction(row, 0.0)
	if row.key in ["video_aspect_factor", "playback_speed"]: return _row_fraction(row, 1.0)
	return _row_fraction(row, float(Grade.DEFAULTS[row.key])) if Grade.DEFAULTS.has(row.key) and _adjustment in ["picture", "color_grade"] else 0.0

func _refresh_adjustments() -> void:
	_refresh_spatial_fov()
	_refresh_mirror()
	if is_instance_valid(_screen_measurement):
		var size: Vector2 = _state.get("screen_dimensions", Vector2.ZERO)
		_screen_measurement.text = "%.2f × %.2f m" % [size.x, size.y] if size.x > 0 and size.y > 0 else ""
		if cards.on() and _adjust_rows.has(451):
			_adjust_rows[451].heading.position.y = _screen_measurement.position.y + _measurement_drop * (1.0 if _screen_measurement.text.is_empty() else 1.85)
	for button in _buttons:
		if button.target >= ROTATION_PRESET and button.target < ROTATION_PRESET + ROTATION_ANGLES.size():
			var rotation := float(_state.get("screen_rotation", 0.0))
			_mark_choice(button, is_zero_approx(wrapf(rotation - ROTATION_ANGLES[button.target - ROTATION_PRESET], -180.0, 180.0)))
		if button.target >= SCREEN_PRESET and button.target < SCREEN_PRESET + ScreenPresets.ITEMS.size():
			button.base_color = SELECTED if _state.get("screen_preset", "") == ScreenPresets.ITEMS[button.target - SCREEN_PRESET].id else button.get("fill", TILE)
		if button.target >= SCREEN_EYE_LEVEL and button.target < SCREEN_EYE_LEVEL + EYE_LEVELS.size():
			_mark_choice(button, is_equal_approx(float(_state.get("screen_eye_level", 0.5)), EYE_LEVELS[button.target - SCREEN_EYE_LEVEL]))
		_mark_screen_push(button)
	var values: Dictionary = _state.get("grade_values", Grade.DEFAULTS)
	for row in _adjust_rows.values():
		var distance: bool = row.key in ["subtitle_distance", "screen_distance", "cabin_screen_distance", "portrait_distance"]
		var position: bool = row.key == "subtitle_position"
		var defaults := {"screen_curve": 0.0, "screen_scale": 100.0, "cinema_picture_size": _adjustment_default("cinema_picture_size"), "screen_rotation": 0.0, "playback_speed": 1.0, "alpha_fps": float(_state.get("alpha_fps_default", 30)), "alpha_feather": 100.0, "alpha_shrink": 40.0, "chroma_similarity": _chroma_default("similarity"), "chroma_smoothness": _chroma_default("smoothness"), "chroma_despill": _chroma_default("despill"), "stereo_horizontal": 0.0, "stereo_vertical": 0.0}
		defaults["bar_transparency"] = 14.0
		defaults["danmaku_transparency"] = 0.0
		defaults["picture_sharpness"] = 50.0
		defaults["stereo_focus"] = FOCUS_DEFAULT
		defaults["stereo_size"] = 0
		defaults["space_lock_distance"] = 1.0
		defaults[DepthPosition.KEY] = 0.0
		defaults[DepthForeground.KEY] = 0.0
		for key in SkipRange.LENGTHS: defaults[key] = 0.0
		for key in Surface.ImmersiveAdjustments.KEYS: defaults[key] = 0.0
		defaults["portrait_scale"] = 100.0
		defaults["video_aspect_factor"] = 1.0
		var value := float(_state.get(row.key, defaults[row.key])) if defaults.has(row.key) else (float(_state.get(row.key, 5.0 if row.key == "subtitle_distance" else Surface.SCREEN_DISTANCE)) if distance else (float(_state.get(row.key, SubtitleDepth.DEFAULT_POSITION)) if position else float(values.get(row.key, Grade.DEFAULTS[row.key]))))
		row["value"] = value
		if row.key == "screen_curve":
			row.span.y = maxf(0.001, float(_state.get("screen_curve_max", Surface.MAX_CURVE)))
			var ticks := _curve_tick_values()
			for index in row.ticks.size():
				var x: float = row.left + row.width * ticks[index] / row.span.y
				row.ticks[index].marker.position.x = x
				row.ticks[index].label.position.x = x
				row.ticks[index].label.text = _curve_caption(ticks[index])
		var fraction := _row_fraction(row, value)
		row.label.text = "%.1f m" % value if distance else ("%+.0f°" % value if position else ("%d K" % value if row.key == "temperature" else ("%+.2f EV" % value if row.key == "exposure" else "%.3f" % Grade.shown(row.key, value))))
		if row.key in ["screen_distance", "cabin_screen_distance"] and value < 10: row.label.text = "%.2f m" % value
		if row.key == "portrait_distance" and value < 10: row.label.text = "%.2f m" % value
		if row.key in ["screen_scale", "cinema_picture_size", "portrait_scale", "picture_sharpness"]: row.label.text = "%d%%" % roundi(value)
		elif row.key == "screen_curve": row.label.text = _curve_caption(value)
		elif row.key == "screen_rotation": row.label.text = _rotation_caption(value)
		elif row.key == "playback_speed": row.label.text = "%.2f×" % value
		elif row.key in [DepthPosition.KEY, DepthForeground.KEY, "stereo_size"]: row.label.text = "%+.0f" % value if value != 0 else "0"
		elif row.key == "video_aspect_factor": row.label.text = "%.3f×" % value
		elif row.key == "alpha_fps": row.label.text = "%d FPS" % roundi(value)
		elif row.key in ["alpha_feather", "alpha_shrink", "chroma_similarity", "chroma_smoothness", "chroma_despill", "bar_transparency", "danmaku_transparency"]: row.label.text = "%d%%" % roundi(value)
		elif row.key in ["stereo_horizontal", "stereo_vertical"]: row.label.text = "%+.2f%%" % value if value != 0 else "0.00%"
		elif row.key == "stereo_focus": row.label.text = "%.2f m" % value
		elif row.key == "space_lock_distance": row.label.text = "%.2f m" % value
		elif row.key in SkipRange.LENGTHS: row.label.text = _time(int(value) * 1000)
		elif row.key in Surface.ImmersiveAdjustments.KEYS: row.label.text = "%+.1f%%" % value if value != 0 else "0.0%"
		# Modern rows fill from where the setting rests, so an unchanged one shows no fill.
		var origin := _rest_fraction(row) if row.get("card", false) else 0.0
		row.fill.visible = not is_equal_approx(fraction, origin)
		row.fill.mesh.size.x = maxf(0.001, absf(fraction - origin) * row.width)
		row.fill.position.x = row.left + (fraction + origin) * row.width / 2
		row.fill.material_override.set_shader_parameter("surface_size", row.fill.mesh.size)
		row.knob.position.x = row.left + fraction * row.width
	_refresh_slider_resets()
	var selected := str(_state.get("color_grade", {}).get("preset", "Original"))
	for name in _preset_buttons:
		_mark_choice(_preset_buttons[name], name == selected)
	for button in _buttons:
		if button.target == GRADE_PAGE_RESET:
			button.enabled = _grade_page_needs_reset()
			button.node.get_child(0).modulate = button.foreground if button.enabled else MUTED
		if not button.has("reset_key"): continue
		var shown: bool = (button.reset_key == "bar_transparency" or _state.get("has_video", false)) and not is_equal_approx(float(_state.get(button.reset_key, button.reset_value)), button.reset_value)
		button.enabled = shown
		button.node.visible = shown
		button.node.get_child(0).text = button.reset_caption if shown else ""
	screen_lock_ui.apply()
	space_lock_ui.apply()

func _set_adjustment_at(x: float) -> void:
	if screen_lock_ui.blocked(_adjust_target, _adjust_hand): return
	if space_lock_ui.blocked(_adjust_target, _adjust_hand): return
	if not _adjust_rows.has(_adjust_target): return
	var row: Dictionary = _adjust_rows[_adjust_target]
	var value := clampf(snappedf(lerpf(row.span.x, row.span.y, clampf((x - row.left) / row.width, 0, 1)), row.span.z), row.span.x, row.span.y)
	if row.key == "subtitle_distance": value = SubtitleDepth.slider_distance((x - row.left) / row.width)
	if row.key == "video_aspect_factor": value = VideoAspect.slider_value((x - row.left) / row.width)
	if row.key in Grade.INVERTED: value = Grade.slider_value(row.key, (x - row.left) / row.width)
	if _adjustment in ["screen", "photo_view"] and row.key in ["screen_distance", "screen_scale"]: value = ScreenPresets.slider_value((x - row.left) / row.width, row.span)
	if row.key in ["portrait_distance", "portrait_scale"]: value = ScreenPresets.slider_value((x - row.left) / row.width, row.span)
	if row.key == "screen_rotation" and absf(value) <= 1: value = 0.0
	if row.key == "playback_speed" and absf(value - 1.0) < 0.03: value = 1.0
	adjustment_requested.emit(row.key, value)
	refresh_values()

func _activate_adjustment(target: int) -> void:
	if _adjustment == "screen" and screen_lock_ui.activate(target): return
	_finish_adjustment()
	if target == CLOSE:
		dismiss()
		return
	if _adjustment == "screen" and target >= SCREEN_PLACEMENT_GROUP and target <= VR_RECENTER_GROUP:
		choices.reset()
		_expanded_screen_group = 0 if _expanded_screen_group == target else target
	elif target == 400:
		_adjustment = ""
	elif _adjustment == "screen" and target == VIDEO_ASPECT_LOCK:
		setting_requested.emit("video_aspect_locked", not _state.get("video_aspect_locked", false))
	elif _adjustment == "screen" and target in [VR_SPACE_LOCK_ON, VR_SPACE_LOCK_OFF] and int(_state.get("geometry", 0)) != 0:
		setting_requested.emit("space_lock", target == VR_SPACE_LOCK_ON)
	elif _adjustment == "screen" and target in [VR_GAUGES_ON, VR_GAUGES_OFF] and int(_state.get("geometry", 0)) != 0:
		setting_requested.emit("immersive_adjustment_gauges", target == VR_GAUGES_ON)
	elif _adjustment == "screen" and target == VR_RESET:
		adjustment_requested.emit("immersive_reset", true)
		adjustment_committed.emit()
	elif _adjustment == "stereo_view" and _enabled("stereo_view"):
		if target >= VIEWING_EYE and target <= VIEWING_EYE + 2:
			setting_requested.emit("viewing_eye", target - VIEWING_EYE)
		elif target == EYE_SWAP:
			action_requested.emit("eyes")
		elif target == ALIGNMENT_RESET:
			adjustment_requested.emit("stereo_reset", true)
		elif target == AUTO_VERTICAL and _state.get("auto_vertical_available", false):
			setting_requested.emit("auto_vertical", not _state.get("auto_vertical", false))
		elif target >= STEREO_FOCUS_MODE and target < STEREO_FOCUS_MODE + FOCUS_MODES.size():
			setting_requested.emit("stereo_focus_mode", target - STEREO_FOCUS_MODE)
		elif target == SPATIAL_DISPARITY and _state.get("spatial_video", false):
			setting_requested.emit("spatial_auto_disparity", not _state.get("spatial_auto_disparity", true))
	elif _adjustment == "screen" and target >= SCREEN_PRESET and target < SCREEN_PRESET + ScreenPresets.ITEMS.size() and _state.get("screen_cinema", false) and _state.get("has_video", false) and int(_state.get("geometry", 0)) == 0:
		adjustment_requested.emit("screen_preset", ScreenPresets.ITEMS[target - SCREEN_PRESET].id)
	elif _adjustment == "screen" and target >= SCREEN_EYE_LEVEL and target < SCREEN_EYE_LEVEL + EYE_LEVELS.size() and _state.get("screen_cinema", false):
		adjustment_requested.emit("screen_eye_level", EYE_LEVELS[target - SCREEN_EYE_LEVEL])
	elif _adjustment == "screen" and target in [SCREEN_PUSH, SCREEN_PUSH + 1]:
		if (target == SCREEN_PUSH + 1) != bool(_state.get("screen_push_grows", false)):
			adjustment_requested.emit("screen_push_grows", target == SCREEN_PUSH + 1)
	elif _adjustment == "screen" and target in [SCREEN_CINEMA, SCREEN_CINEMA_OFF] and _state.get("has_video", false) and int(_state.get("geometry", 0)) == 0:
		if (target == SCREEN_CINEMA) != bool(_state.get("screen_cinema", false)):
			adjustment_requested.emit("screen_cinema", target == SCREEN_CINEMA)
	elif _adjustment == "screen" and target in [SCREEN_SET_DEFAULT, SCREEN_AUTO_DEFAULT] and _state.get("has_video", false) and int(_state.get("geometry", 0)) == 0:
		if target == SCREEN_AUTO_DEFAULT: adjustment_requested.emit("screen_set_default", false)
		elif not _state.get("screen_default_locked", false): adjustment_requested.emit("screen_set_default", true)
	elif _adjustment == "screen" and target == SPATIAL_FOV and _state.get("spatial_fov_available", false):
		setting_requested.emit("spatial_match_fov", true)
	elif _adjustment == "screen" and target in [MIRROR_HORIZONTAL, MIRROR_VERTICAL, MIRROR_RESET]:
		_activate_mirror(target)
	elif _adjustment == "screen" and target in [GRIP_ROTATION_OFF, GRIP_ROTATION_ON]:
		adjustment_requested.emit("grip_rotation", target == GRIP_ROTATION_ON)
	elif _adjustment == "screen" and target == ROTATION_RESET:
		adjustment_requested.emit("screen_rotation", 0.0)
		adjustment_committed.emit()
	elif _adjustment == "screen" and target >= ROTATION_PRESET and target < ROTATION_PRESET + ROTATION_ANGLES.size() and _state.get("has_video", false) and int(_state.get("geometry", 0)) == 0 and _adjust_rows.has(452):
		adjustment_requested.emit("screen_rotation", ROTATION_ANGLES[target - ROTATION_PRESET])
		adjustment_committed.emit()
	elif editing_picture():
		if target == PICTURE_CLOSE:
			_reset_navigation()
		elif target in [PICTURE_QUALITY_TAB, PICTURE_QUALITY_TAB + 1, PICTURE_PLUGIN_TAB]:
			_picture_tab = 2 if target == PICTURE_PLUGIN_TAB else target - PICTURE_QUALITY_TAB
			_picture_advanced = false
		elif target == PICTURE_ADVANCED:
			_picture_advanced = not _picture_advanced
			_grade_page = 0
		elif target == PICTURE_CLEAR and _state.get("picture_clear_available", false):
			setting_requested.emit("clear_current_picture", true)
		elif target >= 410 and target < 410 + Grade.PRESETS.size():
			adjustment_requested.emit("grade_preset", Grade.PRESETS[target - 410])
			adjustment_committed.emit()
		elif target >= 430 and target < 433:
			_grade_page = target - 430
		elif target == 440:
			adjustment_requested.emit("grade_reset", true)
			adjustment_committed.emit()
		elif target == GRADE_PAGE_RESET and _grade_page_needs_reset():
			adjustment_requested.emit("grade_reset_page", _grade_page)
			adjustment_committed.emit()
	refresh()

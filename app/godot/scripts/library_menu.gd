extends "res://scripts/ray_menu.gd"

const Distribution := preload("res://scripts/distribution_channel.gd")

## Library: left navigation (recent, local disk, SMB, DLNA, settings), right content with sub-tabs,
## breadcrumbs and a scrolling list (ray drag anywhere on the list, or either thumbstick). Sources answer
## asynchronously through the platform's media_list(id, json) signal. Selection is controller ray + trigger only.

signal chosen(uri: String, title: String)
signal experience_opened(version: int)
signal experience_used(samples: Array)
const Experience := preload("res://scripts/builtin_experience.gd")
const StartPage := preload("res://scripts/library_start.gd")
var _start_waiting := {}
var experience := Experience.new()
var experience_seen_version := 0
var experience_tried: Array = []
var _return_to_experience := false
signal browser_opened
signal cast_requested(action: String)
var cast_state := {}
func text_entry_active() -> bool: return system_text_input.active() or (visible and not _editor.is_empty())
const CastPanel := preload("res://scripts/cast_panel.gd")
signal directory_order_changed
signal audio_import_cancelled
signal image_picker_cancelled
signal background_images_selected(files: Array)
signal background_picker_cancelled
var background_picker_mode := false
const BACKGROUND_PICKER_DONE := 987101
signal image_selected(uri: String, title: String)
var image_picker_mode := false
var selected_pdf := {}
var voice_picker_mode := false
## Single scene file pick; rides on the voice picker's single-file browsing.
signal scene_file_selected(uri: String, title: String, bytes: int)
signal scene_picker_cancelled
## A model or scene file was pressed while browsing: the scene menu asks what to do with it.
signal model_file_chosen(uri: String, title: String, bytes: int)
signal recent_model_chosen(row: Dictionary)
var scene_picker_mode := false
## Films for whole-film subtitles: a picker like the others, where several can be ticked.
var film_picker_mode := false
const FILM_PICKER_DONE := 987111
const FILM_PICKER_SCOPE := "film-picker:last-location"
var _picking_prop := false
var _image_picker_dlna_retry := {}
signal subtitle_picker_cancelled
signal subtitle_selected(uri: String, title: String, location: Dictionary)
var subtitle_picker_mode := false
const SubtitleSources := preload("res://scripts/subtitle_sources.gd")
const SubtitleFilter := preload("res://scripts/subtitle_picker_filter.gd")
var subtitle_filter := SubtitleFilter.new(self)
var _subtitle_cloud_listing := {}
signal directory_song_requested(uri: String, title: String)
signal directory_playlist_requested(files: Array)
signal directory_retry_requested(report: Dictionary)
const DirectoryMusic := preload("res://scripts/library_directory_music.gd")
var directory_music := DirectoryMusic.new(self)
signal music_requested
signal online_panoramas_requested
signal tool_requested(kind: String)
signal translation_service_changed
const ONLINE_PANORAMAS := 985002
signal music_toggle_requested
signal audio_preview_requested(uri: String, title: String)
signal audio_preview_stopped
signal audio_preview_scrubbed(token: int, position_seconds: float, active: bool)
var audio_preview_seek := preload("res://scripts/audio_preview_seek.gd").new(self)
const AUDIO_PREVIEW_BASE := 5400
var _audio_preview_rows := {}
## Inline subtitle task buttons: target -> {"operation", "id"}; up to four per drawn row.
const SUBTITLE_TASK_BASE := 5500
var _subtitle_task_buttons := {}
var _audio_preview_scope := ""
var _audio_preview_state := {}
var _audio_preview_dirty := false
signal audio_import_selected(files: Array)
var background_audio_provider: Callable
const MUSIC_OPEN := 5300
const AUDIO_IMPORT_DONE := 5301
const AUDIO_IMPORT_CANCEL := 5302
var audio_selection := {}
var audio_import_mode := false
var _audio_import_context := {}
const AudioCatalog := preload("res://scripts/background_audio_catalog.gd")
const CinemaFeature := preload("res://scripts/environments/cinema_feature.gd")
const AudioStorageView := preload("res://scripts/audio_storage_view.gd")
var _audio_storage_labels: Array[Label3D] = []
var _audio_storage_refresh := 0
signal layout_requested
signal setting_changed(key: String, value: Variant)
signal version_history_opened
signal setting_previewed(key: String, value: Variant)
signal storage_eject_requested(volume: Dictionary)
signal storage_removed(volume: Dictionary)
signal file_delete_preparing(uri: String)
signal file_deleted(uri: String)
signal file_renamed(old_uri: String, new_uri: String, title: String)
var current_file_provider: Callable
const Collections := preload("res://scripts/collection_menu.gd")
var collections := Collections.new(self)
var quick_access := preload("res://scripts/library_quick_access.gd").new(self)
const PathMenu := preload("res://scripts/library_path_menu.gd")
var path_menu := PathMenu.new(self)
var archives := preload("res://scripts/archive_panel.gd").new(self)
const FileActions := preload("res://scripts/library_file_actions.gd")
var file_actions := FileActions.new(self)

enum Section { RECENT, LOCAL, SMB, DLNA, CLOUD, SETTINGS, MEDIA_SERVER, WEB, TOOLBOX }
const NAV := ["Home", "Local files", "SMB network", "DLNA network", "Cloud drives", "Settings", "Media servers", "Web videos", "Toolbox"]
const NAV_ICONS := ["history", "device", "server", "cast", "cloud", "settings", "media_library", "globe", "toolbox"]
const NAV_ORDER := [Section.RECENT, Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD, Section.WEB, Section.MEDIA_SERVER, Section.TOOLBOX, Section.SETTINGS]
const ToolCards := preload("res://scripts/toolbox/tool_cards.gd")
const PcSetup := preload("res://scripts/toolbox/pc_setup.gd")
var pc_setup: Node
var web_video := preload("res://scripts/web_video_panel.gd").new(self)
var web_browser := preload("res://scripts/web_browser_panel.gd").new(self)
const ServerBrowser := preload("res://scripts/media_server_browser.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const FrameHitches := preload("res://scripts/frame_hitches.gd")
const SystemTextInput := preload("res://scripts/system_text_input.gd")
const ChineseInput := preload("res://scripts/chinese_input.gd")
var system_text_input := SystemTextInput.new(self)
const PicoKeyboardOutside := preload("res://scripts/pico_keyboard_outside.gd")
const StorageVolume := preload("res://scripts/storage_volume.gd")
var server_browser: RefCounted = ServerBrowser.new(self)
var reading_covers := preload("res://scripts/reading_covers.gd").new()
var local_library := preload("res://scripts/local_library_pages.gd").new(self)
const CloudAccountActions := preload("res://scripts/cloud_account_actions.gd")
var cloud_accounts: RefCounted = CloudAccountActions.new(self)
const CloudSearch := preload("res://scripts/cloud_search.gd")
var cloud_search: RefCounted = CloudSearch.new(self)
const CloudPagination := preload("res://scripts/cloud_pagination.gd")
var cloud_pagination := CloudPagination.new(self)
const CloudBrowseError := preload("res://scripts/cloud_browse_error.gd")
var cloud_error := CloudBrowseError.new(self)
const AccountPanel := preload("res://scripts/account_panel.gd")
## A sign-in page shows nothing under the eyes by itself: their dot stays on it whatever the viewer
## chose for menus, as on a browser's page.
func _eye_dot_needed(hand: String) -> bool:
	var id := int(_hover.get(hand, NONE))
	return id in [AccountPanel.WEB, AccountPanel.WEB_SCROLL] or system_text_input.mirror.points_at(self, id)

func show_typed_passwords() -> bool:
	return settings_provider.is_valid() and bool(settings_provider.call().get("show_typed_passwords", false))

func password_button(id: int, centre: Vector2, height: float, shown: bool, enabled: bool) -> void:
	_button(id, "", centre, Vector2(0.096, height), enabled, "password_visible" if shown else "password_hidden", shown)
	_tips[id] = I18n.t("Hide password" if shown else "Show password")
var account_panel: RefCounted = AccountPanel.new(self)
const Quality := preload("res://scripts/display_quality.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const WatchPalette := preload("res://scripts/watch_palette.gd")
const PlaybackMenuDepth := preload("res://scripts/playback_menu_depth.gd")
const ScreenAdjustmentGrid := preload("res://scripts/screen_adjustment_grid.gd")
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const SeekStep := preload("res://scripts/seek_step.gd")
const CaptureView := preload("res://scripts/capture_view.gd")
const SpeedHold := preload("res://scripts/speed_hold.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const SoundStage := preload("res://scripts/sound_stage.gd")
const SoundEars := preload("res://scripts/sound_ears.gd")
const SoundEarsPage := preload("res://scripts/sound_ears_page.gd")
var ears_page := SoundEarsPage.new(self)
const DanmakuForm := preload("res://scripts/danmaku_form.gd")
var danmaku_form := DanmakuForm.new(self)
const CaptureName := preload("res://scripts/capture_name.gd")
const CaptureNamePage := preload("res://scripts/capture_name_page.gd")
var name_page := CaptureNamePage.new(self)
const VideoAuto3D := preload("res://scripts/video_auto_3d.gd")
const DepthEdgeSteady := preload("res://scripts/depth_edge_steady.gd")
const DepthFullSize := preload("res://scripts/depth_full_size.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
const MatteBackend := preload("res://scripts/matte_backend.gd")
const MatteModel := preload("res://scripts/matte_model.gd")
const DepthEdgeFade := preload("res://scripts/depth_edge_fade.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const DepthSweep := preload("res://scripts/depth_sweep.gd")
const HdrToSdr := preload("res://scripts/hdr_to_sdr.gd")
const ChoiceFields := preload("res://scripts/choice_fields.gd")
var choices := ChoiceFields.new(self)
var theme_editor := preload("res://scripts/theme_editor.gd").new(self)
const VoiceManagerPanel := preload("res://scripts/narration_clone_panel.gd")
const NarrationModels := preload("res://scripts/narration_models.gd")
var voice_manager := VoiceManagerPanel.new(self)
var subtitle_queue_open := false
var _subtitle_queue_poll := 0
var _subtitle_queue_signature := ""
var _state := {}
var _voice_revision := -1
var _voice_drag := {}
const ControlsPage := preload("res://scripts/controls_page.gd")
var controls_page := ControlsPage.new(self)
var network_settings := preload("res://scripts/network_settings.gd").new(self)
var translation_settings := preload("res://scripts/translation_settings.gd").new(self)
const SETTING_TABS := ["Video", "VR subtitles", "Background", "About", "Display", "General", "Controls", "Network"]
const GENERAL_TAB := 5
const SETTING_ORDER := [GENERAL_TAB, DISPLAY_TAB, VIDEO_TAB, CONTROLS_TAB, NETWORK_TAB, ABOUT_TAB]
const CONTROLS_TAB := 6
const NETWORK_TAB := 7
const DISPLAY_TAB := 4
const VIDEO_TAB := 0
const SUBTITLES_TAB := 1
const BACKGROUND_TAB := 2
const ABOUT_TAB := 3
const WHATS_NEW := 37
const VersionHistory := preload("res://scripts/version_history.gd")
var unread_from := ""
var release_notes := preload("res://scripts/release_notes_dialog.gd").new()
## Settings are two levels deep: a tab, and the pages it links to. A page takes the place of the tabs
## with a back key and its title, so nothing unfolds between rows and Back always means one step up.
## Tools with a screen of their own (password book, voices, task list) open from a page as before.
## Optional development build links supplied by the distributor.
var development_shares: Dictionary = {}
const SETTING_PAGES := {
	"input": [GENERAL_TAB, "Keyboard and input methods"],
	"files": [GENERAL_TAB, "File browsing and management"], "previews": [GENERAL_TAB, "Prefetch file previews"],
	"privacy": [GENERAL_TAB, "Privacy settings"], "storage": [GENERAL_TAB, "Storage and cache"],
	"report": [GENERAL_TAB, "Report a problem"],
	"interface": [DISPLAY_TAB, "Interface and control bar"], "rendering": [DISPLAY_TAB, "Rendering and performance"],
	"names": [VIDEO_TAB, "Naming rule for screenshots and recordings"], "matching": [VIDEO_TAB, "Automatic mode matching"],
	"output": [VIDEO_TAB, "Picture quality and performance"], "depth": [VIDEO_TAB, "2D to 3D"],
	"alpha": [VIDEO_TAB, "Video passthrough (Alpha)"], "subtitles": [VIDEO_TAB, "Audio and subtitles"],
	"placement": [VIDEO_TAB, "Subtitle position"], "listening": [VIDEO_TAB, "Live captions"],
	"ears": [VIDEO_TAB, SoundEars.TITLE],
	"danmaku": [VIDEO_TAB, "Danmaku"], "danmaku_service": [VIDEO_TAB, "Danmaku API"],
	"speech": [VIDEO_TAB, "Speech language"], "voices": [VIDEO_TAB, "Narration models"],
	"builds": [ABOUT_TAB, "Latest development builds"], "credits": [ABOUT_TAB, "Credits"],
	"licenses": [ABOUT_TAB, "Open source licenses"]}
var settings_page := ""
## Where Back from [settings_page] leads: the tab, page and scroll it was opened from.
var _settings_from := {}
var _queue_from := 0.0             # where the page was when the subtitle task list opened over it
var _settings_place := {}          # where Settings was last left, for this run
## VR subtitle distances (metres); the text keeps its angular size at any distance.
const SubtitleDepth := preload("res://scripts/subtitle_depth.gd")
const SubtitleStyle := preload("res://scripts/subtitle_style.gd")
const VISIBLE_ROWS := 7
## A settings page up to this many rows draws every row once; scrolling then only moves them.
## Redrawing the page at each line cost Quest 3 60-75 ms frames (2026-11-12).
const FULL_LIST_ROWS := 48
const DRAG_START := 0.025          # metres of ray travel on the panel before a press becomes a drag
const STICK_DEADZONE := 0.2
const STICK_SPEED := 1.5           # visible pages per second at full deflection
const LIST_TOP := 0.33
const ROW_PITCH := 0.112
const SCROLL_HINT_PERIOD := 3.2
const SCROLL_HINT_AMPLITUDE := 0.0025
const SCROLL_HINT_GAP := 0.005
const FIELDS := ["name", "host", "user", "password"]
const FIELD_NAMES := ["Name", "Address", "User", "Password"]
const KEYS := [["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
	["a", "s", "d", "f", "g", "h", "j", "k", "l", "."], ["z", "x", "c", "v", "b", "n", "m", "-", "_", "@"]]
const SYMBOLS := [["!", "#", "$", "%", "&", "*", "(", ")", "+", "="], ["/", "\\", ":", ";", "'", "\"", ",", "?", "~", "|"],
	["[", "]", "{", "}", "<", ">", "^", "`", ".", "@"], ["-", "_", "0", "1", "2", "3", "4", "5", "6", "7"]]

# Targets (ray_menu reserves negatives).
const NAV_BASE := 10
const TAB_BASE := 20
const BACK := 30
const ADD := 31
const REFRESH := 32
const EDIT := 33
const SAVE := 40
const CANCEL := 41
const DELETE := 42
const SHIFT := 43
const BACKSPACE := 44
const SPACE := 45
const SYMBOL_LAYER := 46
const GRANT := 47
const CLEAR_HISTORY := 49
const ALL_FILES := 34
const CLOUD_ACCOUNTS := 35
const CLOUD_PREVIOUS := 80
const CLOUD_NEXT := 81
const RESTART_APP := 82
const QUIT_APP := 83
const RECENT_PREVIOUS := 84
const RECENT_NEXT := 85
const USB_STORAGE := 86
const EJECT_STORAGE := 87
const SCROLLBAR := 48
const CRUMB_BASE := 50
const FILTER_BASE := 70
const MEDIA_FILTERS := ["All", "Video", "Images"]
const FOLDER_FILTER := 3 # Keep existing video/image filter IDs and saved positions stable.
const MUSIC_FILTER := 5
const BOOK_FILTER := 4 # Books open in the reading mode; they are their own kind of file.
const MODEL_FILTER := 6 # Model files and recently viewed models.
const LAST_FILTER := MODEL_FILTER
const ImageInfo := preload("res://scripts/image_info.gd")
const DirectoryArtwork := preload("res://scripts/library_directory_artwork.gd")
const ThumbnailPrefetch := preload("res://scripts/library_thumbnail_prefetch.gd")
const MediaLocation := preload("res://scripts/media_location.gd")
const DiscTitles := preload("res://scripts/disc_titles.gd")
const Presentation := preload("res://scripts/library_presentation.gd")
const VIEW_LIST := 88
const VIEW_GRID := 89
const EXPAND_LIBRARY := 90
const STORAGE_ROOT := 91
const RETRY_USB := 92
const TAKEOVER_USB := 93
const EDITOR_SYSTEM_KEYBOARD := 94
const SIBLING_PREVIOUS := 95
const SIBLING_NEXT := 96
const EDITOR_REVEAL := 97
const MUSIC_ENTRY_X := -0.48
var _usb_takeover_pending := false
const USB_RECONNECT := "USB drive changed; open it again from Local files"
const USB_BUSY_EJECT := "USB device is in use; eject it in system settings, then retry"
var view_mode := "grid"
var _position_to_restore := {}
## Set while closing a film reopens the list: it is already at the file that was playing.
var returning_from_playback := false
var _return_uri := ""
var _cloud_requested_position := {}
## File content shares one grid/list preference; settings and entry pages keep their own layout.
const COLS := 4
const GRID_LINES := 3
const RECENT_PAGE_SIZE := COLS * GRID_LINES
const TILE_SIZE := Vector2(0.3, 0.27)
const COMPACT_EDIT_TILE_HEIGHT := 0.235
const GRID_PITCH := Vector2(0.33, 0.29)
const GRID_TOP := 0.375
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const COVER_BYTES := 2 * 1024 * 1024
static var FOLDER: Color:
	get: return UiTheme.color("folder")
const ROW_BASE := 100
const FIELD_BASE := 200
const KEY_BASE := 300

var catalog: RefCounted            # recent files
var platform: Object               # QuestPlayer singleton or a test double
var settings_provider: Callable    # -> {"profile", "profiles", "output_width", "version"}

var section := Section.RECENT:
	set(value):
		# Main can open settings directly, without activating a sidebar button.
		if section == Section.MEDIA_SERVER and value != section: server_browser.leave_section()
		if section == Section.SMB and value != section: _cancel_smb_connect()
		if value != section:
			collections.choosing_source = false
			_return_to_experience = false
		section = value
var tab := 0
var scroll := 0.0                  # first visible line; fractional while moving, settles on a whole line
var _choice_press := {}            # hand, y, scroll of a press that a settings control holds
var _drag := {}                    # hand, target, start_y, start_scroll, moved, last, at_us, velocity
var _fling := 0.0                  # lines per second left by a released drag
var _stick_ms := -1000             # last thumbstick scroll; the list settles once the stick is released
var _list: Node3D                  # drawn rows; moved for fractional scrolling
var _row_records := {}             # recycled lists: row index -> buttons and nodes it drew
var _bar_thumb: MeshInstance3D
var _settings_scroll_hint: MeshInstance3D
var _settings_scroll_hint_y := 0.0
var _settings_scroll_hint_time := 0.0
var focus_index := 0 # Desktop keyboard preview only.
var rows: Array[Dictionary] = []
var _media_filter_location := ""
var media_browse_intent := 0
var media_filter := 0:
	set(value):
		media_filter=clampi(value,0,LAST_FILTER)
		_media_filter_location=_media_filter_scope()
var status := ""                   # English; shown through I18n
var _pending := {}                 # request id -> kind
var _local_entries: Array = []
var _local_stack: Array = []       # [{id, title}] from a storage volume down to the open folder
var _local_all_files := true       # the last listing could read the whole disk
var _local_grant_pending := false
var _local_volumes: Array = []
var _local_eject_pending := ""
var _local_release_notice := ""
var _storage_stop_pending := {}
var _storage_stop_targets: Array = []
var _storage_stop_failures: Array[String] = []
var _smb_servers: Array = []
var _smb_found: Array = []
var _smb_server := ""
var _smb_path := ""
var _smb_entries: Array = []
var _smb_connect := {}
var _smb_auth_request := -1
var _dlna_servers: Array = []
var _dlna_stack: Array = []        # [{id, title}] containers from the server root
var _dlna_server := ""
var _dlna_entries: Array = []
var _cloud_stack: Array = []
var _cloud_entries: Array = []
var _cloud_setup := false
var _cloud_page := 0 # zero-based, committed only after a successful response
var _recent_page := 0
var _recent_count := 0
var _recent_all_rows: Array[Dictionary] = []
var _cloud_requested_page := 0
var _cloud_offsets: Array[int] = [0]
var _cloud_next := -1
var _cloud_total := -1
var _cloud_page_size := 48
var _cloud_busy := false
var _cloud_location := ""
var _cloud_positions := {}
var _cloud_requested_scroll := 0.0
var _folder_positions := {}
const BrowseMemory := preload("res://scripts/directory_browse_memory.gd")
var browse_memory := BrowseMemory.new()
var _browse_revision := 0
var _browse_save_at := 0
var _browse_save_scope := ""
var _browse_loaded_scope := ""
var _browse_focus := {}
var _browse_cloud_restore := {}
var _browse_expired_page := false
var restore_directory_position := true
var _browse_return_restore := false
const BROWSE_POSITION_HINT := "Resume where you left off, separately for each folder and file type filter. When off, folders open at the top; returning to a parent keeps its position. Position memory follows history privacy settings."
const AlphaEdgeSettings := preload("res://scripts/alpha_edge.gd")
const AUTO_PASSTHROUGH_HINT := "Automatically enable passthrough when the filename contains alpha or passthrough. When off, you can enable it manually from the playback menu."
var _restore_folder_key := ""
## Folders beside the open one, in the order the parent listed them, and where that parent was.
var _siblings: Array = []
var _siblings_owner: Array = []
var _editor := {}                  # SMB or DLNA server; empty when not editing
var _editor_system_keyboard := false
var _editor_revealed := false
var _field := 1
var _shift := false
var _symbols := false
var _side: Node3D                  # navigation column, angled towards the viewer
var _covers := {}                  # Other cover URLs -> HTTPRequest while downloading
var directory_artwork := DirectoryArtwork.new()
var thumbnail_prefetch := ThumbnailPrefetch.new(self)
var _thumbnail_reading := false
var _thumbnail_indicator: MeshInstance3D
var _folder_covers := preload("res://scripts/library_folder_cover_fetch.gd").new(self)
var _manual_refresh_start := false
var _manual_refresh_id := -1
var _manual_refresh_scope := ""

## The browser stays a child of the transport while expanded. Data and requests remain shared.
var compact := false
var playback_expanded := false
var playback_controls_pose: Variant = null
var _compact_server_context := {}
var _compact_server_entries: Array = []
var _layout_anchor := {}
var _layout_scroll := 0.0
var _playback_context := {}
const COMPACT_SIZE := Vector2(1.16, 0.84)
const CONTEXT_FIELDS := ["section", "media_filter", "media_browse_intent", "_local_stack", "_local_entries", "_smb_server", "_smb_path", "_smb_entries",
	"_dlna_server", "_dlna_stack", "_dlna_entries", "_cloud_stack", "_cloud_entries", "_cloud_page", "_cloud_offsets", "_cloud_next", "_cloud_total", "_cloud_page_size", "_cloud_location", "_recent_page"]
const SEARCH_FIELDS := ["active", "editing", "query", "scope", "kind", "path", "entries", "cursors", "page", "next_cursor", "committed_request", "limited"]

func remember_playback_context(uri: String = "") -> void:
	_playback_context = {"anchor": capture_position(), "search": {}, "uri":uri, "location":_filter_location(), "photo_directory":photo_directory_context(), "cloud_paging": cloud_pagination.snapshot()}
	if section == Section.MEDIA_SERVER and server_browser.server.get("provider") == "komga":
		_playback_context.shelf = server_browser.reading_context()
	if section == Section.RECENT: _playback_context.home_tab = collections.home_tab
	for key in CONTEXT_FIELDS:
		var value: Variant = get(key)
		_playback_context[key] = value.duplicate(true) if value is Array or value is Dictionary else value
	if cloud_search.active:
		for key in SEARCH_FIELDS:
			var value: Variant = cloud_search.get(key)
			_playback_context.search[key] = value.duplicate(true) if value is Array or value is Dictionary else value

func set_compact(value: bool, restore_playback: bool = false) -> void:
	if restore_playback: _return_to_experience = false
	# A resumed layout may reapply the current mode while authentication is open.
	if account_panel.view == "web" and value == compact and not restore_playback: return
	if archives.browsing: restore_playback = false
	if value:
		server_browser.sort_query.clear()
		server_browser.detail_actions = ""
	if section == Section.SETTINGS: _keep_settings_place()
	var keep_current_visible := _current_file_visible()
	var anchor := _position_to_restore.duplicate(true) if not _position_to_restore.is_empty() else capture_position()
	# Closing the player returns to the list the film came from. Without a remembered one (cast,
	# external open, a cleared history) the library stays where it was last browsed, never the home page.
	if restore_playback and not _playback_context.is_empty():
		if _playback_context.has("shelf"): server_browser.restore_reading(_playback_context.shelf)
		if _playback_context.has("home_tab"): collections.home_tab = _playback_context.home_tab
		for key in CONTEXT_FIELDS:
			var stored: Variant = _playback_context[key]
			set(key, stored.duplicate(true) if stored is Array or stored is Dictionary else stored)
		cloud_pagination.restore(_playback_context.get("cloud_paging", {}))
		anchor = _playback_context.anchor.duplicate(true)
		for key in _playback_context.search:
			var stored: Variant = _playback_context.search[key]
			cloud_search.set(key, stored.duplicate(true) if stored is Array or stored is Dictionary else stored)
		_media_filter_location = _media_filter_scope()
	compact = value
	if pc_setup and (compact or section != Section.TOOLBOX): pc_setup.leave_setup()
	if compact and section == Section.TOOLBOX: section = Section.RECENT
	if section == Section.MEDIA_SERVER: server_browser.forget_section()
	_drag = {}; _fling = 0.0; _hover.clear()
	file_actions.reset(); choices.reset(); controls_page.reset(); account_panel.close(); _editor = {}; cloud_accounts.mode = ""
	if compact and section == Section.MEDIA_SERVER and server_browser.view == "detail":
		_compact_server_context = server_browser.context_state()
		server_browser.entries = server_browser.playback_entries().duplicate(true)
		_compact_server_entries = server_browser.entries.map(func(item): return str(item.get("id", "")))
		server_browser.view = "scenes"; server_browser.keyboard = ""
	elif not compact and not _compact_server_context.is_empty():
		if section == Section.MEDIA_SERVER and server_browser.view == "scenes" and server_browser.query == _compact_server_context.query and server_browser.entries.map(func(item): return str(item.get("id", ""))) == _compact_server_entries:
			server_browser.restore_context(_compact_server_context)
			anchor = _compact_server_context.position
		_compact_server_context = {}; _compact_server_entries = []
	_position_to_restore = anchor
	refresh()
	if keep_current_visible and not _current_file_visible():
		_reveal_current_file(false)
		anchor = capture_position()
	_layout_anchor = anchor; _layout_scroll = scroll
	# Search resolution can open a file before its containing folder has ever been listed.
	if not archives.browsing and compact and platform and rows.is_empty() and section == Section.CLOUD and not cloud_search.active and not _cloud_stack.is_empty() and cloud_pagination.mode == "paged" and cloud_error.detail.is_empty():
		_load_cloud(false, false, _cloud_page)
		refresh()

func show_playback_files(restore_playback: bool = false, cursor: Dictionary = {}) -> void:
	_return_uri = str(current_file_provider.call()) if current_file_provider.is_valid() else _return_uri
	if preload("res://scripts/pdf_pages.gd").container_page(_return_uri): archives.resume(_return_uri)
	set_compact(true, restore_playback)
	if archives.browsing:
		_reveal_current_file(false)
		_layout_anchor = capture_position(); _layout_scroll = scroll
		return
	if section == Section.RECENT:
		var index := _current_file_index(_recent_all_rows)
		if index >= 0 and _recent_page != index / _recent_page_size():
			_recent_page = index / _recent_page_size()
			_position_to_restore = {}
			refresh()
	# Only move the viewport when navigation has carried the current item off screen.
	_reveal_current_file(false)
	if section == Section.CLOUD and cloud_pagination.mode == "paged" and _current_file_index(rows) < 0 and not cursor.is_empty() \
		and str(cursor.get("path", "")) == _cloud_path() and str(cursor.get("order", "")) == file_actions.cloud_order():
		var offsets: Array = cursor.get("offsets", [])
		var page := offsets.find(int(cursor.get("offset", -1)))
		if page >= 0:
			_cloud_offsets.assign(offsets)
			cloud_pagination.restore_size = int(cursor.get("page_size", 48))
			_load_cloud(false, false, page)
			_cloud_requested_position = {"key":_return_uri,"index":0}
			refresh()
	# An unlisted cloud folder finishes loading after the playback list opens.
	if section == Section.CLOUD and _cloud_busy and current_file_provider.is_valid():
		var uri := str(current_file_provider.call())
		if not uri.is_empty():
			_cloud_requested_position = {"key": uri, "index": _first_line() * _cols()}
	_layout_anchor = capture_position(); _layout_scroll = scroll
	if not _playback_context.is_empty():
		_playback_context.anchor = _layout_anchor.duplicate(true)
		_playback_context._recent_page = _recent_page

func _current_file_index(entries: Array) -> int:
	var uri := str(current_file_provider.call()) if current_file_provider.is_valid() else ""
	if uri.is_empty(): return -1
	for index in entries.size():
		var row: Dictionary = entries[index]
		if str(row.get("uri", row.get("scene", {}).get("uri", ""))) == uri: return index
	return -1

func _current_file_visible() -> bool:
	if not browser_content(): return false
	var index := _current_file_index(rows)
	return index >= _first_line() * _cols() and index < (_first_line() + _lines()) * _cols()

func _reveal_current_file(at_top: bool = true) -> void:
	if not browser_content(): return
	var index := _current_file_index(rows)
	if index < 0: return
	var line := float(index / _cols())
	_position_to_restore = {}
	_drag = {}; _fling = 0.0
	_set_scroll(line if at_top else clampf(scroll, line - _lines() + 1, line), false)

func hide_for_layout() -> void:
	_position_to_restore = capture_position() if browser_content() else {}
	if browser_content() and is_equal_approx(scroll, _layout_scroll) and rows.slice(_first_line() * _cols(), (_first_line() + 1) * _cols()).any(func(row): return Presentation.key(row) == str(_layout_anchor.get("key", ""))):
		_position_to_restore = _layout_anchor.duplicate(true)
	_save_folder_position()
	_drag = {}; _fling = 0.0; server_browser.gallery.capture.clear()
	super.dismiss()

func composition_root() -> Node3D:
	return get_parent() as Node3D if compact or playback_expanded else self

func _align_playback_panel() -> void:
	if not (compact or playback_expanded) or not get_parent().has_method("has_expanded_library"): return
	var controls: Node3D = get_parent()
	var bounds := panel_bounds()
	# The quick-access list hangs off the right edge without recentring the file window.
	if quick_access.shown(): set_meta("subtitle_anchor_bounds", quick_access.anchor(bounds))
	elif has_meta("subtitle_anchor_bounds"): remove_meta("subtitle_anchor_bounds")
	if controls._layout_eye != null and controls.arrange_library(self, bounds): return
	if compact:
		transform = Transform3D(Basis.IDENTITY, Vector3(0, 0.72, 0))
		return
	var top: float = controls._backdrop.position.y + controls._backdrop.mesh.size.y * 0.5
	for button in controls._buttons:
		if button.node.visible:
			top = maxf(top, controls.to_local(button.node.global_position).y + button.rect.size.y * 0.5)
	# Keep the library's floating actions clear of the transport; its status row is shared.
	var bottom: float = _backdrop.position.y - _backdrop.mesh.size.y * 0.5 - 0.14
	transform = Transform3D(Basis.IDENTITY, Vector3(0, top + 0.08 - bottom, 0))

func has_pointer_capture() -> bool:
	return holding() or footer_captured() or (path_menu.present and path_menu.open) or not release_notes.capture.is_empty() or not theme_editor.capture.is_empty() or not web_browser.hand.is_empty() or not _voice_drag.is_empty() or not audio_preview_seek.capture.is_empty() or not _drag.is_empty() or not choices.capture.is_empty() or not account_panel.web_hand.is_empty()

func _place_device_status(centre: Vector2) -> void:
	if release_notes.opened or theme_editor.opened or compact or playback_expanded:
		if device_status: device_status.visible = false
		return
	super(centre)
	device_status.visible = true

func refresh_session_controls(force: bool = false) -> void:
	if release_notes.opened or web_browser.active(): return
	if compact or playback_expanded: return
	super(force)
	if quest_hybrid and device_status and music_quick and music_quick.active:
		quest_hybrid.sync_footer(self)

func refresh_background_audio() -> void:
	var state: Dictionary = background_audio_provider.call() if background_audio_provider.is_valid() else {}
	directory_music.sync_playback(state)
	if audio_import_mode:
		if has_pointer_capture(): _audio_preview_dirty = true
		else: refresh_music_quick_controls()
		return
	if music_quick and music_quick.expanded:
		refresh_music_quick_controls(); return
	for button in _buttons:
		if button.target == MUSIC_OPEN:
			button.base_color = SELECTED if state.get("audio_active", false) else TILE
			button.node.material_override.set_shader_parameter("surface_color", button.base_color)
			_tips[MUSIC_OPEN] = I18n.t("Music")

func toggle() -> void:
	if visible:
		dismiss()
	elif _return_to_experience and experience_open():
		visible = true
		set_compact(compact, true)
	else:
		_browse_return_restore = false
		var anchor := (_position_to_restore.duplicate(true) if not _position_to_restore.is_empty() else capture_position()) if restore_directory_position or compact or returning_from_playback else {}
		# The folder's saved place is where the first film was opened. After playing on through the
		# next episodes it would win over the one just watched (user, 2026-12-26).
		var scoped := not compact and not returning_from_playback and not _browse_scope().is_empty()
		var saved: Dictionary = browse_memory.lookup(_browse_scope(), _browse_network()) if scoped and restore_directory_position else {}
		if scoped: anchor = saved.get("position", {}) if section == Section.CLOUD and not archives.browsing else saved
		var recent_page := _recent_page
		visible = true; _reset_navigation(); _recent_page = recent_page; _position_to_restore = anchor; refresh()
		if not archives.browsing and scoped and section == Section.CLOUD and platform and cloud_pagination.mode == "paged" and int(saved.get("page", 0)) != _cloud_page:
			_load_cloud(); refresh()
		if returning_from_playback: _browse_activity()

func dismiss() -> void:
	_editor_revealed = false
	collections.revealed = false
	directory_music.cancel_selection()
	if path_menu.open: path_menu.close()
	thumbnail_prefetch.cancel()
	if release_notes.opened: release_notes.close(self); return
	_cancel_smb_connect(false)
	if theme_editor.opened: theme_editor.close(false)
	# Website authentication is a modal workflow. Losing focus, an outside ray or
	# another controls toggle must not discard a phone/MFA step in progress.
	if account_panel.view == "web":
		account_panel.web_cancel()
		return
	if pc_setup: pc_setup.leave_setup()
	web_browser.close()
	if voice_picker_mode: finish_voice_picker(); return
	archives.hide()
	# The page stays for the next opening: a setting is often changed, looked at and changed again.
	if section == Section.SETTINGS: _confirm = ""
	file_actions.return_from_settings(false)
	if voice_manager.opened: voice_manager.close()
	_voice_drag.clear()
	network_settings.leave()
	system_text_input.cancel()
	if settings_page == DanmakuForm.PAGE: danmaku_form.shut()
	name_page.hush()
	_stop_audio_preview()
	var cancel_audio := audio_import_mode
	var cancel_subtitle := subtitle_picker_mode
	var cancel_background := background_picker_mode
	var cancel_image := image_picker_mode
	collections.selection.clear()
	if cloud_error.opened: cloud_error.close(); _rebuild_rows()
	var anchor := capture_position() if browser_content() else {}
	if visible and browser_content() and not _playback_context.has("shelf") and _playback_context.get("location", "") == _filter_location():
		remember_playback_context(str(_playback_context.get("uri", "")))
	_save_folder_position()
	# Manual filters belong to this visit, not the next browser session.
	if not archives.browsing: media_browse_intent=0; media_filter=0
	cloud_search.close()
	controls_page.reset()
	file_actions.reset()
	choices.reset()
	account_panel.close()
	server_browser.cancel()
	_cancel_cloud()
	reading_covers.cancel(platform)
	_position_to_restore = anchor
	super()
	if cancel_audio or cancel_subtitle or cancel_image:
		_restore_audio_import_context()
		if cancel_audio: audio_import_cancelled.emit()
		elif cancel_subtitle: subtitle_picker_cancelled.emit()
		elif cancel_background: background_picker_cancelled.emit()
		else: image_picker_cancelled.emit()
	composition_layout_changed.emit()

## Ordinary browsing: no picker is choosing a file for something else.
func _file_browsing_plain() -> bool:
	return not (image_picker_mode or audio_import_mode or subtitle_picker_mode or voice_picker_mode or scene_picker_mode)

func _voice_sample_source(row: Dictionary) -> bool:
	if film_picker_mode: return file_actions.subtitle_film(row)
	if scene_picker_mode:
		if _picking_prop:
			return row.get("kind", "") == "scene" and preload("res://scripts/scene_import/scene_props_library.gd").viewable(str(row.get("title", "")), str(row.get("uri", "")))
		return row.get("kind", "") == "scene" and preload("res://scripts/scene_import/scene_import_library.gd").supported(str(row.get("title", "")), str(row.get("uri", "")))
	return row.get("kind", "video") in ["video", "audio"]

func begin_scene_picker(for_prop: bool = false) -> void:
	if audio_import_mode or subtitle_picker_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	_picking_prop = for_prop
	voice_picker_mode = true; scene_picker_mode = true; voice_manager.opened = false
	_open_picker_location(SCENE_PICKER_SCOPE)
	_start_file_picker()

func begin_film_picker() -> void:
	if audio_import_mode or subtitle_picker_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	translation_settings.leave()
	voice_picker_mode = true; film_picker_mode = true; voice_manager.opened = false
	_open_picker_location(FILM_PICKER_SCOPE)
	# The last pick was gone from its folder: start from the drive, not from that folder again.
	if section == Section.CLOUD and _film_moved(): _cloud_stack.resize(mini(_cloud_stack.size(), 1))
	_start_file_picker()

func _film_moved() -> bool:
	var report: Dictionary = settings_provider.call().get("subtitle_defaults", {}).get("subtitle_tasks", {}) if settings_provider.is_valid() else {}
	return str(report.get("add_error", "")) in preload("res://scripts/subtitle_tasks.gd").MOVED

## Back on the subtitle page, with the ticked films or with none when cancelled.
func finish_film_picker(films: Array = []) -> void:
	if not films.is_empty(): _remember_picker_location(FILM_PICKER_SCOPE)
	_restore_audio_import_context()
	# The tool asks for no listing of its own: what the picker's last one said would stay on it.
	status = ""
	translation_settings.open()
	if films.is_empty(): refresh()
	else: setting_changed.emit("subtitle_task_files", films)

func begin_voice_picker() -> void:
	if audio_import_mode or subtitle_picker_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	voice_picker_mode = true; voice_manager.opened = false
	_start_file_picker()

func finish_voice_picker(uri: String = "", title: String = "", bytes: int = -1) -> void:
	if film_picker_mode: finish_film_picker(); return
	if scene_picker_mode:
		if not uri.is_empty(): _remember_picker_location(SCENE_PICKER_SCOPE)
		_restore_audio_import_context()
		if uri.is_empty(): scene_picker_cancelled.emit()
		else: scene_file_selected.emit(uri, title, bytes)
		refresh(); return
	_restore_audio_import_context()
	voice_manager.opened = true
	if not uri.is_empty(): voice_manager.sample.selected(uri, title)
	else: voice_manager.sample.reset(); voice_manager.library = true; voice_manager.command({"operation": "list"})
	refresh()

func begin_audio_import() -> void:
	if audio_import_mode or subtitle_picker_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	audio_import_mode = true
	_start_file_picker()

func _capture_file_picker_context() -> void:
	_audio_import_context = {"anchor": capture_position(), "editing": file_actions.enabled, "view_mode": view_mode}
	for key in CONTEXT_FIELDS:
		var value: Variant = get(key)
		_audio_import_context[key] = value.duplicate(true) if value is Array or value is Dictionary else value
	_cancel_cloud()
	for id in _pending.keys():
		if _pending[id] in ["local", "smb_browse", "smb_servers", "dlna_browse", "dlna_servers", "dlna_discover", "dlna_picker_resume"]: _pending.erase(id)

func begin_image_picker() -> void:
	if subtitle_picker_mode or audio_import_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	image_picker_mode = true
	_open_picker_location(ImagePickerLocation.SCOPE)
	_start_file_picker()

## Opens a picker in the folder its last pick came from.
func _open_picker_location(scope: String) -> void:
	_image_picker_dlna_retry.clear()
	var saved := browse_memory.lookup(scope, false)
	if saved.is_empty(): saved = browse_memory.lookup(scope, true)
	var location := ImagePickerLocation.clean(saved.get("picker_location"))
	if not location.is_empty():
		section = {"local": Section.LOCAL, "smb": Section.SMB, "dlna": Section.DLNA, "cloud": Section.CLOUD}[location.source]
		match section:
			Section.LOCAL: _local_stack.assign(location.folders)
			Section.SMB: _smb_server = location.server; _smb_path = location.path
			Section.DLNA:
				_dlna_server = location.server; _dlna_stack.assign(location.folders)
				_image_picker_dlna_retry = {"server": _dlna_server, "object": str(_dlna_stack.back().id) if not _dlna_stack.is_empty() else "0", "attempted": false}
			Section.CLOUD: _cloud_stack.assign(location.folders)
	# Reload the saved route, not cached rows from the underlying video browser.
	_local_entries = []; _smb_entries = []; _dlna_entries = []; _cloud_entries = []
	_position_to_restore = {}; _layout_anchor = {}; _return_uri = ""; _restore_folder_key = ""

func begin_background_picker() -> void:
	begin_image_picker()
	if image_picker_mode: background_picker_mode = true; refresh()

const ImagePickerLocation := preload("res://scripts/image_picker_location.gd")
const SCENE_PICKER_SCOPE := "scene-picker:last-location"

func _image_picker_dlna_matches() -> bool:
	return image_picker_mode and section == Section.DLNA and _image_picker_dlna_retry.get("server", "!") == _dlna_server \
		and _image_picker_dlna_retry.get("object", "!") == (str(_dlna_stack.back().id) if not _dlna_stack.is_empty() else "0")

func _remember_image_picker_location() -> void:
	_remember_picker_location(ImagePickerLocation.SCOPE)

func _remember_picker_location(scope: String) -> void:
	var location := {}
	match section:
		Section.LOCAL: location = {"source": "local", "folders": _local_stack}
		Section.SMB: location = {"source": "smb", "server": _smb_server, "path": _smb_path}
		Section.DLNA: location = {"source": "dlna", "server": _dlna_server, "folders": _dlna_stack}
		Section.CLOUD: location = {"source": "cloud", "folders": _cloud_stack}
	location = ImagePickerLocation.clean(location)
	if not location.is_empty():
		browse_memory.remember(scope, section != Section.LOCAL, {"picker_location": location}, _browse_revision)
		browse_memory.flush()

func begin_subtitle_picker(location: Dictionary = {}, filename: String = "") -> void:
	if subtitle_picker_mode or audio_import_mode or image_picker_mode or voice_picker_mode: return
	_capture_file_picker_context()
	subtitle_picker_mode = true
	subtitle_filter.reset(filename)
	_subtitle_cloud_listing = {}
	section = {"local": Section.LOCAL, "smb": Section.SMB, "cloud": Section.CLOUD}.get(str(location.get("source", "")), Section.LOCAL)
	_local_stack.assign(_subtitle_folders(location.get("local", [])))
	_cloud_stack.assign(_subtitle_folders(location.get("cloud", [])))
	_smb_server = str(location.get("server", "")).left(128)
	_smb_path = str(location.get("path", "")).left(4096)
	_local_entries = []; _cloud_entries = []; _smb_entries = []
	_start_file_picker()

static func _subtitle_folders(value: Variant) -> Array:
	var folders: Array = []
	if not value is Array or value.size() > 64: return folders
	for row in value:
		if not row is Dictionary or not row.get("id") is String or str(row.id).length() > 4096: return []
		folders.append({"id": str(row.id), "title": str(row.get("title", "")).left(160), "cloud_id": str(row.get("cloud_id", "")).left(128)})
	return folders

func subtitle_picker_location() -> Dictionary:
	return {"source": {Section.LOCAL: "local", Section.SMB: "smb", Section.CLOUD: "cloud"}.get(section, "local"),
		"local": _subtitle_folders(_local_stack), "cloud": _subtitle_folders(_cloud_stack), "server": _smb_server, "path": _smb_path}

func _navigation_items() -> Array:
	return NAV_ORDER

func _picker_sections() -> Array:
	if subtitle_picker_mode or film_picker_mode: return [Section.LOCAL, Section.SMB, Section.CLOUD]
	return [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD]

func _start_file_picker() -> void:
	if _local_path() == Experience.FOLDER: _local_stack.clear(); _local_entries.clear()
	media_browse_intent=0
	audio_selection.clear()
	collections.selection.clear(); file_actions.reset(); file_actions.enabled = false
	cloud_search.close(); choices.reset(); account_panel.close()
	if section not in _picker_sections(): section = Section.LOCAL
	media_browse_intent = 2 if image_picker_mode else 0
	media_filter = media_browse_intent; view_mode = str(_audio_import_context.get("view_mode", "grid")) if image_picker_mode else "list"; scroll = 0
	_load_section(); refresh()

func _restore_audio_import_context() -> void:
	subtitle_filter.reset()
	if image_picker_mode and archives.pdf: archives.close()
	_stop_audio_preview()
	audio_import_mode = false
	subtitle_picker_mode = false
	image_picker_mode = false
	background_picker_mode = false
	voice_picker_mode = false
	scene_picker_mode = false
	film_picker_mode = false
	_picking_prop = false
	_image_picker_dlna_retry.clear()
	audio_selection.clear()
	_cancel_cloud()
	for id in _pending.keys():
		if str(_pending[id]) in ["local", "smb_browse", "smb_servers", "dlna_browse", "dlna_servers", "dlna_discover", "dlna_picker_resume"]: _pending.erase(id)
	for key in CONTEXT_FIELDS:
		if _audio_import_context.has(key): set(key, _audio_import_context[key])
	file_actions.enabled = bool(_audio_import_context.get("editing", false))
	view_mode = str(_audio_import_context.get("view_mode", "grid"))
	_position_to_restore = _audio_import_context.get("anchor", {}).duplicate(true)
	_audio_import_context.clear()
	_rebuild_rows()

func _on_choice_changed(key: String, value: Variant) -> void:
	if key == PcSetup.BITRATE:
		if pc_setup and pc_setup.state == "apps": pc_setup._setting(key,value)
		return
	if key == UiTheme.EDIT_CUSTOM: theme_editor.open(); return
	if voice_manager.sample.choose(key, value): return
	if controls_page.choose(key, value): return
	if network_settings.choose(key, value): return
	if ears_page.choose(key, value) or name_page.choose(key, value): return
	if translation_settings.choose(key, value): return
	setting_changed.emit(key, value)
	if key.begins_with("listening_") and section == Section.TOOLBOX and speech_page(): translation_settings.home.speech_chosen()

func _ready() -> void:
	super()
	partial_repaints = true
	experience.prepare()
	choices.changed.connect(_on_choice_changed)
	choices.previewed.connect(func(key, value):
		if key == PcSetup.BITRATE: return
		if not voice_manager.sample.preview(key, value): setting_previewed.emit(key, value))
	_side = Node3D.new()
	_side.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(24)), Vector3(-0.84, 0, 0.1))
	add_child(_side)
	if platform and platform.has_signal("media_list"):
		platform.connect("media_list", _on_media_list)
	if OS.has_feature("pico"):
		var keyboard_outside := PicoKeyboardOutside.new()
		keyboard_outside.menu = self
		keyboard_outside.platform = platform
		add_child(keyboard_outside)

## PICO: a system keyboard text session is open (see pico_keyboard_outside.gd).
func system_keyboard_editing() -> bool:
	if system_text_input.active() and not system_text_input.custom: return true
	if web_browser.active() and (web_browser.window_state(web_browser.focused_window).get("editing", false) or web_browser.keyboard_visible(web_browser.focused_window)): return true
	return account_panel.active() and account_panel.view == "web" and account_panel.data.get("web", {}).get("editing", false)

## Ends the system keyboard session the same way B does; returns which one it closed.
func dismiss_system_keyboard() -> String:
	if system_text_input.active(): system_text_input.cancel("", true); return "text"
	if web_browser.active() and (web_browser.window_state(web_browser.focused_window).get("editing", false) or web_browser.keyboard_visible(web_browser.focused_window)):
		platform.web_browser_input("close", ""); return "web"
	if account_panel.active() and account_panel.view == "web" and account_panel.data.get("web", {}).get("editing", false):
		account_panel.web_action("keyboard_close"); return "account"
	return ""

func attach_platform(value: Object) -> void:
	if platform != value: collections.source_accounts.clear()
	platform = value
	file_actions.sync_platform()
	if platform and platform.has_signal("media_list") and not platform.is_connected("media_list", _on_media_list):
		platform.connect("media_list", _on_media_list)
	# Deferred: a resume refresh must not build meshes before the GL context is current (see Main).
	if platform and platform.has_signal("android_lifecycle") and not platform.is_connected("android_lifecycle", _on_android_lifecycle):
		platform.connect("android_lifecycle", _on_android_lifecycle, CONNECT_DEFERRED)
	if PlatformMethods.supports(platform, "media_local_refresh_storage"):
		platform.media_local_refresh_storage()

func _on_android_lifecycle(state: String) -> void:
	if state == "pause" and (_editor_revealed or account_panel.revealed or collections.revealed):
		_editor_revealed = false
		collections.revealed = false
		account_panel.revealed = false
		if visible: refresh()
	if state in ["pause", "resume"]:
		server_browser.artwork.foreground = state == "resume"
		if state == "pause": server_browser.artwork.stop()
	if state == "resume" and web_browser.active(): platform.web_browser_action("resume")
	if state == "resume" and _local_grant_pending:
		_local_grant_pending = false
		if section == Section.LOCAL and not account_panel.active():
			_load_section()
			refresh()
	if account_panel.active():
		account_panel.lifecycle(state)
		return
	if state == "resume" and server_browser.setup:
		server_browser.setup = false
		if section == Section.MEDIA_SERVER:
			server_browser.load_servers()
			refresh()
	if state == "resume" and _cloud_setup:
		cloud_accounts.changed()

func _reset_navigation() -> void:
	controls_page.reset()
	choices.reset()
	_recent_page = 0
	_drag = {}
	_fling = 0.0
	scroll = 0.0
	focus_index = 0

# --- scrolling: ray drag on the list, thumbsticks, fling ------------------------------------------

## Point on the panel plane (local), even outside any button; null when the ray misses the plane.
func _plane_point(origin: Vector3, direction: Vector3) -> Variant:
	return project_pointer(origin, direction, Transform3D.IDENTITY)

func _row_target(target: int) -> bool:
	# The provider choice grid draws every row on one page, more than the list's drawn slots.
	var slots := maxi(_drawn_slots(), rows.size()) if account_panel.active() and account_panel.view == "choose" else _drawn_slots()
	return target >= ROW_BASE and target < ROW_BASE + slots

## The list area, gaps between tiles included: a press there can drag the list.
func _in_list(point: Vector3) -> bool:
	if cloud_pagination.opened: return false
	if collections.active() or archives.opened: return false
	if not file_actions.modal.is_empty(): return false
	if (section == Section.MEDIA_SERVER and not archives.browsing) and server_browser.modal_open(): return false
	if compact:
		var span := _bar_span()
		return not rows.is_empty() and absf(point.x) < 0.56 and point.y < span.x + 0.01 and point.y > span.x - span.y - 0.02
	if controls_page.active() and controls_page.modal(): return false
	if controls_page.active() and controls_page.mode == 1 and point.x - _controls_aside() > -0.04: return false
	var span := _bar_span()
	return file_actions.modal.is_empty() and _editor.is_empty() and not rows.is_empty() and point.x > -0.56 and point.x < 0.86 \
		and point.y < span.x + 0.01 and point.y > span.x - span.y - 0.02

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if release_notes.opened:
		return release_notes.press(self, hand, _plane_point(origin, direction) if tracked else null, ray_hit(origin, direction) if tracked else {})
	if theme_editor.press(hand, origin, direction, tracked): return true
	var login_ray: Array = account_panel.web_ray(hand, origin, direction, tracked)
	origin = login_ray[0]; direction = login_ray[1]
	if web_browser.press(hand, origin, direction, tracked): return true
	if voice_manager.opened and choices.press(hand, origin, direction, tracked): return true
	if voice_manager.opened:
		if not _voice_drag.is_empty(): return true
		update_pointer(hand, origin, direction, tracked)
		var voice_hit := ray_hit(origin, direction) if tracked else {}
		if voice_hit.is_empty() or not voice_hit.get("enabled", false): return not voice_hit.is_empty()
		var voice_target := int(voice_hit.target)
		if voice_manager.actions.get(voice_target, {}).get("operation", "") in ["use", "preview", "rename_name", "original", "clone", "save_name"]:
			_voice_drag = {"hand": hand, "target": voice_target, "plane": control_plane(voice_target), "start_y": float(control_point(voice_hit).y), "offset": voice_manager.offset, "moved": false}
		else:
			voice_hit["hand"] = hand
			_activate_hit(voice_hit)
		return true
	if audio_preview_seek.press(hand, origin, direction, tracked): return true
	# The page's own back button only closes an open list, as the B button does.
	if tracked and _settings_list() and not choices.opened.is_empty() and int(ray_hit(origin, direction).get("target", NONE)) == BACK:
		choices.reset(); refresh(); return true
	if (section == Section.SETTINGS or _settings_list() or (pc_setup and pc_setup.state == "apps")) and choices.press(hand, origin, direction, tracked):
		var start: Variant = _plane_point(origin, direction) if tracked else null
		_choice_press = {"hand": hand, "y": float(start.y), "scroll": scroll} if start != null and _settings_list() and choices.opened.is_empty() else {}
		# Catching a list in motion stops it; what happens to be under the ray stays as it is.
		if absf(_fling) > 0.4 and not _choice_press.is_empty(): _scroll_from_choice(hand)
		_fling = 0.0
		return true
	if account_panel.view == "web":
		if not account_panel.web_hand.is_empty(): return true
		var web_hit := ray_hit(origin, direction) if tracked else {}
		if int(web_hit.get("target", NONE)) in [AccountPanel.WEB, AccountPanel.WEB_SCROLL]:
			if account_panel.web_gecko(): super.update_pointer(hand, origin, direction, tracked)
			if not web_hit.get("enabled", false): return true
			account_panel.web_press(hand, web_hit.point, int(web_hit.target) == AccountPanel.WEB_SCROLL)
			return true
	if not compact and section == Section.MEDIA_SERVER and not account_panel.active() and server_browser.gallery.press(hand, origin, direction, tracked):
		_fling = 0.0; return true
	if not _drag.is_empty() and _drag.hand != hand: return true
	update_pointer(hand, origin, direction, tracked)
	var hit := ray_hit(origin, direction) if tracked else {}
	var target := int(hit.get("target", NONE))
	if path_menu.present and path_menu.open and tracked:
		if path_menu.contains(target): path_menu.action(target)
		else: path_menu.close()
		return true
	if not hit.is_empty() and target not in [SCROLLBAR, NONE] and not _row_target(target) and not collections.row_target(target) and not file_actions.selection_target(target) and not directory_music.add_target(target):
		hit["hand"] = hand
		_activate_hit(hit)
		return true
	# Use the same projected ray and panel plane on press and move. Button hits
	# lie on raised surfaces; mono menus also project the ray from the centre eye.
	var point: Variant = _plane_point(origin, direction) if tracked else null
	if point == null or ((hit.is_empty() or target == NONE) and not _in_list(point)):
		return not hit.is_empty()
	var start_y := float(point.y)
	# Rows, gaps and the scrollbar wait for release: a press that moves becomes a scroll.
	_fling = 0.0
	_drag = {"hand": hand, "target": target, "start_y": start_y, "start_scroll": scroll, "moved": false,
		"last": scroll, "at_us": Time.get_ticks_usec(), "velocity": 0.0}
	if directory_music.add_target(target):
		var index := _row_index(target - DirectoryMusic.ROW_ADD)
		if index < rows.size(): _drag.music_uri = str(rows[index].get("uri", ""))
	if collections.home():
		var index: int = collections.row_index(target)
		if index >= 0 and index < rows.size() and rows[index].has("uri"): _drag.collection_uri = str(rows[index].uri)
	if target == SCROLLBAR:
		_scroll_to_bar(start_y)
		_drag.moved = true
	return true

func cancel_pointer(hand: String) -> void:
	if release_notes.capture.get("hand") == hand: release_notes.capture.clear()
	theme_editor.cancel(hand)
	if web_browser.hand == hand: web_browser.cancel()
	if _voice_drag.get("hand", "") == hand: _voice_drag.clear()
	audio_preview_seek.cancel(hand)
	choices.cancel(hand)
	if server_browser.gallery.capture.get("hand", "") == hand: server_browser.gallery.capture.clear()
	if account_panel.web_hand == hand: account_panel.web_cancel()
	if not _drag.is_empty() and _drag.hand == hand:
		_drag = {}
		_fling = 0.0
	super(hand)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if release_notes.opened:
		super(hand, origin, direction, tracked)
		release_notes.move(self, hand, _plane_point(origin, direction) if tracked else null); return
	var login_ray: Array = account_panel.web_ray(hand, origin, direction, tracked)
	origin = login_ray[0]; direction = login_ray[1]
	super(hand, origin, direction, tracked)
	if theme_editor.opened:
		theme_editor.update(hand, origin, direction, tracked); return
	web_browser.move(hand, origin, direction, tracked)
	if web_browser.hand == hand: return
	if voice_manager.opened:
		choices.update(hand, origin, direction, tracked)
		if _voice_drag.get("hand", "") == hand:
			var projected: Variant = project_pointer(origin, direction, _voice_drag.plane) if tracked else null
			if projected == null: _voice_drag.clear(); return
			var distance := float(projected.y) - float(_voice_drag.start_y)
			if absf(distance) > DRAG_START: _voice_drag.moved = true
			if _voice_drag.moved: voice_manager.move(int(_voice_drag.offset) + roundi(distance / (voice_manager.sample.ROW_PITCH if voice_manager.sample.active else VoiceManagerPanel.ROW_PITCH)) - voice_manager.offset)
		return
	audio_preview_seek.move(hand, origin, direction, tracked)
	collections.update_hover()
	choices.update(hand, origin, direction, tracked)
	_drag_from_choice(hand, origin, direction, tracked)
	server_browser.gallery.move(hand, origin, direction, tracked)
	if account_panel.web_hand == hand:
		var point: Variant = account_panel.web_project(origin, direction) if tracked else null
		if point == null: account_panel.web_cancel()
		else: account_panel.web_move(hand, point)
		return
	if not tracked and not _drag.is_empty() and _drag.hand == hand:
		_drag = {}
		_fling = 0.0
	if _drag.is_empty() or _drag.hand != hand or not tracked:
		return
	var point: Variant = _plane_point(origin, direction)
	if point == null:
		return
	var y := float(point.y)
	if int(_drag.target) == SCROLLBAR:
		_scroll_to_bar(y)
		return
	if not _drag.moved and absf(y - float(_drag.start_y)) < DRAG_START:
		return
	_drag.moved = true
	# Content follows the ray: moving the ray up shows later rows.
	_set_scroll(float(_drag.start_scroll) + (y - float(_drag.start_y)) / _pitch())
	var now := Time.get_ticks_usec()
	var seconds := (now - int(_drag.at_us)) / 1000000.0
	if seconds > 0.004:
		_drag.velocity = lerpf(float(_drag.velocity), (scroll - float(_drag.last)) / seconds, 0.5)
		_drag.last = scroll
		_drag.at_us = now

## Switches and lists fill much of a settings page, so a press on one that moves along the page turns
## into scrolling it. Sliders keep their ray.
func _drag_from_choice(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if _choice_press.get("hand", "") != hand: return
	if choices.capture.get("hand", "") != hand or choices.capture.item.kind not in ["choose", "open"]: _choice_press = {}; return
	var point: Variant = _plane_point(origin, direction) if tracked else null
	if point == null or absf(float(point.y) - float(_choice_press.y)) < DRAG_START or _max_scroll() <= 0.0: return
	_scroll_from_choice(hand)

func _scroll_from_choice(hand: String) -> void:
	choices.cancel(hand)
	_drag = {"hand": hand, "target": NONE, "start_y": float(_choice_press.y), "start_scroll": float(_choice_press.scroll), "moved": true,
		"last": scroll, "at_us": Time.get_ticks_usec(), "velocity": 0.0}
	_choice_press = {}

func release_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if release_notes.opened:
		release_notes.release(self, hand, ray_hit(origin, direction) if tracked else {}); return
	_release_footer(hand, origin, direction, tracked)
	if theme_editor.opened:
		theme_editor.release(hand, origin, direction, tracked); return
	var login_ray: Array = account_panel.web_ray(hand, origin, direction, tracked)
	origin = login_ray[0]; direction = login_ray[1]
	if web_browser.release(hand, origin, direction, tracked): return
	if voice_manager.opened and choices.capture.get("hand", "") == hand:
		choices.release(hand, origin, direction, tracked); return
	if voice_manager.opened:
		if _voice_drag.get("hand", "") == hand:
			var captured := _voice_drag.duplicate(); _voice_drag.clear()
			if tracked and not captured.moved and int(ray_hit(origin, direction).get("target", NONE)) == int(captured.target): voice_manager.activate(int(captured.target))
		return
	if audio_preview_seek.release(hand, origin, direction, tracked): return
	if server_browser.gallery.release(hand, origin, direction, tracked): return
	if choices.capture.get("hand", "") == hand:
		choices.release(hand, origin, direction, tracked); return
	if account_panel.web_hand == hand:
		if account_panel.web_gecko(): super.update_pointer(hand, origin, direction, tracked)
		account_panel.web_release(hand, account_panel.web_project(origin, direction) if tracked else null)
		return
	if _drag.is_empty() or _drag.hand != hand:
		return
	var drag := _drag
	_drag = {}
	if drag.moved:
		# A quick flick keeps the list moving; a drag that stopped before release does not.
		var still := Time.get_ticks_usec() - int(drag.at_us) > 80000
		_fling = 0.0 if still or absf(float(drag.velocity)) < 1.5 else clampf(float(drag.velocity), -20.0, 20.0)
		return
	if not tracked or int(drag.target) == NONE:
		return
	if drag.has("music_uri"):
		var index := _row_index(int(drag.target) - DirectoryMusic.ROW_ADD)
		if index >= rows.size() or rows[index].get("uri", "") != drag.music_uri: return
	if drag.has("collection_uri"):
		var index: int = collections.row_index(int(drag.target))
		if index < 0 or index >= rows.size() or str(rows[index].get("uri", "")) != str(drag.collection_uri): return
	var hit := ray_hit(origin, direction)
	if not hit.is_empty() and int(hit.target) == int(drag.target):
		_activate_hit(hit)

## Thumbstick y (up positive) scrolls the list; it never selects.
func stick_scroll(y: float, delta: float) -> void:
	if visible and path_menu.present and path_menu.open:
		path_menu.scroll(y, delta)
		return
	if release_notes.opened: release_notes.stick(self, y, delta); return
	if theme_editor.opened: return
	if web_browser.scroll(y, delta): return
	if cloud_pagination.opened: return
	if voice_manager.opened:
		if not choices.stick_scroll(y, delta): voice_manager.stick(y, delta)
		return
	if not audio_preview_seek.capture.is_empty(): return
	if collections.active() or archives.opened: return
	if not archives.browsing and section == Section.MEDIA_SERVER and server_browser.modal_open(): return
	if not archives.browsing and not compact and section == Section.MEDIA_SERVER and not account_panel.active() and server_browser.gallery.fixed():
		server_browser.gallery.vertical_scroll(y, delta); return
	if controls_page.active() and not controls_page.pending.is_empty(): return
	if not choices.capture.is_empty(): return
	if not file_actions.modal.is_empty(): return
	if section == Section.SETTINGS and choices.stick_scroll(y, delta): return
	if account_panel.view == "web":
		if visible and account_panel.web_hand.is_empty() and is_finite(y) and absf(y) >= STICK_DEADZONE:
			account_panel.web_action("scroll", Vector2(0, -y * delta * 6.0))
		return
	if not visible or not _drag.is_empty() or not _editor.is_empty() or not is_finite(y) or absf(y) < STICK_DEADZONE:
		return
	_stick_ms = Time.get_ticks_msec()
	_fling = 0.0
	var amount := pow((absf(y) - STICK_DEADZONE) / (1.0 - STICK_DEADZONE), 1.6)
	_set_scroll(scroll - signf(y) * amount * _lines() * STICK_SPEED * delta)

func media_picture_open() -> bool:
	return visible and not compact and section == Section.MEDIA_SERVER and server_browser.view == "picture" \
		and not account_panel.active() and file_actions.modal.is_empty() and _editor.is_empty() \
		and server_browser.keyboard.is_empty() and not server_browser.modal_open()

func stick_scroll_horizontal(x: float, delta: float) -> void:
	if release_notes.opened: return
	if archives.browsing: return
	if compact: return
	if section == Section.MEDIA_SERVER and server_browser.modal_open(): return
	if visible and section == Section.MEDIA_SERVER and not account_panel.active() and file_actions.modal.is_empty() and _editor.is_empty():
		server_browser.gallery.stick_scroll(x, delta)

func _process(delta: float) -> void:
	if not _start_waiting.is_empty() and not experience.preparing():
		var waiting := _start_waiting
		_start_waiting = {}
		if is_instance_valid(waiting[StartPage.PLAY].node):
			StartPage.finish(self, waiting)
			_repainted(waiting.values().map(func(button): return button.node))
	system_text_input.tick(delta)
	directory_music.tick()
	server_browser.poll()
	if visible: local_library.tick()
	reading_covers.tick(self)
	server_browser.artwork.tick(Time.get_ticks_msec())
	path_menu.tick(Time.get_ticks_msec())
	Thumbnails.poll()
	_apply_loaded_thumbnail()
	thumbnail_prefetch.tick(delta)
	if directory_artwork.busy() and directory_artwork.tick(_artwork_scope()) and visible:
		_update_thumbnail_buttons()
	_folder_covers.tick()
	web_video.tick()
	web_browser.tick()
	ears_page.tick(delta)
	if release_notes.opened: return
	if visible and section == Section.SETTINGS and tab == NETWORK_TAB: network_settings.tick()
	if visible and section == Section.TOOLBOX: translation_settings.tick()
	if visible and subtitle_queue_open and section == Section.SETTINGS and tab == VIDEO_TAB and Time.get_ticks_msec() > _subtitle_queue_poll and not has_pointer_capture() and choices.opened.is_empty():
		_subtitle_queue_poll = Time.get_ticks_msec() + 800
		var queue: Dictionary = settings_provider.call().get("subtitle_defaults", {}).get("subtitle_tasks", {})
		var signature := str(queue)
		if signature != _subtitle_queue_signature: _subtitle_queue_signature = signature; refresh()
	_animate_settings_scroll_hint(delta)
	archives.tick()
	cloud_pagination.tick()
	browse_memory.tick()
	if _browse_save_at > 0 and Time.get_ticks_msec() >= _browse_save_at:
		_browse_save_at = 0
		if visible and _browse_save_scope == _browse_scope(): _save_folder_position()
	if cloud_pagination.opened: return
	server_browser.backdrop.tick(delta)
	if voice_manager.opened and visible:
		var current: Dictionary = settings_provider.call().get("voice_manager", {}) if settings_provider.is_valid() else {}
		if int(current.get("narration_clone_state", {}).get("revision", 0)) != _voice_revision and not has_pointer_capture(): refresh()
		return
	if not _audio_preview_scope.is_empty() and (not visible or not audio_import_mode or _audio_preview_scope != _audio_preview_scope_key()): _stop_audio_preview()
	audio_preview_seek.poll(delta)
	if visible and audio_import_mode and _audio_preview_dirty and not has_pointer_capture():
		_audio_preview_dirty = false; refresh_music_quick_controls()
	if visible and audio_import_mode and Time.get_ticks_msec() >= _audio_storage_refresh:
		_audio_storage_refresh = Time.get_ticks_msec() + 1000
		AudioStorageView.update(self, _audio_storage_labels, background_audio_provider.call() if background_audio_provider.is_valid() else {})
	collections.poll()
	if collections.active() or archives.opened: return
	_poll_cache_usage()
	if not archives.browsing and section == Section.MEDIA_SERVER and server_browser.modal_open(): return
	if controls_page.active() and controls_page.modal(): return
	if not file_actions.modal.is_empty(): return
	if visible: account_panel.tick(delta)
	if not visible or has_pointer_capture() or Time.get_ticks_msec() - _stick_ms < 120:
		return
	if absf(_fling) > 0.4:
		var before := scroll
		_set_scroll(scroll + _fling * delta, false)
		_fling = 0.0 if scroll == before else _fling * exp(-4.0 * delta)
		return
	_fling = 0.0
	# At rest the list sits on a whole line.
	var line := roundf(scroll)
	if scroll != line:
		_set_scroll(move_toward(scroll, line, delta * 5.0), false)

func _set_scroll(value: float, user_activity: bool = true) -> void:
	var clamped := clampf(value, 0.0, _max_scroll())
	if clamped == scroll:
		if (section == Section.MEDIA_SERVER and not archives.browsing): server_browser.scroll_changed()
		return
	# An open dropdown follows its field, so a full list still redraws it at each line.
	var redraw := floori(clamped + 0.001) != _visible_line() and (not _full_list() or not choices.opened.is_empty())
	scroll = clamped
	_browse_focus = {}
	if user_activity: _browse_activity()
	else:
		_browse_save_scope = _browse_scope(); _browse_save_at = Time.get_ticks_msec() + 500
	if redraw:
		if _recycled() and is_instance_valid(_list):
			_recycle_rows()
			if section == Section.MEDIA_SERVER: server_browser.rows_moved()
		elif _plain_file_grid(): _redraw_file_rows()
		else: _draw()
	else:
		_place_list()
	if (section == Section.MEDIA_SERVER and not archives.browsing): server_browser.scroll_changed()

func _scroll_to_bar(y: float) -> void:
	var span := _bar_span()
	_set_scroll((span.x - y) / span.y * (_max_scroll() + 1.0) - 0.5)

## First drawn line; row targets count from it.
func _first_line() -> int:
	return 0 if _full_list() else _visible_line()

## First visible line (float noise from dragging cannot drop a line).
func _visible_line() -> int:
	return floori(scroll + 0.001)

## Drawn rows: the visible lines plus one, which shows while the list is between lines, or the
## whole of a short settings page.
func _drawn_slots() -> int:
	return _cols() * (_line_count() if _full_list() else _lines() + 1)

## Settings rows built only from row buttons and their fields (no task rows, controls or account
## pages), short enough to draw at once.
func _full_list() -> bool:
	return section == Section.SETTINGS and not compact and not archives.browsing and not subtitle_queue_open \
		and not controls_page.active() and not account_panel.active() and not subtitle_filter.active() \
		and _editor.is_empty() and rows.size() <= FULL_LIST_ROWS and _cols() == 1

## Plain file lists and grids keep their drawn rows while scrolling: a line that scrolls out is
## freed and the line that scrolls in is drawn into the same target slots (row index modulo the
## drawn slots). Rebuilding every row at each line cost Quest 3 25-36 ms frames (2026-11-12).
func _recycled() -> bool:
	if section == Section.MEDIA_SERVER:
		return not compact and not archives.browsing and server_browser.recycles_rows() and _editor.is_empty() \
			and not account_panel.active() and file_actions.modal.is_empty()
	return section in [Section.RECENT, Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD] \
		and not compact and not archives.browsing and browser_content() and _editor.is_empty() \
		and not account_panel.active() and not cloud_search.active and cloud_accounts.mode.is_empty() \
		and file_actions.modal.is_empty() and not subtitle_filter.active() and not audio_import_mode \
		and not background_picker_mode and not cloud_error.opened and not cloud_error.shows_notice()

## The line row positions count from: full and recycled lists place rows by their own index.
func _list_origin() -> int:
	return 0 if _full_list() or _recycled() else _visible_line()

## The target slot of row [index] (its offset from ROW_BASE and the other per-row bases).
func _row_slot(index: int) -> int:
	return posmod(index, _drawn_slots()) if _recycled() else index - _first_line() * _cols()

## The row drawn in target slot [slot].
func _row_index(slot: int) -> int:
	var first := _first_line() * _cols()
	return first + posmod(slot - first, _drawn_slots()) if _recycled() else first + slot

## A hidden mark at the height of the rows' raised buttons. A regather keeps that plane for the list
## even while no row on it has buttons (an empty or picture-only type), so a later switch to rows
## with buttons joins it instead of regathering the whole menu.
func _plane_probe() -> MeshInstance3D:
	var probe := _quad(Vector2(0.075, 0.075), Vector3(0, LIST_TOP, 0.026), TILE, 14)
	probe.visible = false
	probe.set_meta("list_plane_probe", true)
	return probe

## Draws row [index] and remembers what it added, so recycling can free exactly that row.
func _draw_recorded_row(index: int) -> void:
	var buttons := _buttons.size(); var children := _list.get_child_count()
	var decorations := _decorations.size(); var labels := _labels.size()
	_draw_row(index)
	_row_records[index] = {"buttons": _buttons.slice(buttons), "nodes": _list.get_children().slice(children)
		+ _decorations.slice(decorations) + _labels.slice(labels), "row": rows[index]}

func _free_recorded_row(index: int) -> void:
	var record: Dictionary = _row_records[index]
	_row_records.erase(index)
	var removed := {}
	for button: Dictionary in record.buttons:
		removed[button.target] = true
		_tips.erase(button.target)
		_buttons.erase(button)
	for hand in _hover:
		if removed.has(_hover[hand]): _hover[hand] = NONE
	for node: Node in record.nodes:
		_decorations.erase(node)
		if node is Label3D: _labels.erase(node)
		if is_instance_valid(node): node.free()
	# A button parented outside the row's nodes (none today) still goes with its row.
	for button: Dictionary in record.buttons:
		if is_instance_valid(button.node): button.node.free()

## Nodes made for row [slot] after it was drawn join its record, so recycling frees them with it,
## and the capture of the rows beside them.
func adopt_row_nodes(slot: int, buttons: Array, nodes: Array, sibling: Node3D) -> void:
	if _recycled():
		var record: Dictionary = _row_records.get(_row_index(slot), {})
		if not record.is_empty(): record.buttons.append_array(buttons); record.nodes.append_array(nodes)
	if not nodes.is_empty(): composition_nodes_added.emit(nodes, sibling)

## Scrolled past a line: free the rows that left the drawn window and draw the ones that entered.
## The new nodes join the capture of the rows that stayed, so the compositor need not regroup.
func _recycle_rows() -> void:
	var first := _first_line() * _cols()
	var last := mini(rows.size(), first + _drawn_slots())
	var hovered := _hover.values().duplicate()
	for index in _row_records.keys():
		if index < first or index >= last: _free_recorded_row(index)
	if local_library.listing(): server_browser.prune_home_waits()
	if _hover.values() != hovered: _hide_tooltip()
	var sibling: Node3D
	for index in _row_records:
		var nodes: Array = _row_records[index].nodes
		if not nodes.is_empty() and nodes[0] is VisualInstance3D: sibling = nodes[0]; break
	var added: Array[Node] = []
	set_meta("composition_adopting", true)
	for index in range(first, last):
		if _row_records.has(index): continue
		_draw_recorded_row(index)
		added.append_array(_row_records[index].nodes)
	set_meta("composition_adopting", false)
	if sibling: composition_nodes_added.emit(added, sibling)
	else: composition_layout_changed.emit()
	_place_list()

## Shift the drawn rows by the fractional scroll; rows past the edges of the list hide.
func _place_list() -> void:
	if not is_instance_valid(_list):
		return
	# Runs every scrolling frame: the layout queries are evaluated once.
	var full := _full_list()
	var fraction := scroll - _list_origin()
	var pitch := _pitch()
	var cols := _cols()
	var last_line := _lines() - 0.65
	# A partially scrolled file tile must end above the footer, including its ray target.
	if _grid() and (compact or file_actions.folder()) and not subtitle_filter.active():
		var short_tile := _compact_grid_actions()
		var tile_height := COMPACT_EDIT_TILE_HEIGHT if short_tile else TILE_SIZE.y
		var footer_top := -0.478
		if compact: footer_top = -0.246 if short_tile else -0.325
		last_line = minf(last_line, (_bar_span().x - tile_height - footer_top) / pitch)
	var slots := _drawn_slots()
	var recycled := _recycled()
	var first := _first_line() * cols
	_list.position.y = fraction * pitch + _list_lead() * maxf(0.0, 1.0 - scroll)
	# Only the list's planes (rows, their raised buttons and the scrollbar) move; the side column keeps its capture.
	var moved: Array = [_list]
	if is_instance_valid(_bar_thumb): moved.append(_bar_thumb)
	composition_nodes_changed.emit(moved)
	var last_row_bottom := INF
	for button in _buttons:
		var row_target := int(button.get("list_row", button.target))
		if row_target >= ROW_BASE and row_target < ROW_BASE + slots:
			var slot := row_target - ROW_BASE
			var index := first + (posmod(slot - first, slots) if recycled else slot)
			var line := float(index / cols) - scroll
			button.node.visible = line > -0.35 and line < last_line and not button.node.get_meta("idle", false)
			if is_instance_valid(_settings_scroll_hint) and button.node.visible:
				last_row_bottom = minf(last_row_bottom, to_local(button.node.global_position).y - button.rect.size.y / 2)
	if full:
		# Rows drawn without a button of their own (captions beside a field) hide by their line.
		for child in _list.get_children():
			if child.has_meta("list_plane_probe"): continue
			var line := roundf((LIST_TOP - child.position.y) / pitch) - fraction
			child.visible = line > -0.35 and line < last_line and not child.get_meta("idle", false)
			# A caption with nothing of its group in view yet only crowds the hint below the list.
			if child.has_meta("settings_section") and child.visible and line >= last_line - 1.0:
				child.visible = false; last_row_bottom -= pitch
	collections.update_hover()
	if is_instance_valid(_bar_thumb):
		var span := _bar_span()
		var thumb: float = _bar_thumb.mesh.size.y
		var travel := (span.y - thumb) * (scroll / _max_scroll() if _max_scroll() > 0 else 0.0)
		_bar_thumb.position.y = span.x - travel - thumb * 0.5
	if is_instance_valid(_settings_scroll_hint):
		_settings_scroll_hint.visible = scroll < _max_scroll() - 0.001
		if is_finite(last_row_bottom):
			_settings_scroll_hint_y = last_row_bottom - _settings_scroll_hint.mesh.size.y / 2 - SCROLL_HINT_GAP - SCROLL_HINT_AMPLITUDE
		_animate_settings_scroll_hint(0.0)

func _animate_settings_scroll_hint(delta: float) -> void:
	if not is_instance_valid(_settings_scroll_hint) or not _settings_scroll_hint.is_visible_in_tree():
		_settings_scroll_hint_time = 0.0
		return
	_settings_scroll_hint_time = fmod(_settings_scroll_hint_time + delta, SCROLL_HINT_PERIOD)
	_settings_scroll_hint.position.y = _settings_scroll_hint_y + sin(_settings_scroll_hint_time / SCROLL_HINT_PERIOD * TAU) * SCROLL_HINT_AMPLITUDE

func _grid() -> bool:
	if section == Section.WEB: return web_browser.library.grid()
	if archives.browsing: return view_mode == "grid"
	if audio_import_mode or subtitle_picker_mode: return false
	if cloud_error.opened: return false
	if compact: return view_mode == "grid"
	if cloud_search.active: return not cloud_search.editing and view_mode == "grid"
	if account_panel.active(): return account_panel.view == "hidden115" and view_mode == "grid"
	if section == Section.CLOUD and not cloud_accounts.mode.is_empty(): return false
	if section == Section.MEDIA_SERVER: return server_browser.grid()
	if section == Section.LOCAL and local_library.page(): return false
	if browser_content(true): return view_mode == "grid"
	return section not in [Section.SETTINGS, Section.TOOLBOX]

func browser_content(allow_modal: bool = false) -> bool:
	if archives.browsing: return true
	if cloud_pagination.opened: return false
	if collections.active() or archives.opened: return false
	if cloud_error.opened: return false
	if account_panel.active() or not _editor.is_empty() or (not allow_modal and not file_actions.modal.is_empty()): return false
	if cloud_search.active: return not cloud_search.editing
	match section:
		Section.RECENT: return true
		Section.LOCAL: return not _local_stack.is_empty() and not local_library.page()
		Section.SMB: return not _smb_server.is_empty()
		Section.DLNA: return not _dlna_server.is_empty()
		Section.CLOUD: return not _cloud_stack.is_empty() and cloud_accounts.mode.is_empty()
		Section.MEDIA_SERVER: return server_browser.view == "scenes" and server_browser.keyboard.is_empty()
	return false

func load_view_mode(value: Variant) -> void:
	view_mode = Presentation.mode(value)

func capture_position() -> Dictionary:
	if account_panel.view.begins_with("hidden"): return {}
	return Presentation.anchor(rows, scroll, _cols())

func set_view_mode(value: String) -> void:
	value = Presentation.mode(value)
	if account_panel.view == "hidden115":
		# Never capture a private file as a scroll anchor or persist a directory.
		view_mode = value; scroll = 0.0; refresh(); return
	if value == view_mode or (not compact and not browser_content()): return
	var keep_current_visible := _current_file_visible()
	var anchor := capture_position()
	view_mode = value
	file_actions.editing = false; file_actions.selection.clear()
	_drag = {}; _fling = 0.0; _hover.clear(); _hide_tooltip()
	_cancel_covers()
	_position_to_restore = anchor
	setting_changed.emit("library_view_mode", view_mode)
	refresh()
	if keep_current_visible and not _current_file_visible(): _reveal_current_file(false)

func draw_view_modes(y: float = 0.445, left: float = 0.69) -> void:
	for spec in [[VIEW_LIST, "list", "List view"], [VIEW_GRID, "grid", "Icon view"]]:
		_button(int(spec[0]), "", Vector2(left + (0.11 if spec[1] == "grid" else 0.0), y), Vector2(0.09, 0.065), true, str(spec[1]))
		_lit(view_mode == spec[1]); _tips[int(spec[0])] = I18n.t(str(spec[2]))
		if view_mode != spec[1]: _quiet_face(_buttons.back())
		_buttons.back().node.material_override.set_shader_parameter("corner_radius", 0.0325)
		if view_mode == spec[1]:
			var node: MeshInstance3D = _buttons.back().node
			node.material_override.set_shader_parameter("surface_color", SELECTED)
			node.add_child(_quad(Vector2(0.028, 0.003), Vector3(0, -0.025, 0.006), ACCENT, 14))

func _header_y() -> float:
	if archives.browsing: return 0.515
	return 0.515 if section != Section.RECENT and browser_content() else 0.46

## Reserve the first header slot for the collection return before the parent/path.
func _folder_header_inset() -> float:
	if collections.home_return.is_empty() or image_picker_mode: return 0.0
	if not archives.browsing and (subtitle_picker_mode or voice_picker_mode): return 0.0
	return 0.11

func source_icon(source: int) -> String: return NAV_ICONS[source]

## Where the floating row under the board goes; [y] is this page's own place for it.
func _footer_row_y(y: float) -> float:
	return y

## Left edge of a page title, the right edge of the folder tools, and the rule under both.
## A media server's own pages use a larger board than the rest of the library.
func _media_page() -> bool: return section == Section.MEDIA_SERVER and not archives.browsing and server_browser.focused()
## Whether this page shows the sources; a media page keeps the column behind its menu key.
func _sources_shown() -> bool: return server_browser.sources_open if _media_page() else true
func _sources_key() -> bool: return true
func _media_back_x() -> float: return -0.40
## How much further out a media page's edges are than on the usual board, each of them.
func _media_reach() -> float: return 0.0
## Left end and width of a media page's covers.
func _media_span() -> Vector2: return Vector2(-0.53, 1.38)
func _title_x() -> float: return -0.42
func _home_tabs_x() -> float: return -0.4
func _back_x() -> float: return -0.52
func _tools_right() -> float: return 0.845
func _tools_y() -> float: return 0.445
func _filter_right() -> float: return 0.789
## Middle of a list row, and the left end of the row under the list.
func _row_x() -> float: return 0.17
## How much further out a list row's ends are than on the usual board, each of them.
func _row_reach() -> float: return 0.0
## How much further left a recent file's box and row start.
func _row_lead() -> float: return 0.0
func _footer_left() -> float: return -0.45
## Select all stands left of the number of ticked files.
func _select_all_place() -> Rect2:
	return Rect2(-0.535, -0.3175, 0.065, 0.065) if compact else Rect2(-0.565, -0.5475, 0.21, 0.065)
## Previous, count and next of the pager.
func _pager_slots() -> Vector3: return Vector3(-0.45, -0.27, -0.09)
func _pager_needed(_pages: int) -> bool: return true
## Restart (0) and exit (1) at the foot of the settings.
func _session_action(slot: int) -> Rect2:
	return Rect2(Vector2(0.10 if slot == 0 else 0.59, -0.515) - Vector2(0.21, 0.035), Vector2(0.42, 0.07))
## Title of a page opened from another one, beside its back button.
func _sub_title(text: String) -> void:
	_label(text, Vector3(0.13, 0.46, 0.004), 24).font = ui_bold_font()
## Title of a page that has no path; false leaves the page to draw its own.
func _draw_page_title(_text: String) -> bool: return false
## The name of an account or server form.
func _form_title(text: String, y: float) -> void: _label(text, Vector3(0.13, y, 0.004), 24)
## Layouts may restyle a drawn button or row; the classic one keeps what _button made.
## [_captions]: what the button may say later, untranslated.
func _style_action(_button: Dictionary, _captions: Array = []) -> void: pass
func _style_tabs(_tabs: Array, _framed: bool = false) -> void: pass
## Tools at the end of a media page's title.
func _style_tools(_tools: Array[Dictionary]) -> void: pass
## Buttons that end a line of a media page.
func _align_end(_buttons_drawn: Array[Dictionary]) -> void: pass
func _draw_account_form() -> void: account_panel.draw()
func _loading_place() -> Vector2: return Vector2(-0.43 if cloud_accounts.has_hidden_switch() else 0.13, 0.444)
## Middle of the toolbox, its column step and card width.
func _tool_card_place() -> Vector3: return Vector3(0.13, 0.46, 0.434)
## Left end and width of a picture across the page.
func _cover_span() -> Vector2: return Vector2(-0.51, 1.29)
## The buttons of the controllers are laid out as one drawing; a wider page moves it whole.
func _controls_aside() -> float: return 0.0
func _draw_controls() -> void: controls_page.draw()
func _group_filters(_filters: Array) -> void: pass
func _scrollbar_x() -> float: return 0.835
func _style_scrollbar(_button: Dictionary) -> void: pass
## Line of the filters, the pager and the last actions on the board.
func _foot_y() -> float: return -0.515
func _draw_empty() -> Label3D:
	var mark := _label("—", Vector3(0.19, 0.0, 0.004), 30, _list)
	mark.set_meta("empty_list", true)
	return mark
func _draw_deletion_wait() -> Label3D:
	var mark := _label(I18n.t(CLOUD_DELETION_WAIT), Vector3(0.19, -0.05, 0.004), 18, _list)
	_icon("hourglass", Vector3(0, 0.075, 0), 0.08, ACCENT, mark)
	mark.set_meta("empty_list", true)
	return mark

## A folder of an account that files are being deleted from opens after the file at hand, about five
## seconds later. A blank list with only the header's small Loading was reported as "every folder is empty".
const CLOUD_DELETION_WAIT := "Still deleting the files you selected. This folder opens in a few seconds."
func _waits_for_deletion() -> bool:
	return rows.is_empty() and _cloud_loading_in_header() and file_actions.deletes_from(_cloud_path())

## What stands in a list without rows; null while it is only loading.
func _draw_list_note() -> Label3D:
	if not rows.is_empty(): return null
	if _waits_for_deletion(): return _draw_deletion_wait()
	if not status.is_empty(): return null
	var empty := _draw_empty()
	empty.modulate = MUTED
	return empty
func _draw_header_rule() -> void: _decoration(Vector2(1.28, 0.002), Vector2(0.19, 0.405), UiTheme.color("divider"))
## Actions on the title's own row, at the pages that have no path.
func _title_action(x: float) -> Vector2: return Vector2(x, 0.46)

## Whether the settings tabs stand beside the rows, where they stay on the pages under a tab too.
func _settings_aside() -> bool: return false
func _draw_settings_tabs() -> void:
	for position in SETTING_ORDER.size():
		var i: int = SETTING_ORDER[position]
		var place := _settings_tab(position, SETTING_ORDER.size())
		_button(TAB_BASE + i, I18n.t(SETTING_TABS[i]), place.get_center(), place.size)
		set_label_size(_buttons.back().node.get_child(0), 18)
		_lit(i == tab)
		_tab_face(i == tab)

## Centre and size of settings tab [position] of [count].
func _settings_tab(position: int, count: int) -> Rect2:
	var size := Vector2(0.19, 0.07)
	return Rect2(Vector2(.13 + (position - (count - 1) * .5) * .20, .46) - size * 0.5, size)

## Centre of the notice strip that floats above the board.
func _notice_y(_height: float) -> float:
	return 0.63

func _action_position(x: float) -> Vector2:
	if archives.browsing: return Vector2(x, _tools_y())
	if browser_content():
		# Eject, undo and lock sit between the third home tab and Clear history.
		if section == Section.RECENT and x < 0.69: return Vector2(x - 0.11, _header_y())
		return Vector2(x - 0.22, _header_y() if section == Section.RECENT else _tools_y())
	return Vector2(x, 0.46)

## A wider board has room for more columns, and its first one stands further out.
func _grid_columns() -> int: return COLS
func _grid_left() -> float: return -0.36
func _recent_page_size() -> int: return RECENT_PAGE_SIZE

func _cols() -> int:
	if archives.browsing: return (3 if compact else _grid_columns()) if _grid() else 1
	if not compact and section == Section.MEDIA_SERVER and server_browser.media_content(): return server_browser.columns() if _grid() else 1
	return (3 if compact else _grid_columns()) if _grid() else 1

## Visible lines (tile rows or list rows); [scroll] counts lines.
func _lines() -> int:
	if subtitle_filter.active() and subtitle_filter.directory_mode: return (1 if _grid() else 3) if compact else (2 if _grid() else 6)
	if compact: return 2 if _grid() else (4 if file_actions.needs_footer() or collections.has_selection() else 5)
	if archives.browsing: return GRID_LINES if _grid() else VISIBLE_ROWS
	if subtitle_filter.active(): return 6
	if cloud_search.active: return 2 if _grid() else 5
	if controls_page.active(): return 6
	if account_panel.active(): return GRID_LINES if _grid() else VISIBLE_ROWS
	if section == Section.MEDIA_SERVER: return server_browser.visible_lines()
	return GRID_LINES if _grid() else VISIBLE_ROWS

func _pitch() -> float:
	if _compact_grid_actions(): return 0.25
	if section == Section.WEB and _grid(): return web_browser.library.PREVIEW_PITCH
	if archives.browsing: return GRID_PITCH.y if _grid() else ROW_PITCH
	if compact: return GRID_PITCH.y if _grid() else ROW_PITCH
	if controls_page.active(): return 0.10
	if account_panel.active(): return GRID_PITCH.y if _grid() else ROW_PITCH
	if section == Section.MEDIA_SERVER: return server_browser.pitch()
	return GRID_PITCH.y if _grid() else ROW_PITCH

func _compact_grid_actions() -> bool:
	return compact and _grid() and (file_actions.editing or file_actions.needs_footer() or collections.has_selection())

func _line_count() -> int:
	return ceili(float(rows.size()) / _cols())

## Scrollbar track: top and height.
func _bar_span() -> Vector2:
	if subtitle_filter.active() and subtitle_filter.directory_mode: return Vector2(0.105 if compact else 0.22, _lines() * _pitch() - 0.012)
	if compact: return Vector2(0.265, _lines() * _pitch() - 0.012)
	if archives.browsing: return Vector2(GRID_TOP if _grid() else LIST_TOP + 0.05, _lines() * _pitch() - 0.012)
	if subtitle_filter.active(): return Vector2(0.27, _lines() * _pitch() - 0.012)
	if cloud_search.active: return Vector2(0.095, 2 * GRID_PITCH.y - 0.012 if _grid() else 0.54)
	if controls_page.active(): return Vector2(0.20, 0.60)
	if section == Section.MEDIA_SERVER and not account_panel.active(): return server_browser.bar_span()
	return Vector2(GRID_TOP if _grid() else LIST_TOP + 0.05, _lines() * _pitch() - 0.012)

func _max_scroll() -> float:
	if not compact and (section == Section.MEDIA_SERVER and not archives.browsing) and not account_panel.active() and server_browser.gallery.fixed(): return 0.0
	return float(maxi(0, _line_count() - _lines()))

## External photo/video pickers can explicitly keep their purpose across folders.
func begin_media_browse(kind: int) -> void:
	media_browse_intent=clampi(kind,0,2); media_filter=media_browse_intent
	refresh()

func _filter_location() -> String:
	if archives.browsing: return str(["archive", archives.target.get("uri", ""), archives.directory])
	match section:
		Section.LOCAL: return str([section,_local_stack.map(func(item):return item.get("id",""))])
		Section.SMB: return str([section,_smb_server,_smb_path])
		Section.DLNA: return str([section,_dlna_server,_dlna_stack.map(func(item):return item.get("id",""))])
		Section.CLOUD: return str([section,_cloud_stack.map(func(item):return item.get("id",""))])
		Section.RECENT: return str([section,collections.home_tab if collections else 0])
	return str(section)

## A chosen file type carries into subfolders and back up (2026-11-28); it resets only on
## another source: a server, cloud account or archive of its own.
func _media_filter_scope() -> String:
	if archives.browsing: return str(["archive", archives.target.get("uri", "")])
	match section:
		Section.LOCAL: return str([section])
		Section.SMB: return str([section,_smb_server])
		Section.DLNA: return str([section,_dlna_server])
		Section.CLOUD: return str([section,_cloud_stack[0].get("id","") if not _cloud_stack.is_empty() else ""])
		Section.RECENT: return str([section,collections.home_tab if collections else 0])
	return str(section)

func _mobi_comic(row: Dictionary) -> bool:
	if not _file_browsing_plain() or archives.browsing: return false
	if section == Section.RECENT:
		if media_filter not in [0,2] or row.get("reading",{}).get("mode") not in ["single","magazine"]: return false
	elif media_filter != 2 or section not in [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD]: return false
	if row.get("folder",false) or row.get("kind","") == "folder" or not row.has("uri"): return false
	return str(row.get("title","")).get_extension().to_lower() == "mobi" or preload("res://scripts/media_uri.gd").filename(str(row.uri)).get_extension().to_lower() == "mobi"

func _visible_media_row(row: Dictionary) -> bool:
	# Favourite folders have their own filter; Books and Music list only books and songs.
	if (row.get("folder", false) or row.get("kind") == "folder") and _favorite_folder_filter() and media_filter in [BOOK_FILTER, MUSIC_FILTER]: return false
	if row.get("folder", false) or row.get("kind") == "folder": return true
	if not row.has("uri") and not row.has("search_result"): return true
	var kind := str(row.get("kind", "video"))
	if subtitle_picker_mode: return SubtitleSources.supported(str(row.get("title", "")))
	if audio_import_mode: return str(row.get("uri", "")).is_empty() or not directory_music.import_file(row).is_empty()
	if voice_picker_mode: return _voice_sample_source(row)
	if kind == "book" and not preload("res://scripts/book_files.gd").offered(): return false
	if section in [Section.SETTINGS, Section.MEDIA_SERVER]: return true
	match media_filter:
		1: return kind == "video"
		2: return kind in ["image", "pdf"] or (kind == "archive" and not image_picker_mode) or _mobi_comic(row) or (kind == "book" and preload("res://scripts/pdf_pages.gd").named(str(row.uri),str(row.title)))
		BOOK_FILTER: return kind in ["book", "pdf"]
		MUSIC_FILTER: return kind == "audio"
		MODEL_FILTER: return kind == "scene"
		FOLDER_FILTER: return not _favorite_folder_filter()
	return true

func _sync_media_filter() -> void:
	if media_browse_intent>0:
		if media_filter!=media_browse_intent: media_filter=media_browse_intent
	elif not _media_filter_location.is_empty() and _media_filter_location!=_media_filter_scope(): media_filter=0
	if media_filter == FOLDER_FILTER and not _favorite_folder_filter(): media_filter = 0
	if media_filter == MUSIC_FILTER and not directory_music.directory() and not _favorite_folder_filter(): media_filter = 0
	if media_filter == MODEL_FILTER and not _model_filter_available(): media_filter = 0

func _model_filter_available() -> bool:
	return directory_music.directory() or experience_open() or (section == Section.RECENT and collections.home_tab == 0 and not archives.browsing)

func _favorite_folder_filter() -> bool:
	return not archives.browsing and section == Section.RECENT and collections.home_tab == 1

func _folder_key() -> String:
	if archives.browsing: return archives.position_scope()
	_sync_media_filter()
	var location := ""
	match section:
		Section.LOCAL: location = _local_path()
		Section.SMB: location = str([_smb_server, _smb_path])
		Section.DLNA: location = str([_dlna_server, str(_dlna_stack.back().id) if not _dlna_stack.is_empty() else "0"])
		_: return ""
	return ("image-picker:" if image_picker_mode else "subtitle:" if subtitle_picker_mode else "audio:" if audio_import_mode else "") + str([section, location, media_filter])

func _cloud_position_key() -> String:
	return ("image-picker:" if image_picker_mode else "subtitle:" if subtitle_picker_mode else "audio:" if audio_import_mode else "") + _cloud_path()

func _browse_scope() -> String:
	if archives.browsing: return archives.position_scope()
	if subtitle_picker_mode or audio_import_mode or voice_picker_mode: return ""
	_sync_media_filter()
	if section == Section.CLOUD:
		if _cloud_stack.is_empty(): return ""
		var directory_id := str(_cloud_stack.back().get("cloud_id", ""))
		return ("image-picker:" if image_picker_mode else "") + JSON.stringify(["cloud", _cloud_stack[0].get("id", ""), directory_id if not directory_id.is_empty() else _cloud_path(), media_filter])
	return _folder_key()

func _browse_network() -> bool:
	return archives.network() if archives.browsing else section != Section.LOCAL

func _browse_activity() -> void:
	_browse_revision = browse_memory.revision
	_browse_save_scope = _browse_scope()
	_browse_save_at = Time.get_ticks_msec() + 500

func _change_media_filter(value: int) -> void:
	if media_filter == value: return
	if subtitle_filter.active() and subtitle_filter.directory_mode:
		media_browse_intent = 0; media_filter = value
		_reset_navigation(); _position_to_restore = {}; refresh(); return
	if archives.browsing:
		archives.save_position(); media_filter = value; archives.remembered_filter = value; scroll = 0.0
		_browse_activity()
		var route: Dictionary = browse_memory.lookup(archives.route_scope(), archives.network()) if restore_directory_position else {}
		var directory := str(route.get("archive_directory", archives.directory))
		if archives.directory_exists(directory): archives.directory = directory
		_position_to_restore = browse_memory.lookup(archives.position_scope(), archives.network()) if restore_directory_position else {}
		refresh(); return
	_save_folder_position()
	media_browse_intent = 0; media_filter = value; _browse_return_restore = false
	_browse_activity(); _reset_navigation(); _position_to_restore = {}
	if not _browse_scope().is_empty():
		if section == Section.CLOUD and platform and cloud_pagination.mode == "paged": _load_cloud()
		elif restore_directory_position:
			var saved := browse_memory.lookup(_browse_scope(), _browse_network())
			_position_to_restore = saved.get("position", {}) if section == Section.CLOUD else saved
	refresh_rows()

## The rows changed (2026-11-28): redraw only the list when the page around it would come out the
## same. A full redraw also rebuilds the navigation column, header and footer; on a file-type
## switch Quest 3 lost about four frames to it, and the room, reprojected meanwhile, jolted against
## the panel. Anything else still redraws the page.
func refresh_rows() -> void:
	var started := Time.get_ticks_usec()
	_refresh_rows()
	FrameHitches.spent("library", started)

func _refresh_rows() -> void:
	if _drawn_chrome.is_empty() or not _rows_redrawable(): _refresh_page(); return
	subtitle_filter.prepare()
	_rebuild_rows()
	if _page_chrome() != _drawn_chrome or not _rows_redrawable():
		_draw(); _align_playback_panel(); return
	# What changed is repainted once, on the planes holding it; the rest of the menu keeps its capture.
	_repaint_batch = []
	if not _reflow_rows(): _redraw_file_rows()
	for button in _buttons:
		if button.target == CLEAR_HISTORY and button.node.visible == rows.is_empty():
			button.node.visible = not rows.is_empty(); _repaint_batch.append(button.node)
		if button.target < FILTER_BASE or button.target > FILTER_BASE + LAST_FILTER: continue
		_paint_filter(button, button.target == FILTER_BASE + media_filter)
		_repaint_batch.append(button.node)
	if _tips.has(CLEAR_HISTORY): _tips[CLEAR_HISTORY] = _clear_history_tip()
	if section == Section.CLOUD or (section == Section.RECENT and not _update_recent_pager()): _redraw_pager()
	if section == Section.CLOUD: _sync_cloud_busy()
	_update_highlights()
	var changed: Array = _repaint_batch.filter(func(node): return is_instance_valid(node))
	_repaint_batch = null
	composition_nodes_changed.emit(changed)
	_align_playback_panel()

func _rows_redrawable() -> bool:
	return section in [Section.RECENT, Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD] and not compact \
		and _plain_file_grid() and not archives.browsing and choices.opened.is_empty() and not release_notes.opened \
		and not theme_editor.opened and not voice_manager.opened and not cloud_pagination.opened and not cloud_error.opened \
		and not collections.active() and not account_panel.active() and not cloud_search.active and cloud_accounts.mode.is_empty() \
		and not (section == Section.CLOUD and _cloud_stack.is_empty()) \
		and _buttons.any(func(button): return button.target == FILTER_BASE + media_filter and is_instance_valid(button.node))

## What the page around the list shows that new rows or another file type can change. While it is
## what the last full redraw drew, its header and footer still hold.
var _drawn_chrome := []
func _page_chrome() -> Array:
	var chrome := [section, view_mode, file_actions.has_selection(), file_actions.needs_footer(), directory_music.selecting,
		directory_music.can_select() and browser_content() and rows.any(directory_music.song),
		preload("res://scripts/online_panorama_panel.gd").AVAILABLE and media_filter == 2, _footer_status(),
		subtitle_filter.active(), collections.has_selection(), file_actions.entry_state(), cloud_error.shows_notice()]
	# The pager, the header's Loading and the controls a loading page disables are redrawn or
	# changed in place; selection footers are not, so a page loading under one redraws the page.
	if directory_music.selecting or file_actions.needs_footer() or collections.has_selection(): chrome.append(_cloud_busy)
	if section == Section.RECENT:
		chrome.append(collections.home_tab)
	if section == Section.CLOUD:
		chrome.append_array([_cloud_stack.size(), cloud_pagination.mode, cloud_error.detail])
	return chrome

## The page counter and its buttons, Recent's or a cloud folder's, kept apart so they can be
## redrawn alone when another file type or a loading page changes them.
var _pager_nodes: Array = []
func _draw_pager() -> void:
	var buttons := _buttons.size(); var labels := _labels.size()
	var slot := _pager_slots()
	if not archives.browsing and section == Section.RECENT:
		_button(RECENT_PREVIOUS, "‹", Vector2(slot.x, _foot_y()), Vector2(0.09, 0.07), _recent_page > 0)
		_style_action(_buttons.back())
		_label("%d / %d" % [_recent_page + 1, _recent_page_count()], Vector3(slot.y, _foot_y(), 0.004), 18)
		_button(RECENT_NEXT, "›", Vector2(slot.z, _foot_y()), Vector2(0.09, 0.07), _recent_page + 1 < _recent_page_count())
		_style_action(_buttons.back())
	var cloud_page_y := -0.59 if file_actions.has_selection() or directory_music.selecting else _foot_y()
	if not archives.browsing and section == Section.CLOUD and not _cloud_stack.is_empty() and not cloud_error.shows_notice():
		if not subtitle_filter.draw_paging(cloud_page_y) and not cloud_pagination.draw_footer(cloud_page_y, false):
			_button(CLOUD_PREVIOUS, "‹", Vector2(slot.x, cloud_page_y), Vector2(0.09, 0.07), not _cloud_busy and _cloud_page > 0)
			_style_action(_buttons.back())
			var pages := str(maxi(_cloud_page + 1, maxi(1, ceili(float(_cloud_total) / _cloud_page_size)))) if _cloud_total >= 0 else ("…" if _cloud_next >= 0 else str(_cloud_page + 1))
			_label("%d / %s" % [_cloud_page + 1, pages], Vector3(slot.y, cloud_page_y, 0.004), 18)
			_button(CLOUD_NEXT, "›", Vector2(slot.z, cloud_page_y), Vector2(0.09, 0.07), not _cloud_busy and _cloud_next >= 0)
			_style_action(_buttons.back())
	_pager_nodes = _buttons.slice(buttons).map(func(button): return button.node) + _labels.slice(labels)
	if section == Section.RECENT: _show_recent_pager()

## Hidden rather than absent while there is one page, so a switch of file type changes no layout.
func _show_recent_pager() -> void:
	var needed := _pager_needed(_recent_page_count())
	for node in _pager_nodes: node.visible = needed

func _redraw_pager() -> void:
	var freed := {}
	for node in _pager_nodes:
		if is_instance_valid(node): freed[node] = true
	for index in range(_buttons.size() - 1, -1, -1):
		var button: Dictionary = _buttons[index]
		if not freed.has(button.node): continue
		for hand in _hover:
			if _hover[hand] == button.target: _hover[hand] = NONE
		_buttons.remove_at(index)
	for node in freed:
		if node is Label3D: _labels.erase(node)
		node.free()
	_draw_pager()
	composition_layout_changed.emit()

## A cloud page loading disables the controls that would start another request and shows
## Loading in the header; both change in place.
var _cloud_loading_label: Label3D
func _sync_cloud_busy() -> void:
	if is_instance_valid(_cloud_loading_label): _cloud_loading_label.visible = _cloud_loading_in_header()
	for button in _buttons:
		match int(button.target):
			CloudSearch.OPEN: _set_button_enabled(button, not _cloud_busy)
			FileActions.SORT: _set_button_enabled(button, file_actions.sort_enabled())
			FileActions.EDIT_MODE: _set_button_enabled(button, file_actions.entry_enabled(file_actions.entry_state()))

## What the footer's status line says.
func _footer_status() -> String:
	var footer_status := I18n.t(subtitle_filter.status_text()) if subtitle_filter.active() and not cloud_error.opened else (cloud_error.summary_text() if not archives.browsing and section == Section.CLOUD else I18n.t(status))
	if cloud_error.shows_notice() or (_cloud_loading_in_header() and footer_status == I18n.t("Loading…")):
		footer_status = ""
	if audio_import_mode and not str(_audio_preview_state.get("audio_preview_error", "")).is_empty(): footer_status = I18n.t(str(_audio_preview_state.audio_preview_error))
	elif audio_import_mode and _audio_preview_state.get("audio_preview_loading", false): footer_status = I18n.t("Loading preview")
	return footer_status

func _clear_history_tip() -> String:
	var tip := I18n.t(["Clear history", "Clear video history", "Clear image history"][media_filter if media_filter in [1, 2] else 0])
	if media_filter == MODEL_FILTER: return tip + " · " + I18n.t("3D model")
	return tip + " · " + I18n.t("Books") if media_filter == BOOK_FILTER else tip

func checkpoint_browse() -> void:
	if visible: _save_folder_position()
	browse_memory.flush()

func browse_policy_changed() -> void:
	browse_memory.policy_changed()
	_browse_save_at = 0

func clear_browse_history(network_only: bool) -> bool:
	var ok := browse_memory.clear_history(network_only)
	server_browser.forget_section()
	_browse_save_at = 0
	_fling = 0.0
	_cloud_positions.clear()
	for key in _folder_positions.keys():
		if not network_only or not str(key).begins_with(str([Section.LOCAL]).trim_suffix("]")): _folder_positions.erase(key)
	# Invalidate affected deferred restores; loaded rows cannot resurrect cleared history.
	_cloud_requested_position = {}; _cloud_requested_scroll = 0.0
	_browse_cloud_restore = {}
	_browse_expired_page = false
	if not network_only or section != Section.LOCAL:
		_restore_folder_key = ""; _position_to_restore = {}; _layout_anchor = {}; _browse_focus = {}; _return_uri = ""
	else: _browse_revision = browse_memory.revision
	if not network_only or int(_playback_context.get("section", -1)) != Section.LOCAL: _playback_context = {}
	return ok

func _saved_cloud_position() -> Dictionary:
	if _browse_scope().is_empty(): return _cloud_positions.get(_cloud_position_key(), {}).duplicate(true)
	if not restore_directory_position and not _browse_return_restore: return {}
	var saved := browse_memory.lookup(_browse_scope(), true)
	if saved.is_empty(): return {}
	if saved.get("offsets") is Array: return saved
	# Persist an offset hint, not a provider cursor chain. Only offset-based APIs can reuse it.
	if cloud_pagination.provider() not in ["115_open", "115_client", "baidu", "webdav"]:
		if int(saved.get("page", 0)) > 0:
			saved.expired_page = true; saved.position = {}; saved.scroll = 0.0
		saved.page = 0; saved.offset = 0
	var page := clampi(int(saved.get("page", 0)), 0, cloud_pagination.MAX_PAGE - 1)
	var offsets: Array[int] = []; offsets.resize(page + 1)
	for i in offsets.size(): offsets[i] = i * maxi(1, int(saved.get("page_size", 48)))
	offsets[page] = maxi(0, int(saved.get("offset", 0)))
	saved.offsets = offsets
	return saved

func _save_folder_position(opened_folder: Dictionary = {}) -> void:
	if archives.browsing: archives.save_position(opened_folder); return
	if cloud_search.active or subtitle_filter.active() or account_panel.active() or not _editor.is_empty(): return
	if cloud_pagination.opened or cloud_error.opened or collections.active() or archives.opened or not file_actions.modal.is_empty(): return
	if section == Section.CLOUD and not cloud_pagination.batch.is_empty(): return
	var anchor := capture_position() if opened_folder.is_empty() else Presentation.folder_anchor(rows, scroll, _cols(), opened_folder)
	if not _browse_scope().is_empty():
		if not opened_folder.is_empty(): _browse_focus = {"scope": _browse_scope(), "scroll": scroll, "anchor": anchor}
		elif _browse_focus.get("scope", "!") == _browse_scope() and is_equal_approx(float(_browse_focus.get("scroll", -1)), scroll): anchor = _browse_focus.anchor
	if not rows.is_empty() and not _browse_scope().is_empty() and not anchor.get("browse", false):
		anchor.browse = true
		anchor.key = Presentation.browse_key(rows[clampi(int(anchor.index), 0, rows.size() - 1)])
	if section == Section.CLOUD:
		if _cloud_busy or not cloud_accounts.mode.is_empty() or _cloud_location != _cloud_path(): return
		_cloud_positions[_cloud_position_key()] = {"page": _cloud_page, "offsets": _cloud_offsets.duplicate(),
			"scroll": scroll, "position": anchor, "filter": media_filter, "order": file_actions.cloud_order(), "page_size": _cloud_page_size}
		var saved: Dictionary = _cloud_positions[_cloud_position_key()].duplicate(true)
		saved.offset = int(_cloud_offsets[_cloud_page]) if _cloud_page < _cloud_offsets.size() else 0
		if cloud_pagination.mode != "paged":
			# A visible index in accumulated pages is not an offset into one remote page.
			saved.page = 0; saved.offset = 0
		if not rows.is_empty(): browse_memory.remember(_browse_scope(), true, saved, _browse_revision)
		while _cloud_positions.size() > 32: _cloud_positions.erase(_cloud_positions.keys()[0])
	else:
		var key := _folder_key()
		if key.is_empty(): return
		_folder_positions[key] = anchor
		if not rows.is_empty(): browse_memory.remember(_browse_scope(), _browse_network(), anchor, _browse_revision)
		while _folder_positions.size() > 64: _folder_positions.erase(_folder_positions.keys()[0])

func _restore_folder_position() -> void:
	if not _restore_folder_key.is_empty() and _restore_folder_key == _folder_key():
		var saved: Variant = _folder_positions.get(_restore_folder_key, {}) if _browse_scope().is_empty() else browse_memory.lookup(_browse_scope(), _browse_network())
		if not _browse_scope().is_empty() and not restore_directory_position and not _browse_return_restore: saved = {}
		if saved is Dictionary: _position_to_restore = saved.duplicate(true)
		else: scroll = float(saved)
		_restore_folder_key = ""

func _plain_file_grid() -> bool:
	if archives.browsing: return is_instance_valid(_list)
	return section in [Section.RECENT, Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD] \
		and _editor.is_empty() and not account_panel.active() and not cloud_search.active \
		and cloud_accounts.mode.is_empty() and file_actions.modal.is_empty() and is_instance_valid(_list)

## Scrolling replaces only visible rows. Keep navigation, header, footer and their textures alive.
func _redraw_file_rows() -> void:
	_hide_tooltip()
	composition_layout_changed.emit()
	# Inline controls (audio audition, its seek rail, and future row widgets) have
	# their own target IDs but are freed with the list. Unregister by ownership,
	# not just the main row's numeric target range, before destroying that subtree.
	audio_preview_seek.clear_layout()
	_audio_preview_rows.clear(); _subtitle_task_buttons.clear()
	var removed := {}
	for index in range(_buttons.size() - 1, -1, -1):
		var button: Dictionary = _buttons[index]
		var in_list: bool = is_instance_valid(button.node) and _list.is_ancestor_of(button.node)
		if in_list or _row_target(button.target) or collections.row_target(button.target) or file_actions.selection_target(button.target) or button.target == SCROLLBAR:
			removed[button.target] = true
			_tips.erase(button.target)
			if button.target == SCROLLBAR: button.node.free()
			_buttons.remove_at(index)
	for hand in _hover:
		if removed.has(_hover[hand]): _hover[hand] = NONE
	_decorations.erase(_list); _list.free()
	if is_instance_valid(_bar_thumb):
		_decorations.erase(_bar_thumb); _bar_thumb.free()
	_draw_rows()
	composition_layout_changed.emit()

## A file-type switch reflows the drawn list in place (2026-11-28). Quest 3 spent 11-22 ms rebuilding
## the drawn rows of a recent-files list and then about 6 ms regathering every plane of the menu,
## and taking rows out of the tree and back costs as much as drawing them. So the list node stays:
## a drawn row whose entry comes back moves to its new index, its targets, tooltips and owed card
## actions following it to the new slot; the other rows are freed, and new ones are drawn into the
## planes the list already has, as scrolling does. Returns false, changing nothing, when the list
## cannot be reflowed and must be redrawn.
func _reflow_rows() -> bool:
	if not _recycled() or not is_instance_valid(_list) or file_actions.editing \
			or file_actions.list_management() or file_actions.has_selection() or collections.has_selection() \
			or directory_music.selecting or status != "":
		return false
	var drawn := {}
	var owned := {}
	for index in _row_records:
		var record: Dictionary = _row_records[index]
		if not record.has("row") or record.nodes.any(func(node): return not is_instance_valid(node) or node.get_parent() != _list): return false
		if record.buttons.filter(func(button): return _row_target(button.target)).size() != 1: return false
		for node in record.nodes: owned[node] = true
		var key: int = record.row.hash()
		if not drawn.has(key): drawn[key] = []
		drawn[key].append(index)
	# The list holds only its rows (the empty-list dash aside); anything else is not this layout's.
	for node in _list.get_children():
		if node.has_meta("list_plane_probe"): owned[node] = true
	if _list.get_children().any(func(node): return not owned.has(node) and not node.has_meta("empty_list")): return false
	# An empty list still holds its dash, which leads the new rows to the list's planes.
	var sibling: Node3D = _row_records.values()[0].nodes[0] if not _row_records.is_empty() else null
	if not sibling and _list.get_child_count() > 0: sibling = _list.get_child(0)
	if not sibling: return false
	# A row's tip would follow a moved row; the filter icon's tip stays put, and hiding it would
	# regather the menu the reflow exists to spare.
	if _hover.values().any(func(target): return _row_target(target)): _hide_tooltip()
	var first := _first_line() * _cols()
	var last := mini(rows.size(), first + _drawn_slots())
	var kept := {}
	for index in range(first, last):
		for candidate: int in drawn.get(rows[index].hash(), []):
			if _row_records[candidate].row == rows[index]:
				kept[index] = candidate; drawn[rows[index].hash()].erase(candidate); break
	# Rows that do not come back give up their targets now; their nodes stay until the new rows
	# have joined the list's planes, which are found through them.
	var doomed: Array = []
	var removed := {}
	var used := {}
	for old in kept.values(): used[old] = true
	for old in _row_records.keys():
		if used.has(old): continue
		var record: Dictionary = _row_records[old]
		for button: Dictionary in record.buttons:
			removed[button.target] = true; _tips.erase(button.target); _buttons.erase(button)
		doomed.append_array(record.nodes.filter(func(node): return node.get_parent() == _list))
	for child in _list.get_children():
		if not owned.has(child): doomed.append(child)
	var records := {}
	var tips := {}
	var owed := {}
	for index in kept:
		var old: int = kept[index]
		var record: Dictionary = _row_records[old]
		var old_slot: int = record.buttons.filter(func(button): return _row_target(button.target))[0].target - ROW_BASE
		var slot := _row_slot(index)
		var shift := slot - old_slot
		var offset := _row_offset(index) - _row_offset(old)
		var keys: Array = record.buttons.map(func(button): return int(button.target))
		for base in collections.CARD_ACTIONS: keys.append(base + old_slot)
		for key in keys:
			if _tips.has(key): tips[key + shift] = _tips[key]
			_tips.erase(key)
		for button: Dictionary in record.buttons:
			removed[button.target] = true
			button.target += shift
			if button.has("list_row"): button.list_row += shift
			if button.has("collection_hover"): button.collection_hover += shift
			button.rect.position += offset
		for node: Node3D in record.nodes: node.position += Vector3(offset.x, offset.y, 0)
		record.row = rows[index]
		records[index] = record
		owed[index] = [collections.take_pending_actions(ROW_BASE + old_slot), slot, offset]
	for hand in _hover:
		if removed.has(_hover[hand]): _hover[hand] = NONE
	collections.forget_pending_actions()
	_tips.merge(tips, true)
	for index in owed: collections.move_pending_actions(owed[index][0], owed[index][1], owed[index][2], _list)
	_row_records = records
	audio_preview_seek.clear_layout()
	_audio_preview_rows.clear(); _subtitle_task_buttons.clear()
	var added: Array[Node] = []
	set_meta("composition_adopting", true)
	for index in range(first, last):
		if records.has(index): continue
		_draw_recorded_row(index)
		added.append_array(_row_records[index].nodes)
	var note := _draw_list_note()
	if note: added.append(note)
	set_meta("composition_adopting", false)
	if not added.is_empty(): composition_nodes_added.emit(added, sibling)
	# Their planes repaint first: a plane they leave empty has nothing else leading to it.
	if not doomed.is_empty(): composition_nodes_changed.emit(doomed)
	for node in doomed:
		_decorations.erase(node)
		if node is Label3D: _labels.erase(node)
		node.free()
	# The scrollbar follows the new length: freed, resized, or drawn into the plane beside it.
	var bar: Array = _buttons.filter(func(button): return button.target == SCROLLBAR)
	# A bar that goes repaints its plane first: once freed, nothing leads to that plane.
	var gone: Array = bar.map(func(button): return button.node) + ([_bar_thumb] if is_instance_valid(_bar_thumb) else [])
	if not gone.is_empty() and (_max_scroll() <= 0 or bar.size() != 1 or not is_instance_valid(_bar_thumb)):
		composition_nodes_changed.emit(gone)
	if _max_scroll() <= 0:
		for button in bar: _buttons.erase(button); button.node.free()
		if is_instance_valid(_bar_thumb): _decorations.erase(_bar_thumb); _bar_thumb.free()
		_bar_thumb = null
	elif is_instance_valid(_bar_thumb) and bar.size() == 1:
		_bar_thumb.mesh.size.y = _bar_span().y * float(_lines()) / _line_count()
		_bar_thumb.material_override.set_shader_parameter("surface_size", _bar_thumb.mesh.size)
	else:
		for button in bar: _buttons.erase(button); button.node.free()
		if is_instance_valid(_bar_thumb): _decorations.erase(_bar_thumb); _bar_thumb.free()
		var filter: Array = _buttons.filter(func(button): return button.target == FILTER_BASE + media_filter)
		set_meta("composition_adopting", true)
		_draw_scrollbar()
		set_meta("composition_adopting", false)
		var scrollbar: Array[Node] = [_buttons.back().node, _bar_thumb]
		if filter.is_empty(): composition_layout_changed.emit()
		else: composition_nodes_added.emit(scrollbar, filter[0].node)
	_repainted([_list] + ([_bar_thumb] if is_instance_valid(_bar_thumb) else []))
	_place_list()
	return true

func _bar_width() -> float: return 0.012
func _bar_color() -> Color: return MUTED
## Scrollbar: the thumb shows position and length; pointing at the track jumps there.
func _draw_scrollbar() -> void:
	var top := _bar_span().x
	var height := _bar_span().y
	var bar_x := 0.925 + _media_reach() if (section == Section.MEDIA_SERVER and not archives.browsing) and server_browser.media_content() else _scrollbar_x()
	_button(SCROLLBAR, "", Vector2(bar_x, top - height * 0.5), Vector2(0.04, height))
	_style_scrollbar(_buttons.back())
	var thumb := height * float(_lines()) / _line_count()
	_bar_thumb = _decoration(Vector2(_bar_width(), thumb), Vector2(bar_x, top - thumb * 0.5), _bar_color())
	_bar_thumb.material_override.render_priority = 13

## Where row [index] sits in a recycled list, from the list's origin.
func _row_offset(index: int) -> Vector2:
	if _grid(): return Vector2((index % _grid_columns()) * GRID_PITCH.x, -(index / _grid_columns()) * GRID_PITCH.y)
	return Vector2(0, -index * _pitch())

## The recent-files pager changes its count and arrows in place; false when it is not drawn.
func _update_recent_pager() -> bool:
	if archives.browsing or section != Section.RECENT: return false
	var count: Array = _pager_nodes.filter(func(node): return is_instance_valid(node) and node is Label3D)
	var arrows: Array = _buttons.filter(func(button): return button.target in [RECENT_PREVIOUS, RECENT_NEXT])
	if count.size() != 1 or arrows.size() != 2: return false
	count[0].text = "%d / %d" % [_recent_page + 1, _recent_page_count()]
	for button in arrows:
		_set_button_enabled(button, _recent_page > 0 if button.target == RECENT_PREVIOUS else _recent_page + 1 < _recent_page_count())
	_show_recent_pager()
	_repainted(count + arrows.map(func(button): return button.node))
	return true

func refresh() -> void:
	var started := Time.get_ticks_usec()
	_refresh_page()
	FrameHitches.spent("library", started)

func _refresh_page() -> void:
	if release_notes.opened: _draw(); return
	if visible and cloud_accounts.can_resume_hidden():
		cloud_accounts.open_hidden()
		return
	subtitle_filter.prepare()
	if section == Section.WEB and not Distribution.web_browser_enabled():
		web_browser.close()
		section = Section.RECENT
	if not voice_manager.opened and not theme_editor.opened: _rebuild_rows()
	_draw()
	_align_playback_panel()

func _update_highlights() -> void:
	# Keep captions and selected/favorite ink stable; image cards leave their plate quiet.
	var media := section == Section.MEDIA_SERVER
	for button in _buttons:
		if app_actions.is_action(int(button.target)) or button.get("current_source", false): continue
		if media and button.has("hover_picture"): button["hover_color"] = button.base_color
		elif media and button.base_color != ACCENT: button["hover_color"] = UiTheme.color("media_hover")
		else: button.erase("hover_color")
	super._update_highlights()
	var changed: Array[Node] = []
	var focused_artwork := {}
	var hovered_targets := highlighted_targets()
	for button in _buttons:
		var hovered: bool = media and button.enabled and hovered_targets.has(button.target)
		if hovered and button.has("artwork") and focused_artwork.is_empty():
			focused_artwork = button.artwork
		if button.get("media_hovered", false) == hovered: continue
		if button.has("hover_picture"):
			button.media_hovered = hovered
			button.hover_picture.material_override.set_shader_parameter("hovered", hovered)
			changed.append(button.hover_picture); continue
		if not button.node is MeshInstance3D: continue # Text-only dismiss regions have no frame.
		var material = button.node.material_override
		if not material is ShaderMaterial: continue
		var shader: Shader = button.node.get_meta("menu_original_shader", material.shader)
		if shader != SURFACE and shader != server_browser.gallery.BUTTON_OUTLINE: continue
		button["media_hovered"] = hovered
		if material.get_shader_parameter("hovered") != hovered:
			if hovered: material.set_shader_parameter("hover_strength", UiTheme.EYE_FRAME if _eyes_only(button.target) else 1.0)
			material.set_shader_parameter("hovered", hovered); changed.append(button.node)
	if media and focused_artwork.is_empty():
		for region in _hover_regions:
			if hovered_targets.has(region.target) and region.has("artwork"):
				focused_artwork = region.artwork
				break
	server_browser.artwork.focus = focused_artwork
	if not changed.is_empty(): _repainted(changed)

func refresh_music_quick_controls() -> void:
	if web_browser.active(): return
	if not audio_import_mode and music_quick and music_quick.active:
		music_quick.redraw(background_audio_provider.call() if background_audio_provider.is_valid() else {})
		return
	_draw(); _align_playback_panel()

## Editing and checkmarks change visible controls only; directory rows/order stay intact.
func refresh_file_selection() -> void:
	scroll = clampf(scroll, 0.0, _max_scroll())
	_draw()
	_align_playback_panel()

func file_entry_snapshots() -> Array:
	var snapshots: Array = [_local_entries, _smb_entries, _cloud_entries]
	for field in ["_local_entries", "_smb_entries", "_cloud_entries"]:
		if _playback_context.get(field) is Array: snapshots.append(_playback_context[field])
	return snapshots

## Confirmed mutations patch existing data. Preserve the surrounding files even if a renamed
## item sorts elsewhere; a removed top item falls back to the neighboring index.
func remove_file_rows(target: Dictionary) -> void:
	var anchor := capture_position()
	var uri := str(target.uri); var cloud_id := str(target.get("cloud_id", ""))
	var cloud_count := 0
	for entry in _cloud_entries:
		if str(entry.get("uri", entry.get("delete_uri", ""))) == uri and str(entry.get("cloud_id", "")) == cloud_id: cloud_count += 1
	var playback_cloud_count := 0
	for entry in _playback_context.get("_cloud_entries", []):
		if str(entry.get("uri", entry.get("delete_uri", ""))) == uri and str(entry.get("cloud_id", "")) == cloud_id: playback_cloud_count += 1
	for entries in file_entry_snapshots():
		for index in range(entries.size() - 1, -1, -1):
			var entry: Dictionary = entries[index]
			if str(entry.get("uri", entry.get("delete_uri", ""))) == uri and str(entry.get("cloud_id", "")) == cloud_id: entries.remove_at(index)
	var shown: Array = [rows]
	if cloud_count > 0 and not cloud_pagination.batch.is_empty(): shown.append(cloud_pagination.visible_rows)
	for list: Array in shown:
		for index in range(list.size() - 1, -1, -1):
			if file_actions.row_uri(list[index]) == uri and str(list[index].get("cloud_id", "")) == cloud_id: list.remove_at(index)
	if cloud_count > 0:
		if _cloud_total >= 0: _cloud_total = maxi(0, _cloud_total - cloud_count)
		if _cloud_next >= 0: _cloud_next = maxi(0, _cloud_next - cloud_count)
	if playback_cloud_count > 0:
		for field in ["_cloud_total", "_cloud_next"]:
			if int(_playback_context.get(field, -1)) >= 0: _playback_context[field] = maxi(0, int(_playback_context[field]) - playback_cloud_count)
		var saved_paging: Dictionary = _playback_context.get("cloud_paging", {})
		if not saved_paging.is_empty(): saved_paging.raw_count = maxi(0, int(saved_paging.raw_count) - playback_cloud_count)
	_finish_file_rows_change(anchor, cloud_count)

func rename_file_rows(updates: Dictionary, anchor: Dictionary) -> void:
	var sorted := file_actions.sortable() and section != Section.CLOUD
	var changed: Array[Dictionary] = []
	for index in range(rows.size() - 1, -1, -1):
		var key := file_actions.row_key(rows[index])
		if not updates.has(key): continue
		var row := _entry_row(updates[key])
		if sorted:
			rows.remove_at(index); changed.append(row)
		else: rows[index] = row
	if not changed.is_empty():
		var order := file_actions.order()
		var grouped := file_actions.folders_first()
		for row in changed:
			var left := 0; var right := rows.size()
			while left < right:
				var middle := (left + right) / 2
				if FileActions.Order.before(rows[middle], row, order, grouped): left = middle + 1
				else: right = middle
			rows.insert(left, row)
	_finish_file_rows_change(anchor)

func _finish_file_rows_change(anchor: Dictionary, removed_cloud: int = 0) -> void:
	if section == Section.CLOUD: cloud_pagination.files_changed(removed_cloud)
	file_actions.reconcile()
	_position_to_restore = {}
	scroll = clampf(Presentation.position(rows, anchor, _cols()), 0.0, _max_scroll())
	focus_index = clampi(focus_index, 0, maxi(0, rows.size() - 1))
	_drag = {}; _fling = 0.0

## Pagination is invalidated after a mutation, but the current offset remains usable.
func refresh_cloud_mutation() -> void:
	if section != Section.CLOUD or _cloud_stack.is_empty(): return
	_cloud_positions.erase(_cloud_position_key())
	var page := _cloud_page
	if _cloud_entries.is_empty() and page > 0: page -= 1
	_cloud_offsets.resize(page + 1)
	_load_cloud(false, true, page)
	if page < _cloud_page:
		_cloud_requested_position = {"index": maxi(0, _cloud_page_size - 1)}

# --- requests -------------------------------------------------------------------------------

func _request(kind: String, id: Variant) -> void:
	if kind in ["local", "smb_browse", "dlna_browse"]: thumbnail_prefetch.cancel()
	if id is int and id > 0:
		if kind in ["local", "smb_browse", "dlna_browse"] and (_browse_loaded_scope != _browse_scope() or \
			(kind == "local" and _local_entries.is_empty()) or (kind == "smb_browse" and _smb_entries.is_empty()) or (kind == "dlna_browse" and _dlna_entries.is_empty())):
			_browse_loaded_scope = _browse_scope()
			_restore_folder_key = _folder_key()
		if kind == "cloud":
			for previous in _pending.keys():
				if _pending[previous] == "cloud":
					_pending.erase(previous)
		if kind.begins_with("dlna") and kind not in ["dlna_save", "dlna_remove"]:
			for previous in _pending.keys():
				if _pending[previous] == kind: _pending.erase(previous)
		if kind == "smb_browse":
			_smb_auth_request = id
			for previous in _pending.keys():
				if _pending[previous] == kind: _pending.erase(previous)
		_pending[id] = kind
		if _manual_refresh_start and kind in ["local", "smb_browse", "dlna_browse", "cloud"]:
			_manual_refresh_id = id
		if kind == "local":
			for previous in _pending.keys():
				if previous != id and _pending[previous] == "local": _pending.erase(previous)
		status = "Loading…"
	else:
		status = "Unavailable"

func _on_media_list(id: int, payload: String) -> void:
	if cloud_search.receive(id, payload): return
	if file_actions.receive(id, payload): return
	if cloud_accounts.receive(id, payload): return
	# Unsolicited store notifications also work when Quest does not pause/resume VR.
	if id == 0:
		var event: Variant = JSON.parse_string(payload)
		if event is Dictionary and event.get("source") == "local_storage":
			if event.get("state") == "error":
				if section == Section.LOCAL and not experience_open(): status = "Storage device unavailable"; refresh()
				return
			var volumes: Array = event.get("volumes", [])
			if volumes == _local_volumes: return
			var removed := _external_volumes().filter(func(volume): return not volumes.any(func(current): return str(current.id) == str(volume.id)))
			_local_volumes = volumes
			for volume in removed: storage_removed.emit(volume.duplicate(true))
			if not _local_stack.is_empty() and _local_path() != Experience.FOLDER and not str(_local_stack[0].id).begins_with("library://") and not _local_volumes.any(func(volume): return str(volume.id) == str(_local_stack[0].id)):
				_local_stack.clear(); _local_entries = []
			if section == Section.LOCAL and not account_panel.active() and _storage_stop_pending.is_empty():
				_load_section()
			if visible: refresh()
			return
		if event is Dictionary and event.get("source") == "local_access":
			var access_state := str(event.get("state", "error"))
			_local_grant_pending = access_state in ["requested", "settings_opened"]
			if section != Section.LOCAL or experience_open() or account_panel.active(): return
			if not str(event.get("path", "")).is_empty() and str(event.path) != _local_path(): return
			if access_state == "granted": _load_section()
			elif access_state == "settings_opened": status = "Allow access in system settings"
			elif access_state == "requested": status = "Choose a folder" if _local_access_mode() == "directory" else "Media access needed"
			else: status = str(event.get("error", "Permission settings unavailable"))
			if visible: refresh()
			return
		if event is Dictionary and event.get("source") == "medialib" and event.get("server_id") == server_browser.local.SERVER:
			local_library.event(event); return
		if event is Dictionary and event.get("source") == "medialib" and event.get("state") == "accounts_changed":
			reading_covers.cancel(platform)
			if _playback_context.has("shelf"): _playback_context.clear()
			collections.source_accounts.erase("server")
			server_browser.setup = false
			server_browser.forget_section()
			if section == Section.MEDIA_SERVER:
				# Let a VR deletion finish its saved-filter cleanup before reloading.
				if server_browser.pending.values().any(func(request): return request.action == "remove"): return
				server_browser.load_servers()
				refresh()
			elif visible and (section == Section.RECENT or quick_access.shown()):
				refresh()
			return
	if cloud_pagination.receive(id, payload): return
	if local_library.receive(id, payload): return
	if reading_covers.receive(id, payload) or server_browser.receive(id, payload): return
	if not _pending.has(id):
		return
	var kind: String = _pending[id]
	_pending.erase(id)
	if kind.begins_with("dlna") and section != Section.DLNA: return
	if kind.begins_with("smb") and section != Section.SMB: return
	if kind == "cloud": _cloud_busy = false
	if kind == "cloud" and section != Section.CLOUD:
		return
	var parser := JSON.new()
	var parsed: Variant = parser.data if parser.parse(payload) == OK else null
	if not parsed is Dictionary:
		if kind == "cloud":
			file_actions.cloud_failed()
			status = "Cloud connection failed"
			cloud_error.receive({"error": status, "error_detail": "cloud.response: invalid JSON", "offset": _cloud_offsets[_cloud_requested_page]})
			refresh()
		return
	var result: Dictionary = parsed
	if kind == "local" and _local_path() == Experience.FOLDER: return
	if kind == "local" and result.has("path") and str(result.path) != _local_path(): return
	if kind == "local" and result.get("state") == "loading":
		_pending[id] = kind
		status = str(result.get("error", "Loading…"))
		if visible: refresh()
		return
	if kind == "local_eject":
		var volume_id := str(result.get("volume_id", ""))
		if not _storage_stop_pending.has(volume_id): return
		_storage_stop_pending.erase(volume_id)
		if str(result.get("state", "")) not in ["stopped", "released"]:
			_storage_stop_failures.append(str(result.get("error", "Storage stop failed")))
		if _storage_stop_pending.is_empty(): finish_storage_release(_local_eject_pending)
		return
	var accepted_order_fallback: bool = kind == "cloud" and bool(result.get("order_fallback", false)) and \
		result.get("sort_orders", []) is Array and str(result.get("order", "")) in result.get("sort_orders", [])
	var changed_order := kind == "cloud" and not file_actions.cloud_requested_order.is_empty()
	if kind == "cloud" and (str(result.get("path", "")) != _cloud_path() or \
		int(result.get("offset", 0)) != _cloud_offsets[_cloud_requested_page] or
		(not _cloud_path().is_empty() and (PlatformMethods.supports(platform, "media_cloud_sorted_page") or PlatformMethods.supports(platform, "media_cloud_directory_page") or cloud_pagination.supported()) and str(result.get("order", "")) != file_actions.cloud_order() and not accepted_order_fallback) or
		(cloud_pagination.supported() and result.get("state") == "ready" and int(result.get("page_size", -1)) != _cloud_page_size)):
		# A matching request ID with the wrong page is a protocol failure, not pending work.
		file_actions.cloud_failed()
		status = "Cloud connection failed"
		cloud_error.receive({"error": status, "error_detail": "cloud.response: path, offset or sort order did not match the requested page", "offset": _cloud_offsets[_cloud_requested_page]})
		if visible: refresh()
		return
	status = ""
	if kind == "cloud" and not _browse_cloud_restore.is_empty():
		result = _continue_browse_restore(result)
		if result.is_empty(): return
	var state := str(result.get("state", "error"))
	if kind == "smb_connect":
		if int(_smb_connect.get("request_id", -1)) != id: return
		var found: Dictionary = _smb_connect.server
		_smb_connect = {}
		if not visible or not _editor.is_empty() or not _smb_server.is_empty(): return
		if state == "ready":
			_smb_servers = result.get("servers", [])
			_smb_server = str(result.get("server_id", "")); _smb_path = ""
			_smb_entries = result.get("entries", [])
			scroll = 0.0
			_browse_loaded_scope = _browse_scope()
			_restore_folder_position()
		elif bool(result.get("auth_required", false)):
			_open_editor(found)
			_editor["connect_path"] = ""
		else: status = str(result.get("error", "Error")).left(80)
		refresh()
		return
	if kind == "smb_connect_save":
		if int(_editor.get("request_id", -1)) != id or not visible: return
		if state == "ready":
			_smb_servers = result.get("servers", [])
			_smb_server = str(result.get("saved_id", ""))
			_smb_path = str(_editor.get("connect_path", "")) if _editor.host == _editor.get("connect_host", _editor.host) else ""
			_smb_entries = []; _editor = {}; scroll = 0.0
			_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		else: status = str(result.get("error", "Error")).left(80)
		refresh()
		return
	if kind == "smb_browse":
		# The server was found at another address; editing it must not bring the old one back.
		if result.has("servers"): _smb_servers = result.servers
		if str(result.get("server_id", "")) != _smb_server or str(result.get("path", "")) != _smb_path: return
		if state != "ready" and bool(result.get("auth_required", false)) and id == _smb_auth_request and visible and _editor.is_empty():
			var saved: Array = _smb_servers.filter(func(server): return str(server.id) == _smb_server)
			if not saved.is_empty():
				_open_editor(saved[0])
				_editor["connect_path"] = _smb_path
				_editor["connect_host"] = _editor.host
				return
	# Auto-discovered DLNA servers are session-only in the backend. Discover once
	# on cold resume, then retry the same saved directory, never a media resource URL.
	if kind == "dlna_picker_resume":
		if not _image_picker_dlna_matches(): return
		if state == "ready":
			_dlna_servers = result.get("servers", [])
			_request("dlna_browse", platform.media_dlna_browse(_dlna_server, _image_picker_dlna_retry.object))
			if visible: refresh()
			return
	if kind == "dlna_browse" and state == "error" and result.get("error") == "DLNA server unavailable" \
		and _image_picker_dlna_matches() and not _image_picker_dlna_retry.attempted and PlatformMethods.supports(platform, "media_dlna_discover"):
		_image_picker_dlna_retry.attempted = true
		_request("dlna_picker_resume", platform.media_dlna_discover())
		if visible: refresh()
		return
	if kind == "cloud" and state == "ready" and _browse_expired_page:
		status = "Previous page expired; showing first page"; _browse_expired_page = false
	if state == "denied":
		match str(result.get("error", "")):
			"ALL_FILES_ACCESS_NEEDED": status = "All files access needed"
			"STORAGE_FOLDER_ACCESS_NEEDED": status = "Folder access needed"
			_: status = "Media access needed"
	elif state != "ready":
		if kind == "cloud": file_actions.cloud_failed()
		status = str(result.get("error", "Error")).left(80)
		if kind == "cloud": cloud_error.receive(result)
		# A folder from an earlier USB session (home, favorites) whose disk cannot be reopened now:
		# list the storage roots, where the drive is entered again, and keep the reason visible.
		if kind == "local" and status == USB_RECONNECT and section == Section.LOCAL 				and str(result.get("path", "")) == _local_path() and _local_path().begins_with("usb://"):
			open_usb_reconnect()
	else:
		match kind:
			"cloud":
				cloud_error.clear()
				if not _cloud_stack.is_empty() and result.get("sort_orders") is Array:
					_cloud_stack[0]["sort_orders"] = result.sort_orders.duplicate()
				cloud_search.observe(result)
				file_actions.commit_cloud(str(result.get("order", "")))
				_cloud_entries = result.get("entries", [])
				directory_artwork.accept(_artwork_location(), result)
				_cloud_page = _cloud_requested_page
				_cloud_next = int(result.get("next_offset", -1))
				_cloud_total = int(result.get("total", -1))
				_cloud_page_size = maxi(1, int(result.get("page_size", 48)))
				if subtitle_picker_mode: _subtitle_cloud_listing = result.duplicate()
				cloud_pagination.page_received(result)
				_reset_navigation()
				scroll = _cloud_requested_scroll
				_position_to_restore = _cloud_requested_position.duplicate(true)
			"local":
				if str(result.get("path", "")) == _local_path():
					# An old USB session's folder now lives under the current session; later actions use that.
					if str(result.get("live_path", "")).begins_with("usb://") and not _local_stack.is_empty():
						_local_stack[-1]["id"] = str(result.live_path)
					_local_entries = result.get("entries", [])
					directory_artwork.accept(_artwork_location() if section == Section.LOCAL else {}, result)
					_local_volumes = result.get("volumes", _local_entries.filter(func(entry): return entry.get("volume",false)) if _local_path().is_empty() else _local_volumes)
					_local_all_files = bool(result.get("all_files", true))
					if local_library.listing(): local_library.listed(result)
					_restore_folder_position()
					if not _local_release_notice.is_empty() and section == Section.LOCAL: status = _local_release_notice
					if _usb_takeover_pending and _local_path().is_empty() and section == Section.LOCAL: _continue_usb_takeover()
			"smb_servers":
				_smb_servers = result.get("servers", [])
			"smb_found":
				_smb_found = result.get("discovered", [])
			"smb_browse":
				if str(result.get("server_id")) == _smb_server and str(result.get("path")) == _smb_path:
					_smb_entries = result.get("entries", [])
					directory_artwork.accept(_artwork_location(), result)
					_restore_folder_position()
			"dlna_servers", "dlna_discover", "dlna_save", "dlna_remove":
				_dlna_servers = result.get("servers", [])
				if kind in ["dlna_save", "dlna_remove"] and int(_editor.get("request_id", -1)) == id:
					_editor = {}
					_dlna_server = ""; _dlna_stack.clear(); _dlna_entries.clear(); scroll = 0.0
			"dlna_browse":
				var current_object := str(_dlna_stack.back().id) if not _dlna_stack.is_empty() else "0"
				if str(result.get("server_id")) == _dlna_server and str(result.get("object_id", current_object)) == current_object:
					_dlna_entries = result.get("entries", [])
					directory_artwork.accept(_artwork_location(), result)
					_restore_folder_position()
	if visible:
		# A cloud page arriving changes the list, the pager and its loading state, all redrawn in place.
		if kind == "cloud" and state == "ready": refresh_rows()
		else: refresh()
		if (id == _manual_refresh_id and state == "ready" and result.get("freshness") == "fresh"
				and kind in ["local", "smb_browse", "dlna_browse"] and _artwork_scope() == _manual_refresh_scope):
			thumbnail_prefetch.refreshed(_manual_refresh_scope)
		if kind == "cloud" and state == "ready" and not _return_uri.is_empty() and rows.any(func(row):return str(row.get("uri", "")) == _return_uri):
			remember_playback_context(_return_uri)
	if changed_order and state == "ready": directory_order_changed.emit()

func _grant_local_access() -> void:
	if _local_grant_pending: return
	var mode := _local_access_mode()
	if mode == "none": return
	if mode == "directory":
		if PlatformMethods.supports(platform, "media_local_grant_directory"):
			_local_grant_pending = true
			status = "Choose a folder"
			platform.media_local_grant_directory(_local_path())
		else: status = "Folder picker unavailable"
	elif not PlatformMethods.supports(platform, "media_local_grant_all_files"):
		status = "Permission settings unavailable"
	else:
		_local_grant_pending = true
		status = "Loading…"
		platform.media_local_grant_all_files()
	refresh()

func _local_volume() -> Dictionary:
	var path := _local_path()
	if path.is_empty(): return {}
	for volume in _local_volumes:
		var root := str(volume.get("id", "")).trim_suffix("/")
		if path == root or path.begins_with(root + "/") or StorageVolume.contains_uri(volume, path): return volume
	return _local_stack[0] if not _local_stack.is_empty() else {}

func _local_access_mode() -> String:
	var path := _local_path()
	if path.is_empty() or path == Experience.FOLDER or path.begins_with("usb://"): return "none"
	if path.begins_with("library://"): return "none" if _local_all_files or local_library.page() else "all_files"
	var volume := _local_volume()
	if bool(volume.get("removable", false)) or path.begins_with("content://com.android.externalstorage.documents/"): return "directory"
	return "none" if _local_all_files else "all_files"

func _local_grant_needed() -> bool:
	return section == Section.LOCAL and status in ["Video access needed", "Media access needed", "All files access needed", "Folder access needed", "Select a folder on this storage device"] and _local_access_mode() != "none"

func _local_mount_recovery() -> bool:
	return section == Section.LOCAL and _local_path().begins_with("usb://") \
		and status == "USB device is in use; open a system-mounted entry"

func _local_eject_retry() -> bool:
	# PICO: the system mount cannot open files for apps; after a system eject this entry reads the disk.
	return section == Section.LOCAL and _local_path().begins_with("usb://") and status == USB_BUSY_EJECT

func _can_takeover_usb() -> bool:
	return _local_eject_retry() and PlatformMethods.supports(platform, "media_local_usb_takeover")

func _takeover_usb() -> void:
	# Explicit user action: the system treats the detached disk as removed while this app reads it.
	if not _can_takeover_usb(): return
	file_actions.reset()
	_request("local", platform.media_local_usb_takeover(_local_path()))
	refresh()

## An old USB session's file or folder could not be reopened: the storage roots, where the drive
## is entered again, with the reason kept until the next action (like the stop notice).
func open_usb_reconnect() -> void:
	file_actions.reset()
	section = Section.LOCAL
	scroll = 0.0
	_local_stack.clear(); _local_entries = []
	_load_section()
	_local_release_notice = USB_RECONNECT; status = USB_RECONNECT
	refresh()

## From a PICO provider failure: list the volumes, then take over the app's own USB entry once.
func open_usb_takeover() -> void:
	file_actions.reset()
	section = Section.LOCAL
	scroll = 0.0; status = ""
	_local_stack.clear(); _local_entries = []
	_usb_takeover_pending = true
	_load_section(); refresh()

func _continue_usb_takeover() -> void:
	_usb_takeover_pending = false
	var usb := _local_volumes.filter(func(volume): return bool(volume.get("managed_usb", false)))
	# Several disks: the user picks one; its busy state still offers the takeover.
	if usb.size() != 1 or not PlatformMethods.supports(platform, "media_local_usb_takeover"): return
	_local_stack.append(usb[0].duplicate(true)); _local_entries = []; scroll = 0
	_request("local", platform.media_local_usb_takeover(_local_path()))

func _open_storage_root() -> void:
	# Keep the partitions explicit; a USB product name cannot identify the mounted UUID.
	file_actions.reset()
	_local_stack.clear(); _local_entries = []; scroll = 0
	_load_section(); refresh()

func _external_volumes() -> Array:
	return _local_volumes.filter(func(volume): return bool(volume.get("removable",false)))

func _quick_usb_storage() -> void:
	file_actions.reset()
	var external := _external_volumes()
	if external.is_empty(): return
	_local_stack.clear(); _local_entries = []; scroll = 0
	if external.size() == 1: _local_stack.append(external[0].duplicate(true))
	_load_section(); refresh()

func _eject_volume() -> Dictionary:
	if not _local_stack.is_empty():
		var volume := _local_volume()
		return volume if bool(volume.get("removable",false)) else {}
	var external := _external_volumes()
	return external[0] if external.size() == 1 else {}

func _request_storage_eject() -> void:
	var volumes := _external_volumes()
	if volumes.is_empty() or not _storage_stop_pending.is_empty(): return
	_begin_storage_stop(volumes)
	storage_eject_requested.emit({"id":"usb-all", "removable":true, "volumes":_storage_stop_targets.duplicate(true)})
	refresh()

func _begin_storage_stop(volumes: Array) -> void:
	_local_eject_pending = "usb-all"
	_local_release_notice = ""
	_storage_stop_targets = []; _storage_stop_pending = {}; _storage_stop_failures.clear()
	for volume in volumes:
		var id := str(volume.get("id", ""))
		if id.is_empty() or _storage_stop_pending.has(id): continue
		_storage_stop_targets.append(volume.duplicate(true)); _storage_stop_pending[id] = true
	for id in _pending.keys():
		if _pending[id] == "local": _pending.erase(id)
	_cancel_covers()
	status = "Stopping USB storage access…"

func finish_storage_release(path: String) -> void:
	if path != _local_eject_pending: return
	_local_eject_pending = ""
	_storage_stop_pending.clear()
	if not _storage_stop_failures.is_empty():
		status = _storage_stop_failures[0]; _storage_stop_targets.clear(); refresh(); return
	var current := str(_local_volume().get("id", ""))
	_local_release_notice = "USB storage access stopped"
	if _storage_stop_targets.any(func(volume): return str(volume.id) == current):
		_local_stack.clear(); _local_entries = []; scroll = 0
	_storage_stop_targets.clear()
	status = _local_release_notice
	if section == Section.LOCAL:
		_load_section()
	refresh()

func stop_storage(volume: Dictionary) -> void:
	var volumes: Array = volume.get("volumes", [volume])
	if _storage_stop_pending.is_empty(): _begin_storage_stop(volumes)
	if not PlatformMethods.supports(platform, "media_local_stop_storage"):
		_storage_stop_failures.append("Storage stop unavailable")
		finish_storage_release(_local_eject_pending); return
	for target in volumes:
		var id: int = platform.media_local_stop_storage(str(target.get("id", "")))
		if id > 0: _request("local_eject", id)
		else:
			_storage_stop_pending.erase(str(target.get("id", "")))
			_storage_stop_failures.append("Storage stop failed")
	if _storage_stop_pending.is_empty(): finish_storage_release(_local_eject_pending)
	else: status = "Stopping USB storage access…"; refresh()

func _storage_stop_icon() -> String:
	return "stop"

func _draw_storage_stop(centre: Vector2) -> void:
	if _external_volumes().is_empty(): return
	_button(EJECT_STORAGE, "", centre, Vector2(0.075, 0.065), _storage_stop_pending.is_empty(), _storage_stop_icon())
	_quiet_face(_buttons.back())
	_tips[EJECT_STORAGE] = I18n.t("Stop this app's access to all USB storage")

func _browse_local() -> int:
	return platform.media_subtitle_local_browse(_local_path()) if subtitle_picker_mode else platform.media_local_browse(_local_path())

func _browse_smb(server: String, path: String) -> int:
	return platform.media_subtitle_smb_browse(server, path) if subtitle_picker_mode else platform.media_smb_browse(server, path)

func _load_section() -> void:
	if experience_open():
		_retire_directory_reads()
		status = ""
		_restore_folder_position()
		return
	_return_to_experience = false
	if section == Section.MEDIA_SERVER:
		server_browser.open_section()
		return
	if not platform:
		status = "Headset only" if section in [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD] else ""
		if section == Section.LOCAL and _local_stack.is_empty() and _experience_browse_mode(): status = ""
		return
	match section:
		Section.CLOUD:
			_load_cloud()
		Section.LOCAL:
			# Always read again: files change, and access may have just been granted in settings.
			if local_library.page(): local_library.load()
			else: _request("local", _browse_local())
		Section.SMB:
			if _smb_server.is_empty():
				_request("smb_servers", platform.media_smb_servers())
			elif subtitle_picker_mode or image_picker_mode or voice_picker_mode:
				_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		Section.DLNA:
			if _dlna_server.is_empty():
				if PlatformMethods.supports(platform, "media_dlna_servers"):
					_request("dlna_servers", platform.media_dlna_servers())
				if _dlna_servers.is_empty(): _request("dlna_discover", platform.media_dlna_discover())
			elif image_picker_mode or voice_picker_mode:
				_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(_dlna_stack.back().id) if not _dlna_stack.is_empty() else "0"))

# --- rows -----------------------------------------------------------------------------------

func _rebuild_rows() -> void:
	directory_music.reconcile()
	if translation_settings.opened and section == Section.TOOLBOX and not archives.browsing:
		rows.assign(translation_settings.rows())
		scroll = clampf(scroll, 0, _max_scroll()); return
	if subtitle_queue_open and section == Section.SETTINGS and tab == VIDEO_TAB:
		rows.assign(preload("res://scripts/subtitle_task_rows.gd").rows(settings_provider.call().get("subtitle_defaults", {}).get("subtitle_tasks", {})))
		scroll = clampf(scroll, 0, _max_scroll()); return
	if archives.browsing:
		rows.assign(archives.directory_rows())
		if not _position_to_restore.is_empty():
			scroll = Presentation.position(rows, _position_to_restore, _cols()); _position_to_restore = {}
		focus_index = clampi(focus_index, 0, maxi(0, rows.size()-1))
		scroll = clampf(scroll, 0.0, _max_scroll()); return
	_sync_media_filter()
	rows.clear()
	if cloud_error.opened:
		rows.assign(cloud_error.rows()); scroll = clampf(scroll, 0.0, _max_scroll()); return
	if section == Section.CLOUD and not cloud_error.opened and not account_panel.active() and cloud_pagination.use_rows():
		subtitle_filter.filter_rows()
		return
	if account_panel.active():
		rows.assign(account_panel.rows())
		scroll = clampf(scroll, 0.0, _max_scroll())
		return
	match section:
		Section.RECENT:
			if collections.home_tab == Collections.GUIDE and not collections.guide_available():
				collections.home_tab = 0
				collections.choosing_source = false
			rows.assign(collections.home_rows())
		Section.LOCAL:
			var entries := _local_entries
			if experience_open():
				_local_stack.back().title = experience.title(I18n.language)
				entries = experience.entries(I18n.language, preload("res://scripts/book_files.gd").offered())
				if entries.is_empty() or entries.any(func(e): return not e.enabled): status = "File unavailable; select it again"
			if local_library.page():
				rows.assign(local_library.rows())
			elif not _local_stack.is_empty() and not experience_open():
				rows.assign(_folder_rows(entries, _entry_rows))
			else:
				for entry in entries:
					if DiscTitles.bluray_folder(entry): _append_entry_rows(rows, entry); continue
					var row := _entry_row(entry)
					if bool(entry.get("volume", false)):
						row.icon = "usb" if bool(entry.get("removable", false)) else "device"
						if bool(entry.get("removable", false)):
							row.detail = str(Presentation.info(row).subtitle)
					rows.append(row)
		Section.SMB:
			if _smb_server.is_empty():
				for server in _smb_servers:
					rows.append({"title": str(server.name), "detail": str(server.host), "icon": "server", "smb_server": str(server.id)})
				for found in _smb_found:
					if _smb_servers.any(func(s): return str(s.host) == str(found.host)):
						continue
					rows.append({"title": str(found.name), "detail": str(found.host), "icon": "plus", "smb_found": found})
			else:
				rows.assign(_folder_rows(_smb_entries, _smb_entry_rows))
		Section.DLNA:
			if _dlna_server.is_empty():
				for server in _dlna_servers:
					rows.append({"title": str(server.name), "detail": "", "icon": "cast", "dlna_server": str(server.id)})
			else:
				rows.assign(_folder_rows(_dlna_entries, _entry_rows))
		Section.SETTINGS:
			var settings: Dictionary = settings_provider.call() if settings_provider.is_valid() else {}
			var page: Array = _settings_page_rows(settings_page, settings) if not settings_page.is_empty() and tab != CONTROLS_TAB else []
			if page.is_empty() and not settings_page.is_empty(): _leave_settings_page() # Nothing on it applies any more.
			if tab == CONTROLS_TAB:
				rows.assign(controls_page.items())
			elif not settings_page.is_empty():
				rows.append_array(page)
			elif tab == VIDEO_TAB or tab == SUBTITLES_TAB:
				var seek: String = SeekPolicy.normalize(settings.get("seek_mode", SeekPolicy.SPEED))
				rows.append(_choice_row("Video time positioning", "seek_mode", seek,
					[{"value": SeekPolicy.SPEED, "label": "Speed", "hint": "Faster jumps, less precise"},
					{"value": SeekPolicy.EXACT, "label": "Precise", "hint": "Accurate jumps, may take longer"}], false,
					"Faster jumps, less precise" if seek == SeekPolicy.SPEED else "Accurate jumps, may take longer"))
				rows.append({"title": I18n.t("Seek step"), "key": SeekStep.KEY,
					"value": SeekStep.normalize(settings.get(SeekStep.KEY, SeekStep.DEFAULT)),
					"slider": true, "span": Vector3(SeekStep.MIN, SeekStep.MAX, 1), "unit": " s", "decimals": 0, "reset_value": float(SeekStep.DEFAULT)})
				var hold_row := _choice_row("Hold to speed up", SpeedHold.KEY, SpeedHold.normalize(settings.get(SpeedHold.KEY, SpeedHold.DEFAULT)),
					SpeedHold.RATES.map(func(rate): return {"value": rate, "label": SpeedHold.label(rate)}))
				hold_row.info = "Grip + trigger + stick up by default. Change it in Controls > Controllers"
				rows.append(hold_row)
				for capture in CaptureView.TITLES:
					if settings.get(capture) == null: continue # Nothing to choose where only the file's own picture can be saved.
					var capture_row := _choice_row(CaptureView.TITLES[capture], capture, CaptureView.normalize(settings[capture], capture), CaptureView.options(capture))
					if capture == CaptureView.KEY: capture_row.info = CaptureView.INFO
					rows.append(capture_row)
				if settings.get(CaptureName.KEY) != null: rows.append(_page_link(CaptureNamePage.PAGE, CaptureName.summary(settings[CaptureName.KEY])))
				rows.append(_page_link("matching"))
				rows.append(_page_link("output"))
				rows.append(_page_link("depth"))
				rows.append(_page_link("alpha"))
				rows.append(_page_link("subtitles"))
				rows.append(_page_link("placement"))
				if settings.has("danmaku_enabled"): rows.append(_page_link("danmaku"))
				rows.append(_page_link("listening"))
				if settings.get("voice_manager", {}).get("narration_clone_supported", false):
					rows.append({"title": I18n.t("Subtitle narration"), "detail": I18n.t("My cloned voices"), "icon": "next", "voice_manager": true})
				if not settings.get("voice_manager", {}).get("narration_models", {}).is_empty(): rows.append(_page_link("voices"))
			elif tab == GENERAL_TAB:
				var languages: Array = []
				for value in I18n.choices(): languages.append({"value": value, "label": I18n.choice_name(value)})
				rows.append(_choice_row("Language", "language", I18n.choice, languages))
				if not _keyboard_settings_rows().is_empty(): rows.append(_page_link("input"))
				rows.append(_page_link("files"))
				rows.append(_page_link("previews"))
				rows.append(_page_link("privacy"))
				rows.append(_page_link("storage", _storage_summary()))
				rows.append(_page_link("report"))
			elif tab == NETWORK_TAB:
				rows.append_array(network_settings.rows())
			elif tab == DISPLAY_TAB:
				_append_layout_settings()
				var theme_row := UiTheme.row(settings.get(UiTheme.KEY, UiTheme.current))
				theme_row.title = I18n.t(theme_row.title); rows.append(theme_row)
				if not UiTheme.material.is_empty():
					var material_row := UiTheme.material_row()
					material_row.title = I18n.t(material_row.title); rows.append(material_row)
				var watch_row := WatchPalette.row(settings.get("watch_color", WatchPalette.DEFAULT))
				watch_row.title = I18n.t(watch_row.title); rows.append(watch_row)
				var body_height := float(settings.get("scene_body_height", 0.0))
				if body_height > 0.0:
					rows.append({"title": I18n.t("Height in scene"), "key": "scene_body_height", "value": int(body_height),
						"slider": true, "span": Vector3(140, 200, 1), "unit": " cm", "decimals": 0, "reset_value": 170.0,
						"info": "In your own 3D scenes, this sets your eye height for each posture."})
				rows.append(_alpha_keep_background_row(settings))
				rows.append(_page_link("interface"))
				rows.append(_page_link("rendering", I18n.t("Restart to apply") if settings.get("display_quality_pending", false) else ""))
			elif tab == BACKGROUND_TAB:
				rows.append({"title":I18n.t("Scene"),"icon":"panorama","setting":["scene_open",true]})
			elif tab == ABOUT_TAB:
				rows.append(_about_info("Thru3D Media Player", str(settings.get("version", ""))))
				rows.append({"title": I18n.t("On-device version history"), "icon": "next", "version_history": true})
				rows.append({"title": I18n.t("Latest updates on website"), "icon": "external_link", "online_history": true})
				if development_shares.has_all(["google", "mobile", "baidu", "quark"]):
					rows.append(_page_link("builds"))
				rows.append(_section_row("Help"))
				rows.append(_page_link("report"))
				rows.append(_about_info(I18n.t("Support"), DiagnosticLog.SUPPORT_EMAIL))
				rows.append(_about_info(I18n.t("Official website"), "https://thru3d.com"))
				rows.append(_about_info(I18n.t("Source code"), "https://github.com/zerochocobo/Thru3D-Media-Player"))
				rows.append(_section_row("Copyright and licenses"))
				rows.append(_about_info("FFSky Studio", "© 2026 FFSky Studio"))
				rows.append(_page_link("credits"))
				rows.append(_page_link("licenses"))
				if PlatformMethods.yvr_openxr():
					rows.append(_about_info("YVR SDK", I18n.t("Third parties, including YVR and its affiliates, may collect or receive app data.")))
		Section.CLOUD:
			if cloud_search.active: rows = cloud_search.rows()
			elif not cloud_accounts.mode.is_empty(): rows = cloud_accounts.rows()
			else:
				for entry in _cloud_entries:
					_append_entry_rows(rows, entry)
	if section == Section.MEDIA_SERVER:
		rows = server_browser.rows()
	elif section == Section.WEB:
		rows.assign(web_video.rows())
	if compact:
		if section == Section.MEDIA_SERVER:
			rows.assign(rows.filter(func(row): return row.has("scene") or row.has("container_node") or row.has("person") or row.has("library") or row.has("server_account") or row.has("open_libraries")))
		else:
			rows.assign(rows.filter(func(row): return not row.has("smb_found")))
	rows.assign(rows.filter(_visible_media_row))
	subtitle_filter.filter_rows()
	file_actions.sort_rows()
	if section == Section.LOCAL and _local_stack.is_empty() and _experience_browse_mode():
		var folder := _experience_folder()
		rows.push_front({"title": folder.title, "detail": "", "icon": "folder", "folder": true,
			"experience_guide": experience_seen_version < Experience.GUIDE_VERSION,
			"container": folder})
		# After the experience content (user, 2026-12-04); in every build since the same day.
		rows.insert(1, local_library.entry_row())
	file_actions.reconcile()
	if section == Section.RECENT:
		_recent_all_rows.assign(rows)
		_recent_count = rows.size()
		_recent_page = clampi(_recent_page, 0, _recent_page_count() - 1)
		rows.assign(_recent_all_rows.slice(_recent_page * _recent_page_size(), (_recent_page + 1) * _recent_page_size()))
	collections.reconcile()
	focus_index = clampi(focus_index, 0, maxi(0, rows.size() - 1))
	collections.reveal(rows)
	if not _position_to_restore.is_empty():
		scroll = Presentation.position(rows, _position_to_restore, _cols())
		_position_to_restore = {}
	scroll = clampf(scroll, 0.0, _max_scroll())

## The open local folder's path ("" lists the storage volumes).
func _local_path() -> String:
	return "" if _local_stack.is_empty() else str(_local_stack.back().id)

func _experience_browse_mode() -> bool:
	return not (image_picker_mode or audio_import_mode or subtitle_picker_mode or voice_picker_mode or scene_picker_mode)

func _experience_folder() -> Dictionary:
	return {"id": Experience.FOLDER, "title": experience.title(I18n.language), "container": true}

func _start_page() -> bool:
	return collections.home_tab == Collections.GUIDE and collections.guide_available()

func experience_open() -> bool:
	return section == Section.LOCAL and _local_path() == Experience.FOLDER and _experience_browse_mode()

func bind_experience_guide(settings: ConfigFile, path: String, first_launch := false) -> void:
	if first_launch:
		section = Section.RECENT
		collections.home_tab = Collections.GUIDE
	experience_seen_version = int(settings.get_value("library", "experience_seen_version", 0))
	experience_opened.connect(func(version: int):
		settings.set_value("library", "experience_seen_version", version)
		if settings.save(path) != OK: push_warning("Could not save experience guide progress"))
	var tried: Variant = settings.get_value("library", "experience_tried", [])
	experience_tried = tried.duplicate() if tried is Array else []
	experience_used.connect(func(samples: Array):
		settings.set_value("library", "experience_tried", samples)
		if settings.save(path) != OK: push_warning("Could not save experience guide progress"))

func _enter_experience() -> void:
	if not experience_open(): return
	if experience_seen_version < Experience.GUIDE_VERSION:
		experience_seen_version = Experience.GUIDE_VERSION
		experience_opened.emit(experience_seen_version)

## Recents and favourites can open the very same private files without entering the experience.
func sample_guides(uri: String) -> Dictionary:
	if not experience_open() and not _start_page(): return {}
	return experience.guides(uri, experience_tried)

func sample_tried(uri: String) -> void:
	var id: String = experience.sample_id(uri)
	if id.is_empty() or experience_tried.has(id): return
	experience_tried.append(id)
	experience_used.emit(experience_tried)

func _cloud_path() -> String:
	return "" if _cloud_stack.is_empty() else str(_cloud_stack.back().id)

func _cloud_loading_in_header() -> bool:
	return (section == Section.CLOUD and _cloud_busy
		and not archives.browsing and not cloud_search.active and cloud_accounts.mode.is_empty())

func _cancel_cloud() -> void:
	cloud_pagination.cancel()
	for id in _pending.keys():
		if _pending[id] == "cloud":
			if PlatformMethods.supports(platform, "media_cloud_cancel"):
				platform.media_cloud_cancel(int(id))
			_pending.erase(id)
	_cloud_busy = false

func _load_cloud(reset: bool = true, force: bool = false, page: int = 0, restoring: bool = false) -> void:
	_subtitle_cloud_listing = {}
	_cancel_cloud()
	# Skip the ordinary list/search cache while the dedicated browser owns this mount.
	if account_panel.view.begins_with("hidden") or cloud_accounts.can_resume_hidden(): return
	if reset: _cloud_location = _cloud_path()
	if not restoring: _browse_cloud_restore = {}
	var saved_page: Dictionary = _saved_cloud_position() if reset else {}
	# A changed global default also invalidates saved offsets, including load-all mode.
	if saved_page.has("order") and str(saved_page.order) != file_actions.cloud_order():
		saved_page = {}
		force = true
	if cloud_pagination.before_load(reset, force):
		if reset: _position_to_restore = saved_page.get("position", {}).duplicate(true)
		return
	var sorting := not file_actions.cloud_requested_order.is_empty()
	if force and not sorting and cloud_error.reason in ["cloud_page_expired", "cloud_location_expired"]:
		if cloud_error.reason == "cloud_location_expired" and _cloud_stack.size() > 1:
			_cloud_stack.resize(1); _cloud_location = _cloud_path()
		_cloud_offsets.assign([0]); page = 0
	cloud_error.clear()
	if reset:
		cloud_search.scopes = ["current"]
		_cloud_location = _cloud_path()
		_browse_expired_page = bool(saved_page.get("expired_page", false))
		if int(saved_page.get("filter", media_filter)) != media_filter or int(saved_page.get("page_size", _cloud_page_size)) != _cloud_page_size: saved_page = {}
		_cloud_entries = []
		_cloud_page = 0
		_cloud_offsets.assign(saved_page.get("offsets", [0]))
		page = int(saved_page.get("page", 0))
		_cloud_next = -1
		_cloud_total = -1
		_cloud_requested_scroll = float(saved_page.get("scroll", 0.0))
		_cloud_requested_position = saved_page.get("position", {}).duplicate(true)
		if not _cloud_requested_position.is_empty() and cloud_pagination.provider() in ["115_open", "115_client", "baidu", "webdav"]:
			_browse_cloud_restore = {"anchor": _cloud_requested_position.duplicate(true), "origin": page, "tried": [page], "fallback": {}, "scope": _browse_scope(), "revision": browse_memory.revision, "started": Time.get_ticks_msec()}
	else:
		# A refresh keeps the current item in view. A new order starts at its first result.
		_cloud_requested_scroll = scroll if not sorting and page == _cloud_page else 0.0
		_cloud_requested_position = capture_position() if not sorting and page == _cloud_page else {}
	if restoring and not _browse_cloud_restore.is_empty(): _cloud_requested_position = _browse_cloud_restore.anchor.duplicate(true)
	if not platform or page < 0 or page >= _cloud_offsets.size(): return
	_cloud_requested_page = page
	_cloud_busy = true
	if cloud_pagination.supported():
		_request("cloud", platform.media_cloud_page_options(_cloud_path(), _cloud_offsets[page], force, file_actions.cloud_order(), str(_cloud_stack.back().get("cloud_id", "")), _cloud_page_size, subtitle_picker_mode))
	elif subtitle_picker_mode:
		_request("cloud", platform.media_subtitle_cloud_page(_cloud_path(), _cloud_offsets[page], force, file_actions.cloud_order(), str(_cloud_stack.back().get("cloud_id", "")) if not _cloud_stack.is_empty() else ""))
	elif PlatformMethods.supports(platform, "media_cloud_directory_page") and not _cloud_path().is_empty():
		_request("cloud", platform.media_cloud_directory_page(_cloud_path(), _cloud_offsets[page], force, file_actions.cloud_order(), str(_cloud_stack.back().get("cloud_id", ""))))
	elif PlatformMethods.supports(platform, "media_cloud_sorted_page") and not _cloud_path().is_empty():
		_request("cloud", platform.media_cloud_sorted_page(_cloud_path(), _cloud_offsets[page], force, file_actions.cloud_order()))
	elif PlatformMethods.supports(platform, "media_cloud_page"):
		_request("cloud", platform.media_cloud_page(_cloud_path(), _cloud_offsets[page], force))
	elif page == 0:
		_request("cloud", platform.media_cloud_browse(_cloud_path(), force))
	else:
		status = "Unavailable"
	if not _pending.values().has("cloud"): _cloud_busy = false

## Offset hints are verified against identity. Probe at most two pages in either direction.
func _continue_browse_restore(result: Dictionary) -> Dictionary:
	var resume := _browse_cloud_restore
	if resume.scope != _browse_scope() or resume.revision != browse_memory.revision:
		_browse_cloud_restore = {}; _cloud_requested_position = {}; return result
	if result.get("state") == "ready":
		var candidates: Array = result.get("entries", []).map(func(entry): return _entry_row(entry))
		if Presentation.anchor_index(candidates, resume.anchor) >= 0:
			_browse_cloud_restore = {}; return result
		if resume.fallback.is_empty(): resume.fallback = result.duplicate(true); resume.fallback_page = _cloud_requested_page
	elif result.get("error_reason", "") != "cloud_page_expired" and not (cloud_pagination.provider() in ["115_open", "115_client"] and str(result.get("error_detail", "")).contains("invalid directory page response")):
		_browse_cloud_restore = {}; return result # Authentication/network failures are not missing anchors.
	var total := int(result.get("total", -1))
	var next := -1
	if Time.get_ticks_msec() - int(resume.started) < 4000:
		for candidate in [int(resume.origin) + 1, int(resume.origin) - 1, int(resume.origin) + 2, int(resume.origin) - 2]:
			if candidate < 0 or candidate >= cloud_pagination.MAX_PAGE or resume.tried.has(candidate): continue
			if total >= 0 and candidate * _cloud_page_size >= total: continue
			next = candidate; break
	if next >= 0:
		resume.tried.append(next)
		if _cloud_offsets.size() <= next: _cloud_offsets.resize(next + 1)
		_cloud_offsets[next] = next * _cloud_page_size
		_load_cloud(false, false, next, true)
		return {}
	_browse_cloud_restore = {}
	if not resume.fallback.is_empty():
		_cloud_requested_page = int(resume.fallback_page)
		status = "Previous item unavailable; showing nearby position"
		return resume.fallback
	# The directory may have shrunk past the saved offset. One fresh first-page read is sufficient.
	_cloud_offsets.assign([0]); _load_cloud(false, false, 0)
	_cloud_requested_position = {}; _cloud_requested_scroll = 0.0
	return {}

func _turn_cloud_page(step: int) -> void:
	if cloud_pagination.supported():
		if step < 0 or _cloud_next >= 0: cloud_pagination.jump(_cloud_page + step)
		return
	if _cloud_busy or _cloud_stack.is_empty(): return
	var page := _cloud_page + step
	if page < 0 or (step > 0 and _cloud_next < 0): return
	if step > 0:
		_cloud_offsets.resize(page + 1)
		_cloud_offsets[page] = _cloud_next
	file_actions.selection.clear()
	_load_cloud(false, false, page)
	refresh()

func _artwork_location() -> Dictionary:
	if experience_open() or archives.browsing or image_picker_mode or audio_import_mode or voice_picker_mode or subtitle_picker_mode or cloud_search.active:
		return {}
	return MediaLocation.capture(self, {}) if section in [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD] else {}

func _artwork_scope() -> String:
	return DirectoryArtwork.scope(_artwork_location())

## The open folder's rows, made again only when its listing or what shapes them changes. A
## file-type switch filters the same rows (making them was a third of its Quest 3 frame).
var _folder_rows_memo := {}
func _folder_rows(entries: Array, build: Callable) -> Array:
	var key := str([section, _local_stack, _smb_server, _smb_path, _dlna_server, _dlna_stack, scene_picker_mode, film_picker_mode, _picking_prop,
		subtitle_picker_mode, _artwork_location(), entries.size(), entries.hash()])
	if _folder_rows_memo.get("key") != key or not is_same(_folder_rows_memo.get("entries"), entries):
		_folder_rows_memo = {"key": key, "entries": entries, "rows": build.call(entries)}
	return _folder_rows_memo.rows.map(func(row): return row.duplicate())

func _entry_rows(entries: Array) -> Array:
	var made: Array = []
	for entry in entries:
		_append_entry_rows(made, entry)
	return made

## A BDMV folder brings a playable disc row ahead of it; the folder stays browsable for its clips.
func _append_entry_rows(rows: Array, entry: Dictionary, row: Dictionary = {}) -> void:
	if DiscTitles.bluray_folder(entry):
		var file := {"title": "BDMV", "uri": str(entry.disc_uri), "container": false, "kind": "video"}
		for field in ["id", "modified", "created", "cloud_id"]:
			if entry.has(field): file[field] = entry[field]
		var disc := _entry_row(file)
		disc.title = DiscTitles.bluray_title(disc.uri); disc.icon = "disc"; disc.detail = ""
		disc.can_delete = false; disc.can_rename = false
		rows.append(disc)
	rows.append(row if not row.is_empty() else _entry_row(entry))

func _smb_entry_rows(entries: Array) -> Array:
	var sidecars := ThumbnailPrefetch.smb_sidecars(entries)
	var made: Array = []
	for entry in entries:
		var row := _entry_row(entry)
		if row.get("kind") == "video":
			var sidecar := ThumbnailPrefetch.smb_sidecar(sidecars, str(entry.get("title", "")))
			if not sidecar.is_empty(): row["thumbnail_sidecar"] = sidecar
		_append_entry_rows(made, entry, row)
	return made

func _entry_row(entry: Dictionary) -> Dictionary:
	var artwork_location := _artwork_location()
	if bool(entry.get("container", false)):
		var folder_row := {"title": str(entry.title), "detail": "", "icon": "folder", "container": entry, "folder": true,
			"delete_uri": str(entry.get("delete_uri", "")), "can_delete": bool(entry.get("can_delete", false)), "delete_reason": str(entry.get("delete_reason", "File deletion unavailable for this source"))}
		if section == Section.CLOUD and _cloud_stack.is_empty() and not cloud_search.active:
			folder_row.icon = Icons.provider(str(entry.get("provider", "")))
			cloud_accounts.describe_login(folder_row, str(entry.get("provider", "")))
			if folder_row.icon == "provider_quark": folder_row.hover_tip = AccountPanel.QUARK_SPEED_NOTICE
		for field in ["size", "modified", "cloud_id", "delete_effect", "child_count", "type", "can_rename"]:
			if entry.has(field): folder_row[field] = entry[field]
		if not artwork_location.is_empty() and not bool(entry.get("volume", false)):
			var folder := DirectoryArtwork.child_scope(artwork_location, entry)
			if not folder.is_empty(): folder_row["folder_thumb_scope"] = folder
			if section == Section.DLNA and not folder.is_empty() and not str(entry.get("cover", "")).is_empty():
				folder_row["folder_cover_url"] = str(entry.cover)
				folder_row["folder_cover_key"] = "dlna-cover://" + JSON.stringify([folder, folder_row.folder_cover_url]).sha1_text()
		return folder_row
	var subtitle: bool = entry.get("kind", "") == "subtitle" or SubtitleSources.supported(str(entry.title))
	var photo: bool = not subtitle and (entry.get("kind", "") == "image" or ImageInfo.is_image(str(entry.get("uri", "")), str(entry.title)))
	var row := {"title": str(entry.title), "detail": _size(entry), "kind": "image" if photo else "video", "icon": "image" if photo else "video", "uri": str(entry.get("uri", ""))}
	if entry.has("experience_thumbnail"):
		row.experience_thumbnail = entry.experience_thumbnail
		row.enabled = entry.enabled
	if archives.named(str(entry.get("uri", "")), str(entry.title)):
		row.kind = "pdf" if preload("res://scripts/pdf_pages.gd").named(str(entry.get("uri", "")), str(entry.title)) else "archive"; row.icon = "folder"
	if entry.get("kind", "") == "book" or preload("res://scripts/book_files.gd").named(str(entry.get("uri", "")), str(entry.title)):
		row.kind = "book"; row.icon = "book"
	if entry.get("kind", "") == "audio" or AudioCatalog.supported(str(entry.title)):
		row.kind = "audio"; row.icon = "music"
	if entry.get("kind", "") == "scene" or preload("res://scripts/scene_import/scene_import_library.gd").supported(str(entry.title)) \
		or preload("res://scripts/scene_import/scene_props_library.gd").viewable(str(entry.title), str(entry.get("uri", ""))):
		row.kind = "scene"; row.icon = "cube"
	if subtitle:
		row.kind = "subtitle"; row.icon = "subtitle"
	for field in ["size", "modified", "created", "can_delete", "can_rename", "delete_reason", "id", "cloud_id", "delete_effect", "move_scope", "move_blocked", "duration_ms", "width", "height", "fps", "hdr", "audio_import_title", "thumb"]:
		if entry.has(field): row[field] = entry[field]
	if not str(entry.get("cover", "")).is_empty():
		row["cover"] = str(entry.cover)
	if entry.get("library_cover") is Dictionary and local_library.listing():
		row.library_cover = entry.library_cover
	if row.kind == "video" and DiscTitles.folder_index(str(entry.title)):
		# The index stands for the disc: renaming or deleting it alone would break the folder.
		row.title = DiscTitles.folder_title(row.uri, "DVD"); row.icon = "disc"
		row.can_delete = false; row.can_rename = false
	if row.kind == "subtitle" and not subtitle_picker_mode:
		row.enabled = false; row.can_delete = false
	# A scene file opens the question of what to do with it; other pickers have no use for one.
	if row.kind == "scene" and not scene_picker_mode and not _file_browsing_plain():
		row.enabled = false; row.can_delete = false
	if section == Section.DLNA and row.has("id") and not _dlna_server.is_empty():
		var declared := str(entry.get("thumbnail_uri", ""))
		if row.kind == "image" and not declared.is_empty() and declared != row.uri: row.cover = declared
		row["thumbnail_resource"] = row.uri
		row.uri = "dlna://" + _dlna_server.uri_encode() + "/" + str(row.id).uri_encode()
	row.location = preload("res://scripts/media_location.gd").capture(self, row)
	if not artwork_location.is_empty() and row.kind in ["image", "video"]:
		row["thumb_scope"] = DirectoryArtwork.scope(artwork_location)
		row["thumb_item"] = DirectoryArtwork.descriptor(artwork_location, entry)
	return row

func photo_directory_context() -> Dictionary:
	if archives.browsing: return {}
	if section == Section.MEDIA_SERVER: return server_browser.photo_directory_context()
	if section == Section.CLOUD and not _cloud_stack.is_empty() and not cloud_search.active:
		return {"path": _cloud_path(), "order": file_actions.cloud_order()}
	return {}

func image_queue() -> Array[Dictionary]:
	if archives.browsing: return archives.image_queue()
	var result: Array[Dictionary] = []
	if section == Section.MEDIA_SERVER:
		result.assign(server_browser.image_entries()); return result
	for row in (_recent_all_rows if section == Section.RECENT and not _recent_all_rows.is_empty() else rows):
		if row.get("kind") == "image" and not str(row.get("uri", "")).is_empty(): result.append(row.duplicate(true))
	return result

## Capture browsing order at selection time; later history updates must not reorder playback.
## Paged sources include the loaded page only, without fetching across folders or filters.
func video_queue() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var source: Array = server_browser.playback_entries() if section == Section.MEDIA_SERVER else (_recent_all_rows if section == Section.RECENT and not _recent_all_rows.is_empty() else rows)
	for row in source:
		var uri := str(row.get("uri", ""))
		var title := str(row.get("title", ""))
		if uri.is_empty() or row.get("kind", "") in ["image", "archive", "pdf", "book", "audio", "subtitle", "scene"] or ImageInfo.is_image(uri, title): continue
		if row.get("container", false) or row.has("folder") or row.get("kind", "") == "folder": continue
		var metadata: Dictionary = row.duplicate(true)
		metadata.location = preload("res://scripts/media_location.gd").capture(self, row)
		result.append({"uri": uri, "title": title, "metadata": metadata})
	return result

func is_image_uri(uri: String) -> bool:
	return rows.any(func(row): return row.get("uri", "") == uri and row.get("kind") == "image")

static func _leaf(path: String) -> String:
	var parts := path.trim_suffix("/").split("/")
	return parts[parts.size() - 1] if parts.size() > 0 else path

static func _bytes(bytes: int) -> String:
	if bytes == 0: return "0 KB"
	if bytes >= 1048576:
		return "%.1f MB" % (bytes / 1048576.0)
	return "%d KB" % maxi(1, bytes / 1024)

static func _size(entry: Dictionary) -> String:
	var bytes := float(entry.get("size", 0))
	if bytes <= 0:
		return ""
	return "%.1f GB" % (bytes / 1073741824.0) if bytes >= 1073741824.0 else "%d MB" % int(bytes / 1048576.0)

# --- activation -----------------------------------------------------------------------------

## Cold Alpha profile awaiting its confirming second press.
var _confirm := ""
var _cache_usage: Variant = null   # thumbnail and photo files/bytes, read on opening settings
var _cache_task := -1
var _cache_result: Dictionary = {}
var _cache_rescan := false

const CACHE_CATEGORIES := {
	"thumbnails": "Library thumbnails",
	"posters": "Media server posters",
	"photos": "Photo and depth previews",
	"reading": "Temporary reading files",
}
## Pictures from servers and cloud drives kept whole on the headset, in megabytes. Zero: not kept.
const ORIGINAL_LIMITS := [0, 2048, 5120, 10240, 20480]
const ORIGINAL_LIMIT := 2048
const ORIGINALS_TIP := "Pictures opened from SMB, cloud drives and media servers stay on the headset, so they open at once next time. When the space is full, the ones not viewed for longest are removed."

static func original_limit(value: Variant) -> int:
	return int(value) if (value is int or value is float) and int(value) in ORIGINAL_LIMITS else ORIGINAL_LIMIT

## Space used by the caches and left on the headset; empty until the first scan has finished.
func _storage_summary() -> String:
	if _cache_usage == null: _scan_cache_usage()
	if not _cache_usage is Vector2i: return ""
	# Counted apart: a Vector2i ends at 2 GB.
	var summary := _bytes(_cache_usage.y + int(_cache_result.get("original_bytes", 0)))
	return summary + " · " + (I18n.t("%s free") % _bytes(int(_cache_result.free))) if int(_cache_result.free) >= 0 else summary

func _storage_cache_rows() -> Array:
	var summary := _storage_summary()
	var entries: Array = [{"title": summary if not summary.is_empty() else I18n.t("Loading…"), "section": true, "enabled": false}]
	for category in CACHE_CATEGORIES:
		entries.append(_cache_clear_row(category, str(CACHE_CATEGORIES[category])))
	var originals := PlatformMethods.supports(platform, "set_photo_originals_limit")
	if originals: entries.append(_cache_clear_row("originals", "Viewed network pictures"))
	entries.append(_cache_clear_row("all", "Clear all caches"))
	if originals:
		entries.append(_section_row("Network pictures"))
		var row := _choice_row("Keep on this headset", "photo_originals_mb", original_limit(settings_provider.call().get("photo_originals_mb") if settings_provider.is_valid() else null),
			ORIGINAL_LIMITS.map(func(megabytes): return {"value": megabytes, "label": "Off" if megabytes == 0 else "%d GB" % (megabytes / 1024)}))
		row.info = ORIGINALS_TIP
		entries.append(row)
	if PlatformMethods.supports(platform, "subtitle_storage_bytes") and _cache_usage is Vector2i:
		var bytes := int(_cache_result.get("subtitle_bytes", 0))
		if bytes != 0:
			var armed := _confirm == "remove_subtitle_downloads"
			entries.append({"title": I18n.t("Saved subtitles"), "detail": I18n.t("Stop playback and try again") if bytes < 0 else _bytes(bytes),
				"icon": "check" if armed else "trash", "selected": armed, "remove_subtitle_downloads": true})
	return entries

func _cache_clear_row(category: String, title: String) -> Dictionary:
	var armed := _confirm == "clear_cache/" + category
	var size := ""
	if category == "originals" and _cache_usage is Vector2i: size = _bytes(int(_cache_result.get("original_bytes", 0)))
	elif category != "all" and _cache_usage is Vector2i:
		size = _bytes(_cache_result[category].y)
	return {"title": I18n.t(title), "detail": size, "icon": "check" if armed else "trash",
		"selected": armed, "clear_cache": category}

func _scan_cache_usage() -> void:
	_cache_usage = false # scanning
	if Thumbnails.clearing(): _cache_rescan = true; return
	if _cache_task >= 0: _cache_rescan = true; return
	_cache_task = WorkerThreadPool.add_task(func(): _cache_result = _read_cache_usage())

## Applies a finished scan; a scan requested meanwhile (the cache was cleared) runs again first.
func _poll_cache_usage() -> void:
	if _cache_task < 0 and _cache_rescan and not Thumbnails.clearing():
		_cache_rescan = false; _scan_cache_usage()
	if _cache_task < 0 or not WorkerThreadPool.is_task_completed(_cache_task): return
	WorkerThreadPool.wait_for_task_completion(_cache_task)
	_cache_task = -1
	if _cache_rescan:
		_cache_rescan = false; _scan_cache_usage(); return
	if not _cache_usage is bool: return # reset, or applied
	_cache_usage = _cache_result.thumbnails + _cache_result.posters + _cache_result.photos + _cache_result.reading
	if visible and section == Section.SETTINGS and tab == GENERAL_TAB: refresh()

func _enter_tree() -> void:
	thumbnail_prefetch.attach()

func _exit_tree() -> void:
	reading_covers.cancel(platform,true)
	server_browser.artwork.clear()
	thumbnail_prefetch.close()
	_folder_covers.finish()
	account_panel.close()
	if is_instance_valid(account_panel.web_surface): account_panel.web_surface.queue_free()
	web_browser.close()
	web_video.close()
	archives.close()
	checkpoint_browse()
	system_text_input.cancel()
	if _cache_task >= 0: WorkerThreadPool.wait_for_task_completion(_cache_task); _cache_task = -1

func _read_cache_usage(clear_subtitles := false) -> Dictionary:
	var directory := DirAccess.open("user://")
	var usage := {"thumbnails": Thumbnails.usage(true), "posters": Vector2i.ZERO,
		"photos": preload("res://scripts/photo_preview_cache.gd").disk_usage(), "reading": Vector2i.ZERO,
		"free": directory.get_space_left() if directory else -1}
	if is_instance_valid(platform) and PlatformMethods.supports(platform, "subtitle_storage_bytes"):
		usage.subtitle_bytes = platform.subtitle_storage_bytes(clear_subtitles)
	if is_instance_valid(platform) and PlatformMethods.supports(platform, "photo_cache_usage"):
		var photo_usage: Variant = JSON.parse_string(str(platform.photo_cache_usage()))
		if photo_usage is Dictionary:
			var reading := Vector2i(maxi(0, int(photo_usage.get("reading_files", 0))), maxi(0, int(photo_usage.get("reading_bytes", 0))))
			usage.reading = reading
			usage.original_bytes = maxi(0, int(photo_usage.get("original_bytes", 0)))
			usage.photos += Vector2i(maxi(0, int(photo_usage.get("files", 0))), maxi(0, int(photo_usage.get("bytes", 0)))) - reading
	if is_instance_valid(platform) and PlatformMethods.supports(platform, "media_server_cache_usage"):
		var posters: Variant = JSON.parse_string(str(platform.media_server_cache_usage()))
		if posters is Dictionary:
			usage.posters = Vector2i(maxi(0, int(posters.get("files", 0))), maxi(0, int(posters.get("bytes", 0))))
	return usage

func _clear_storage_cache(category: String) -> void:
	if category in ["thumbnails", "all"]:
		thumbnail_prefetch.cancel()
		_cancel_covers()
		Thumbnails.clear_in_background()
	if category in ["posters", "all"]:
		server_browser.clear_poster_memory()
		if PlatformMethods.supports(platform, "clear_media_server_cache"): platform.clear_media_server_cache()
	if category in ["photos", "all"]:
		preload("res://scripts/photo_preview_cache.gd").clear_disk()
	if category == "all" and PlatformMethods.supports(platform, "clear_photo_cache"):
		platform.clear_photo_cache()
	elif category == "photos" and PlatformMethods.supports(platform, "clear_photo_preview_cache"):
		platform.clear_photo_preview_cache()
	elif category == "reading" and PlatformMethods.supports(platform, "clear_reading_cache"):
		platform.clear_reading_cache()
	elif category == "originals" and PlatformMethods.supports(platform, "clear_photo_originals"):
		platform.clear_photo_originals()

## Video state changes arrive several times a second: redraw only when the Alpha profiles
## (current, compiling, cold) shown on the Alpha tab change.
func _activate(target: int) -> void:
	if target >= PcSetup.BASE and target < PcSetup.BASE + 1000:
		if pc_setup: pc_setup._activate(target - PcSetup.BASE)
		return
	if local_library.action(target): return
	if directory_music.action(target): return
	if path_menu.action(target): return
	if target >= PathMenu.INLINE and target < PathMenu.INLINE + 4:
		_go_to(_crumbs().size() - 1 - (target - PathMenu.INLINE))
		return
	if release_notes.opened: release_notes.action(self, target); return
	if target == BACKGROUND_PICKER_DONE and background_picker_mode:
		var files: Array = audio_selection.values().duplicate(true)
		_remember_image_picker_location()
		background_picker_mode = false
		_restore_audio_import_context(); dismiss(); background_images_selected.emit(files); return
	if target == FILM_PICKER_DONE and film_picker_mode:
		if not audio_selection.is_empty(): finish_film_picker(audio_selection.values().duplicate(true))
		return
	if web_browser.action(target): return
	if web_video.home.action(target): return
	var cast_action := CastPanel.action(target)
	if not cast_action.is_empty(): cast_requested.emit(cast_action); return
	if (image_picker_mode or voice_picker_mode) and target == CLOSE: dismiss(); return
	if cloud_pagination.action(target): return
	if theme_editor.opened: theme_editor.activate(target); return
	if voice_manager.opened: voice_manager.activate(target); return
	if target==ONLINE_PANORAMAS: online_panoramas_requested.emit(); return
	if _subtitle_task_buttons.has(target):
		setting_changed.emit("subtitle_task_command", _subtitle_task_buttons[target].duplicate()); return
	if _subtitle_home() and translation_settings.home.action(target): return
	if section == Section.TOOLBOX and not archives.browsing and (translation_settings.form.action(target) or translation_settings.computer.action(target)): return
	if danmaku_form.action(target) or name_page.action(target): return
	if _audio_preview_rows.has(target):
		var row: Dictionary = _audio_preview_rows[target]
		_audio_preview_scope = _audio_preview_scope_key()
		audio_preview_requested.emit(str(row.uri), str(row.title)); return
	if target == MUSIC_OPEN: music_requested.emit(); return
	if target == WHATS_NEW and not unread_from.is_empty():
		_open_version_history(); return
	if target == AUDIO_IMPORT_CANCEL: dismiss(); return
	if target == AUDIO_IMPORT_DONE:
		var files: Array = audio_selection.values().duplicate(true)
		if files.is_empty(): return
		_restore_audio_import_context(); dismiss(); audio_import_selected.emit(files); return
	_local_release_notice = ""
	_usb_takeover_pending = false
	if archives.action(target): return
	if quick_access.action(target): return
	if collections.action(target): return
	if _activate_footer(target): return
	if cloud_error.action(target): return
	if file_actions.action(target): return
	if target >= StartPage.PLAY and target < StartPage.SOURCE + NAV.size():
		if _start_page() and _buttons.any(func(button): return button.target == target and button.enabled):
			StartPage.action(self, target)
		return
	if target == EXPAND_LIBRARY:
		layout_requested.emit(); return
	if target in [VIEW_LIST, VIEW_GRID]:
		set_view_mode("list" if target == VIEW_LIST else "grid"); return
	if controls_page.action(target): return
	if choices.action(target): return
	if account_panel.action(target): return
	if subtitle_filter.action(target): return
	if section == Section.CLOUD and cloud_search.action(target): return
	if section == Section.CLOUD and cloud_accounts.action(target): return
	if section == Section.MEDIA_SERVER and server_browser.action(target): return
	if section == Section.TOOLBOX and target >= ToolCards.BASE and target < ToolCards.BASE + ToolCards.ITEMS.size():
		if pc_setup or translation_settings.opened: return
		elif ToolCards.ITEMS[target - ToolCards.BASE].kind == "translation":
			if not archives.browsing: translation_settings.open()
			return
		else:
			if not compact and not archives.browsing and _file_browsing_plain():
				tool_requested.emit(ToolCards.ITEMS[target - ToolCards.BASE].kind)
			return
	if not _row_target(target) and target != CLEAR_HISTORY:
		_confirm = ""
	if target == CLOSE:
		account_panel.close()
		dismiss()
	elif target == RESTART_APP:
		app_actions.activate(RESTART_APP, "")
	elif target == QUIT_APP:
		app_actions.activate(QUIT_APP, "")
	elif target >= NAV_BASE and target < NAV_BASE + NAV.size():
		if target == NAV_BASE + Section.WEB and not Distribution.web_browser_enabled(): return
		if target == NAV_BASE + Section.TOOLBOX and (compact or not _file_browsing_plain()): return
		if pc_setup: pc_setup.leave_setup()
		network_settings.leave()
		translation_settings.leave()
		_end_editor_input()
		var place := _settings_place if target == NAV_BASE + Section.SETTINGS and section != Section.SETTINGS else {}
		if section == Section.SETTINGS: _keep_settings_place()
		# Capture before shared navigation cleanup cancels requests and resets scroll.
		if target != NAV_BASE + section: server_browser.leave_section()
		web_video.close()
		web_browser.close()
		subtitle_queue_open = false
		_browse_return_restore = false
		_leave_settings_page()
		file_actions.settings_return.clear()
		_save_folder_position()
		archives.suspended = true
		_browse_activity()
		cloud_search.close()
		controls_page.reset()
		file_actions.reset()
		account_panel.close()
		cloud_accounts.reset()
		server_browser.cancel()
		_cancel_cloud()
		section = target - NAV_BASE
		tab = GENERAL_TAB if section == Section.SETTINGS else 0
		scroll = 0.0
		if not place.is_empty(): _return_to_settings_place(place)
		status = ""
		cloud_error.clear()
		_editor = {}
		_cache_usage = null
		_restore_folder_key = _folder_key()
		if section in [Section.SMB, Section.DLNA]: _restore_folder_position()
		_load_section()
		refresh()
	elif target >= TAB_BASE and target < TAB_BASE + SETTING_TABS.size():
		network_settings.leave()
		subtitle_queue_open = false
		_leave_settings_page()
		controls_page.reset()
		tab = VIDEO_TAB if target == TAB_BASE + SUBTITLES_TAB else target - TAB_BASE
		scroll = 0.0
		_load_section()
		refresh()
	elif target == BACK:
		_go_back()
	elif target == REFRESH:
		_refresh_source()
	elif target == CLOUD_PREVIOUS:
		_turn_cloud_page(-1)
	elif target == CLOUD_NEXT:
		_turn_cloud_page(1)
	elif target == RECENT_PREVIOUS:
		_turn_recent_page(-1)
	elif target == RECENT_NEXT:
		_turn_recent_page(1)
	elif target == ADD:
		_open_editor({})
	elif target == CLOUD_ACCOUNTS and platform:
		file_actions.reset()
		_cancel_cloud()
		account_panel.open("cloud")
	elif target == EDIT:
		var current: Array = _dlna_servers.filter(func(s): return str(s.id) == _dlna_server) if section == Section.DLNA else _smb_servers.filter(func(s): return str(s.id) == _smb_server)
		_open_editor(current[0] if current.size() > 0 else {})
	elif target == GRANT:
		_grant_local_access()
	elif target == ALL_FILES:
		_grant_local_access()
	elif target == USB_STORAGE:
		_quick_usb_storage()
	elif target == EJECT_STORAGE:
		_request_storage_eject()
	elif target == STORAGE_ROOT:
		_open_storage_root()
	elif target == RETRY_USB:
		_refresh_source()
	elif target == TAKEOVER_USB:
		_takeover_usb()
	elif target == CLEAR_HISTORY:
		# A media filter narrows the clear to what it lists; folder positions stay.
		if media_filter in [1, 2, BOOK_FILTER, MODEL_FILTER]: collections._remove_rows(_filtered_history())
		else: collections._remove_rows(catalog.list_recent(), true)
	elif target >= CRUMB_BASE and target < CRUMB_BASE + 10:
		_go_to(target - CRUMB_BASE)
	elif target in [SIBLING_PREVIOUS, SIBLING_NEXT]:
		_open_sibling(-1 if target == SIBLING_PREVIOUS else 1)
	elif target >= FILTER_BASE and target <= FILTER_BASE + LAST_FILTER:
		if image_picker_mode or voice_picker_mode: return
		if target == FILTER_BASE + MODEL_FILTER and not _model_filter_available(): return
		if target == FILTER_BASE + FOLDER_FILTER and not _favorite_folder_filter(): return
		if target == FILTER_BASE + BOOK_FILTER and not directory_music.directory() and not preload("res://scripts/book_files.gd").offered(): return
		_change_media_filter(target - FILTER_BASE)
	elif _row_target(target):
		var index := _row_index(target - ROW_BASE)
		if index < rows.size():
			_choose(rows[index])
	elif not _editor.is_empty():
		_editor_input(target)

func _choose(row: Dictionary) -> void:
	if (row.has("uri") or row.has("container")) and file_actions.select(row): return
	if web_browser.choose(row): return
	if web_video.choose(row): return
	if not bool(row.get("enabled", true)): return
	if local_library.listing() and row.has("uri") and local_library.gone(str(row.uri)): return
	if archives.browsing: archives.choose(row); return
	if section == Section.SETTINGS and tab == NETWORK_TAB and network_settings.activate(row): return
	if section == Section.TOOLBOX and translation_settings.activate(row): return
	if row.get("archive_password_book", false): archives.manage(); return
	if section == Section.RECENT and row.get("kind") == "scene" and _file_browsing_plain():
		recent_model_chosen.emit(row)
		return
	if _mobi_comic(row):
		_save_folder_position(row)
		archives.open(row, true)
		return
	var pdf_file := preload("res://scripts/pdf_pages.gd").named(str(row.get("uri", "")), str(row.get("title", "")))
	var book_pdf: bool = pdf_file and _file_browsing_plain() and (media_filter == BOOK_FILTER or (media_filter != 2 and row.get("reading",{}).get("mode","book" if row.get("kind") == "book" else "") == "book"))
	if pdf_file and section == Section.RECENT and media_filter == 2 and row.get("reading",{}).get("mode") == "book":
		row = row.duplicate(true)
		row.reading.mode = "single"
	if not book_pdf and (not image_picker_mode or pdf_file) and not voice_picker_mode and not audio_import_mode and not subtitle_picker_mode and not row.get("folder", false) and row.get("kind", "") != "folder" and row.has("uri") and (row.get("kind", "") in ["archive", "pdf"] or archives.named(str(row.uri), str(row.get("title", "")))):
		if section == Section.MEDIA_SERVER and server_browser.local.gone(row): return
		_save_folder_position(row); archives.open(row); return
	_browse_return_restore = false
	_browse_activity()
	if not bool(row.get("enabled", true)): return
	if voice_picker_mode and row.has("uri") and not str(row.uri).is_empty() and not row.get("folder", false) and row.get("kind", "") != "folder":
		if not _voice_sample_source(row): return
		if film_picker_mode:
			var film := str(row.uri)
			if audio_selection.has(film): audio_selection.erase(film)
			else: audio_selection[film] = {"uri": film, "title": str(row.get("title", ""))}
			refresh(); return
		finish_voice_picker(str(row.uri), str(row.get("title", "")), int(row.get("size", -1))); return
	if image_picker_mode and row.has("uri") and not str(row.uri).is_empty() and not row.get("folder", false) and row.get("kind", "") != "folder":
		if row.get("kind", "") != "image" and not ImageInfo.is_image(str(row.uri), str(row.get("title", ""))): return
		var uri := str(row.uri); var title := str(row.get("title", ""))
		if background_picker_mode:
			if audio_selection.has(uri): audio_selection.erase(uri)
			else: audio_selection[uri] = {"uri":uri,"title":title}
			refresh(); return
		_save_folder_position(row)
		_remember_image_picker_location()
		_restore_audio_import_context(); dismiss(); image_selected.emit(uri, title)
		return
	if row.get("diagnostic_note", false):
		_edit_diagnostic_note(str(row.get("note", ""))); return
	if row.has("settings_page"):
		open_settings_page(str(row.settings_page)); return
	if not bool(row.get("enabled", true)): return
	if subtitle_picker_mode and row.has("uri") and not str(row.uri).is_empty() and not row.get("folder", false):
		var uri := str(row.uri)
		if not SubtitleSources.valid_uri(uri): return
		var location := subtitle_picker_location()
		_restore_audio_import_context(); dismiss()
		subtitle_selected.emit(uri, str(row.title), location)
		return
	if audio_import_mode and row.has("uri") and not str(row.uri).is_empty():
		var file := directory_music.import_file(row)
		if file.is_empty(): return
		var uri := str(row.uri)
		if audio_selection.has(uri): audio_selection.erase(uri)
		else: audio_selection[uri] = file
		refresh()
		return
	if row.get("kind") == "scene" and _file_browsing_plain() and row.has("uri") and not str(row.uri).is_empty():
		_save_folder_position(row)
		model_file_chosen.emit(str(row.uri), str(row.get("title", "")), int(row.get("size", -1))); return
	if row.has("search_result") and cloud_search.choose(row): return
	if not subtitle_picker_mode and row.get("kind") in ["subtitle", "scene"]: return
	if directory_music.choose(row): return
	if collections.choose(row): return
	if account_panel.choose(row): return
	if section == Section.LOCAL and local_library.choose(row): return
	if row.has("speed_test"):
		if web_browser.supported():
			_activate(NAV_BASE + Section.WEB)
			browser_pauses_video = true
			web_browser.open(preload("res://scripts/network_stats.gd").speed_test_url(I18n.language))
			browser_pauses_video = false
		return
	if row.has("online_history") or row.has("update_url"):
		if web_browser.supported():
			var url := str(row.update_url) if row.has("update_url") else VersionHistory.url(I18n.language)
			_activate(NAV_BASE + Section.WEB)
			web_browser.open(url)
		else:
			status = "Could not open the browser"
			refresh()
		return
	if row.has("version_history"):
		_open_version_history(); return
	if row.has("license_id"):
		var id := str(row.license_id)
		var text := ""
		if id == "godot": text = Engine.get_license_text()
		elif id == "godot-third-party": text = _engine_notices()
		else: text = str(platform.license_text(id)) if PlatformMethods.supports(platform, "license_text") else _desktop_license_text(id)
		account_panel.show_license(str(row.title), text if not text.is_empty() else I18n.t("License unavailable"))
		return
	if section == Section.CLOUD and cloud_accounts.choose(row): return
	if section == Section.MEDIA_SERVER:
		if compact and row.has("scene") and not server_browser.shelf.active():
			server_browser.play_card(row.scene)
			return
		server_browser.choose(row)
		return
	if row.has("uri") and not str(row.uri).is_empty():
		if Distribution.web_browser_enabled() and web_video.needs_resolve(str(row.uri)):
			# Show the resolve on the web page section, where Cancel and any error already live.
			if section != Section.WEB: _activate(NAV_BASE + Section.WEB)
			web_video.reopen(str(row.uri)); refresh()
			return
		directory_artwork.select(str(row.uri), str(row.get("thumb_scope", "")), row.get("thumb_item", {}))
		_save_folder_position(row)
		collections.selected_location = preload("res://scripts/media_location.gd").capture(self, row)
		collections.selected_entry = row.duplicate(true)
		# dismiss() clears the filter before the player receives chosen.
		if book_pdf: collections.selected_entry.kind = "book"
		remember_playback_context(str(row.uri))
		_return_to_experience = experience_open()
		# Two films of one name have the same address: say which row was pressed.
		if str(row.uri).begins_with("cloud://") and PlatformMethods.supports(platform, "media_cloud_choose"):
			platform.media_cloud_choose(str(row.uri), str(row.get("cloud_id", "")))
		dismiss()
		chosen.emit(str(row.uri), str(row.title))
	elif row.has("smb_server"):
		_cancel_smb_connect()
		_save_folder_position()
		_smb_server = str(row.smb_server)
		_smb_path = ""
		_smb_entries = []
		_request("smb_browse", _browse_smb(_smb_server, ""))
		scroll = 0.0
		refresh()
	elif row.has("smb_found"):
		_connect_smb_found(row.smb_found)
	elif row.has("dlna_server"):
		_save_folder_position()
		_dlna_server = str(row.dlna_server)
		_dlna_stack = []
		_dlna_entries = []
		_request("dlna_browse", platform.media_dlna_browse(_dlna_server, "0"))
		scroll = 0.0
		refresh()
	elif row.has("container"):
		var container: Dictionary = row.container
		_save_folder_position(row)
		_siblings = rows.filter(func(r): return r.has("container") and bool(r.get("enabled", true))).map(func(r): return r.container.duplicate(true))
		_siblings_owner = _sibling_owner()
		scroll = 0.0
		if section == Section.LOCAL:
			_local_stack.append(container.duplicate(true))
			_local_entries = []
			_enter_experience()
			_load_section()
		elif section == Section.SMB:
			_smb_path = str(container.id)
			_smb_entries = []
			_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		elif section == Section.CLOUD:
			_cloud_stack.append(container.duplicate(true))
			_cloud_entries = []
			_load_section()
		else:
			_dlna_stack.append({"id": str(container.id), "title": str(container.title)})
			_dlna_entries = []
			_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(container.id)))
		_restore_folder_key = _folder_key()
		if experience_open(): _restore_folder_position()
		refresh()
	elif row.has("remove_subtitle_downloads"):
		if _confirm != "remove_subtitle_downloads":
			_confirm = "remove_subtitle_downloads"
		elif _cache_task < 0:
			_confirm = ""
			_cache_usage = false
			_cache_task = WorkerThreadPool.add_task(func(): _cache_result = _read_cache_usage(true))
		refresh()
	elif row.has("clear_cache"):
		var category := str(row.clear_cache)
		var confirmation := "clear_cache/" + category
		if _confirm != confirmation:
			_confirm = confirmation
			refresh()
			return
		_confirm = ""
		_clear_storage_cache(category)
		_cache_usage = null
		refresh()
	elif row.get("subtitle_queue", false):
		_queue_from = scroll
		subtitle_queue_open = true; scroll = 0; choices.reset(); refresh()
	elif row.get("voice_manager", false):
		_state = settings_provider.call().get("voice_manager", {})
		voice_manager.open(true)
	elif row.has("setting"):
		if row.setting[0] in ["privacy_clear", "file_settings_clear", "background_remove"] and _confirm != str(row.setting):
			_confirm = str(row.setting); refresh(); return
		if bool(row.get("cold", false)) and _confirm != str(row.setting[1]):
			_confirm = str(row.setting[1])
			refresh()
			return
		_confirm = ""
		setting_changed.emit(str(row.setting[0]), row.setting[1])
		refresh()

## True when a child layer was consumed; false means the source's top-level list.
func navigate_back() -> bool:
	if directory_music.selecting and not cloud_pagination.opened:
		directory_music.cancel_selection(); refresh_file_selection(); return true
	if path_menu.present and path_menu.open: path_menu.close(); return true
	if release_notes.opened: release_notes.close(self); return true
	if pc_setup and account_panel.view == "web": account_panel.action(AccountPanel.BASE); return true
	if pc_setup: pc_setup._back(); return true
	if translation_settings.opened and section == Section.TOOLBOX and not archives.browsing:
		return choices.back() or translation_settings.back()
	if subtitle_queue_open and section == Section.SETTINGS and tab == VIDEO_TAB:
		if not choices.opened.is_empty(): choices.reset(); refresh(); return true
		subtitle_queue_open = false
		_rebuild_rows()
		scroll = clampf(_queue_from, 0.0, _max_scroll()); refresh(); return true
	if archives.browsing: archives.back(); return true
	if archives.opened: archives.close(); refresh(); return true
	if cloud_pagination.opened: cloud_pagination.action(CloudPagination.CLOSE); return true
	if theme_editor.opened: theme_editor.close(); return true
	if voice_manager.opened: voice_manager.back(); return true
	if system_text_input.active(): system_text_input.cancel("", true); return true
	if subtitle_filter.active(): subtitle_filter.close(); return true
	if web_browser.active():
		if web_browser.history.active(web_browser.focused_window):
			web_browser.history.reset(); web_browser.refresh_windows()
		elif web_browser.tabs_open:
			web_browser.tabs_open = false; web_browser.window_action.clear(); web_browser.refresh_windows()
		elif web_browser.window_state(web_browser.focused_window).get("editing", false) or web_browser.keyboard_visible(web_browser.focused_window):
			platform.web_browser_input("close", "")
		else:
			# With no page to go back to, B brings back the rows of a page on the cinema's screen.
			var page: Dictionary = web_browser.window_state(web_browser.focused_window)
			if page.get("back", false) or page.get("fullscreen", false) or not web_browser.recall_cinema_toolbar():
				web_browser.action(web_browser.BASE)
		return true
	if web_browser.library.back(): return true
	if collections.active(): collections.close(); return true
	if section == Section.SETTINGS and not settings_page.is_empty() and not account_panel.active() and file_actions.modal.is_empty():
		if choices.back(): return true
		if ears_page.back() or file_actions.return_from_settings() or close_settings_page(): return true
	if collections.has_selection(): collections.selection.clear(); refresh(); return true
	if has_pointer_capture() or not server_browser.gallery.capture.is_empty():
		for hand in ["left_hand", "right_hand"]: cancel_pointer(hand)
		return true
	if cloud_error.opened:
		cloud_error.action(CloudBrowseError.BACK)
	elif not file_actions.modal.is_empty():
		file_actions.action(FileActions.CANCEL)
	elif not choices.opened.is_empty():
		choices.reset(); controls_page.selection.clear(); refresh()
	elif not controls_page.pending.is_empty() or not controls_page.notice.is_empty() or not controls_page.capture_slot.is_empty():
		controls_page.action(ControlsPage.CANCEL)
	elif account_panel.active():
		if account_panel.view == "web" and account_panel.data.get("web", {}).get("editing", false):
			account_panel.web_action("keyboard_close")
		else: account_panel.action(AccountPanel.BASE)
	elif file_actions.editing:
		file_actions.editing = false; file_actions.selected = ""; refresh()
	elif file_actions.has_selection():
		file_actions.selection.clear(); refresh()
	elif cloud_search.active or not _editor.is_empty() or (section == Section.CLOUD and not cloud_accounts.mode.is_empty()):
		_go_back()
	elif section == Section.MEDIA_SERVER:
		if not server_browser.keyboard.is_empty():
			server_browser.action(ServerBrowser.ACTION + 25); refresh()
		elif server_browser.sources_open:
			server_browser.sources_open = false; refresh()
		elif server_browser.view != "servers" or not server_browser.history.is_empty():
			server_browser.back()
		else: return false
	elif not _crumbs().is_empty():
		_go_back()
	elif _start_page() and collections.choosing_source:
		collections.choosing_source = false
		refresh()
	elif section == Section.TOOLBOX:
		if not translation_settings.back(): _activate(NAV_BASE + Section.RECENT)
	elif section == Section.SETTINGS:
		if not file_actions.return_from_settings(): _activate(NAV_BASE + Section.RECENT)
	else:
		return false
	return true

func _retire_directory_reads() -> void:
	var reads: Array = {Section.LOCAL: ["local"], Section.SMB: ["smb_browse"], Section.DLNA: ["dlna_browse"]}.get(section, [])
	for id in _pending.keys():
		if _pending[id] in reads: _pending.erase(id)

func _go_back() -> void:
	if pc_setup and account_panel.view == "web": account_panel.action(AccountPanel.BASE); return
	if pc_setup: pc_setup._back(); return
	if archives.browsing: archives.back(); return
	if section == Section.TOOLBOX and (choices.back() or translation_settings.back()): return
	if cloud_pagination.opened:
		cloud_pagination.action(CloudPagination.CLOSE); return
	if section == Section.SETTINGS: navigate_back(); return
	if cloud_search.active: cloud_search.close(true); return
	if section == Section.LOCAL and local_library.back(): return
	_save_folder_position()
	_browse_activity(); _browse_return_restore = true
	file_actions.reset()
	if section == Section.CLOUD and not cloud_accounts.mode.is_empty():
		cloud_accounts.action(CloudAccountActions.BACK)
		return
	# Retire old directory reads before changing the path. In particular, late errors
	# must not replace the parent listing/status. Server lists/discovery and save/delete
	# jobs only refresh the server list, so their responses stay wanted.
	_retire_directory_reads()
	scroll = 0.0
	status = ""
	if not _editor.is_empty():
		_end_editor_input()
		_editor = {}
	elif section == Section.CLOUD:
		_cloud_stack.pop_back()
		_cloud_entries = []
		_load_section()
	elif section == Section.LOCAL:
		_local_stack.pop_back()
		_local_entries = []
		_load_section()
	elif section == Section.SMB:
		if _smb_path.is_empty():
			_smb_server = ""
			_request("smb_servers", platform.media_smb_servers())
		else:
			_smb_path = _smb_path.get_base_dir() if _smb_path.contains("/") else ""
			_smb_entries = []
			_request("smb_browse", _browse_smb(_smb_server, _smb_path))
	elif section == Section.DLNA:
		if _dlna_stack.is_empty():
			_dlna_server = ""
		else:
			_dlna_stack.pop_back()
			_dlna_entries = []
			_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(_dlna_stack.back().id) if _dlna_stack.size() > 0 else "0"))
	_restore_folder_key = _folder_key()
	refresh()

## Path segments of the current folder, the server (or library) first.
func _crumbs() -> Array:
	if archives.browsing: return archives.crumbs()
	match section:
		Section.CLOUD:
			return [] if _cloud_stack.is_empty() else [I18n.t("Cloud drives")] + _cloud_stack.map(func(c): return str(c.title))
		Section.LOCAL:
			return [] if _local_stack.is_empty() else [I18n.t(NAV[Section.LOCAL])] + _local_stack.map(func(c): return str(c.title))
		Section.SMB:
			if _smb_server.is_empty():
				return []
			var names: Array = _smb_servers.filter(func(s): return str(s.id) == _smb_server).map(func(s): return str(s.name))
			var parts: Array = [str(names[0]) if names.size() > 0 else "SMB"]
			for part in _smb_path.split("/", false):
				parts.append(part)
			return parts
		Section.DLNA:
			if _dlna_server.is_empty():
				return []
			var names: Array = _dlna_servers.filter(func(s): return str(s.id) == _dlna_server).map(func(s): return str(s.name))
			var parts: Array = [str(names[0]) if names.size() > 0 else "DLNA"]
			for container in _dlna_stack:
				parts.append(str(container.title))
			return parts
	return []

## Jump to path segment [level] (0: the server or library root).
func _go_to(level: int) -> void:
	if archives.browsing: archives.go_to(level); return
	file_actions.reset()
	var depth := _crumbs().size() - 1
	if level < 0 or level >= depth:
		return
	_save_folder_position()
	_browse_activity(); _browse_return_restore = true
	_retire_directory_reads()
	scroll = 0.0
	status = ""
	match section:
		Section.CLOUD:
			_cloud_stack.resize(level)
			_cloud_entries = []
			_load_section()
		Section.LOCAL:
			_local_stack.resize(level)
			_local_entries = []
			_load_section()
		Section.SMB:
			_smb_path = "/".join(_smb_path.split("/", false).slice(0, level))
			_smb_entries = []
			_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		Section.DLNA:
			_dlna_stack.resize(level)
			_dlna_entries = []
			_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(_dlna_stack.back().id) if _dlna_stack.size() > 0 else "0"))
	_restore_folder_key = _folder_key()
	refresh()

func _sibling_owner() -> Array:
	return [section, _smb_server if section == Section.SMB else _dlna_server if section == Section.DLNA else "",
		image_picker_mode, subtitle_picker_mode, audio_import_mode, voice_picker_mode]

## Where the open folder sits among the siblings recorded on entering it; -1 when elsewhere.
func _sibling_index() -> int:
	if archives.browsing or cloud_search.active or _siblings.size() < 2 or _siblings_owner != _sibling_owner(): return -1
	for index in _siblings.size():
		var sibling: Dictionary = _siblings[index]
		match section:
			Section.LOCAL: if not _local_stack.is_empty() and _local_stack.back() == sibling: return index
			Section.CLOUD: if not _cloud_stack.is_empty() and _cloud_stack.back() == sibling: return index
			Section.SMB: if not _smb_path.is_empty() and _smb_path == str(sibling.get("id", "")): return index
			Section.DLNA: if not _dlna_stack.is_empty() and str(_dlna_stack.back().id) == str(sibling.get("id", "")): return index
	return -1

func _sibling_tip(index: int, label: String) -> String:
	if index < 0 or index >= _siblings.size(): return I18n.t(label)
	var sibling: Dictionary = _siblings[index]
	var name := str(sibling.get("title", ""))
	if name.is_empty(): name = str(sibling.get("id", "")).get_file()
	return I18n.t(label) + "
" + name

## Replaces the open folder with its neighbour, as going up and choosing it would, without the parent's read.
func _open_sibling(step: int) -> void:
	var index := _sibling_index()
	if index < 0 or index + step < 0 or index + step >= _siblings.size(): return
	var container: Dictionary = _siblings[index + step]
	file_actions.reset()
	_save_folder_position()
	_browse_activity()
	_retire_directory_reads()
	scroll = 0.0
	status = ""
	match section:
		Section.LOCAL:
			_local_stack[-1] = container.duplicate(true)
			_local_entries = []
			_enter_experience()
			_load_section()
		Section.CLOUD:
			_cloud_stack[-1] = container.duplicate(true)
			_cloud_entries = []
			_load_section()
		Section.SMB:
			_smb_path = str(container.id)
			_smb_entries = []
			_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		Section.DLNA:
			_dlna_stack[-1] = {"id": str(container.id), "title": str(container.title)}
			_dlna_entries = []
			_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(container.id)))
	_restore_folder_key = _folder_key()
	if experience_open(): _restore_folder_position()
	refresh()

func _refresh_source() -> void:
	if not platform:
		return
	if local_library.update_view():
		_local_grant_pending = false
		local_library.start_update()
		return
	var scope := _artwork_scope()
	if not scope.is_empty() and scope == _manual_refresh_scope and _pending.has(_manual_refresh_id): return
	_manual_refresh_scope = scope
	_manual_refresh_id = -1
	_manual_refresh_start = true
	_refresh_source_once()
	_manual_refresh_start = false

func _refresh_source_once() -> void:
	if section == Section.CLOUD:
		_load_cloud(false, true, _cloud_page)
		refresh()
		return
	match section:
		Section.LOCAL:
			_local_grant_pending = false # Also recovers when a VR settings overlay sends no resume.
			_local_eject_pending = ""
		Section.SMB:
			if _smb_server.is_empty():
				_request("smb_found", platform.media_smb_discover())
			else:
				_request("smb_browse", _browse_smb(_smb_server, _smb_path))
		Section.DLNA:
			if _dlna_server.is_empty():
				_request("dlna_discover", platform.media_dlna_discover())
			else:
				_request("dlna_browse", platform.media_dlna_browse(_dlna_server, str(_dlna_stack.back().id) if _dlna_stack.size() > 0 else "0"))
			refresh()
			return
	_load_section()
	refresh()

# --- Network server editor with a ray keyboard --------------------------------------------------

func _cancel_smb_connect(include_browse: bool = true) -> void:
	_smb_auth_request = -1
	if not _smb_connect.is_empty() or (include_browse and _pending.values().has("smb_browse")):
		if PlatformMethods.supports(platform, "media_smb_cancel_browse"): platform.media_smb_cancel_browse()
	_smb_connect = {}
	for id in _pending.keys():
		if _pending[id] in ["smb_connect", "smb_connect_save"] or (include_browse and _pending[id] == "smb_browse"):
			_pending.erase(id)
			if status == "Loading…": status = ""

func _connect_smb_found(found: Dictionary) -> void:
	_cancel_smb_connect()
	var server := {"name": str(found.get("name", "")), "host": str(found.get("host", ""))}
	var saved: Array = _smb_servers.filter(func(item): return str(item.host).to_lower() == server.host.to_lower())
	if not saved.is_empty():
		_choose({"smb_server": str(saved[0].id)})
		return
	if not PlatformMethods.supports(platform, "media_smb_connect"):
		_open_editor(server)
		return
	_save_folder_position()
	var id: int = platform.media_smb_connect(JSON.stringify(server))
	_smb_connect = {"request_id": id, "server": server}
	_request("smb_connect", id)
	refresh()

func _open_editor(server: Dictionary) -> void:
	_editor_revealed = section != Section.DLNA and show_typed_passwords()
	_cancel_smb_connect()
	system_text_input.cancel()
	_editor_system_keyboard = false
	file_actions.reset()
	_editor = {"id": str(server.get("id", "")), "name": str(server.get("name", "")), "host": str(server.get("host", "")),
		"user": str(server.get("user", "")), "password": "", "has_password": bool(server.get("has_password", false))}
	if section == Section.DLNA:
		var location := str(server.get("location", ""))
		var authority := location.get_slice("://", 1).get_slice("/", 0).get_slice("?", 0) if location.contains("://") else location
		var scheme := location.get_slice("://", 0) if location.contains("://") else "http"
		var host := authority.get_slice(":", 0)
		var port := "443" if scheme == "https" else "80"
		if authority.begins_with("["):
			host = authority.get_slice("]", 0).trim_prefix("[")
			if authority.contains("]:"): port = authority.get_slice("]:", 1)
		elif authority.contains(":"):
			port = authority.get_slice(":", 1)
		if location.is_empty(): port = "8200"
		_editor = {"id": str(server.get("id", "")), "location": location, "host": host, "port": port,
			"initial_host": host, "initial_port": port, "scheme": scheme}
		_field = 0
	else:
		_field = 1 if str(_editor.host).is_empty() else 2
	status = ""
	_shift = false
	_symbols = false
	_begin_editor_input()
	refresh()

func _editor_fields() -> Array:
	return ["host", "port"] if section == Section.DLNA else FIELDS

func _editor_text_context() -> String:
	if _editor.is_empty(): return ""
	var tag := ("dlna_" if section == Section.DLNA else "smb_") + str(_editor_fields()[_field])
	if tag == "smb_user" and ChineseInput.is_generic_openxr(): return tag
	return tag if _editor_system_keyboard or SystemTextInput.uses_custom(tag) else ""

func _end_editor_input(commit: bool = false) -> void:
	if system_text_input.context.begins_with("smb_") or system_text_input.context.begins_with("dlna_"):
		if commit and not _editor.is_empty():
			var key := system_text_input.context.get_slice("_", 1)
			if _editor.has(key):
				_editor[key] = system_text_input.finish(system_text_input.context, str(_editor[key]))
				return
		system_text_input.cancel()

func _begin_editor_input() -> void:
	_end_editor_input()
	var tag := _editor_text_context()
	if tag.is_empty() or _editor_busy(): return
	var draft := _editor
	var key: String = _editor_fields()[_field]
	var valid := func(): return visible and is_same(_editor, draft) and _editor_text_context() == tag and not _editor_busy()
	var update := func(value):
		if valid.call(): draft[key] = value; refresh()
	system_text_input.begin(tag, str(_editor[key]), 80 if key == "name" else 256,
		update, update, update, valid,
		_editor_system_keyboard, key == "password")
	if key != "password": system_text_input.editor.select_all()

func _use_editor_system_keyboard() -> void:
	if _editor.is_empty() or _editor_busy(): return
	_editor_system_keyboard = true
	# Reuse an active editor so its draft, caret and selection survive the switch.
	if not system_text_input.active(_editor_text_context()) or not system_text_input.use_system_keyboard():
		_begin_editor_input()
	refresh()

func _editor_busy() -> bool:
	return _pending.has(int(_editor.get("request_id", -1)))

func _editor_input(target: int) -> void:
	if _editor_busy() and target != CANCEL: return
	if target == EDITOR_REVEAL and section != Section.DLNA:
		_editor_revealed = not _editor_revealed
		refresh()
		return
	if target in [CANCEL, SAVE, DELETE]: _editor_revealed = false
	if target in [CANCEL, SAVE, DELETE]: _end_editor_input(target == SAVE)
	var fields := _editor_fields()
	var key: String = fields[_field]
	if target >= FIELD_BASE and target < FIELD_BASE + fields.size():
		_end_editor_input(true)
		_field = target - FIELD_BASE
		_begin_editor_input()
	elif target == EDITOR_SYSTEM_KEYBOARD:
		_use_editor_system_keyboard()
	elif not _editor_text_context().is_empty() and (target in [SHIFT, SYMBOL_LAYER, SPACE, BACKSPACE] or (target >= KEY_BASE and target < KEY_BASE + 40)): return
	elif target >= KEY_BASE and target < KEY_BASE + 40:
		var layer: Array = SYMBOLS if _symbols else KEYS
		var character: String = layer[(target - KEY_BASE) / 10][(target - KEY_BASE) % 10]
		_editor[key] = str(_editor[key]) + (character.to_upper() if _shift else character)
		_shift = false
	elif target == SHIFT:
		_shift = not _shift
	elif target == SYMBOL_LAYER:
		_symbols = not _symbols
	elif target == SPACE:
		_editor[key] = str(_editor[key]) + " "
	elif target == BACKSPACE:
		_editor[key] = str(_editor[key]).left(-1)
	elif target == CANCEL:
		_editor = {}
	elif target == DELETE and section == Section.DLNA:
		if PlatformMethods.supports(platform, "media_dlna_remove") and not str(_editor.id).is_empty():
			var id: int = platform.media_dlna_remove(str(_editor.id))
			_request("dlna_remove", id)
			_editor.request_id = id
	elif target == SAVE and section == Section.DLNA:
		if str(_editor.host).strip_edges().is_empty() or str(_editor.port).strip_edges().is_empty():
			_field = 0 if str(_editor.host).strip_edges().is_empty() else 1
		elif PlatformMethods.supports(platform, "media_dlna_save"):
			var request := {"id": _editor.id, "host": _editor.host, "port": _editor.port, "scheme": _editor.scheme}
			if _editor.host == _editor.initial_host and _editor.port == _editor.initial_port and not str(_editor.location).is_empty():
				request.location = _editor.location
			var id: int = platform.media_dlna_save(JSON.stringify(request))
			_request("dlna_save", id)
			_editor.request_id = id
	elif target == DELETE:
		if platform and not str(_editor.id).is_empty():
			_request("smb_servers", platform.media_smb_remove(str(_editor.id)))
			if _smb_server == str(_editor.id):
				_smb_server = ""
		_editor = {}
	elif target == SAVE:
		if str(_editor.host).strip_edges().is_empty():
			_field = 1
		elif platform:
			var request := {"id": _editor.id, "name": _editor.name, "host": _editor.host, "user": _editor.user,
				"password": _editor.password}
			if _editor.has("connect_path"):
				var id: int = platform.media_smb_save(JSON.stringify(request))
				_request("smb_connect_save", id)
				_editor.request_id = id
			else:
				_request("smb_servers", platform.media_smb_save(JSON.stringify(request)))
				_smb_server = ""
				_editor = {}
	refresh()

# --- drawing --------------------------------------------------------------------------------

func _is_current_row(row: Dictionary) -> bool:
	var uri := str(row.get("uri", row.get("scene", {}).get("uri", "")))
	return current_file_provider.is_valid() and not uri.is_empty() and uri == str(current_file_provider.call())

func _draw_compact() -> void:
	_set_backdrop(COMPACT_SIZE)
	_block_rays(_backdrop, COMPACT_SIZE)
	if account_panel.view in ["hidden115", "hidden_lock"]:
		account_panel.draw_compact_hidden()
		return
	var crumbs := _crumbs()
	var path_controls := path_menu.available(crumbs)
	_button(BACK, "", Vector2(-0.51, 0.36), Vector2(0.075, 0.065), not crumbs.is_empty() or section == Section.MEDIA_SERVER or (cloud_search.active and not archives.browsing), "up")
	var heading: String = cloud_search.query if (cloud_search.active and not archives.browsing) else (_header_title() if not _header_title().is_empty() else I18n.t(NAV[section]))
	if not archives.browsing and section == Section.RECENT:
		for i in 2:
			_button(Collections.HOME_TAB + i, I18n.t("Recent" if i == 0 else "Favorites"), Vector2(-0.20 + i * 0.30, 0.36), Vector2(0.28, 0.065))
			_lit(collections.home_tab == i)
			_tab_face(collections.home_tab == i)
	else:
		var usb := not archives.browsing and not _external_volumes().is_empty()
		var title_x := -0.32 if usb else -0.45
		var provider_icon := _header_provider_icon()
		if not provider_icon.is_empty():
			_icon(provider_icon, Vector3(title_x + 0.022, 0.36, 0.004), 0.048, UiTheme.color("provider_ink"))
			title_x += 0.060
		if path_controls: title_x = path_menu.draw_header(crumbs, title_x, 0.36) + 0.018
		var title_width := 0.20 - title_x
		if path_controls:
			var trail := " › ".join(crumbs.slice(-2))
			heading = trail if text_width(trail, 19) <= title_width else str(crumbs.back())
		var title := _label(_fit_title(heading, "", title_width, 19), Vector3(title_x, 0.36, 0.004), 19)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if not archives.browsing: _draw_storage_stop(Vector2(-0.40, 0.36))
	_button(CLOSE, "", Vector2(0.51, 0.36), Vector2(0.075, 0.065), true, "close")
	_tips[CLOSE] = I18n.t("Close")
	if subtitle_filter.available():
		_button(SubtitleFilter.OPEN, "", Vector2(-0.49, -0.365), Vector2(0.075, 0.065), true, "search", subtitle_filter.enabled)
		_tips[SubtitleFilter.OPEN] = I18n.t(subtitle_filter.title())
	if local_library.update_view():
		local_library.draw_update(Vector2(0.27, 0.36), Vector2(0.075, 0.065))
	elif archives.browsing or section != Section.RECENT:
		_button(REFRESH, "", Vector2(0.27, 0.36), Vector2(0.075, 0.065), platform != null and not _cloud_busy, "refresh")
		_tips[REFRESH] = I18n.t("Refresh")
	if not archives.browsing and section == Section.LOCAL and _local_grant_needed():
		_button(GRANT, "", Vector2(-0.49, -0.365), Vector2(0.075, 0.065), not _local_grant_pending, "unlock")
		_tips[GRANT] = I18n.t("Choose a folder" if _local_access_mode() == "directory" else "Grant")
	elif not archives.browsing and _local_mount_recovery():
		_button(STORAGE_ROOT, "", Vector2(-0.49, -0.365), Vector2(0.075, 0.065), true, "device")
		_tips[STORAGE_ROOT] = I18n.t("Local files")
	elif not archives.browsing and _local_eject_retry():
		var retry_x := -0.49
		if _can_takeover_usb():
			_button(TAKEOVER_USB, "", Vector2(-0.49, -0.365), Vector2(0.075, 0.065), true, "usb", true)
			_tips[TAKEOVER_USB] = I18n.t("Open directly")
			retry_x = -0.40
		_button(RETRY_USB, "", Vector2(retry_x, -0.365), Vector2(0.075, 0.065), true, "refresh")
		_tips[RETRY_USB] = I18n.t("Retry")
	# Layout controls share the bottom-right row; the side-list switch sits beside the list it opens.
	quick_access.draw_toggle(Vector2(0.505, -0.365))
	_button(EXPAND_LIBRARY, "", Vector2(0.205, -0.365), Vector2(0.085, 0.065), true, "expand")
	_tips[EXPAND_LIBRARY] = I18n.t("Expand library")
	_decoration(Vector2(1.04, 0.002), Vector2(0, 0.305), UiTheme.color("divider"))
	if not image_picker_mode and (archives.browsing or section != Section.RECENT): collections.draw_folder_header(true)
	file_actions.draw_entry(Vector2(0.0, -0.365))
	subtitle_filter.draw()
	_draw_rows()
	file_actions.draw_footer()
	collections.draw_footer()
	for spec in [[VIEW_LIST, "list", "List view"], [VIEW_GRID, "grid", "Icon view"]]:
		_button(int(spec[0]), "", Vector2(0.305 + (0.10 if spec[1] == "grid" else 0), -0.365), Vector2(0.085, 0.065), true, str(spec[1]), view_mode == spec[1])
		_tips[int(spec[0])] = I18n.t(str(spec[2]))
	var previous := RECENT_PREVIOUS if section == Section.RECENT else CLOUD_PREVIOUS
	var next := RECENT_NEXT if section == Section.RECENT else CLOUD_NEXT
	var page := _recent_page if section == Section.RECENT else _cloud_page
	var count := str(_recent_page_count()) if section == Section.RECENT else (str(maxi(1, ceili(float(_cloud_total) / _cloud_page_size))) if _cloud_total >= 0 else "…")
	var paging := not cloud_error.shows_notice() and not archives.browsing and (section == Section.RECENT or (section == Section.CLOUD and not _cloud_stack.is_empty()))
	var can_next := page + 1 < _recent_page_count() if section == Section.RECENT else _cloud_next >= 0
	var busy := _cloud_busy if section == Section.CLOUD else false
	if (cloud_search.active and not archives.browsing):
		previous = CloudSearch.PREVIOUS; next = CloudSearch.NEXT; page = cloud_search.page; count = "…"; paging = true
		can_next = not cloud_search.next_cursor.is_empty(); busy = cloud_search.pending > 0
	if paging and not (section == Section.CLOUD and cloud_pagination.draw_footer(-0.365, true)):
		_button(previous, "", Vector2(-0.49, -0.365), Vector2(0.075, 0.065), not busy and page > 0, "previous")
		_label("%d / %s" % [page + 1, count], Vector3(-0.32, -0.365, 0.004), 16)
		_button(next, "", Vector2(-0.15, -0.365), Vector2(0.075, 0.065), not busy and can_next, "next")
	if _cloud_loading_in_header():
		_label(I18n.t("Loading…"), Vector3(0, 0.278, 0.004), 16).modulate = ACCENT
	elif not subtitle_filter.status_text().is_empty() and not cloud_error.shows_notice() and not (local_library.update_view() and local_library.showing_update()):
		var message := _label(_fit_title(cloud_error.summary_text() if section == Section.CLOUD else I18n.t(subtitle_filter.status_text()), "", 0.94, 14), Vector3(0, 0.278, 0.004), 14)
		message.modulate = UiTheme.color("danger") if section == Section.CLOUD and not cloud_error.detail.is_empty() else MUTED
		if section == Section.CLOUD and not cloud_error.detail.is_empty():
			_button(CloudBrowseError.OPEN, "", Vector2(0.39, 0.36), Vector2(0.065, 0.065), true, "info")
			_tips[CloudBrowseError.OPEN] = I18n.t("Error details")
	quick_access.draw()
	directory_music.draw_notice()
	path_menu.draw_popup()

func _draw_compact_rows() -> void:
	_list = Node3D.new(); add_child(_list); _decorations.append(_list); _bar_thumb = null
	var first := _first_line() * _cols()
	for i in range(first, mini(rows.size(), first + _drawn_slots())):
		var row: Dictionary = rows[i]
		var k := i - first
		if _grid():
			var height := COMPACT_EDIT_TILE_HEIGHT if _compact_grid_actions() else TILE_SIZE.y
			var first_y := (0.105 if subtitle_filter.active() else 0.265) - height * 0.5
			var center := Vector2(-0.34 + (k % 3) * 0.34, first_y - (k / 3) * _pitch())
			_tile(ROW_BASE + k, row, center)
			if row.has("hidden_action"):
				if row.get("hidden_item", false): _icon("hidden_item", Vector3(0.097, 0.093, 0.008), 0.059, ACCENT, _buttons.back().node)
				continue
			if not archives.browsing: collections.decorate_row(k, row, center, true, _list)
		else:
			var centre := Vector2(0, (0.055 if subtitle_filter.active() else 0.215) - k * _pitch())
			if not archives.browsing and collections.managed(row):
				collections.draw_list_row(k, row, centre, _list)
				if not archives.browsing: collections.decorate_row(k, row, centre, false, _list)
				continue
			var managing := not archives.browsing and file_actions.list_management()
			_button(ROW_BASE + k, _fit_title(str(row.title), "", 0.72 if managing else 0.83, 20), centre + Vector2(0.055 if managing else 0.0, 0), Vector2(0.92 if managing else 1.03, 0.098), bool(row.get("enabled", true)), "", false, _list)
			var button: Dictionary = _buttons.back()
			var node: MeshInstance3D = button.node
			if _is_current_row(row) or row.get("experience_guide", false):
				button.base_color = SELECTED; node.material_override.set_shader_parameter("surface_color", SELECTED)
			var name: Label3D = node.get_child(0)
			name.position = Vector3(-0.345 if managing else -0.40, 0.021, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			set_label_size(name, 20)
			if name.text != str(row.title): _tips[ROW_BASE + k] = str(row.title)
			var glyph := _icon(str(row.get("icon", "video")), Vector3(-0.405 if managing else -0.46, 0, 0.005), 0.04, FOLDER if row.has("container") else MUTED, node)
			if row.has("library_cover"): _list_thumbnail(button, row, glyph)
			if row.has("hidden_action"):
				name.position.y = 0
				if row.get("hidden_item", false):
					name.text = _fit_title(str(row.title), "", 0.77, 20)
					_icon("hidden_item", Vector3(0.44, 0, 0.007), 0.056, ACCENT, node)
				continue
			if row.has("login_provider"):
				cloud_accounts.draw_login(row, button, false)
				continue
			var detail := _label(_fit_title(str(Presentation.info(row, catalog, section == Section.RECENT).subtitle), "", 0.72 if managing else 0.83, 15), Vector3(-0.345 if managing else -0.40, -0.025, 0.004), 15, node)
			detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; detail.modulate = MUTED
			directory_music.decorate(button, row)
			if not archives.browsing: file_actions.draw_checkbox(ROW_BASE + k, row, centre + Vector2(-0.48, 0))
			if not archives.browsing: collections.decorate_row(k, row, centre + Vector2(-0.10, 0), false, _list)
	if _max_scroll() > 0:
		var span := _bar_span()
		_button(SCROLLBAR, "", Vector2(0.55, span.x - span.y * 0.5), Vector2(0.035, span.y))
		var thumb := span.y * float(_lines()) / _line_count()
		_bar_thumb = _decoration(Vector2(0.01, thumb), Vector2(0.55, span.x - thumb * 0.5), MUTED)
		_bar_thumb.material_override.render_priority = 13
	elif _waits_for_deletion():
		var wait := _label(I18n.t(CLOUD_DELETION_WAIT), Vector3(0, 0, 0.004), 16)
		_fit_label(wait, 1.0)
	elif rows.is_empty() and status.is_empty():
		_label("—", Vector3(0, 0, 0.004), 26).modulate = MUTED
	_place_list()

## A layout can supply its navigation without copying the modal, header and footer paths.
func _append_layout_settings() -> void:
	pass

## Leaving a file picker, and handing over what was ticked in it.
func _draw_picker_actions() -> void:
	if background_picker_mode:
		_button(BACKGROUND_PICKER_DONE, I18n.t("Add panorama") + " (%d)" % audio_selection.size(), Vector2(.55,-.65),Vector2(.48,.075),not audio_selection.is_empty(),"plus")
	if film_picker_mode:
		_button(FILM_PICKER_DONE, I18n.t("Generate subtitles") + " (%d)" % audio_selection.size(), Vector2(.55,-.65), Vector2(.48,.075), not audio_selection.is_empty(), "", true)
	_button(CLOSE, I18n.t("Cancel" if voice_picker_mode else "Close"), Vector2(-.30 if background_picker_mode or film_picker_mode else .13, -.65), Vector2(.30,.075))
	_place_device_status(Vector2(0.13, -0.79))

func _draw_audio_import_actions() -> void:
	_button(AUDIO_IMPORT_CANCEL, I18n.t("Cancel"), Vector2(0.18, -0.515), Vector2(0.26, 0.065))
	_button(AUDIO_IMPORT_DONE, I18n.t("Add audio") + " (%d)" % audio_selection.size(), Vector2(0.61, -0.515), Vector2(0.50, 0.065), not audio_selection.is_empty(), "plus")
	set_label_size(_buttons.back().node.get_child(0), 18)
	var storage_panel := _quad(Vector2(1.46, 0.14), Vector3(0.13, -0.635, 0), PANEL, 10)
	add_child(storage_panel); _decorations.append(storage_panel); _block_rays(storage_panel, Vector2(1.46, 0.14))
	_audio_storage_labels = AudioStorageView.draw(self, background_audio_provider.call() if background_audio_provider.is_valid() else {}, Vector2(0.13, -0.61), 1.26, true)
	_place_device_status(Vector2(0.13, -0.79))

func _draw_top_navigation() -> bool:
	return false

func _file_grid_top() -> float:
	return GRID_TOP

func _draw() -> void:
	_start_waiting = {}
	local_library.begin_draw()
	_drawn_chrome = []
	path_menu.present = false
	_thumbnail_indicator = null
	# Reuse the compositor's region key to retire login bounds when returning to the library.
	# Same-page redraws keep grow-only bounds and all existing swapchains.
	var login_region := ""
	if account_panel.view == "web":
		var web: Dictionary = account_panel.data.get("web", {})
		login_region = "account-login-%s-%s" % [web.get("renderer", "legacy"), str(web.get("desktop", true))]
	set_meta("menu_capture_region", login_region)
	server_browser.artwork.begin_layout()
	server_browser.backdrop.clear_surface()
	_audio_storage_labels.clear()
	_audio_preview_rows.clear(); _subtitle_task_buttons.clear()
	audio_preview_seek.clear_layout()
	var music_state: Dictionary = background_audio_provider.call() if background_audio_provider.is_valid() else {}
	_audio_preview_state = music_state if audio_import_mode else {}
	directory_music.sync_playback(music_state, false)
	_clear_layout()
	_settings_scroll_hint = null
	if release_notes.opened:
		_side.visible = false; _backdrop.visible = true; release_notes.draw(self); return
	if theme_editor.opened:
		_side.visible = false; _backdrop.visible = true; theme_editor.draw(); return
	if web_browser.active():
		_side.visible = false; _backdrop.visible = false
		if is_instance_valid(device_status): device_status.visible = false
		web_browser.refresh_windows(); return
	if is_instance_valid(device_status): device_status.visible = true
	if not str(cast_state.get("airplay_pin", "")).is_empty():
		_side.visible = false; _backdrop.visible = true
		_set_backdrop(Vector2(1.16, 0.34), Vector2.ZERO)
		CastPanel.draw_pairing(self, str(cast_state.airplay_pin)); return
	if not cast_state.get("pending", {}).is_empty() or cast_state.get("return_available", false):
		_side.visible = false; _backdrop.visible = true
		_set_backdrop(Vector2(1.16, 0.34), Vector2.ZERO)
		CastPanel.draw(self, cast_state, 0.0)
		return
	if voice_manager.opened:
		_state = settings_provider.call().get("voice_manager", {}) if settings_provider.is_valid() else {}
		_voice_revision = int(_state.get("narration_clone_state", {}).get("revision", 0))
		_side.visible = false; _backdrop.visible = false; voice_manager.draw(); return
	_backdrop.visible = true
	if cloud_pagination.opened:
		cloud_pagination.draw(); return
	if archives.opened:
		_side.visible = false; archives.draw(); return
	if collections.active():
		_side.visible = false; collections.draw(); return
	if cloud_error.opened: cloud_error.draw(); return
	_side.visible = not compact
	if web_browser.library.draw_modal(): return
	if not file_actions.modal.is_empty():
		file_actions.draw_modal()
		return
	if compact:
		_draw_compact()
		return
	if not archives.browsing and account_panel.view == "web":
		account_panel.draw(); return
	# Like common VR players: a navigation column angled towards the viewer, the browser beside
	# it, and round actions floating under the browser.
	_set_backdrop(Vector2(1.46, 1.27) if image_picker_mode else Vector2(1.46, 1.12), Vector2(0.13, -0.075 if image_picker_mode else 0))
	if _media_page():
		_side.visible = _sources_shown()
		_set_backdrop(Vector2(1.68, 1.44), Vector2(0.13, 0.015))
	if _side.visible and not _draw_top_navigation():
		var column := _quad(Vector2(0.42, 1.12), Vector3.ZERO, PANEL, 10)
		_side.add_child(column)
		_decorations.append(column)
		var logo := preload("res://scripts/main_logo.gd").new(0.16)
		logo.position = Vector3(0, 0.49, 0.006)
		logo.align_navigation(-0.13, -0.08)
		column.add_child(logo)
		# A tap on the column between its buttons is inside the menu, not a tap away.
		_block_rays(column, Vector2(0.42, 1.12))
		var reminder := _reminder_version()
		if not reminder.is_empty() and not (image_picker_mode or voice_picker_mode or audio_import_mode or subtitle_picker_mode):
			_button(WHATS_NEW, I18n.t("What's new"), Vector2(0.116, 0.49), Vector2(0.158, 0.065), true, "", true, _side)
			_tips[WHATS_NEW] = I18n.t("What's new in %s") % reminder
		var navigation: Array = _picker_sections() if not _file_browsing_plain() else _navigation_items()
		if not Distribution.web_browser_enabled(): navigation = navigation.filter(func(item): return item != Section.WEB)
		var receive_toggle := not (image_picker_mode or voice_picker_mode or audio_import_mode or subtitle_picker_mode) and PlatformMethods.supports(platform, "dlna_receiver_enable")
		# Distribute every row between the same endpoints, including the pinned receiver.
		var nav_top := 0.36
		var nav_bottom := -0.49 if receive_toggle else -0.44
		var nav_rows := navigation.size() + int(receive_toggle)
		var nav_step := minf(0.13, (nav_top - nav_bottom) / maxf(1, nav_rows - 1))
		var nav_height := minf(0.088 if receive_toggle else 0.11, nav_step - 0.01)
		for position in navigation.size():
			var i: int = navigation[position]
			_nav_button(NAV_BASE + i, I18n.t(NAV[i]), NAV_ICONS[i], Vector2(0, nav_top - position * nav_step), i == section, "Beta" if i == Section.WEB else "", nav_height)
		if receive_toggle:
			var divider := _quad(Vector2(0.34, 0.0015), Vector3(0, nav_bottom + nav_step * 0.5, 0.004), UiTheme.color("divider"), 11)
			_side.add_child(divider); _decorations.append(divider)
			var title := _fit_title(I18n.t("Receive video"), "", 0.175, ceili(TEXT_BODY * CAPTION_GROW))
			_nav_button(CastPanel.TOGGLE, title, "cast", Vector2(0, nav_bottom), false, "", nav_height)
			CastPanel.draw_sidebar_toggle(self, cast_state, _buttons.back())
	if not controls_page.active():
		var footer_y := -0.80 if _media_page() else -0.65
		if web_video.home.active(): footer_y = web_video.home.footer_y()
		footer_y = _footer_row_y(footer_y)
		if not audio_import_mode and not subtitle_picker_mode and not image_picker_mode and not voice_picker_mode:
			if not music_quick: music_quick = preload("res://scripts/music_quick_controls.gd").new(self, func(): music_toggle_requested.emit())
			music_quick.draw(MUSIC_OPEN, Vector2(MUSIC_ENTRY_X, footer_y), music_state)
		# Closing the menu is the shared footer's job and recentering the player's; only collapse floats here.
		if playback_expanded: _round(EXPAND_LIBRARY, "collapse", Vector2(0.13, footer_y), 0.08, true, false, I18n.t("Collapse library"))
		# With no floating row left, the footer takes its place right under the browser.
		if image_picker_mode or voice_picker_mode:
			_draw_picker_actions()
		else:
			_place_device_status(Vector2(0.13, footer_y + 0.025))
	if not archives.browsing and account_panel.active():
		_draw_account_form()
		return
	if web_browser.active():
		web_browser.draw(); return
	if web_video.home.draw(): return
	if not archives.browsing and cloud_search.active and not cloud_search.subtitle_context:
		cloud_search.draw()
		return
	if not archives.browsing and not _editor.is_empty():
		_draw_editor()
		return
	if section == Section.TOOLBOX and not archives.browsing and not translation_settings.opened:
		if pc_setup: PcSetup.new().draw(self, pc_setup)
		else: ToolCards.draw(self)
		_draw_storage_stop(_title_action(0.80))
		_update_highlights()
		return
	if (section == Section.MEDIA_SERVER and not archives.browsing):
		server_browser.draw()
		_update_highlights()
		return
	# Keep the global stop alongside the upper actions, clear of Home's undo and Settings tabs.
	if not archives.browsing and not subtitle_picker_mode: _draw_storage_stop(_action_position(0.36) if not archives.browsing and section == Section.RECENT else _title_action(0.80) if section == Section.SETTINGS else _action_position(0.47))
	if _settings_aside(): _draw_settings_tabs()
	# Right header: sub-tabs at the top level, otherwise a clickable path with back.
	var crumbs := _crumbs()
	var cloud_managing: bool = not archives.browsing and section == Section.CLOUD and not cloud_accounts.mode.is_empty()
	if cloud_managing:
		pass # Account actions draw their own title and back target below.
	elif translation_settings.opened and section == Section.TOOLBOX and not archives.browsing:
		_button(BACK, "", Vector2(_back_x(), 0.46), Vector2(0.09, 0.07), true, "previous")
		_style_action(_buttons.back())
		_sub_title(translation_settings.title())
	elif subtitle_queue_open and section == Section.SETTINGS and tab == VIDEO_TAB:
		_button(BACK, "", Vector2(_back_x(), 0.46), Vector2(0.09, 0.07), true, "previous")
		_style_action(_buttons.back())
		_sub_title(I18n.t("Subtitle pre-generation tasks"))
	elif section == Section.SETTINGS and not settings_page.is_empty() and not archives.browsing:
		_button(BACK, "", Vector2(_back_x(), 0.46), Vector2(0.09, 0.07), true, "previous")
		_style_action(_buttons.back())
		_tips[BACK] = I18n.t("Back")
		_sub_title(I18n.t(SETTING_PAGES[settings_page][1]))
	elif crumbs.is_empty():
		if section == Section.SETTINGS and not _settings_aside(): _draw_settings_tabs()
		if controls_page.active():
			_draw_controls()
			return
		if section in [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD, Section.WEB]:
			var title := _label(web_browser.library.title() if web_browser.library.active() else I18n.t(NAV[section]), Vector3(_title_x(), _header_y(), 0.004), 24)
			title.font = ui_bold_font()
			title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	else:
		var inset := _folder_header_inset()
		_button(BACK, "", Vector2(-0.52 + inset, _header_y()), Vector2(0.09, 0.07), true, "up")
		_style_action(_buttons.back())
		var path_x := -0.455 + inset
		# The provider marks the whole path, so it leads it, before the folder tree.
		var provider_icon := _header_provider_icon()
		if not provider_icon.is_empty():
			_icon(provider_icon, Vector3(path_x + 0.025, _header_y(), 0.004), 0.055, UiTheme.color("provider_ink"))
			path_x += 0.070
		if path_menu.available(crumbs): path_x = path_menu.draw_header(crumbs, path_x, _header_y()) + 0.018
		_draw_crumbs(crumbs, path_x)
	if local_library.listing() and not archives.browsing:
		local_library.draw_update(_action_position(0.80), Vector2(0.09, 0.065))
	elif (archives.browsing or section in [Section.LOCAL, Section.SMB, Section.DLNA, Section.CLOUD]) and not cloud_managing:
		_button(REFRESH, "", _action_position(0.80), Vector2(0.09, 0.065), platform != null, "refresh")
		_tips[REFRESH] = I18n.t("Refresh")
	if not archives.browsing and section == Section.CLOUD:
		cloud_accounts.draw()
		if not audio_import_mode and not subtitle_picker_mode and cloud_accounts.mode.is_empty() and not _cloud_stack.is_empty() and cloud_search.supported():
			_button(CloudSearch.OPEN, "", _action_position(0.69), Vector2(0.09, 0.065), not _cloud_busy, "search")
			_tips[CloudSearch.OPEN] = I18n.t("Search")
		if not cloud_managing and _cloud_stack.is_empty():
			_button(CLOUD_ACCOUNTS, "", _title_action(0.69), Vector2(0.09, 0.07), platform != null, "plus")
			_tips[CLOUD_ACCOUNTS] = I18n.t("Cloud accounts")
	if not archives.browsing and section == Section.LOCAL and _local_access_mode() != "none" and platform:
		_button(ALL_FILES, "", _action_position(0.69), Vector2(0.09, 0.065), not _local_grant_pending, "unlock")
		_tips[ALL_FILES] = I18n.t("Choose a folder" if _local_access_mode() == "directory" else "Allow access to all files")
	if not archives.browsing and section == Section.LOCAL and not _external_volumes().is_empty() and not local_library.inside():
		_button(USB_STORAGE,"",_action_position(0.58),Vector2(0.09,0.065),true,"usb")
		_tips[USB_STORAGE] = I18n.t("USB storage")
	if not archives.browsing and section == Section.LOCAL: local_library.draw_header()
	if not archives.browsing and section != Section.SETTINGS and not subtitle_picker_mode and not image_picker_mode and not voice_picker_mode: collections.draw_header()
	elif archives.browsing and not image_picker_mode: collections.draw_folder_header(false)
	if _start_page():
		collections.forget_pending_actions()
		_row_records.clear()
		_start_waiting = StartPage.draw(self)
		_update_highlights()
		return
	if not archives.browsing and section == Section.RECENT and collections.home_tab == 0:
		# Drawn hidden over an empty list, so a file type with nothing in it shows it in place.
		_button(CLEAR_HISTORY, "", _action_position(0.80), Vector2(0.09, 0.065), true, "trash")
		_quiet_face(_buttons.back())
		_buttons.back().node.visible = not rows.is_empty()
		_tips[CLEAR_HISTORY] = _clear_history_tip()
	if not archives.browsing and section == Section.DLNA:
		if not subtitle_picker_mode and not image_picker_mode and not audio_import_mode and not voice_picker_mode and PlatformMethods.supports(platform, "dlna_receiver_enable"):
			CastPanel.draw(self, cast_state, -0.79)
		if _dlna_server.is_empty():
			_button(ADD, "", _title_action(0.69), Vector2(0.09, 0.07), PlatformMethods.supports(platform, "media_dlna_save"), "plus")
			_tips[ADD] = I18n.t("Add server")
		elif _dlna_stack.is_empty() and _dlna_servers.any(func(server): return str(server.id) == _dlna_server and bool(server.get("manual", false))):
			_button(EDIT, "", _action_position(0.69), Vector2(0.09, 0.065), true, "edit")
	if not archives.browsing and section == Section.SMB and _smb_server.is_empty():
		_button(ADD, "", _title_action(0.69), Vector2(0.09, 0.07), platform != null, "plus")
	if not archives.browsing and section == Section.SMB and not _smb_server.is_empty() and _smb_path.is_empty():
		_button(EDIT, "", _action_position(0.69), Vector2(0.09, 0.065), true, "edit")
	file_actions.draw_header()
	web_browser.library.draw_header()
	if subtitle_filter.available():
		_button(SubtitleFilter.OPEN, "", _action_position(0.58 if subtitle_filter.directory_mode or not subtitle_picker_mode else 0.47), Vector2(0.09, 0.065), true, "search", subtitle_filter.enabled)
		_tips[SubtitleFilter.OPEN] = I18n.t(subtitle_filter.title())
	if browser_content() and not subtitle_picker_mode: draw_view_modes(_action_position(0.80).y)
	directory_music.draw_entry()
	_align_folder_tools()
	if not archives.browsing and preload("res://scripts/online_panorama_panel.gd").AVAILABLE and media_filter==2 and section!=Section.SETTINGS and not audio_import_mode and not image_picker_mode:
		_round(ONLINE_PANORAMAS,"globe",Vector2(0.80,0.58),0.08,true,false,I18n.t("Online panoramas"))
	_draw_header_rule()
	_cloud_loading_label = null
	if section == Section.CLOUD and not archives.browsing and not cloud_search.active and cloud_accounts.mode.is_empty():
		_cloud_loading_label = _label(I18n.t("Loading…"), Vector3(_loading_place().x, _loading_place().y, 0.004), 17)
		_cloud_loading_label.modulate = ACCENT; _cloud_loading_label.visible = _cloud_loading_in_header()
	subtitle_filter.draw()
	_draw_rows()
	web_browser.library.draw_footer()
	var background_settings: Dictionary = settings_provider.call() if settings_provider.is_valid() else {}
	if section == Section.SETTINGS and tab == BACKGROUND_TAB and CinemaFeature.normalize_background(str(background_settings.get("background", "belfast"))) != "cinema":
		var hint_text := ""
		if background_settings.get("background", "belfast") == "night": hint_text += "\nESO/S. Brunier · CC BY 4.0"
		var hint := _label(hint_text, Vector3(-0.38, -0.10, 0.004), 16)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.width = 1.16 / hint.pixel_size
		hint.modulate = MUTED
	# Not under the choice of ears, where Restart and Exit would be taken for the test's own.
	# Nor under the danmaku service's form, whose own buttons stand there.
	if section == Section.SETTINGS and settings_page != SoundEarsPage.PAGE and not danmaku_form.shown() and not name_page.shown():
		var place := _session_action(0)
		_button(RESTART_APP, I18n.t("Restart app"), place.get_center(), place.size, true, "refresh")
		_style_action(_buttons.back(), app_actions.titles("restart_app"))
		if network_settings.pending():
			_buttons.back()["idle_title"] = I18n.t("Restart to apply")
			_buttons.back()["attention"] = true
		app_actions.bind_button(RESTART_APP, "restart_app")
		place = _session_action(1)
		_button(QUIT_APP, I18n.t("Close app"), place.get_center(), place.size, true, "close")
		_style_action(_buttons.back(), app_actions.titles("quit_app"))
		app_actions.bind_button(QUIT_APP, "quit_app")
		_text_button(app_actions.LEGACY_CANCEL, I18n.t("Cancel"), Vector2(-0.29, -0.515), Vector2(0.20, 0.07))
		app_actions.refresh_visuals()
	if not archives.browsing and _local_grant_needed():
		_button(GRANT, I18n.t("Choose a folder" if _local_access_mode() == "directory" else "Grant"), Vector2(0.19, -0.34), Vector2(0.3, 0.07), not _local_grant_pending, "", true)
	elif not archives.browsing and _local_mount_recovery():
		_button(STORAGE_ROOT, I18n.t("Local files"), Vector2(0.19, -0.34), Vector2(0.3, 0.07), true, "", true)
	elif not archives.browsing and _local_eject_retry():
		if _can_takeover_usb():
			_button(TAKEOVER_USB, I18n.t("Open directly"), Vector2(0.19, -0.34), Vector2(0.3, 0.07), true, "", true)
			_button(RETRY_USB, I18n.t("Retry"), Vector2(0.52, -0.34), Vector2(0.3, 0.07), true)
		else:
			_button(RETRY_USB, I18n.t("Retry"), Vector2(0.19, -0.34), Vector2(0.3, 0.07), true, "", true)
	if directory_music.selecting:
		directory_music.draw_selection_footer()
	elif collections.has_selection():
		collections.draw_footer()
	elif file_actions.has_selection():
		file_actions.draw_footer()
	elif audio_import_mode:
		_draw_audio_import_actions()
	elif section == Section.LOCAL and local_library.page():
		local_library.draw_footer()
	elif section not in [Section.SETTINGS, Section.WEB] and not (section == Section.TOOLBOX and translation_settings.opened) and not cloud_managing and not subtitle_picker_mode and not image_picker_mode and not voice_picker_mode:
		var filters := [0, FOLDER_FILTER, 1, 2, BOOK_FILTER] if _favorite_folder_filter() else [0, 1, 2, BOOK_FILTER]
		# Folders list their songs; the favourites keep songs too.
		if directory_music.directory() or _favorite_folder_filter(): filters.insert(filters.find(BOOK_FILTER), MUSIC_FILTER)
		if not directory_music.directory() and not preload("res://scripts/book_files.gd").offered(): filters.erase(BOOK_FILTER)
		if _model_filter_available(): filters.append(MODEL_FILTER)
		# File types are icons with tooltips (a row of captions ran long in every language); All keeps its word.
		for position in filters.size():
			var i: int = filters[position]
			var x := _filter_right() - 0.039 - (filters.size() - 1 - position) * FILTER_PITCH
			if i == 0:
				_button(FILTER_BASE, I18n.t("All"), Vector2(x + (FILTER_PITCH - FILTER_ALL_WIDTH) * 0.5, _foot_y()), Vector2(FILTER_ALL_WIDTH - 0.012, 0.065))
				set_label_size(_buttons.back().node.get_child(0), 17)
			else:
				_button(FILTER_BASE + i, "", Vector2(x, _foot_y()), Vector2(FILTER_PITCH - 0.012, 0.065), true, str(FILTER_SPECS[i][0]))
				_tips[FILTER_BASE + i] = I18n.t(str(FILTER_SPECS[i][1]))
			_paint_filter(_buttons.back(), media_filter == i)
		_group_filters(_buttons.slice(-filters.size()))
	var cloud_paging := not archives.browsing and section == Section.CLOUD and not _cloud_stack.is_empty()
	_draw_pager()
	var line := _label(_fit_title(_footer_status(), "", 0.46 if audio_import_mode else 0.67, 17), Vector3(_footer_left(), -0.66 if cloud_paging and file_actions.has_selection() else -0.58 if cloud_paging or file_actions.folder() else -0.52, 0.004), 17)
	var has_cloud_error := not archives.browsing and section == Section.CLOUD and not cloud_error.detail.is_empty()
	if has_cloud_error and not cloud_error.shows_notice():
		_button(CloudBrowseError.OPEN, "", Vector2(0.30, line.position.y), Vector2(0.07, 0.065), true, "info")
		_tips[CloudBrowseError.OPEN] = I18n.t("Error details")
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	line.modulate = UiTheme.color("danger") if has_cloud_error else MUTED
	if file_actions.copier.phase == "copy":
		_button(FileActions.Copy.OPEN, I18n.t("Copying file"), Vector2(0.58, -0.59), Vector2(0.44, 0.06))
	elif file_actions.background():
		_button(FileActions.CHECK_STATUS, I18n.t(file_actions.pending_text()), Vector2(0.66, -0.59), Vector2(0.30, 0.06),
			file_actions.pending == 0 or file_actions.batch_running, "trash" if file_actions.batch_running else "refresh")
	directory_music.draw_notice()
	path_menu.draw_popup()
	_drawn_chrome = _page_chrome()

## Pack the visible folder actions against the view buttons, without gaps for absent actions.
func _align_folder_tools() -> void:
	if not browser_content() or (section == Section.RECENT and not archives.browsing): return
	var tools: Array[Dictionary] = []
	for target in _folder_tool_order():
		for button in _buttons:
			if button.target == target and is_equal_approx(button.rect.get_center().y, _tools_y()): tools.append(button)
	_pack_tools(tools, 0.02)

func _folder_tool_order() -> Array:
	return [local_library.SERVER_MODE, DirectoryMusic.MULTI, Collections.FAVORITE_FOLDER, FileActions.Move.DELETED, FileActions.SORT, FileActions.EDIT_MODE, EJECT_STORAGE, USB_STORAGE, ALL_FILES, local_library.SETTINGS_BUTTON, CloudSearch.OPEN, SubtitleFilter.OPEN, EDIT, REFRESH, CloudAccountActions.HIDDEN_MODE, VIEW_LIST, VIEW_GRID]

func _pack_tools(tools: Array[Dictionary], gap: float) -> void:
	var right := _tools_right()
	for i in range(tools.size() - 1, -1, -1):
		var width: float = tools[i].rect.size.x
		var x := right - width * 0.5
		tools[i].node.position.x = x
		tools[i].rect.position.x = x - width * 0.5
		right -= width + gap

func _header_provider_icon() -> String:
	if archives.browsing: return ""
	if section == Section.CLOUD and not _cloud_stack.is_empty(): return Icons.provider(cloud_pagination.provider())
	if section == Section.MEDIA_SERVER and not server_browser.server.is_empty(): return Icons.provider(str(server_browser.server.get("provider", "")), "media_library")
	return ""

## Path pills (last four segments); every segment but the current one jumps there.
func _draw_crumbs(crumbs: Array, x: float) -> void:
	var base: int = archives.CRUMB if archives.browsing else CRUMB_BASE
	# Leave room for account actions; the up button still exposes every parent.
	var first := maxi(0, crumbs.size() - (2 if section in [Section.CLOUD, Section.LOCAL] or file_actions.sortable() else 4))
	var count := crumbs.size() - first
	var spare := 0.115 if not archives.browsing and _sibling_index() >= 0 else 0.0
	var max_text := minf(0.24 - spare / count, (0.83 - x - spare - 0.035 * (count - 1)) / count - 0.05)
	if not archives.browsing and local_library.listing():
		# The library path has its own row, shared with the progress text on the right.
		max_text = (0.30 - x - spare - 0.035 * (count - 1)) / count - 0.05
	for i in range(first, crumbs.size()):
		var text := _fit_title(str(crumbs[i]), "", max_text, 19)
		var width := text_width(text, 19) + 0.05
		var current := i == crumbs.size() - 1
		var target := PathMenu.INLINE + crumbs.size() - 1 - i if not archives.browsing and i >= 10 else base + i
		_button(target, text, Vector2(x + width * 0.5, _header_y()), Vector2(width, 0.065), not current)
		var label: Label3D = _buttons.back().node.get_child(0)
		set_label_size(label, 19)
		label.modulate = ACCENT if current else MUTED
		_style_action(_buttons.back())
		if current:
			_buttons.back().base_color = Color(TILE, 0.0)
			var sibling := _sibling_index() if spare > 0.0 else -1
			if sibling >= 0:
				_glyph(SIBLING_PREVIOUS, "previous", Vector2(x + width + 0.03, _header_y()), 0.05, sibling > 0, _sibling_tip(sibling - 1, "Previous folder"))
				_glyph(SIBLING_NEXT, "next", Vector2(x + width + 0.085, _header_y()), 0.05, sibling < _siblings.size() - 1, _sibling_tip(sibling + 1, "Next folder"))
				width += 0.115
			if section == Section.LOCAL and not archives.browsing and not compact:
				_thumbnail_indicator = _icon("image", Vector3(minf(x + width + 0.012, 0.48), _header_y(), 0.004), 0.035, MUTED)
				_thumbnail_indicator.visible = _thumbnail_reading
		x += width + 0.035
		if not current:
			_label("›", Vector3(x - 0.0175, _header_y(), 0.004), 19).modulate = MUTED

func _set_thumbnail_reading(reading: bool) -> void:
	if _thumbnail_reading == reading: return
	_thumbnail_reading = reading
	if is_instance_valid(_thumbnail_indicator): _thumbnail_indicator.visible = reading

func _header_title() -> String:
	if archives.browsing: return " / ".join(archives.crumbs())
	if film_picker_mode: return I18n.t("Choose films")
	if scene_picker_mode: return I18n.t("3D model" if _picking_prop else "Choose scene file")
	if voice_picker_mode: return I18n.t("Choose audio or video")
	if image_picker_mode: return I18n.t("Choose panorama images" if background_picker_mode else "Choose image")
	if audio_import_mode: return I18n.t("Import audio")
	match section:
		Section.CLOUD:
			return " / ".join(_cloud_stack.map(func(c): return str(c.title)))
		Section.MEDIA_SERVER:
			return str(server_browser.server.get("name", I18n.t("Media servers")))
		Section.LOCAL:
			return " / ".join(_local_stack.map(func(c): return str(c.title)))
		Section.SMB:
			if _smb_server.is_empty():
				return ""
			var names: Array = _smb_servers.filter(func(s): return str(s.id) == _smb_server).map(func(s): return str(s.name))
			return (str(names[0]) if names.size() > 0 else "SMB") + ("" if _smb_path.is_empty() else " / " + _smb_path)
		Section.DLNA:
			if _dlna_server.is_empty():
				return ""
			var names: Array = _dlna_servers.filter(func(s): return str(s.id) == _dlna_server).map(func(s): return str(s.name))
			var path := " / ".join(_dlna_stack.map(func(c): return str(c.title)))
			return (str(names[0]) if names.size() > 0 else "DLNA") + ("" if path.is_empty() else " / " + path)
	return ""

func _subtitle_home() -> bool:
	return section == Section.TOOLBOX and translation_settings.opened and translation_settings.page == "home" and not archives.browsing

## The page of speech languages and their downloads, under Settings or the subtitle tool.
func speech_page() -> bool:
	if archives.browsing: return false
	return settings_page == "speech" if section == Section.SETTINGS else section == Section.TOOLBOX and translation_settings.opened and translation_settings.page == "source"

func _draw_speech() -> void:
	choices.begin("speech")
	var state: Dictionary = settings_provider.call().get("subtitle_defaults", {}) if settings_provider.is_valid() else {}
	var picker := preload("res://scripts/modern_ui/speech_picker.gd")
	var speech: Dictionary = state.get("listening_speech", {})
	picker.draw(self, _row_x() - _row_width() * 0.5, _row_x() + _row_width() * 0.5, 0.36, speech)
	if section == Section.TOOLBOX and not translation_settings.notice.is_empty():
		# What testing the viewer's computer has just said.
		_label(_fit_title(translation_settings.notice, "", _row_width(), TEXT_BODY), Vector3(_row_x(), 0.36 - picker.height(speech, _row_width(), choices.page) - 0.05, 0.006), TEXT_BODY).modulate = ACCENT

## The reading voice's downloads, one under the other.
func _draw_voices() -> void:
	choices.begin("voices")
	var known: Dictionary = settings_provider.call().get("voice_manager", {}).get("narration_models", {}) if settings_provider.is_valid() else {}
	var y := 0.36
	for code in known:
		preload("res://scripts/modern_ui/download_card.gd").draw(self, Rect2(_row_x() - _row_width() * 0.5, y - 0.1, _row_width(), 0.1), known[code], NarrationModels.KEY)
		y -= 0.115

func _draw_rows() -> void:
	if section == Section.SETTINGS and settings_page == "voices" and not archives.browsing: _draw_voices(); return
	if ears_page.shown(): ears_page.draw(); return
	if danmaku_form.shown(): danmaku_form.draw(); return
	if name_page.shown(): name_page.draw(); return
	if local_library.listing(): server_browser.prune_home_waits()
	if speech_page(): _draw_speech(); return
	if _subtitle_home(): translation_settings.home.draw(); return
	if section == Section.TOOLBOX and not archives.browsing and (translation_settings.form.draw() or translation_settings.computer.draw()): return
	if cloud_error.opened: cloud_error.draw_rows(); return
	if cloud_error.shows_notice(): cloud_error.draw_notice(); return
	if compact:
		_draw_compact_rows()
		return
	choices.begin(str([section, tab]))
	collections.forget_pending_actions()
	_list = Node3D.new()
	add_child(_list)
	_decorations.append(_list)
	_list.add_child(_plane_probe())
	_bar_thumb = null
	_row_records.clear()
	var first := _first_line() * _cols()
	for i in range(first, mini(rows.size(), first + _drawn_slots())):
		if _recycled(): _draw_recorded_row(i)
		else: _draw_row(i)
	if _max_scroll() > 0:
		_draw_scrollbar()
		if section == Section.SETTINGS or (section == Section.TOOLBOX and translation_settings.opened):
			# Follow the last visible row, reserving clearance for the entire bob cycle.
			# Decorative only: no registered button or ray blocker can steal its input.
			_settings_scroll_hint = _icon("scroll_more", Vector3(_row_x(), -0.451, 0.006), 0.038, ACCENT)
			# Same path as gesture_demo: animation must not repaint the menu's XR layers.
			_settings_scroll_hint.set_meta("menu_eye_buffer", true)
			_settings_scroll_hint.mesh.size = Vector2(0.088, 0.038)
			for side in [-1, 1]:
				var rail := _quad(Vector2(0.065, 0.0015), Vector3(side * 0.085, 0, 0), Color(ACCENT, 0.25), 12)
				_settings_scroll_hint.add_child(rail)
	else:
		# In the list, so a file-type switch that empties it redraws only the list.
		_draw_list_note()
	_place_list()
	choices.finish()

## One row (or tile) of the list: [k] is its target slot, [place] its position from the list origin.
func _draw_row(i: int) -> void:
	var row: Dictionary = rows[i]
	if directory_music.selecting and row.get("folder", false):
		row = row.duplicate(); row.enabled = false
	var k := _row_slot(i)
	var place := i - _list_origin() * _cols()
	var row_top: float = (0.17 if subtitle_filter.directory_mode else 0.22) if subtitle_filter.active() else 0.045 if (cloud_search.active and not archives.browsing) else (server_browser.list_top() if (section == Section.MEDIA_SERVER and not archives.browsing) and not account_panel.active() else LIST_TOP)
	if _grid():
		if section == Section.WEB:
			web_browser.library.tile(ROW_BASE + k, row, Vector2(_grid_left() + (place % _grid_columns()) * GRID_PITCH.x, GRID_TOP - web_browser.library.PREVIEW_SIZE.y * 0.5 - (place / _grid_columns()) * _pitch()))
		elif (section == Section.MEDIA_SERVER and not archives.browsing):
			var cols := _cols()
			var size: Vector2 = server_browser.tile_size() if server_browser.media_content() else TILE_SIZE
			var step: float = size.x + 0.025 if server_browser.media_content() else GRID_PITCH.x
			var left: float = _media_span().x + size.x / 2 if server_browser.media_content() else _grid_left()
			server_browser.tile(ROW_BASE + k, row, Vector2(left + (place % cols) * step, server_browser.list_top() - size.y / 2 - (place / cols) * _pitch()))
		else:
			var center := Vector2(_grid_left() + (place % _grid_columns()) * GRID_PITCH.x, (0.22 if subtitle_filter.active() else 0.095 if (cloud_search.active and not archives.browsing) else _file_grid_top()) - TILE_SIZE.y * 0.5 - (place / _grid_columns()) * GRID_PITCH.y)
			_tile(ROW_BASE + k, row, center)
			if row.has("hidden_action"):
				if row.get("hidden_item", false): _icon("hidden_item", Vector3(0.097, 0.093, 0.008), 0.059, ACCENT, _buttons.back().node)
				return
			if background_picker_mode or film_picker_mode: _decorate_audio_selection(row)
			if not archives.browsing: collections.decorate_row(k, row, center, true, _list)
	else:
		if (section == Section.MEDIA_SERVER and not archives.browsing) and server_browser.media_content():
			server_browser.media_row(ROW_BASE + k, row, Vector2(_media_span().x + _media_span().y * 0.5 if _modern_finish() else 0.17, row_top - place * _pitch())); return
		if browser_content():
			var center := Vector2(_row_x(), row_top - place * _pitch())
			_media_row_button(ROW_BASE + k, row, center)
			_decorate_audio_selection(row)
			if not archives.browsing: collections.decorate_row(k, row, center, false, _list)
			return
		if row.has("task_actions"):
			_subtitle_task_entry(row, Vector2(_row_x(), row_top - k * _pitch()), ROW_BASE + k)
			return
		if _settings_list():
			_settings_row(i, Vector2(_row_x(), row_top - k * _pitch()), ROW_BASE + k)
			return
		var editing: bool = (row.get("web_video", "") == "edit" and system_text_input.active("web_video")) or row.get("proxy_editing", false)
		_row_button(ROW_BASE + k, str(row.title), "" if row.get("about_info", false) or row.has("login_provider") else str(row.get("detail", "")), str(row.get("icon", "video")),
			Vector2(_row_x(), row_top - k * _pitch()), bool(row.get("selected", false) or row.get("experience_guide", false)), section == Section.WEB or row.has("proxy_field") or row.has("cover_status"), editing)
		if row.has("login_provider"): cloud_accounts.draw_login(row, _buttons.back(), false)
		if row.has("hidden_action") and row.get("icon") == "folder":
			var folder_icon: MeshInstance3D = _buttons.back().node.get_child(1)
			folder_icon.material_override.albedo_color = FOLDER
			_icon("next", Vector3(0.565, 0, 0.005), 0.032, MUTED, _buttons.back().node)
		if row.get("hidden_item", false):
			_icon("hidden_item", Vector3(0.49, 0, 0.007), 0.056, ACCENT, _buttons.back().node)
		local_library.decorate_row(row, _buttons.back())
		if row.has("tip"): _tips[ROW_BASE + k] = I18n.t(str(row.tip))
		if not bool(row.get("enabled", true)):
			_buttons.back().enabled = false
			_buttons.back().foreground = MUTED
			_buttons.back().node.get_child(0).modulate = MUTED
		_decorate_audio_selection(row)
		if bool(row.get("about_info", false)):
			_buttons.back().enabled = false
			var node: MeshInstance3D = _buttons.back().node
			var title: Label3D = node.get_child(0)
			title.position.y = 0.023
			title.text = _fit_title(str(row.title), "", 1.08, 21)
			set_label_size(title, 21)
			# Informational rows use two lines, leaving long contacts and credits readable.
			var detail := _label(_fit_title(str(row.detail), "", 1.08, 17), Vector3(-0.48, -0.024, 0.004), 17, node)
			detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			detail.modulate = MUTED
			if account_panel.view == "license":
				_buttons.back().base_color = Color(0, 0, 0, 0)
				node.material_override.set_shader_parameter("surface_color", Color(0, 0, 0, 0))
				node.get_child(1).visible = false
				title.position.x = -0.58; detail.position.x = -0.58
				set_label_size(title, 19); set_label_size(detail, 19); detail.modulate = UiTheme.color("label")
				title.text = str(row.title); detail.text = str(row.detail)

func _decorate_audio_selection(row: Dictionary) -> void:
	var ticking := background_picker_mode or film_picker_mode
	if not (audio_import_mode or ticking) or not row.has("uri"): return
	if film_picker_mode and not file_actions.subtitle_film(row): return
	var file := {} if ticking else directory_music.import_file(row)
	if not ticking and file.is_empty(): return
	var selected := audio_selection.has(str(row.uri))
	var button: Dictionary = _buttons.back()
	if selected:
		button.base_color = SELECTED
		button.node.material_override.set_shader_parameter("surface_color", SELECTED)
	var marker:=Vector3(.53,0,.006)
	if background_picker_mode and _grid(): marker=Vector3(button.node.mesh.size.x/2-.03,button.node.mesh.size.y/2-.03,.015)
	var tick := _icon("check" if selected else "circle", marker, 0.035, ACCENT if selected else MUTED, button.node)
	# Over the cover from every side: the two are too close for their distances to decide it.
	tick.material_override.render_priority = 14
	if ticking: return
	var target := AUDIO_PREVIEW_BASE + int(button.target) - ROW_BASE
	_audio_preview_rows[target] = file
	var playing := str(_audio_preview_state.get("audio_preview_uri", "")) == str(row.uri)
	_round(target, "stop" if playing else "play", Vector2.ZERO, 0.073, bool(_audio_preview_state.get("audio_preview_available", false)), playing, I18n.t("Stop audio preview" if playing else "Preview audio (30 s)"))
	var preview: MeshInstance3D = _buttons.back().node
	preview.reparent(button.node, false); preview.position = Vector3(0.405, 0, 0.012)
	preview.material_override.render_priority = 13
	for child in preview.get_children():
		if child is MeshInstance3D: child.material_override.render_priority = 14
		elif child is Label3D: child.render_priority = 14
	var title: Label3D = button.node.get_child(0)
	title.text = _fit_title(title.text, "", 0.76, title.font_size / TEXT_RASTER_SCALE)
	if playing: audio_preview_seek.draw(button.node, _audio_preview_state)

func _audio_preview_scope_key() -> String:
	return str([section, _folder_key(), _cloud_location, _cloud_path(), _cloud_page, cloud_accounts.mode, account_panel.view])

func _stop_audio_preview() -> void:
	if _audio_preview_scope.is_empty(): return
	_audio_preview_scope = ""; audio_preview_stopped.emit()
	audio_preview_seek.cancel(str(audio_preview_seek.capture.get("hand", "")))

## A page whose first row is a caption starts where the others do: the space above a caption separates
## it from the group before, and here there is none.
func _list_lead() -> float: return 0.034 if _settings_list() and not rows.is_empty() and rows[0].get("section", false) else 0.0

## Rows that set or open something, rather than list files: every one is drawn by _settings_row.
func _settings_list() -> bool:
	if archives.browsing or account_panel.active() or compact: return false
	return section == Section.SETTINGS or (section == Section.TOOLBOX and translation_settings.opened)

func _row_width() -> float: return 1.24
## Cards lift off the panel: whiter in light schemes, a shade lighter in dark ones.
func _card_color() -> Color: return Color(PANEL.lerp(Color.WHITE, 0.72), 1.0) if UiTheme.light() else UiTheme.color("disabled")
## Height of a settings row; the rest of the pitch is the line between it and the next.
func _settings_row_height() -> float: return 0.098
const ROW_PAD := 0.035
const HINT_SIZE := TEXT_AUX

## One settings row. The title is always on the left; what the row does always shows at its right end:
## a control, a value to read, an arrow to a page, or the icon of the one thing it does.
func _settings_row(i: int, centre: Vector2, target: int) -> void:
	var row: Dictionary = rows[i]
	var width := _row_width()
	var left := -width * 0.5 + ROW_PAD
	var right := width * 0.5 - ROW_PAD
	if row.get("section", false):
		var caption := _label(_fit_title(str(row.title), "", width - ROW_PAD * 2.0, TEXT_BODY), Vector3(centre.x + left, centre.y - 0.020, 0.004), TEXT_BODY, _list)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		caption.font = ui_bold_font(); caption.modulate = MUTED
		caption.set_meta("settings_section", true)
		return
	_button(target, str(row.title), centre, Vector2(width, _settings_row_height()), true, "", false, _list)
	var button: Dictionary = _buttons.back()
	var node: MeshInstance3D = button.node
	var title: Label3D = node.get_child(0)
	_style_face(node, Finish.FIELD)
	# One quiet surface for every row of a card; what can be pressed answers the ray, and its right end
	# says what pressing does.
	button.base_color = _card_color()
	node.material_override.set_shader_parameter("surface_color", button.base_color)
	_shape_settings_row(button, i)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.position = Vector3(left, 0, 0.004)
	button["settings_row"] = i
	var enabled := bool(row.get("enabled", true))
	var control: bool = row.has("choices") or row.get("slider", false)
	var edge := right
	var second := ""
	var explained := ""
	if control:
		var first := _buttons.size()
		edge = choices.setting(node, row, right)
		if not ChoiceFields.toggle_options(row).is_empty():
			choices.toggle_row(button, row, right)
			button["list_row"] = target
			explained = choices.toggle_tip(row)
			if not explained.is_empty(): _tips[button.target] = explained
		else:
			button.enabled = false
			if not str(row.get("hint", "")).is_empty() and not row.get("switch", false): second = I18n.t(row.hint)
			# Pointing at the title explains the setting; the row itself stays inert.
			explained = I18n.t(str(row.get("info", row.get("tooltip", ""))))
			if not explained.is_empty(): button.hover_disabled = true; _tips[target] = explained
		for index in range(first, _buttons.size()):
			_buttons[index]["list_row"] = target
			if not enabled:
				_buttons[index].enabled = false
				_buttons[index].foreground = MUTED
				_buttons[index].node.get_child(0).modulate = MUTED
	elif row.has("button_label"):
		choices.link_row(button, row); button["list_row"] = target
		edge = _row_ending(button, {"title": row.title, "icon": "next"}, right, false)
	else:
		# The value stands on the title's line; one too long for it goes under the title, whole.
		var detail := str(row.get("detail", ""))
		var icon_room := 0.0 if _reading_row(row) or str(row.get("icon", "")).is_empty() else 0.052
		if row.has("proxy_field") or (text_width(str(row.title), TEXT_BODY) + text_width(detail, TEXT_AUX)) * CAPTION_GROW > right - left - icon_room - 0.04:
			second = detail
		edge = _row_ending(button, row, right, second.is_empty())
		if row.has("tip"): _tips[target] = I18n.t(str(row.tip))
		if row.has("under"): second = I18n.t(str(row.under))
		if not enabled: button.enabled = false
	var room := edge - 0.03 - left
	var mark := control and not explained.is_empty() and (row.has("info") or not ChoiceFields.toggle_options(row).is_empty())
	title.text = _fit_title(str(row.title), "", room - (0.045 if mark else 0.0), TEXT_BODY)
	if not second.is_empty() or row.get("proxy_editing", false):
		title.position.y = 0.019
		var words := _label(_fit_title(second, "", room, HINT_SIZE), Vector3(left, -0.022, 0.004), HINT_SIZE, node)
		words.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; words.modulate = MUTED
		if words.text != second and not control: _tips[target] = second; button.hover_disabled = true
		if row.get("proxy_editing", false): system_text_input.mirror.draw(self, button, words, str(row.get("detail", "")), room, HINT_SIZE, system_text_input.editor)
	if mark: _icon("info", Vector3(left + text_width(title.text, TEXT_BODY) * CAPTION_GROW + 0.022, title.position.y, 0.004), 0.026, MUTED, node)
	if not enabled and not control: title.modulate = MUTED; button.foreground = MUTED
	if row.get("restart_notice", false) or row.get("key", "") == _marked_setting():
		title.modulate = UiTheme.color("warning") if row.has("restart_notice") else ACCENT
		title.font = ui_bold_font(); button.foreground = title.modulate
	if row.has("task_progress"): _progress_on(node, float(row.task_progress), Vector2(0, -0.038), 1.1)

## A settings row whose control does the work is not a disabled button: it keeps the card's surface.
func _surface_color(button: Dictionary, color: Color) -> Color:
	return button.base_color if button.has("settings_row") and not button.enabled else color

## The setting a page was opened for, from where it is needed.
func _marked_setting() -> String:
	return "file_editing" if not file_actions.settings_return.is_empty() else "-"

## The end of a row without a control: its value, then the arrow or icon that says what pressing it
## does. Returns the left edge of what was drawn.
func _row_ending(button: Dictionary, row: Dictionary, right: float, valued: bool) -> float:
	var node: MeshInstance3D = button.node
	var reading := _reading_row(row)
	var armed := bool(row.get("selected", false))
	var icon := "" if reading else str(row.get("icon", ""))
	var ink: Color = UiTheme.color("danger") if icon == "trash" or (armed and _confirm != "") else ACCENT if armed else MUTED
	var edge := right
	if not icon.is_empty():
		_icon(icon, Vector3(right - (0.010 if icon == "next" else 0.016), 0, 0.004), 0.034, ink, node)
		button["fixed_ink"] = true
		edge = right - 0.052
	if armed:
		button.base_color = SELECTED; button.foreground = ink
		node.material_override.set_shader_parameter("surface_color", SELECTED)
		node.get_child(0).modulate = ink
	if reading: button.enabled = false
	var detail := str(row.get("detail", ""))
	if detail.is_empty() or not valued: return edge
	var value := _label(detail, Vector3(edge, 0, 0.004), TEXT_AUX, node)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; value.modulate = MUTED
	return edge - text_width(detail, TEXT_AUX) * CAPTION_GROW

## Rows that only say something: nothing happens on them.
func _reading_row(row: Dictionary) -> bool: return row.get("about_info", false) or row.get("diagnostic_line", false)

## Layouts may shape the surface of a settings row by its place in its group.
func _shape_settings_row(_button: Dictionary, _index: int) -> void: pass

## A queued subtitle task: name, state and progress, with its actions as icon buttons on the right.
func _subtitle_task_entry(row: Dictionary, centre: Vector2, target: int) -> void:
	_row_button(target, str(row.title), "", "", centre, false)
	var button: Dictionary = _buttons.back()
	button.enabled = false
	var node: MeshInstance3D = button.node
	if node.get_child_count() > 1: node.get_child(1).visible = false
	var title: Label3D = node.get_child(0)
	title.position = Vector3(-0.55, 0.014, 0.004)
	set_label_size(title, 18); title.text = _fit_title(str(row.title), "", 0.62, 18)
	var hint := _label(_fit_title(str(row.get("hint", "")), "", 0.66, TEXT_AUX), Vector3(-0.55, -0.016, 0.004), TEXT_AUX, node)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; hint.modulate = MUTED
	if not str(row.get("info", "")).is_empty():
		button.hover_disabled = true; _tips[target] = I18n.t(row.info)
	_progress_on(node, float(row.get("task_progress", -1.0)), Vector2(-0.18, -0.036), 0.74)
	var actions: Array = row.get("task_actions", [])
	for index in actions.size():
		var action: Dictionary = actions[index]
		var id := SUBTITLE_TASK_BASE + (target - ROW_BASE) * 4 + index
		_subtitle_task_buttons[id] = {"operation": str(action.operation), "id": str(row.task_id)}
		_round(id, str(action.icon), Vector2.ZERO, 0.056, true, false, I18n.t(str(action.get("tip", ""))))
		var icon: MeshInstance3D = _buttons.back().node
		icon.reparent(node, false); icon.position = Vector3(0.53 - (actions.size() - 1 - index) * 0.07, 0, 0.012)
		icon.material_override.render_priority = 13
		for child in icon.get_children():
			if child is MeshInstance3D: child.material_override.render_priority = 14
			elif child is Label3D: child.render_priority = 14

## Alpha model size: larger inputs cut out finer and cost RVM more time. The trade-off is a tooltip (info
## mark and each option), no line of text; a size not compiled yet says so on its own option instead.
const ALPHA_SIZE_HINT := "Larger sizes are slower; smaller sizes cut out less precisely"
static func _alpha_size_row(settings: Dictionary) -> Dictionary:
	var options: Array = []
	for value in ["256x256", "320x320", "384x384", "512x512"]:
		var label: String = value.get_slice("x", 0)
		# Marked so a changed size can be put back.
		if value == str(settings.get("alpha_profile_default", "320x320")): label += " " + I18n.t("Default")
		var option := {"value": value, "label": label, "hint": ALPHA_SIZE_HINT}
		if value in settings.get("alpha_warming", []): option.hint = "Preparing the model"
		elif value in settings.get("alpha_cold", []): option.hint = "First use prepares the model, about 1 minute"
		options.append(option)
	var row := {"title": I18n.t("Alpha model size"), "key": "alpha_profile", "value": str(settings.get("alpha_profile", settings.get("alpha_profile_default", "320x320"))),
		"choices": options, "compact": true}
	row.info = ALPHA_SIZE_HINT
	return row

## Compile progress of the Alpha model sizes arrives with video state changes, several times a
## second: redraw the video settings only when the sizes' states change.
var _alpha_sizes_shown := ""
func refresh_alpha_sizes() -> void:
	if not visible or section != Section.SETTINGS or tab != VIDEO_TAB or not settings_provider.is_valid() \
		or settings_page != "alpha" \
		or not choices.opened.is_empty() or not choices.capture.is_empty():
		return
	var settings: Dictionary = settings_provider.call()
	var shown := str([settings.get("alpha_profile"), settings.get("alpha_warming", []), settings.get("alpha_cold", [])])
	if shown != _alpha_sizes_shown:
		_alpha_sizes_shown = shown
		refresh()

func _choice_row(title: String, key: String, value: Variant, options: Array, compact: bool = false, hint: String = "") -> Dictionary:
	return {"title": I18n.t(title), "key": key, "value": value, "choices": options, "compact": compact, "hint": hint}

func _page_link(page: String, detail: String = "") -> Dictionary:
	return {"title": I18n.t(SETTING_PAGES[page][1]), "detail": detail, "icon": "next", "settings_page": page}

## Names the rows below it. It is not a control: no surface, no hover, nothing to press.
static func _section_row(title: String) -> Dictionary:
	return {"title": I18n.t(title), "section": true, "enabled": false}

## Opens a page of the settings, on [key]'s row when given. Back returns to where this was called.
func open_settings_page(page: String, key: String = "") -> void:
	choices.reset(); _drag.clear(); _fling = 0.0; _confirm = ""; status = ""
	_settings_from = {"tab": tab, "page": settings_page, "scroll": scroll}
	tab = SETTING_PAGES[page][0]; settings_page = page; scroll = 0.0
	if page == "report": setting_changed.emit("diagnostic_log", "recent")
	if page == DanmakuForm.PAGE: danmaku_form.open()
	if page == CaptureNamePage.PAGE: name_page.open()
	refresh()
	if key.is_empty(): return
	var index := rows.find_custom(func(row): return row.get("key") == key)
	if index >= 0: _set_scroll(maxi(0, index - 1))

func close_settings_page() -> bool:
	if settings_page.is_empty(): return false
	if ears_page.back() or name_page.back(): return true
	var from := _settings_from
	_leave_settings_page()
	choices.reset(); _drag.clear(); _fling = 0.0
	tab = int(from.get("tab", tab)); settings_page = str(from.get("page", ""))
	_rebuild_rows() # The scroll fits the page it belongs to.
	scroll = clampf(float(from.get("scroll", 0.0)), 0.0, _max_scroll())
	refresh()
	return true

## Changing one thing, looking at the film and changing it again is what settings are for: the button
## goes back to where they were left, and pressed inside Settings it goes to the start.
func _keep_settings_place() -> void:
	if not file_actions.settings_return.is_empty() or subtitle_queue_open or voice_manager.opened: return
	_settings_place = {"tab": tab, "page": settings_page, "from": _settings_from.duplicate(), "scroll": scroll}

func _return_to_settings_place(place: Dictionary) -> void:
	tab = int(place.tab); settings_page = str(place.page); _settings_from = place.from.duplicate()
	_rebuild_rows()
	scroll = clampf(float(place.scroll), 0.0, _max_scroll())

func _leave_settings_page() -> void:
	var left := settings_page
	if left == "report": system_text_input.cancel("diagnostic_note")
	if left == DanmakuForm.PAGE: danmaku_form.shut()
	if left == CaptureNamePage.PAGE: name_page.shut()
	settings_page = ""; _settings_from = {}; _confirm = ""
	if left == "speech": setting_changed.emit("listening_model", "dismiss") # Looking at a language ends with its page.
	if left == "voices": setting_changed.emit(NarrationModels.KEY, "dismiss")

func _settings_page_rows(page: String, settings: Dictionary) -> Array:
	match page:
		"input": return _keyboard_settings_rows()
		"files": return _file_browsing_settings_rows(settings)
		"previews": return _thumbnail_prefetch_rows()
		"privacy": return _privacy_rows(settings)
		"storage": return _storage_cache_rows()
		"report": return _diagnostic_rows(settings.get("diagnostic_log", {}))
		"interface": return _display_interface_rows(settings)
		"rendering": return _display_rendering_rows(settings)
		"matching": return _video_matching_rows(settings.get("video_matching", {}))
		"output": return _video_output_rows(settings)
		"depth": return _video_depth_rows(settings)
		"alpha": return _video_alpha_rows(settings)
		"subtitles": return _track_language_rows(settings) + [_section_row("Subtitle style")] + _subtitle_group_rows(settings, "appearance")
		"placement": return [_section_row("VR subtitle position")] + _subtitle_group_rows(settings, "vr") \
			+ [_section_row("3D subtitles")] + _subtitle_group_rows(settings, "stereo")
		"listening": return _subtitle_group_rows(settings, "listening")
		"ears": return [{"title": "", "speech": true, "enabled": false}] if settings.get(SoundEars.KEY) != null else [] # Drawn by ears_page.
		"speech", "voices": return [{"title": "", "speech": true, "enabled": false}] # Drawn by _draw_speech and _draw_voices.
		"names": return [{"title": "", "speech": true, "enabled": false}] if settings.get(CaptureName.KEY) != null else [] # Drawn by name_page.
		"danmaku": return _danmaku_rows(settings)
		"danmaku_service": return [{"title": "", "speech": true, "enabled": false}] # Drawn by danmaku_form.
		"builds": return _build_rows()
		"credits", "licenses": return _license_rows(page)
	return []

## The same choices as the player's danmaku panel, for the next film as well as the one that is open.
func _danmaku_rows(settings: Dictionary) -> Array[Dictionary]:
	if not settings.has("danmaku_enabled"): return []
	var switch: Array = [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]
	var host := str(settings.danmaku_api_host)
	var entries: Array[Dictionary] = [_section_row("Danmaku API")]
	var service := _page_link("danmaku_service", host if not host.is_empty() else I18n.t("Not set"))
	service.title = I18n.t("API address"); service.under = "Supports LogVar danmaku API servers"
	entries.append(service)
	var auto := _choice_row("Auto-load API danmaku", "danmaku_api_auto", bool(settings.danmaku_api_auto), switch.duplicate(true))
	auto.enabled = not host.is_empty(); auto.info = "Finds a film's danmaku by its title and episode when it starts playing"
	entries.append(auto)
	entries.append(_section_row("Display"))
	entries.append(_choice_row("Danmaku", "danmaku_enabled", bool(settings.danmaku_enabled), switch.duplicate(true)))
	entries.append(_choice_row("Style", "danmaku_mode", int(settings.danmaku_mode), [{"value": 0, "label": "360° surround"}, {"value": 1, "label": "Vertical rain"}]))
	entries.append(_choice_row("Danmaku density", "danmaku_density", int(settings.danmaku_density),
		[{"value": 0, "label": "Low"}, {"value": 1, "label": "Medium"}, {"value": 2, "label": "High"}]))
	entries.append(_choice_row("Allow covering the picture", "danmaku_cover_screen", bool(settings.danmaku_cover_screen), switch.duplicate(true)))
	# Where they go beside the picture only matters while they may not cover it.
	if not settings.danmaku_cover_screen and int(settings.danmaku_mode) == 0:
		entries.append(_choice_row("Placement", "danmaku_ring_position", str(settings.danmaku_ring_position), [{"value": "around", "label": "Around the picture"},
			{"value": "both", "label": "Above and below"}, {"value": "above", "label": "Above only"}, {"value": "below", "label": "Below only"}]))
		entries.back().dropdown = true
	elif not settings.danmaku_cover_screen:
		entries.append(_choice_row("Only outside the picture", "danmaku_outside_only", bool(settings.danmaku_outside_only), switch.duplicate(true)))
	entries.append({"title": I18n.t("Transparency"), "key": "danmaku_transparency", "value": float(settings.danmaku_transparency),
		"slider": true, "span": Vector3(0, 90, 5), "unit": "%", "decimals": 0, "reset_value": 0.0})
	return entries

func _privacy_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = [_section_row("Playback records")]
	entries.append(_choice_row("Playback and browsing history", "privacy_mode", settings.get("privacy_mode", "all"),
		[{"value": "all", "label": "Record all"}, {"value": "local", "label": "Local only"}, {"value": "none", "label": "Do not record"}]))
	entries.append(_choice_row("Per-file settings", "file_settings_memory", settings.get("file_settings_memory", "all"),
		[{"value": "all", "label": "Remember all"}, {"value": "local", "label": "Local only"}, {"value": "none", "label": "Do not remember"}]))
	entries.append_array(_record_cleanup_rows())
	var favorite_store: RefCounted = collections.store
	if favorite_store:
		entries.append(_section_row("Favorites"))
		entries.append({"title": I18n.t("Unlock favorites" if favorite_store.locked else ("Change favorites password" if favorite_store.protected else "Set favorites password")), "icon": "next", "privacy_action": "unlock" if favorite_store.locked else ("change_verify" if favorite_store.protected else "enable")})
		if favorite_store.protected:
			entries.append(_choice_row("Auto-lock favorites", "favorites_lock_level", settings.get("favorites_lock_level", "relaxed"),
				[{"value": "relaxed", "label": "Relaxed · 15 min"}, {"value": "balanced", "label": "Standard · 2 min"}, {"value": "strict", "label": "Strict · immediately"}, {"value": "manual", "label": "Manual · until exit"}]))
			if favorite_store.locked: entries.append({"title": I18n.t("Reset locked favorites"), "icon": "trash", "privacy_action": "reset"})
			else:
				entries.append({"title": I18n.t("Lock favorites"), "icon": "lock", "privacy_action": "lock"})
				entries.append({"title": I18n.t("Remove favorites password"), "icon": "next", "privacy_action": "disable"})
	entries.append(_section_row("Password"))
	entries.append(_choice_row("Show passwords while typing by default", "show_typed_passwords", bool(settings.get("show_typed_passwords", false)),
		[{"value": true, "label": "On"}, {"value": false, "label": "Off"}]))
	var airplay_password_hint := "Require the four-digit code shown in the headset for each AirPlay connection. Changing this setting disconnects the current AirPlay session."
	entries.append(_choice_row("Require AirPlay password", "airplay_require_password", bool(settings.get("airplay_require_password", false)),
		[{"value": true, "label": "On", "hint": airplay_password_hint}, {"value": false, "label": "Off", "hint": airplay_password_hint}]))
	entries.back().info = airplay_password_hint
	entries.append({"title": I18n.t("Archive password book"), "icon": "next", "archive_password_book": true})
	return entries

func _build_rows() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	if Distribution.current() != "pico_cn_store":
		entries.append({"title": "Google Drive", "icon": "external_link",
			"update_url": development_shares.get("google", "")})
	entries.append({"title": I18n.t("China Mobile Cloud Drive"), "icon": "external_link",
		"update_url": development_shares.get("mobile", "")})
	entries.append({"title": I18n.t("Baidu Netdisk"), "icon": "external_link", "detail": I18n.t("Access code %s") % development_shares.access_code if development_shares.get("access_code", "") != "" else "",
		"update_url": development_shares.get("baidu", "")})
	entries.append({"title": I18n.t("Quark Netdisk"), "icon": "external_link",
		"update_url": development_shares.get("quark", "")})
	return entries

func _license_rows(page: String) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var licenses: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/licenses.json"))
	if not licenses is Array: return entries
	for license in licenses:
		var panorama: bool = license.id == "eso-milky-way"
		if page == "licenses":
			var name := I18n.t("Milky Way panorama") + " · " + I18n.t("Galaxy Concert") if panorama else str(license.name)
			entries.append({"title": name, "detail": str(license.license), "icon": "next", "license_id": str(license.id)})
		else:
			var title := I18n.t("Galaxy Concert") + " · " + I18n.t("Milky Way recolored and composited") if panorama else I18n.t(str(license.name))
			entries.append(_about_info(title, str(license.get("credit", license.license))))
	return entries

func reveal_file_management_setting() -> void:
	open_settings_page("files", "file_editing")

func _keyboard_settings_rows() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var web_keyboard := ChineseInput.browser_choice_available()
	var chinese_input := ChineseInput.available()
	if web_keyboard:
		entries.append(_choice_row("Web keyboard", "web_keyboard", ChineseInput.browser_keyboard,
			[{"value": "builtin", "label": "Built-in keyboard"}, {"value": "system", "label": "System keyboard"}]))
	if chinese_input:
		var title := "App Chinese input" if ChineseInput.is_generic_openxr() else "中文输入法"
		entries.append(_choice_row(title, ChineseInput.app_setting_key(), ChineseInput.selected,
			[{"value": false, "label": "Off"}, {"value": true, "label": "On"}]))
	return entries

func _file_browsing_settings_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var management_hint := "Delete or rename files in supported library sections. Managing files is easier in list view. Available actions depend on the source and permissions."
	entries.append(_choice_row("Allow file management", "file_editing", file_actions.enabled,
		[{"value": false, "label": "Off", "hint": management_hint}, {"value": true, "label": "On", "hint": management_hint}]))
	if settings.get("external_videos") != null:
		var videos_hint := "Thru3D is on the list when another app opens or shares a video. Turn this off to leave those videos to the headset's own player."
		entries.append(_choice_row("Open videos from other apps", "external_videos", bool(settings.external_videos),
			[{"value": false, "label": "Off", "hint": videos_hint}, {"value": true, "label": "On", "hint": videos_hint}], false, videos_hint))
	entries.append_array(file_actions.settings_rows())
	entries.append(_choice_row("Restore folder position", "library_restore_position", restore_directory_position,
		[{"value": false, "label": "Off", "hint": BROWSE_POSITION_HINT}, {"value": true, "label": "On", "hint": BROWSE_POSITION_HINT}], false, BROWSE_POSITION_HINT))
	entries.append_array(cloud_pagination.settings_rows(settings))
	return entries

func _record_cleanup_rows() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for action in [
		[["privacy_clear", "all"], "Clear existing history", "Confirm clearing history"],
		[["privacy_clear", "network"], "Clear network history", "Confirm clearing network history"],
		[["file_settings_clear", "all"], "Clear file settings", "Confirm clearing file settings"],
		[["file_settings_clear", "network"], "Clear network file settings", "Confirm clearing network file settings"],
	]:
		var armed := _confirm == str(action[0])
		entries.append({"title": I18n.t(action[2] if armed else action[1]), "icon": "check" if armed else "trash",
			"selected": armed, "setting": action[0]})
	return entries

## The PC edition lists cloud folders itself and does not pass these pictures on yet.
func _cloud_previews_offered() -> bool: return true

func _thumbnail_prefetch_rows() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var toggles := [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]
	var local_row := _choice_row("Local files", "library_thumbnail_prefetch", thumbnail_prefetch.enabled, toggles)
	local_row.info = "Prefetch photo and video previews from internal storage. For videos without a preview, try capturing a frame."
	var smb_row := _choice_row("SMB", "library_thumbnail_smb", thumbnail_prefetch.smb_enabled, toggles)
	smb_row.info = "Prefetch from SMB shares. Use matching cover images first, then try capturing a frame for videos without a preview."
	var dlna_row := _choice_row("DLNA", "library_thumbnail_dlna", thumbnail_prefetch.dlna_enabled, toggles)
	dlna_row.info = "Use DLNA server covers first and try capturing a frame to fill in missing video previews."
	var cloud_row := _choice_row("Cloud drives", "library_thumbnail_cloud", thumbnail_prefetch.cloud_enabled, toggles)
	cloud_row.info = "Show the small pictures a cloud drive already has of its videos and photos. Quark and PikPak for now."
	var protection_row := _choice_row("Low frame rate protection during prefetch", "library_thumbnail_frame_protection", thumbnail_prefetch.budget.protect_preview_frames, toggles)
	protection_row.info = "When reading previews slows this headset down, read them one at a time with pauses. Reading goes on."
	var amounts := ThumbnailPrefetch.LIMITS.map(func(count): return {"value": count,
		"label": "No limit" if count == ThumbnailPrefetch.UNLIMITED else str(count)})
	var amount_row := _choice_row("Prefetch limit", "library_thumbnail_limit", thumbnail_prefetch.limit, amounts)
	amount_row.info = "Maximum number of files and folders checked for previews per folder visit."
	var shape_row := _choice_row("Preview shape", "library_thumbnail_fit", "whole" if Thumbnails.whole else "crop",
		[{"value": "crop", "label": "Crop to fill"}, {"value": "whole", "label": "Whole picture"}])
	shape_row.info = "Crop to fill: centred. Whole picture: never cropped. Applies to new previews; clear the library thumbnails to redo existing ones."
	entries.append_array([local_row, smb_row, dlna_row])
	if _cloud_previews_offered(): entries.append(cloud_row)
	entries.append_array([protection_row, amount_row, shape_row])
	return entries

## Report a problem, last in General (About links to it): upload the diagnostic log to the developer
## for a code to quote, save it to Download/Thru3D/logs, or serve it on the headset's Wi-Fi address
## (a headset has no share target to a phone), and read recent warnings in place.
const DIAGNOSTIC_SAVE_TIP := DiagnosticLog.SAVE_TIP
const DIAGNOSTIC_UPLOAD_TIP := DiagnosticLog.UPLOAD_TIP
## The failure the browser shows after a Beta failure sends its log through the owner's one-tap upload
## (main.quick_diagnostic), which keeps this state: identity, busy, code, error, path, save_error.
var diagnostic_quick := {}
## What went wrong, chosen before an upload: without it a log says what happened but not what the user saw.
const DIAGNOSTIC_CATEGORIES := [["playback", "Playback"], ["picture", "Picture or 3D"], ["audio_subtitles", "Audio or subtitles"],
	["files_network", "Files or network"], ["web", "Web browser"], ["crash", "Crash or freeze"], ["controls", "Controls"], ["other", "Other"]]
const DIAGNOSTIC_NOTE_LIMIT := 200
var _note_refresh_queued := false
## Set while the browser opens for something that needs the line to itself (the speed test).
var browser_pauses_video := false
const SPEED_TEST_TIP := "Tests the browser’s current connection. For the actual read speed from a media source, see Info during playback."
const DIAGNOSTIC_CRASH_HINT := "After a crash, the next launch saves a report to Download/Thru3D/logs. Saved and uploaded logs include it either way."
const DIAGNOSTIC_COMPACT_HINT :="Frame-rate lines every 10 s and whenever playback struggles; warnings and errors all kept"
func _diagnostic_rows(state: Dictionary) -> Array:
	var busy := str(state.get("busy", ""))
	var rows: Array = []
	# Uploading leads; the detail level, saving and Wi-Fi sharing serve the same log by hand.
	rows.append(_choice_row("Log detail", "diagnostic_detail", bool(state.get("full", false)),
		[{"value": false, "label": "Compact", "hint": DIAGNOSTIC_COMPACT_HINT}, {"value": true, "label": "Full log", "hint": "Every line"}]))
	var saved := str(state.get("path", ""))
	if busy == "save":
		rows.append({"title": I18n.t("Saving…"), "icon": "save", "enabled": false})
	elif saved.is_empty():
		rows.append({"title": I18n.t("Save log"), "icon": "save", "detail": str(state.get("save_error", "")),
			"setting": ["diagnostic_log", "save"], "tip": DIAGNOSTIC_SAVE_TIP})
	else:
		# Saved: say where, and how it leaves the headset; choosing it again saves a new file.
		rows.append({"title": I18n.t("Saved to %s") % saved.get_base_dir(), "icon": "check", "selected": true,
			"detail": saved.get_file(), "setting": ["diagnostic_log", "save"], "tip": DIAGNOSTIC_SAVE_TIP})
	# Off keeps crash reports out of Download; Save log and Upload still carry the last one.
	rows.append(_choice_row("Save crash reports to Download", "diagnostic_crash_save", bool(state.get("crash_save", true)),
		[{"value": true, "label": "On", "hint": DIAGNOSTIC_CRASH_HINT}, {"value": false, "label": "Off", "hint": DIAGNOSTIC_CRASH_HINT}]))
	rows.back().info = DIAGNOSTIC_CRASH_HINT
	var url := str(state.get("url", ""))
	if url.is_empty():
		rows.append({"title": I18n.t("Preparing…" if busy == "share" else "Share on Wi-Fi"), "icon": "globe",
			"detail": str(state.get("share_error", "")), "setting": ["diagnostic_log", "share"], "enabled": busy != "share"})
	else:
		# The address is the title: it is read in the headset and typed on a phone or computer.
		rows.append({"title": url, "icon": "stop", "detail": I18n.t("Until %s · tap to stop") % str(state.get("until", "")),
			"setting": ["diagnostic_log", "stop"], "diagnostic_url": true})
	rows.append({"title": I18n.t("Recent warnings and errors"), "icon": "refresh", "setting": ["diagnostic_log", "recent"]})
	for line in state.get("lines", []):
		rows.append({"title": str(line).left(96), "icon": "info", "enabled": false, "diagnostic_line": true})
	return rows

## A one-tap log for the failure the browser shows: the owner sends it and keeps [diagnostic_quick].
func request_quick_diagnostic(identity: String, action: String, report: Dictionary) -> void:
	setting_changed.emit("diagnostic_quick", {"identity": identity, "action": action, "report": report})

## The note is typed on the system keyboard; each change goes to the owner, which keeps the draft.
## Voice input rewrites the whole note one key at a time (thousands of keys a second on PICO), so the
## page is rebuilt at most once a frame instead of once a key.
func _edit_diagnostic_note(current: String) -> void:
	var update := func(value: String) -> void:
		setting_changed.emit("diagnostic_note", value)
		if not _note_refresh_queued:
			_note_refresh_queued = true
			_refresh_after_note.call_deferred()
	system_text_input.begin("diagnostic_note", current, DIAGNOSTIC_NOTE_LIMIT, update, update)

func _refresh_after_note() -> void:
	_note_refresh_queued = false
	refresh()

## Back from the control bar's own preview: the page that opened it.
func reveal_display_interface() -> void:
	settings_page = ""
	open_settings_page("interface")

func _display_interface_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	entries.append({"title": I18n.t("Control bar transparency"), "button_label": "Adjust", "setting": ["bar_transparency", true]})
	entries.append(_choice_row("Hand model", "hand_model", str(settings.get("hand_model", "auto")),
		[{"value": "auto", "label": "Auto", "hint": "Hidden in passthrough"}, {"value": "show", "label": "On"}, {"value": "hide", "label": "Off"}]))
	entries.append(_choice_row(PlaybackMenuDepth.TITLE, PlaybackMenuDepth.KEY,
		str(settings.get(PlaybackMenuDepth.KEY, PlaybackMenuDepth.DEFAULT)), PlaybackMenuDepth.choices(), true))
	entries.append(_section_row("Playback overlays"))
	entries.append_array(_display_overlay_rows(settings))
	return entries

func _display_rendering_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var qiyu: bool = settings.get("qiyu", false)
	var eye_base := Quality.eye_buffer_base()
	var low_end: bool = settings.get("low_end_gpu", false)
	var quality_choices: Array = [{"value": Quality.AUTO, "label": "Auto", "hint": Quality.scale_hint(Quality.AUTO, eye_base, low_end, qiyu or settings.get("qiyu_sharp_running", false))}]
	for i in Quality.SCALES.size():
		quality_choices.append({"value": i, "label": Quality.NAMES[i], "hint": Quality.scale_hint(i, eye_base)})
	var scale_row := _choice_row("Render scale", "display_quality", int(settings.get("display_quality", Quality.DEFAULT)),
		quality_choices, true, "Restart to apply" if settings.get("display_quality_pending", false) else "")
	scale_row.info = Quality.SCALE_INFO; entries.append(scale_row)
	# QIYU always keeps the eye buffer full (xr_display.gd), so the switch would do nothing.
	if not settings.get("qiyu_fixed_eye_buffer", false):
		entries.append({"title": I18n.t("Dynamic resolution"), "key": "dynamic_resolution",
			"switch": true, "value": bool(settings.get("dynamic_resolution", true)), "choices": [],
			"hint": "Dynamic resolution", "info": Quality.DYNAMIC_RESOLUTION_INFO})
	entries.append({"title": I18n.t("Fixed foveated rendering"), "key": "scene_foveation",
		"switch": true, "value": bool(settings.get("scene_foveation", true)), "choices": [],
		"hint": "Fixed foveated rendering", "info": Quality.SCENE_FOVEATION_INFO})
	if settings.get("qiyu_sharp_supported", false):
		var sharp: bool = settings.get("qiyu_sharp", false)
		var sharp_row := _choice_row("Sharp display", "qiyu_sharp", sharp, [{"value": false, "label": "Off"}, {"value": true, "label": "On"}], false,
			"Restart to apply" if sharp != settings.get("qiyu_sharp_running", false) else "")
		sharp_row.info = "Shows everything at the panel's own resolution."
		entries.append(sharp_row)
	if qiyu:
		var lift := QiyuController.shadow_lift_choice()
		var lift_row := _choice_row(QiyuController.SHADOW_LIFT_TITLE, lift.key, bool(settings.get(lift.key, false)), lift.choices)
		lift_row.info = "Brightens dark scenes on this headset at the cost of contrast."
		entries.append(lift_row)
	return entries

func _display_overlay_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var status_row := _choice_row("Show status information", "show_status_info", bool(settings.get("show_status_info", true)),
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])
	status_row.info = "Show subtitle, narration and loading status in the upper left."
	for option in status_row.choices: option.hint = status_row.info
	entries.append(status_row)
	entries.append(_choice_row("Show FPS", "show_fps", bool(settings.get("show_fps", false)),
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}]))
	var guides_row := _choice_row("Show adjustment guides", "immersive_adjustment_gauges", bool(settings.get("immersive_adjustment_gauges", true)),
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])
	guides_row.info = "Show value gauges and centre markers while adjusting VR video. Applies to all videos."
	for option in guides_row.choices: option.hint = guides_row.info
	entries.append(guides_row)
	var seek_row := _choice_row("Thumbstick progress bar", "stick_seek_overlay", bool(settings.get("stick_seek_overlay", true)),
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])
	seek_row.info = "Show a progress bar when seeking with the thumbstick. Turn off for greater immersion."
	for option in seek_row.choices: option.hint = seek_row.info
	entries.append(seek_row)
	var media_row := _choice_row("Show grid while adjusting", ScreenAdjustmentGrid.MEDIA_KEY, settings.get(ScreenAdjustmentGrid.MEDIA_KEY, ScreenAdjustmentGrid.DEFAULT_MEDIA),
		[{"value": "off", "label": "Disabled"}, {"value": "video", "label": "Videos"}, {"value": "video_photo", "label": "Videos + photos"}], true)
	media_row.info = "Use the ground grid to judge screen size and distance. It stays visible while you hold the screen with Grip."
	for option in media_row.choices: option.hint = media_row.info
	entries.append(media_row)
	var scenes_row := _choice_row("Scenes with grid", "grid_in_3d_scenes", settings.get("grid_in_3d_scenes", false),
		[{"value": false, "label": "Non-3D scenes"}, {"value": true, "label": "All scenes"}])
	scenes_row.info = "Non-3D scenes include black, passthrough and panorama backgrounds. Choose All scenes to include built-in and imported 3D environments."
	for option in scenes_row.choices: option.hint = scenes_row.info
	entries.append(scenes_row)
	return entries

func _track_language_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var automatic := bool(settings.get("subtitle_auto_load", true))
	entries.append({"title": I18n.t("Auto-load subtitles"), "key": "subtitle_auto_load",
		"switch": true, "choices": [], "value": automatic, "hint": "Auto-load subtitles"})
	for first in [TrackLanguage.SUBTITLE, TrackLanguage.AUDIO]:
		var audio: bool = first == TrackLanguage.AUDIO
		if not audio and not automatic: continue
		var current := TrackLanguage.normalize(first, settings.get(first))
		var row := _choice_row("Preferred audio language" if audio else "Preferred subtitle language",
			first, current, TrackLanguage.choices(first))
		if audio:
			for option in row.choices:
				if option.value == TrackLanguage.ORIGINAL: option.hint = "Prefer tracks marked as original, otherwise keep the video default."
		row.info = "Automatic only affects discs (ISO, Blu-ray, DVD): it keeps a first track that is probably the original, otherwise uses English, then the app language." if audio else "Automatic uses the app language, or the headset language when set to System."
		entries.append(row)
		if not TrackLanguage.has_second(first, current): continue
		var second := TrackLanguage.AUDIO_SECOND if audio else TrackLanguage.SUBTITLE_SECOND
		var fallback := TrackLanguage.language(settings.get(second))
		entries.append(_choice_row("Fallback audio language" if audio else "Fallback subtitle language",
			second, "" if fallback == current else fallback, TrackLanguage.choices(second, current)))
	if settings.get(SoundField.KEY) != null:
		entries.append(_choice_row(SoundField.TITLE, SoundField.KEY, settings[SoundField.KEY], SoundField.choices()))
		entries.back().info = SoundField.INFO
	if settings.get(SoundStage.KEY) != null:
		entries.append({"title": I18n.t(SoundStage.TITLE), "key": SoundStage.KEY,
			"switch": true, "choices": [], "value": bool(settings[SoundStage.KEY]), "hint": SoundStage.HINT})
	if settings.get(SoundEars.KEY) != null:
		entries.append(SoundEarsPage.link(settings))
	return entries

func _video_output_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var hdr := HdrToSdr.choice(str(settings.get("hdr_to_sdr", HdrToSdr.ON)))
	hdr.title = I18n.t(HdrToSdr.TITLE)
	entries.append(hdr)
	var outputs: Array = []
	for option in [[Quality.AUTO_OUTPUT, "Auto"], [0, "Original size"], [5760, "6K"], [4096, "4K"]]:
		var hint: String = Quality.QIYU_OUTPUT_AUTO_HINT if option[0] == Quality.AUTO_OUTPUT and settings.get("qiyu", false) else Quality.OUTPUT_HINTS[option[0]]
		outputs.append({"value": option[0], "label": option[1], "hint": hint})
	var output_row := _choice_row("Output resolution", "output_width", int(settings.get("output_width", Quality.AUTO_OUTPUT)), outputs, true)
	output_row.info = Quality.OUTPUT_INFO; entries.append(output_row)
	var refresh_choices: Array = []
	var panel_rates: Array = settings.get("refresh_rates", [])
	var refresh_caps := Quality.refresh_choices(bool(settings.get("low_end_gpu", false)), panel_rates, bool(settings.get("pico", false)))
	for cap in refresh_caps:
		refresh_choices.append({"value": cap, "label": Quality.REFRESH_NAMES[cap], "hint": Quality.refresh_hint(cap, panel_rates)})
	var refresh_row := _choice_row("Playback refresh rate", "refresh_cap",
		Quality.shown_refresh_cap(int(settings.get("refresh_cap", Quality.DEFAULT_REFRESH_CAP)), refresh_caps), refresh_choices, true)
	refresh_row.info = Quality.REFRESH_INFO; entries.append(refresh_row)
	var supersampling_choices: Array = []
	for i in Quality.SUPERSAMPLING_NAMES.size():
		supersampling_choices.append({"value": i, "label": Quality.SUPERSAMPLING_NAMES[i], "hint": Quality.SUPERSAMPLING_HINTS[i]})
	var supersampling_row := _choice_row("Supersampling", "supersampling", int(settings.get("supersampling", Quality.DEFAULT_SUPERSAMPLING)), supersampling_choices, true)
	supersampling_row.info = Quality.SUPERSAMPLING_INFO; entries.append(supersampling_row)
	var sharpness_choices: Array = []
	for i in Quality.SHARPNESS.size():
		sharpness_choices.append({"value": Quality.SHARPNESS[i], "label": Quality.SHARPNESS_NAMES[i], "hint": Quality.SHARPNESS_HINTS[i]})
	var sharpness_row := _choice_row("Sharpness", "sharpness", float(settings.get("sharpness", Quality.DEFAULT_VIDEO_SHARPNESS)), sharpness_choices, true)
	sharpness_row.info = Quality.SHARPNESS_INFO; entries.append(sharpness_row)
	if settings.get("yvr_vr_layer_supported", false):
		var sphere_row := _choice_row("Sharp VR video (test)", "yvr_vr_layer", int(settings.get("yvr_vr_layer", 0)),
			[{"value": 0, "label": "Off"}, {"value": 1, "label": "On"}, {"value": 2, "label": "Flip vertically", "hint": "When the picture is upside down"}], false,
			"Not supported by this headset" if settings.get("yvr_vr_layer_refused", false) else "")
		sphere_row.info = "Shows 180° and 360° video at the headset's own resolution."
		entries.append(sphere_row)
	if settings.get("layer_route_supported", false) or int(settings.get("layer_route", 0)) != 0: # LayerRoute
		var route_row := _choice_row("Web and video display", "layer_route", int(settings.get("layer_route", 0)),
			[{"value": 0, "label": "Standard"}, {"value": 1, "label": "Compatible"}])
		route_row.info = "Choose Compatible if web pages and videos stay black while menus still show. Videos and photos are then less sharp and use more of the headset's GPU."
		entries.append(route_row)
	var memories: Array = []
	for option in [[Quality.MEMORY_AUTO, "Auto"], [Quality.MEMORY_STANDARD, "Standard"], [Quality.MEMORY_SAVER, "Saver"]]:
		memories.append({"value": option[0], "label": option[1], "hint": Quality.MEMORY_HINTS[option[0]]})
	var memory_row := _choice_row("Memory", "memory_mode", int(settings.get("memory_mode", Quality.MEMORY_AUTO)), memories, true)
	memory_row.info = Quality.MEMORY_INFO; entries.append(memory_row)
	return entries

func _video_depth_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var auto_3d := VideoAuto3D.choice(bool(settings.get("video_auto_3d", false)))
	auto_3d.title = I18n.t(VideoAuto3D.TITLE); auto_3d.info = VideoAuto3D.HINT
	entries.append(auto_3d)
	var sweep := DepthSweep.choice(bool(settings.get(DepthSweep.KEY, DepthSweep.DEFAULT)))
	sweep.title = I18n.t(DepthSweep.TITLE); sweep.info = DepthSweep.HINT
	entries.append(sweep)
	entries.append(_choice_row("2D to 3D effect", "depth_render", str(settings.get("depth_render", "stretch")),
		[{"value": "fill", "label": "Layered fill", "hint": "Fills the background behind moving edges"},
		{"value": "stretch", "label": "Stretch edges", "hint": "Stretches edges, like spatial photos"}], true))
	var eyes := DepthEyes.choice()
	eyes.title = I18n.t(DepthEyes.TITLE); eyes.info = DepthEyes.INFO
	entries.append(eyes)
	var position_script := preload("res://scripts/depth_position.gd")
	var position := position_script.row(settings.get("depth_position_default", 0), "depth_position_default")
	position.title = I18n.t(position_script.TITLE); position.info = position.hint; position.erase("hint")
	entries.append(position)
	var foreground_script := preload("res://scripts/depth_foreground.gd")
	var foreground := foreground_script.row(settings.get("depth_foreground_default", 0), "depth_foreground_default")
	foreground.title = I18n.t(foreground_script.TITLE); foreground.info = foreground.hint; foreground.erase("hint")
	entries.append(foreground)
	entries.append(_section_row("Advanced settings"))
	var steady := DepthEdgeSteady.choice(bool(settings.get(DepthEdgeSteady.KEY, DepthEdgeSteady.DEFAULT)))
	steady.title = I18n.t(DepthEdgeSteady.TITLE); steady.info = DepthEdgeSteady.HINT
	# With Fill gaps the snapped steps follow picture texture and shred (photo_fill_sheet.py): stretch only.
	if str(settings.get("depth_render", "stretch")) == "stretch": entries.append(steady)
	var fade := DepthEdgeFade.choice(bool(settings.get(DepthEdgeFade.KEY, DepthEdgeFade.DEFAULT)))
	fade.title = I18n.t(DepthEdgeFade.TITLE); fade.info = DepthEdgeFade.HINT
	entries.append(fade)
	var motion := DepthMotion.choice(settings.get(DepthMotion.KEY, DepthMotion.DEFAULT))
	motion.title = I18n.t(DepthMotion.TITLE); motion.info = DepthMotion.INFO
	entries.append(motion)
	var full_size := DepthFullSize.choice(bool(settings.get(DepthFullSize.KEY, DepthFullSize.DEFAULT)))
	full_size.title = I18n.t(DepthFullSize.TITLE); full_size.info = DepthFullSize.HINT
	entries.append(full_size)
	var model := DepthModel.choice(str(settings.get(DepthModel.KEY, DepthModel.OWN)))
	model.title = I18n.t(DepthModel.TITLE); model.info = DepthModel.INFO
	entries.append(model)
	var backend := DepthBackend.choice(str(settings.get(DepthBackend.KEY, DepthBackend.GPU)))
	backend.title = I18n.t(DepthBackend.TITLE); backend.info = DepthBackend.INFO
	entries.append(backend)
	return entries

func _alpha_keep_background_row(settings: Dictionary) -> Dictionary:
	return _choice_row("Keep background during passthrough", "alpha_keep_background", bool(settings.get("alpha_keep_background", false)),
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])

func _video_matching_rows(options: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for item in [
		["match_filename", "Match by filename", true, "Read projection and 3D tags such as 180, 360, SBS and TB when opening videos."],
		["match_frames", "Detect from video frames", true, "Check a few frames on this device when the video layout is unclear."],
		["match_ratio", "Fall back to aspect ratio", false, "If detection is inconclusive, assume 2:1 is VR180 SBS and large square video is 360° top-bottom. Otherwise use flat 2D."]]:
		var row := _choice_row(item[1], item[0], bool(options.get(item[0], item[2])),
			[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])
		row.info = item[3]
		entries.append(row)
	return entries

func _video_alpha_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var auto_passthrough_row := _choice_row("Auto passthrough from filename", "alpha_auto_from_filename", bool(settings.get("alpha_auto_from_filename", true)),
		[{"value": false, "label": "Off", "hint": AUTO_PASSTHROUGH_HINT}, {"value": true, "label": "On", "hint": AUTO_PASSTHROUGH_HINT}])
	auto_passthrough_row.info = AUTO_PASSTHROUGH_HINT; entries.append(auto_passthrough_row)
	entries.append(_alpha_keep_background_row(settings))
	entries.append(_alpha_size_row(settings))
	entries.append({"title": I18n.t("Alpha passthrough FPS limit"), "key": "alpha_fps", "value": int(settings.get("alpha_fps", 30)),
		"slider": true, "span": Vector3(10, 60, 1), "unit": " FPS", "reset_value": float(settings.get("alpha_fps_default", 30)), "hint": "Headset performance limits keep the cut-out a little behind the picture"})
	# The same Alpha edge as the player settings (AlphaEdge defaults).
	entries.append({"title": I18n.t("Alpha feather"), "key": "alpha_feather", "value": int(settings.get("alpha_feather", 100)),
		"slider": true, "span": Vector3(0, 100, 1), "unit": "%", "reset_value": 100.0})
	entries.append({"title": I18n.t("Alpha edge shrink"), "key": "alpha_shrink", "value": int(settings.get("alpha_shrink", 40)),
		"slider": true, "span": Vector3(0, 100, 1), "unit": "%", "reset_value": 40.0})
	entries.append(_section_row("Advanced settings"))
	var matte := MatteBackend.choice(str(settings.get(MatteBackend.KEY, MatteBackend.GPU)))
	matte.title = I18n.t(MatteBackend.TITLE); matte.info = MatteBackend.INFO
	entries.append(matte)
	var matte_model := MatteModel.choice(str(settings.get(MatteModel.KEY, MatteModel.LITE)))
	matte_model.title = I18n.t(MatteModel.TITLE); matte_model.info = MatteModel.INFO
	entries.append(matte_model)
	entries.append(_choice_row("Cut-out interpolation", "alpha_mask_blend", bool(settings.get("alpha_mask_blend", true)),
		[{"value": false, "label": "Off", "hint": AlphaEdgeSettings.MASK_BLEND_OFF_HINT}, {"value": true, "label": "On", "hint": AlphaEdgeSettings.MASK_BLEND_ON_HINT}]))
	if Quality.ALPHA_PRECISION_SHOWN:
		var precisions: Array = []
		for option in [[Quality.ALPHA_PRECISION_AUTO, "Auto"], [Quality.ALPHA_PRECISION_FAST, "Fast"], [Quality.ALPHA_PRECISION_PRECISE, "Precise"]]:
			precisions.append({"value": option[0], "label": option[1], "hint": Quality.ALPHA_PRECISION_HINTS[option[0]]})
		var precision_row := _choice_row("AI precision", "alpha_precision", int(settings.get("alpha_precision", Quality.ALPHA_PRECISION_AUTO)), precisions, true)
		precision_row.info = Quality.ALPHA_PRECISION_INFO; entries.append(precision_row)
	return entries

func _subtitle_group_rows(settings: Dictionary, group: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var defaults: Dictionary = settings.get("subtitle_defaults", {})
	if group == "listening":
		const Live := preload("res://scripts/live_interpretation.gd")
		result.append(_page_link("speech", Live.speech_label(defaults)))
		var translation := _choice_row("Translation", "listening_target", defaults.get("listening_target", ""), [{"value": "", "label": "No translation"}] + preload("res://scripts/comic_translation_protocol.gd").target_choices())
		translation.info = "Recognized text is sent to your own model" if Live.Service.ready() else "Recognized text is sent to Microsoft"
		result.append(translation)
		for row in Live.preference_rows(defaults):
			var field: Dictionary = row.field
			result.append(_choice_row(row.title, field.key, field.value, field.choices, false, field.get("hint", "")))
		result.append(_choice_row("Pre-generate", "subtitle_task_mode", defaults.get("subtitle_task_mode", "original"), [{"value": "original", "label": "Original subtitles"}, {"value": "translated", "label": "Original and translation"}]))
		result.append(_choice_row("Background processing", "subtitle_task_policy", defaults.get("subtitle_task_policy", "playback"), [{"value": "playback", "label": "Playback first"}, {"value": "idle", "label": "Only while idle"}]))
		result.append({"title": I18n.t("Subtitle pre-generation tasks"), "icon": "next", "subtitle_queue": true})
		return result

	if group == "stereo":
		var eyes := SubtitleDepth.eye_row(settings.get("subtitle_eye", 0))
		eyes.title = I18n.t("3D subtitle eye"); result.append(eyes)
		var pop_out := SubtitleDepth.pop_out_row(settings.get("subtitle_pop_out", SubtitleDepth.DEFAULT_POP_OUT))
		pop_out.title = I18n.t("Flat 3D subtitle pop-out")
		pop_out.info = pop_out.hint; pop_out.erase("hint")
		result.append(pop_out)
		return result
	if group == "appearance":
		var size_row := SubtitleStyle.size_row(float(settings.get("subtitle_size", 100.0)))
		size_row.title = I18n.t("Subtitle size"); result.append(size_row)
		var line_row := SubtitleStyle.line_row(settings.get("subtitle_line", 0))
		line_row.title = I18n.t("Subtitle display"); result.append(line_row)
		var style_row := SubtitleStyle.style_row(settings.get("subtitle_style", SubtitleStyle.DEFAULT))
		style_row.title = I18n.t("Subtitle color style"); result.append(style_row)
		var backdrop := SubtitleStyle.backdrop_row(bool(settings.get("subtitle_backdrop", false)))
		backdrop.title = I18n.t("Text subtitle backdrop"); result.append(backdrop)
		var pgs_row := SubtitleStyle.pgs_row(settings.get("subtitle_pgs_tint", SubtitleStyle.PGS_DEFAULT))
		pgs_row.title = I18n.t("PGS tint"); result.append(pgs_row)
		var transparency_row := SubtitleStyle.transparency_row(float(settings.get("subtitle_transparency", 0.0)))
		transparency_row.title = I18n.t("Subtitle transparency"); result.append(transparency_row)
		return result
	if group != "vr": return result
	var follow: bool = settings.get("subtitle_follow_view", false)
	var mode := SubtitleDepth.mode_row(follow)
	mode.title = I18n.t("Subtitle mode"); result.append(mode)
	for key in ["subtitle_direction", "subtitle_horizontal_position", "subtitle_vertical_position", "subtitle_distance"]:
		if key == "subtitle_distance" and follow: continue
		if key == "subtitle_direction":
			var row := SubtitleDepth.direction_row(int(settings.get(key, 0)))
			row.title = I18n.t("Subtitle direction"); result.append(row)
		else:
			var value := float(settings.get(key, SubtitleDepth.DEFAULT if key == "subtitle_distance" else SubtitleDepth.DEFAULT_POSITION))
			var row := SubtitleDepth.follow_row(key, value, int(settings.get("subtitle_direction", 0)) == 1) if follow and key != "subtitle_distance" else SubtitleDepth.slider_row(key, value)
			var axis := "Horizontal" if key == "subtitle_horizontal_position" else "Vertical"
			row.title = I18n.t("VR subtitle distance" if key == "subtitle_distance" else axis + (" offset" if follow else " position"))
			result.append(row)
	return result

## A folder, video or server as a tile: a large glyph (videos keep a dark picture area with the
## length or size in the corner), the name in up to two lines below.
func _tile(target: int, row: Dictionary, centre: Vector2) -> void:
	var icon := str(row.get("icon", "video"))
	var short_tile := _compact_grid_actions()
	var size := Vector2(TILE_SIZE.x, COMPACT_EDIT_TILE_HEIGHT) if short_tile else TILE_SIZE
	_button(target, _fit_title(str(row.title), "", 0.5, 18), centre, size, true, "", false, _list)
	var button: Dictionary = _buttons.back()
	button.base_color = SELECTED if file_actions.editing and file_actions.is_selected(row) else Color(TILE, 0.0)
	if row.get("experience_guide", false) or (compact and _is_current_row(row)) or (str(row.get("uri", "")) == collections.reveal_uri and not collections.reveal_uri.is_empty()): button.base_color = SELECTED
	button.enabled = (file_actions.idle() and file_actions.selectable(row)) if file_actions.editing else bool(row.get("enabled", true))
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	var node: MeshInstance3D = button.node
	var name: Label3D = node.get_child(0)
	if name.text != str(row.title): _tips[target] = str(row.title)
	if row.has("hover_tip"): _tips[target] = I18n.t(row.hover_tip)
	set_label_size(name, 18)
	name.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	name.width = (TILE_SIZE.x - 0.03) / name.pixel_size
	var folder_art := row.has("folder_thumb_scope")
	var picture := icon in ["video", "image"] or folder_art or row.has("library_cover") or row.has("experience_thumbnail") or row.has("reading_card") or row.has("model_id")
	# A picture card gives the name a left edge to line up with. A bare glyph (servers, drives,
	# accounts, plain folders) has no card, so its name stays centred under it.
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if picture else HORIZONTAL_ALIGNMENT_CENTER
	name.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	name.position = Vector3(-(TILE_SIZE.x - 0.03) * 0.5 + 0.005 if picture else 0.0, -0.046 if short_tile else -0.06, 0.004)
	var shown: Texture2D
	if picture:
		var area := _thumbnail_frame(Vector2(TILE_SIZE.x - 0.02, 0.165), Vector3(0, 0.04, 0.003))
		node.add_child(area)
		button.thumbnail_row = row
		button.thumbnail_area = area
		shown = _picture(row, true, button)
		_set_thumbnail(area, shown)
		if shown and section == Section.MEDIA_SERVER and row.has("scene") and not archives.browsing:
			button["artwork"] = server_browser.artwork.binding(server_browser.cover_node(row), area, shown)
	var glyph := _reading_jacket(row,node) if row.has("reading_card") and not shown else _icon(icon, Vector3(0, 0.04, 0.005), 0.081 if picture and not folder_art else 0.125 if folder_art else 0.1, FOLDER if folder_art else MUTED if picture else UiTheme.color("text"), node)
	glyph.material_override.render_priority = 13
	glyph.visible = shown == null
	directory_music.decorate(button, row)
	if picture: button.thumbnail_placeholder = glyph
	if folder_art:
		var mark := _icon("folder", Vector3(-0.092, 0.097, 0.006), 0.03, FOLDER, node)
		mark.material_override.render_priority = 14
		mark.visible = shown != null
		button.thumbnail_folder_badge = mark
	if file_actions.editing and file_actions.selectable(row):
		var marker := _icon("check" if file_actions.is_selected(row) else "circle", Vector3(-0.115, 0.095, 0.009), 0.035, ACCENT, node)
		marker.material_override.render_priority = 14
	if row.has("login_provider"):
		glyph.position.y = 0.068
		cloud_accounts.draw_login(row, button, true)
		return
	var detail := str(row.get("detail", ""))
	if browser_content():
		var info := Presentation.info(row, catalog, section == Section.RECENT)
		detail = str(info.badge)
		_progress_on(node, float(info.ratio), Vector2(0, -0.046), TILE_SIZE.x - 0.035)
	if not detail.is_empty():
		var badge := _label(detail, Vector3(TILE_SIZE.x * 0.5 - 0.02, -0.03, 0.006), 13, node)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		badge.render_priority = 14
		badge.modulate = UiTheme.color("text") if picture else MUTED
		if picture:
			# Anchor the badge to its label even when a server animates a narrower cover.
			var width := text_width(detail, 13)
			var center := badge.position + Vector3(-width * 0.5 - 0.0005, 0.0005, -0.001)
			var backing := _quad(Vector2(width + 0.007, 0.019), center, Color(PANEL, 0.84), 13)
			backing.material_override.set_shader_parameter("corner_radius", 0.008)
			backing.material_override.set_shader_parameter("keep_opacity", true)
			node.add_child(backing)
			if browser_content(): button.thumbnail_badge = [badge, backing]

## The film's definition is learned with its picture, after the card was drawn.
func _refresh_badge(button: Dictionary) -> bool:
	var parts: Array = button.get("thumbnail_badge", [])
	if parts.is_empty() or not is_instance_valid(parts[0]) or not is_instance_valid(parts[1]): return false
	var detail := str(Presentation.info(button.thumbnail_row, catalog, section == Section.RECENT).badge)
	var badge: Label3D = parts[0]
	if detail.is_empty() or badge.text == detail: return false
	badge.text = detail
	var width := text_width(detail, 13)
	var backing: MeshInstance3D = parts[1]
	var size := Vector2(width + 0.007, 0.019)
	backing.mesh.size = size
	backing.material_override.set_shader_parameter("surface_size", size)
	backing.position.x = badge.position.x - width * 0.5 - 0.0005
	return true

## A text book or a missing cover still has a recognisable spine. Never sample a text page.
func _reading_jacket(row: Dictionary, parent: Node3D) -> MeshInstance3D:
	var jacket := _quad(Vector2(0.104,0.15),Vector3(0,0.04,0.005),Color.from_hsv(float(str(row.title).hash()%360)/360.0,0.48,0.43),13)
	parent.add_child(jacket)
	jacket.add_child(_quad(Vector2(0.005,0.143),Vector3(-0.043,0,0.001),Color(1,1,1,0.35),14))
	var lines: Array[String] = server_browser.wrapped_lines(str(row.title).get_basename(),0.078,13,3)
	var name := _label("\n".join(lines.slice(0,3)),Vector3(0.005,0.013,0.002),13,jacket)
	name.modulate = Color.WHITE; name.render_priority = 15
	var format := str(row.uri).get_extension().to_upper()
	if format == "PAGES": format = "Komga"
	var tag := _label(format.left(6),Vector3(0.005,-0.053,0.002),11,jacket)
	tag.modulate = Color(1,1,1,0.85); tag.render_priority = 15
	return jacket

## Keep one material as pictures load and clear so the cinema overlay can restore its shader.
const THUMBNAIL := preload("res://shaders/menu_thumbnail.gdshader")
func _thumbnail_frame(size: Vector2, location: Vector3) -> MeshInstance3D:
	var area := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	area.mesh = mesh
	area.position = location
	var frame := ShaderMaterial.new()
	frame.shader = THUMBNAIL
	frame.render_priority = 12
	frame.set_shader_parameter("surface_size", size)
	frame.set_shader_parameter("surface_color", UiTheme.color("placeholder"))
	frame.set_shader_parameter("tint", SELECTED)
	area.material_override = frame
	_apply_overlay_node(area)
	return area

func _set_thumbnail(area: MeshInstance3D, picture: Texture2D) -> void:
	area.material_override.set_shader_parameter("picture", picture)
	area.material_override.set_shader_parameter("has_picture", picture != null)
	area.set_meta("menu_capture_detail", picture != null)

## The current choice is lit by colour (dark green tile, accent text), not a solid accent fill.
## Index = filter id: icon, tooltip.
const FILTER_SPECS := [["", "All"], ["video", "Video"], ["image", "Images"], ["folder", "Folders"],
	["book", "Books"], ["music", "Music"], ["cube", "3D model"]]
const FILTER_PITCH := 0.09
const FILTER_ALL_WIDTH := 0.14

## The chosen file type wears the selected tile and accent ink; the others the plain ones.
func _paint_filter(button: Dictionary, lit: bool) -> void:
	button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)
	_style_face(button.node, Finish.CURRENT_CHOICE if lit else Finish.BUTTON)
	button.base_color = SELECTED if lit else TILE
	button.foreground = ACCENT if lit else UiTheme.color("text")
	for child in button.node.get_children():
		if child is Label3D: child.modulate = button.foreground
		elif child is MeshInstance3D and child.material_override is BaseMaterial3D: child.material_override.albedo_color = button.foreground
	if lit: button.node.material_override.set_shader_parameter("surface_color", SELECTED)

func _lit(selected: bool) -> void:
	if not selected:
		return
	var button: Dictionary = _buttons.back()
	button.base_color = SELECTED
	button.foreground = ACCENT
	button.node.get_child(0).modulate = ACCENT
	# Shown at once, not only after the next highlight pass.
	button.node.material_override.set_shader_parameter("surface_color", SELECTED)

## A played video's frame, or the cover a DLNA server offers (fetched once, then cached).
## Never reads a video to make one.
var _thumbnail_revision := 0
var _thumbnail_generation := 0
var _reference_load_revision := 0
var _thumbnail_clearing := false

func _apply_loaded_thumbnail() -> void:
	var clearing := Thumbnails.clearing()
	if _reference_load_revision != Thumbnails.References.load_revision or _thumbnail_generation != Thumbnails.generation or _thumbnail_clearing != clearing:
		_reference_load_revision = Thumbnails.References.load_revision
		_thumbnail_generation = Thumbnails.generation
		_thumbnail_clearing = clearing
		_thumbnail_revision = Thumbnails.revision
		if visible: _update_thumbnail_buttons()
		return
	if _thumbnail_revision == Thumbnails.revision: return
	_thumbnail_revision = Thumbnails.revision
	if not visible: return
	_update_thumbnail_buttons(Thumbnails.loaded_key)

func _update_thumbnail_buttons(loaded: String = "") -> void:
	var changed: Array[Node] = []
	for button in _buttons:
		if not button.has("thumbnail_row") or not is_instance_valid(button.thumbnail_area): continue
		var row: Dictionary = button.thumbnail_row
		if not loaded.is_empty() and not _thumbnail_matches(row, loaded): continue
		# A bound media-server track owns both the texture and its fitted size.
		# The server refreshes its bindings when the real poster arrives.
		var area: MeshInstance3D = button.thumbnail_area
		if button.get("artwork", {}).get("surface") == area: continue
		var filled := _fill_thumbnail(_picture(row, false), button)
		if _refresh_badge(button) and filled.is_empty(): filled = [button.node]
		changed.append_array(filled)
	if not changed.is_empty(): _repainted(changed)

## Shared by playback thumbnails and local library covers, including late worker results.
func _fill_thumbnail(shown: Texture2D, button: Dictionary) -> Array:
	var area: MeshInstance3D = button.thumbnail_area
	if not button.get("thumbnail_list", false):
		if area.material_override.get_shader_parameter("picture") == shown: return []
		_set_thumbnail(area, shown)
	elif shown:
		if area.visible and area.material_override is BaseMaterial3D and area.material_override.albedo_texture == shown: return []
		var frame := _material(Color.WHITE, 12)
		frame.albedo_texture = shown
		area.material_override = frame
	elif not area.visible: return []
	area.visible = shown != null or not bool(button.get("thumbnail_list", false))
	var placeholder: Variant = button.get("thumbnail_placeholder")
	if is_instance_valid(placeholder): placeholder.visible = shown == null
	var folder_badge: Variant = button.get("thumbnail_folder_badge")
	if is_instance_valid(folder_badge): folder_badge.visible = shown != null
	return [button.node]

func _thumbnail_matches(row: Dictionary, digest: String) -> bool:
	for field in ["thumbnail_key", "uri", "cover", "folder_cover_key"]:
		if str(row.get(field, "")).sha1_text() == digest: return true
	if row.has("folder_thumb_scope"):
		return Thumbnails.References.cover(row.folder_thumb_scope).get("picture") == digest
	return false

func _picture(row: Dictionary, permit_request: bool = true, button: Dictionary = {}) -> Texture2D:
	if row.has("reading_card"):
		var cover_texture := Thumbnails.texture(str(row.uri))
		if permit_request and not cover_texture: reading_covers.request(row)
		return cover_texture
	if row.has("experience_thumbnail"): return experience.thumbnail(row.experience_thumbnail)
	if row.has("folder_thumb_scope"):
		var declared := Thumbnails.texture(str(row.get("folder_cover_key", "")))
		return declared if declared else DirectoryArtwork.texture(row.folder_thumb_scope)
	if row.has("thumbnail_key"): return Thumbnails.texture(str(row.thumbnail_key))
	if Thumbnails.Chosen.has(str(row.get("uri", ""))): return Thumbnails.texture(str(row.uri))
	if row.has("scene"):
		var server_picture: Texture2D = server_browser.cover(row)
		return server_picture if server_picture else Thumbnails.texture(str(row.get("uri", "")))
	if row.has("library_cover") and local_library.listing():
		var wait := {} if button.is_empty() else {"picture": button.thumbnail_area, "fill": _fill_thumbnail.bind(button)}
		var picture: Texture2D = server_browser.local_file_texture(row.library_cover, wait)
		if picture: return picture
	var cover := str(row.get("cover", ""))
	var allowed := directory_artwork.allowed_picture(str(row.get("thumb_scope", "")), row.get("thumb_item", {}))
	var played := Thumbnails.texture(str(row.get("uri", ""))) if allowed else null
	if cover.is_empty():
		return played
	var cached := Thumbnails.texture(cover)
	if cached:
		_cache_cover_for_rows(cover, cached.get_image() if not played else null)
	if permit_request and section != Section.DLNA and not compact and not Thumbnails.clearing() and not cached and not Thumbnails.has(cover) and not _covers.has(cover) and _covers.size() < 4 and _folder_covers._active.is_empty():
		_fetch_cover(cover)
	return cached if cached else played

func _cache_cover_for_rows(cover: String, image: Image) -> void:
	for row in rows:
		if row.get("cover", "") != cover or str(row.get("uri", "")).is_empty(): continue
		var uri := str(row.uri)
		if image and not Thumbnails.has(uri): Thumbnails.store(uri, image)
		if catalog and catalog.has_method("set_cover") and catalog.set_cover(uri, cover): catalog.save()

func _fetch_cover(url: String) -> void:
	var request := HTTPRequest.new()
	request.body_size_limit = COVER_BYTES
	request.timeout = 10.0
	add_child(request)
	_covers[url] = request
	var generation := Thumbnails.generation
	request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray):
		_covers.erase(url)
		request.queue_free()
		if generation != Thumbnails.generation: return
		if result != HTTPRequest.RESULT_SUCCESS or code != 200: return
		var image := Image.new()
		if image.load_jpg_from_buffer(body) != OK and image.load_png_from_buffer(body) != OK and image.load_webp_from_buffer(body) != OK: return
		if Thumbnails.store(url, image):
			_cache_cover_for_rows(url, image)
			if visible: _draw())
	if request.request(url) != OK:
		_covers.erase(url)
		request.queue_free()

func _cancel_covers() -> void:
	reading_covers.cancel(platform)
	_folder_covers.cancel()
	for request in _covers.values():
		request.cancel_request()
		request.queue_free()
	_covers.clear()

## Recent entries of the kinds the active filter lists, on every page.
func _filtered_history() -> Array:
	return collections.home_rows().filter(func(row): return row.has("uri") and _visible_media_row(row))

func _recent_page_count() -> int:
	return maxi(1, ceili(float(_recent_count) / _recent_page_size()))

func _turn_recent_page(step: int) -> void:
	_recent_page = clampi(_recent_page + step, 0, _recent_page_count() - 1)
	scroll = 0.0
	_drag = {}
	_fling = 0.0
	refresh()

func _progress_on(parent: Node3D, ratio: float, center: Vector2, width: float) -> void:
	if ratio < 0.0: return
	var track := _quad(Vector2(width, 0.003), Vector3(center.x, center.y, 0.008), UiTheme.color("preview_track"), 14)
	parent.add_child(track)
	if ratio <= 0.0: return
	var filled := width * ratio
	parent.add_child(_quad(Vector2(filled, 0.003), Vector3(center.x - width * 0.5 + filled * 0.5, center.y, 0.009), ACCENT, 15))

func _media_row_button(target: int, row: Dictionary, centre: Vector2) -> void:
	if not archives.browsing and collections.managed(row):
		collections.draw_list_row(target - ROW_BASE, row, centre, _list); return
	var info := Presentation.info(row, catalog, section == Section.RECENT)
	var managing := not archives.browsing and file_actions.list_management()
	var status_text := str(info.status)
	var room := _row_reach() * 2.0
	var title_width := (0.76 if not status_text.is_empty() else 1.0) - (0.11 if managing else 0.0)
	if directory_music.song(row): title_width = minf(title_width, 0.87)
	if audio_import_mode: title_width = minf(title_width, 0.90)
	title_width += room
	var body := centre + Vector2(0.055 if managing else 0.0, 0)
	_button(target, _fit_title(str(row.title), "", title_width, 22), body, Vector2(1.13 if managing else 1.24, 0.098), bool(row.get("enabled", true)), "", false, _list)
	var selected := bool(row.get("experience_guide", false)) or file_actions.is_selected(row) or (str(row.get("uri", "")) == collections.reveal_uri and not collections.reveal_uri.is_empty())
	_lit(selected)
	var node: MeshInstance3D = _buttons.back().node
	var label: Label3D = node.get_child(0)
	var text_x := -0.435 if managing else -0.48
	label.position = Vector3(text_x, 0.023, 0.004)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if label.text != str(row.title): _tips[target] = str(row.title)
	if row.has("hover_tip"): _tips[target] = I18n.t(row.hover_tip)
	var glyph := _icon(str(row.get("icon", "video")), Vector3(-0.51 if managing else -0.565, 0, 0.004), 0.045, FOLDER if info.folder else _buttons.back().foreground, node)
	if row.has("library_cover") or row.has("experience_thumbnail") or row.has("folder_thumb_scope") or row.get("kind") in ["video", "image"]:
		_list_thumbnail(_buttons.back(), row, glyph)
	var subtitle_width := (0.76 if float(info.ratio) >= 0 else 1.02) - (0.11 if managing else 0.0) + room
	var subtitle := _label(_fit_title(str(info.subtitle), "", subtitle_width, 16), Vector3(text_x, -0.025, 0.004), 16, node)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; subtitle.modulate = MUTED
	if not status_text.is_empty():
		var status_label := _label(_fit_title(status_text, "", 0.28, 14), Vector3(0.525 if managing else 0.58, 0.022, 0.004), 14, node)
		status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; status_label.modulate = ACCENT
	if info.folder: _icon("next", Vector3(0.51 if managing else 0.565, 0, 0.004), 0.028, MUTED, node)
	_progress_on(node, float(info.ratio), Vector2(0.405 if managing else 0.46, -0.025), 0.24)
	directory_music.decorate(_buttons.back(), row)
	if not archives.browsing: file_actions.draw_checkbox(target, row, centre + Vector2(-0.575, 0))

func _list_thumbnail(button: Dictionary, row: Dictionary, glyph: MeshInstance3D) -> void:
	var area := _quad(Vector2(0.069, 0.039), glyph.position, Color.WHITE, 12)
	button.node.add_child(area)
	button.thumbnail_row = row
	button.thumbnail_area = area
	button.thumbnail_placeholder = glyph
	button.thumbnail_list = true
	area.visible = false
	_fill_thumbnail(_picture(row, false, button), button)

func _row_button(target: int, title: String, detail: String, icon: String, centre: Vector2, selected: bool, two_lines: bool = false, editing_url: bool = false) -> void:
	_button(target, _fit_title(title, "", 0.9 + _row_reach() * 2.0, TEXT_BODY), centre, Vector2(1.24, 0.098), true, "", false, _list)
	_lit(selected)
	var node: MeshInstance3D = _buttons.back().node
	var label: Label3D = node.get_child(0)
	label.position.x = -0.48
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	set_label_size(label, TEXT_BODY)
	_icon(icon, Vector3(-0.565, 0, 0.004), 0.045, _buttons.back().foreground, node)
	if editing_url or not detail.is_empty():
		if two_lines: label.position.y = 0.022
		var info := _label(_fit_title(detail, "", 1.04 + _row_reach() * 2.0, TEXT_AUX) if two_lines else detail,
			Vector3(-0.48, -0.025, 0.004) if two_lines else Vector3(0.58, 0, 0.004), TEXT_AUX, node)
		if two_lines: _buttons.back().row_detail = info
		info.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if two_lines else HORIZONTAL_ALIGNMENT_RIGHT
		info.modulate = MUTED
		if editing_url: system_text_input.mirror.draw(self, _buttons.back(), info, detail, 1.04, TEXT_AUX, system_text_input.editor)

## Entries of the side column draw as a rounded pill inside the area that takes the ray.
func _side_pill(button: Dictionary) -> void:
	var node: MeshInstance3D = button.node
	var size := Vector2(node.mesh.size.x - 0.03, minf(node.mesh.size.y, 0.078))
	node.mesh.size = size
	node.material_override.set_shader_parameter("surface_size", size)
	node.material_override.set_shader_parameter("corner_radius", 0.022)

## Navigation entry on the angled column: the current one is lit by colour, not a solid fill.
func _nav_button(target: int, text: String, icon: String, centre: Vector2, selected: bool, badge: String = "", height: float = 0.11) -> void:
	_button(target, text, centre, Vector2(0.36, height), true, "", false, _side)
	var button: Dictionary = _buttons.back()
	button.base_color = SELECTED if selected else Color(TILE, 0.0)
	_side_pill(button)
	if selected: _style_face(button.node, Finish.CURRENT_NAV)
	var node: MeshInstance3D = button.node
	var label: Label3D = node.get_child(0)
	label.position.x = -0.08
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = ACCENT if selected else button.foreground
	if selected: label.font = ui_bold_font()
	label.font_size = roundi(label.font_size * CAPTION_GROW)
	button["caption_grown"] = true
	if target == NAV_BASE + Section.LOCAL and section == Section.RECENT and _experience_browse_mode() and experience_seen_version < Experience.GUIDE_VERSION:
		node.add_child(_quad(Vector2.ONE * 0.014, Vector3(0.15, 0, 0.005), ACCENT, 13))
	if not badge.is_empty():
		var status := _label(badge, Vector3(0, 0, 0.004), 14, node)
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		status.modulate = MUTED
		var badge_width := FONT.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, status.font_size).x * status.pixel_size
		var title_width := label.font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
		var available := 0.243 - badge_width - 0.012
		if title_width > available:
			if _fit_label(label, available): button["whole_caption"] = text
			title_width = available
		status.position.x = label.position.x + title_width + 0.012
	_icon(icon, Vector3(-0.13, 0, 0.004), 0.05, ACCENT if selected else button.foreground, node)

func _about_info(title: String, detail: String) -> Dictionary:
	return {"title": title, "detail": detail, "icon": "info", "about_info": true}

func _prepare_version_history() -> bool:
	return release_notes.prepare(str(ProjectSettings.get_setting("application/config/version", "")), I18n.language, VersionHistory.device(platform))

func _reminder_version() -> String:
	if unread_from.is_empty(): return ""
	if not _prepare_version_history(): return release_notes.installed
	return release_notes.newest_unread(unread_from)

func _open_version_history() -> void:
	_prepare_version_history()
	_drag.clear()
	_fling = 0.0
	release_notes.open(self, unread_from)

func _desktop_license_text(id: String) -> String:
	if id == "cjk-brackets": return FileAccess.get_file_as_string("res://assets/fonts/LICENSE.txt")
	var index: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/licenses.json"))
	if not index is Array: return ""
	for item in index:
		if item.id == id:
			var text := ""
			for asset in item.get("assets", []):
				var path := ProjectSettings.globalize_path("res://../../third_party/" + str(asset))
				if FileAccess.file_exists(path): text += FileAccess.get_file_as_string(path) + "\n\n"
			return text
	return ""

func _engine_notices() -> String:
	var text := ""
	for component in Engine.get_copyright_info():
		text += str(component.get("name", "")) + "\n"
		for part in component.get("parts", []):
			text += "\n".join(part.get("copyright", [])) + "\n" + str(part.get("license", "")) + "\n\n"
	var licenses := Engine.get_license_info()
	for name in licenses:
		text += str(name) + "\n\n" + str(licenses[name]) + "\n\n"
	return text

func _draw_editor() -> void:
	var dlna_editor := section == Section.DLNA
	var compact_input := not _editor_text_context().is_empty()
	if compact_input: _set_backdrop(Vector2(1.46, 0.52), Vector2(0.13, 0.30))
	var fields := _editor_fields()
	var title := _label("DLNA" if dlna_editor else "SMB", Vector3(_title_x(), 0.46, 0.004), 24)
	title.font = ui_bold_font()
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	for i in fields.size():
		var value := str(_editor[fields[i]])
		var secret: bool = fields[i] == "password"
		var editing := i == _field and not _editor_busy()
		if secret and not _editor_revealed: value = "•".repeat(value.length())
		var centre := Vector2(0.025 if i == 0 else 0.665, 0.30) if dlna_editor else Vector2(-0.12 + (i % 2) * 0.64, 0.36 - (i / 2) * 0.115)
		if dlna_editor and i == 0 and value.is_empty() and not editing: value = "192.168.1.10"
		var field_width := (0.91 if i == 0 else 0.31) if dlna_editor else 0.62
		if secret:
			password_button(EDITOR_REVEAL, centre + Vector2(0.262, 0), 0.1, _editor_revealed, not _editor_busy())
			centre.x -= 0.055
			field_width -= 0.11
		var width := field_width - 0.10 if dlna_editor else field_width - 0.20
		_button(FIELD_BASE + i, "", centre, Vector2(field_width, 0.1), not _editor_busy(), "", i == _field)
		var node: MeshInstance3D = _buttons.back().node
		var label: Label3D = node.get_child(0)
		label.position = Vector3(-field_width * 0.5 + (0.04 if dlna_editor else 0.14), -0.012 if dlna_editor or not _modern_finish() else 0.0, 0.004)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if editing:
			system_text_input.mirror.draw(self, _buttons.back(), label, value, width, 21, system_text_input.editor if compact_input and system_text_input.active(_editor_text_context()) else null)
		elif secret:
			label.text = system_text_input.mirror.tail(self, value, width, 21) if not value.is_empty() else ("••••" if bool(_editor.has_password) else "")
		else: label.text = _fit_title(value, "", width, 21)
		var name := _label(I18n.t("IP address" if i == 0 else "Port") if dlna_editor else I18n.t(FIELD_NAMES[i]), Vector3(-field_width * 0.5 + 0.03, 0.02 if dlna_editor else 0.0, 0.004), 17, node)
		name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		name.modulate = UiTheme.color("editor_ink") if i == _field else MUTED
	if not compact_input:
		var layer: Array = SYMBOLS if _symbols else KEYS
		for r in layer.size():
			for c in 10:
				var character: String = layer[r][c]
				_button(KEY_BASE + r * 10 + c, character.to_upper() if _shift else character,
					Vector2(-0.38 + c * 0.126, 0.1 - r * 0.098), Vector2(0.115, 0.085))
		var y := 0.1 - 4 * 0.098
		_button(SHIFT, "⇧", Vector2(-0.32, y), Vector2(0.18, 0.085), true, "", _shift)
		_button(SYMBOL_LAYER, "#+=" if not _symbols else "abc", Vector2(-0.13, y), Vector2(0.18, 0.085), true, "", _symbols)
		_button(SPACE, "␣", Vector2(0.15, y), Vector2(0.34, 0.085))
		_button(BACKSPACE, "", Vector2(0.43, y), Vector2(0.18, 0.085), true, "backspace")
	var actions := 0.10 if compact_input else -0.44
	# QIYU shows no system IME in VR (system_text_input.gd).
	if not SystemTextInput.system_keyboard_hidden():
		_button(EDITOR_SYSTEM_KEYBOARD, I18n.t("System input method"), Vector2(-0.25, actions), Vector2(0.57, 0.08), not _editor_busy(), "", not _modern_finish())
	_button(SAVE, "", Vector2(0.73, actions), Vector2(0.18, 0.08), not _editor_busy() and not str(_editor.get("host", "")).strip_edges().is_empty() and (not dlna_editor or not str(_editor.port).strip_edges().is_empty()), "check", true)
	_button(CANCEL, "", Vector2(0.52, actions), Vector2(0.18, 0.08), true, "close")
	if not str(_editor.id).is_empty():
		_button(DELETE, I18n.t("Delete"), Vector2(0.24, actions), Vector2(0.24, 0.08), not _editor_busy())
	if dlna_editor and not status.is_empty():
		_label(I18n.t(status), Vector3(0.13, 0.195 if compact_input else -0.54, 0.004), 18)

# --- desktop preview helpers ----------------------------------------------------------------

func _activate_hit(hit: Dictionary) -> void:
	if int(hit.target) == SCROLLBAR:
		_scroll_to_bar(float(hit.point.y))
	else:
		if int(hit.target) in [RESTART_APP, QUIT_APP] and system_text_input.context.begins_with("proxy_"):
			network_settings.finish_edit()
			refresh()
		super(hit)

func move_focus(direction: int) -> void:
	if release_notes.opened:
		if not release_notes.entries.is_empty():
			var index := clampi(release_notes.selected + direction, 0, release_notes.entries.size() - 1)
			release_notes.list_offset = clampi(release_notes.list_offset, maxi(0, index - release_notes.LIST_SIZE + 1), index)
			release_notes.action(self, release_notes.VERSION_BASE + index)
		return
	if rows.is_empty():
		return
	focus_index = posmod(focus_index + direction, rows.size())
	var line := focus_index / _cols()
	scroll = clampf(float(line - _lines() + 1) if line >= _visible_line() + _lines() else minf(_visible_line(), line), 0.0, _max_scroll())
	_draw()

func activate_desktop() -> void:
	if release_notes.opened: return
	if visible and focus_index < rows.size():
		_choose(rows[focus_index])

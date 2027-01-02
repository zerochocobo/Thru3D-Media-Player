extends RefCounted
## One preferences object per player, never a second browser or playback session.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const LIGHT := "pearl"
const LayoutKey := "ui_layout"
const EditKey := "edit_player_toolbar"
const PhotoEditKey := "edit_photo_toolbar"
const CLASSIC := "classic"
const MODERN := "modern"
const LEGACY_BAR := ["video.volume", "video.subtitles", "video.previous", "video.next", "video.depth", "video.mode"]
const DEFAULT_BAR := ["video.music", "video.bookmarks", "video.favorite", "video.recenter", "video.picture", "video.screenshot", "video.record", "video.pip"]
const BAR_VERSION := 3
## Only upper-row shortcuts are movable. Core transport commands stay on the host. This is the order
## of More and of the editor, whose lines are GROUPS.
const ACTIONS := {
	"video.skip_back": ["back", "Seek backward"],
	"video.skip_forward": ["forward", "Seek forward"],
	"video.frame_back": ["frame_back", "Previous frame"],
	"video.frame_forward": ["frame_forward", "Next frame"],
	"video.reverse": ["play_back", "Reverse playback"],
	"video.bookmarks": ["bookmark", "Bookmarks"],
	"video.favorite": ["star", "Favorites"],
	"video.disc": ["disc", "Disc titles"],
	"video.set_preview": ["preview_set", "Set as preview picture"],
	"video.auto_preview": ["preview_auto", "Reset preview picture"],
	"video.music": ["music", "Music"],
	"video.mute": ["mute", "Mute"],
	"video.audio_next": ["audio_next", "Next audio track"],
	"video.subtitle_next": ["subtitle_next", "Next subtitle track"],
	"video.narration": ["subtitle_voice", "Subtitle narration"],
	"video.danmaku": ["danmaku", "Danmaku"],
	"video.picture": ["adjust", "Picture quality & color"],
	"video.grade_next": ["grade_next", "Next color preset"],
	"video.mirror": ["flip_horizontal", "Flip horizontally"],
	"video.rotate": ["photo_rotate", "Rotate clockwise"],
	"video.eyes": ["eyes", "Swap eyes"],
	"video.reset_view": ["reset", "Reset picture"],
	"video.recenter": ["recenter", "Recenter"],
	"video.recenter_head": ["recenter_head", "Recenter to head pose"],
	"video.turn_180": ["turn_around", "Turn 180° (360°)"],
	"video.space_lock": ["pin", "Space lock"],
	"video.pip": ["pip", "Picture in picture"],
	"video.screenshot": ["camera", "Take screenshot"],
	"video.record": ["record", "Record video"],
}
const GROUPS := [["Playback", 5], ["This video", 5], ["Audio and subtitles", 6], ["Picture", 6], ["View and capture", 7]]
## The image bar has the same eight places. The first two are the photo layout's: its icon and name, or
## its icon and the button for the next group or the way back. The other six are the user's.
const DEFAULT_PHOTO_BAR := ["photo.music", "photo.puzzle", "photo.recenter", "photo.favorite", "photo.rotate_right", "photo.save"]
const PHOTO_BAR_VERSION := 1
const PHOTO_ACTIONS := {
	"photo.music": ["music", "Music"],
	"photo.puzzle": ["puzzle", "Puzzle mode"],
	"photo.favorite": ["star", "Favorites"],
	"photo.save": ["download", "Save to Pictures"],
	"photo.color": ["grade_next", "Color & brightness"],
	"photo.rotate_left": ["photo_rotate_left", "Rotate counterclockwise"],
	"photo.rotate_right": ["photo_rotate", "Rotate clockwise"],
	"photo.mirror": ["flip_horizontal", "Flip horizontally"],
	"photo.eyes": ["eyes", "Swap eyes"],
	"photo.reset_view": ["reset", "Reset picture"],
	"photo.recenter": ["recenter", "Recenter"],
	"photo.turn_180": ["turn_around", "Turn 180° (360°)"],
	"photo.background": ["panorama", "Set as background"],
}
const PHOTO_GROUPS := [["Images", 4], ["Picture", 6], ["View", 3]]
## How large the main menu stands, from pulling one of its corners (corner_zoom.gd). At the largest the
## wide board is 69 degrees across from two metres and its text still has a Quest 3's own density.
const ZOOM_KEY := "library_zoom"
const ZOOM_LIMITS := Vector2(0.7, 1.3)
signal toolbar_changed
signal layout_changed
var layout := CLASSIC:
	set(value):
		var effective := MODERN if value == MODERN else CLASSIC
		if layout == effective: return
		layout = effective
		layout_changed.emit()
var toolbar: Array = DEFAULT_BAR.duplicate()
var photo_toolbar: Array = DEFAULT_PHOTO_BAR.duplicate()
var library_zoom := 1.0

func modern() -> bool:
	return layout == MODERN

func size_factor(library: bool) -> float:
	if not modern(): return 1.0
	return library_zoom if library else 0.86

## Scale around the panel centre, preserving the user's distance and the
## playback depth multiplier. Never feed a previously scaled pose in as new.
static func resized(pose: Transform3D, centre: Vector3, factor: float) -> Transform3D:
	if is_equal_approx(factor, 1.0): return pose
	var point := pose * centre
	pose.basis = pose.basis.scaled(Vector3.ONE * factor)
	pose.origin = point - pose.basis * centre
	return pose

func apply_theme(config: ConfigFile) -> bool:
	var choice := UiTheme.load_choice(config)
	var chosen := config.has_section_key("ui", UiTheme.KEY)
	if not modern():
		UiTheme.material = ""
		return UiTheme.use(choice, false)
	# Glass is only for those who ask for it: its words are more tiring to read than on a solid panel.
	var saved: Variant = config.get_value("ui", UiTheme.MATERIAL_KEY, UiTheme.SOLID)
	UiTheme.material = UiTheme.GLASS if saved is String and saved == UiTheme.GLASS else UiTheme.SOLID
	return UiTheme.use(choice if chosen else LIGHT, UiTheme.material == UiTheme.GLASS)

## Both hosts create fresh HDR options. Keep hints and values together.
func order_choices(row: Dictionary) -> Dictionary:
	if modern() and row.get("key") == "hdr_to_sdr" and row.choices.front().value == "on":
		row.choices.reverse()
	return row

## Icon and name of an action of either bar.
static func action(key: String) -> Array:
	return ACTIONS.get(key, PHOTO_ACTIONS.get(key, []))

static func normalize(keys: Variant, photo := false) -> Array:
	var usual := DEFAULT_PHOTO_BAR if photo else DEFAULT_BAR
	var known := PHOTO_ACTIONS if photo else ACTIONS
	if not keys is Array or keys.size() != usual.size(): return usual.duplicate()
	var result := []
	for key in keys:
		result.append(key if key is String and known.has(key) and not result.has(key) else "")
	return result

## Modern unless the user picked Classic (2026-12-25). The key is only written when a layout is
## chosen in Settings, so a profile without one never made that choice.
func restore_layout(config: ConfigFile) -> void:
	var saved: Variant = config.get_value("ui", "layout", MODERN)
	layout = CLASSIC if saved is String and saved == CLASSIC else MODERN

static func zoom_of(value: Variant) -> float:
	if not (value is float or value is int) or not is_finite(float(value)): return 1.0
	return clampf(float(value), ZOOM_LIMITS.x, ZOOM_LIMITS.y)

func restore(config: ConfigFile) -> void:
	restore_layout(config)
	library_zoom = zoom_of(config.get_value("ui", ZOOM_KEY, 1.0))
	var photo: Variant = config.get_value("ui", "photo_toolbar", {})
	photo_toolbar = normalize(photo.get("slots") if photo is Dictionary and photo.get("version") == PHOTO_BAR_VERSION else null, true)
	var saved: Variant = config.get_value("ui", "player_toolbar", {})
	toolbar = DEFAULT_BAR.duplicate()
	if saved is Dictionary and saved.get("version") in [1, 2, BAR_VERSION]:
		var slots: Variant = saved.get("slots")
		if saved.version != BAR_VERSION:
			if not slots is Array or slots.size() != 6: return
			if saved.version == 1 and slots == LEGACY_BAR: return
			slots = ["video.music"] + slots + ["" if slots.has("video.pip") else "video.pip"]
		toolbar = normalize(slots)

func store_toolbar(config: ConfigFile) -> void:
	config.set_value("ui", "player_toolbar", {"version": BAR_VERSION, "slots": toolbar.duplicate()})
	config.set_value("ui", "photo_toolbar", {"version": PHOTO_BAR_VERSION, "slots": photo_toolbar.duplicate()})

func apply_toolbar(keys: Array, photo := false) -> void:
	if not modern(): return
	if photo: photo_toolbar = normalize(keys, true)
	else: toolbar = normalize(keys)
	toolbar_changed.emit()

## Every build offers both.
func row() -> Dictionary:
	return {"title": I18n.t("Interface layout"), "key": LayoutKey, "value": layout,
		"choices": [{"value": CLASSIC, "label": "Classic layout"}, {"value": MODERN, "label": "Modern layout"}]}

func diagnostics(host: Node3D) -> Dictionary:
	var shown := "none"
	var page := "none"
	if is_instance_valid(host) and host.is_visible_in_tree():
		page = str(host.get_meta("ui_page", "shared"))
		shown = str(host.get_meta("ui_rendered", CLASSIC))
	return {"selected": layout, "rendered": shown, "page": page, "toolbar_version": BAR_VERSION,
		"custom_toolbar": toolbar != DEFAULT_BAR, "custom_photo_toolbar": photo_toolbar != DEFAULT_PHOTO_BAR}

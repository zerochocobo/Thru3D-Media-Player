extends RefCounted
## One preferences object per player, never a second browser or playback session.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const LIGHT := "pearl"
const LayoutKey := "ui_layout"
const EditKey := "edit_player_toolbar"
const CLASSIC := "classic"
const MODERN := "modern"
const LEGACY_BAR := ["video.volume", "video.subtitles", "video.previous", "video.next", "video.depth", "video.mode"]
const DEFAULT_BAR := ["video.music", "video.bookmarks", "video.favorite", "video.recenter", "video.picture", "video.screenshot", "video.record", "video.pip"]
const BAR_VERSION := 3
## Only upper-row shortcuts are movable. Core transport commands stay on the host.
const ACTIONS := {
	"video.music": ["music", "Music"],
	"video.bookmarks": ["bookmark", "Bookmarks"],
	"video.favorite": ["star", "Favorites"],
	"video.recenter": ["recenter", "Recenter"],
	"video.picture": ["adjust", "Picture quality & color"],
	"video.screenshot": ["camera", "Take screenshot"],
	"video.record": ["record", "Record video"],
	"video.danmaku": ["danmaku", "Danmaku"],
	"video.pip": ["pip", "Picture in picture"],
	"video.disc": ["disc", "Disc titles"],
}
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
	if modern() and not config.has_section_key("ui", UiTheme.KEY):
		choice = LIGHT
	return UiTheme.use(choice)

## Both hosts create fresh HDR options. Keep hints and values together.
func order_choices(row: Dictionary) -> Dictionary:
	if modern() and row.get("key") == "hdr_to_sdr" and row.choices.front().value == "on":
		row.choices.reverse()
	return row

static func normalize(keys: Variant) -> Array:
	if not keys is Array or keys.size() != DEFAULT_BAR.size(): return DEFAULT_BAR.duplicate()
	var result := []
	for key in keys:
		result.append(key if key is String and ACTIONS.has(key) and not result.has(key) else "")
	return result

func restore_layout(config: ConfigFile) -> void:
	var initial := MODERN if OS.has_feature("second_ui_test") else CLASSIC
	var saved: Variant = config.get_value("ui", "layout", initial)
	layout = saved if saved is String else CLASSIC

static func zoom_of(value: Variant) -> float:
	if not (value is float or value is int) or not is_finite(float(value)): return 1.0
	return clampf(float(value), ZOOM_LIMITS.x, ZOOM_LIMITS.y)

func restore(config: ConfigFile) -> void:
	restore_layout(config)
	library_zoom = zoom_of(config.get_value("ui", ZOOM_KEY, 1.0))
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

func apply_toolbar(keys: Array) -> void:
	if not modern(): return
	toolbar = normalize(keys)
	toolbar_changed.emit()

## Every build offers both; the modern one is a beta the user turns on (2026-12-23).
func row() -> Dictionary:
	return {"title": I18n.t("Interface layout"), "key": LayoutKey, "value": layout,
		"choices": [{"value": CLASSIC, "label": "Classic layout"}, {"value": MODERN, "label": "Modern (Beta)"}]}

func diagnostics(host: Node3D) -> Dictionary:
	var shown := "none"
	var page := "none"
	if is_instance_valid(host) and host.is_visible_in_tree():
		page = str(host.get_meta("ui_page", "shared"))
		shown = str(host.get_meta("ui_rendered", CLASSIC))
	return {"selected": layout, "rendered": shown, "page": page, "toolbar_version": BAR_VERSION,
		"custom_toolbar": toolbar != DEFAULT_BAR}

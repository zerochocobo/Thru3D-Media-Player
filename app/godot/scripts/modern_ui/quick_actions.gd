extends RefCounted
## Buttons of the modern bar for what a controller key can already do (controller_bindings.gd).
## Pressing one runs that same shortcut in main.gd, so the key and the button cannot drift apart;
## here a button only gets its look: the icon, whether it is on, its present value, and why it rests.
const I18n := preload("res://scripts/i18n.gd")
const SeekFeedback := preload("res://scripts/seek_feedback.gd")
const SeekStep := preload("res://scripts/seek_step.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const TARGET := 989680
const KEYS := ["video.skip_back", "video.skip_forward", "video.frame_back", "video.frame_forward",
	"video.mute", "video.audio_next", "video.subtitle_next", "video.narration",
	"video.grade_next", "video.mirror", "video.rotate", "video.eyes", "video.reset_view",
	"video.recenter_head", "video.turn_180", "video.space_lock", "video.reverse",
	"video.set_preview", "video.auto_preview"]
## Results that cannot be seen or heard for certain at once: the status line names them.
const SPOKEN := ["video.audio_next", "video.subtitle_next", "video.narration", "video.grade_next", "video.mirror", "video.eyes", "video.space_lock"]
## A button that moves on to the next one names what is chosen now by what it is a choice of.
const CHOICE_OF := {"video.audio_next": "Audio track", "video.subtitle_next": "Subtitles", "video.grade_next": "Picture quality & color"}
const PROJECTION_360 := 3
## In More whether the film can take it or not: resting there it says why. Looked for and gone, it seemed to be broken.
const ALWAYS := ["video.reverse", "video.set_preview"]
var menu: Node3D

func _init(owner: Node3D) -> void: menu = owner

static func owns(target: int) -> bool:
	return target >= TARGET and target < TARGET + KEYS.size()

static func targets() -> Dictionary:
	var result := {}
	for i in KEYS.size(): result[TARGET + i] = KEYS[i]
	return result

func _item(shortcut: String, enabled: bool, value := "", on := false, needs := "Unavailable for this video") -> Dictionary:
	return {"shortcut": shortcut, "enabled": enabled, "value": value, "on": on, "needs": needs}

func _switch(shortcut: String, enabled: bool, on: bool, needs := "Unavailable for this video") -> Dictionary:
	return _item(shortcut, enabled, I18n.t("On" if on else "Off"), on, needs)

func look(key: String) -> Dictionary:
	var state: Dictionary = menu._state
	var film: bool = state.get("has_video", false)
	var ready: Dictionary = state.get("bar_shortcuts", {})
	var projection := int(state.get("geometry", 0))
	match key:
		"video.skip_back", "video.skip_forward":
			var step := int(ready.get(SeekStep.KEY, SeekStep.DEFAULT)) * 1000
			var back := key == "video.skip_back"
			return _item("back10" if back else "forward10", menu._can_seek(), SeekFeedback.offset(-step if back else step))
		"video.frame_back": return _item("frame_back", film and ready.get("frame", false))
		"video.frame_forward": return _item("frame_forward", film and ready.get("frame", false))
		"video.reverse":
			var needs := str(ready.get("reverse", "Unavailable for this video"))
			return _switch("reverse", film and needs.is_empty(), state.get("reversing", false), needs)
		"video.set_preview":
			var wants := str(ready.get("preview", "Unavailable for this video"))
			return _item("set_preview", film and wants.is_empty(), "", film and ready.get("preview_chosen", false), wants)
		"video.auto_preview":
			return _item("auto_preview", film and ready.get("preview_chosen", false), "", false, "No preview picture of your own is set")
		"video.mute":
			return _switch("mute", menu._enabled("mute") and state.get("volume_writable", true), menu._volume_level() == 0)
		"video.audio_next":
			return _item("audio_next", menu._enabled("audio") and int(state.get("audio_tracks", 0)) > 1, _audio_name())
		"video.subtitle_next":
			return _item("subtitle_next", menu._enabled("subtitles") and not menu._subtitle_tracks().is_empty(), _subtitle_name())
		"video.narration": return _switch("narration_toggle", film and state.get("narration_available", false), menu._narration_on())
		"video.grade_next":
			return _item("grade_next", menu._enabled("color_grade"), I18n.t(str(state.get("color_grade", {}).get("preset", "Original"))))
		"video.mirror":
			var axes: Vector2i = state.get("mirror_axes", Vector2i.ZERO)
			return _switch("mirror_video" if projection == 0 else "mirror_immersive", film and not state.get("disc_menu_session", false), axes.x != 0)
		"video.rotate":
			return _item("rotate_right", film and projection == 0 and ready.get("rotate", false), "", false,
				"Unavailable for this video" if projection == 0 else "For flat video only")
		"video.eyes":
			return _item("eyes", menu._enabled("eyes"), menu._caption("eyes") if state.get("stereo", false) else "", state.get("swap_eyes", false), "For 3D video only")
		"video.reset_view": return _item("reset_video", film and ready.get("reset", false))
		"video.recenter_head": return _item("recenter_head", film and projection != 0, "", false, "For VR video only")
		"video.turn_180": return _item("turn_180_video", film and projection == PROJECTION_360, "", false, "For 360° video only")
		"video.space_lock": return _switch("space_lock_toggle", film and projection != 0, state.get("space_lock", false), "For VR video only")
	return {}

func _audio_name() -> String:
	for option in menu._state.get("audio_options", []):
		if int(option.value) == int(menu._state.get("audio_track_id", -1)): return I18n.t(str(option.label)) + str(option.get("suffix", ""))
	return ""

func _subtitle_name() -> String:
	var current := int(menu._state.get("subtitle_track", 0))
	for track in menu._subtitle_tracks():
		if int(track.get("id", 0)) == current: return menu._subtitle_label(track)
	return I18n.t("Off")

static func icon(key: String, item: Dictionary) -> String:
	if key == "video.mute" and item.enabled and not item.on: return "sound"
	return Prefs.action(key)[0]

## What stands now, in a line of its own: "Space lock: On", "Audio track: English".
static func value(key: String, item: Dictionary) -> String:
	return I18n.t(CHOICE_OF.get(key, Prefs.action(key)[1])) + ": " + str(item.value) if not str(item.value).is_empty() else ""

static func caption(key: String, item: Dictionary) -> String:
	var name := I18n.t(Prefs.action(key)[1])
	var now := value(key, item)
	if now.is_empty(): return name
	return name + "\n" + now if CHOICE_OF.has(key) else now

## Everything the drawn buttons depend on: a change redraws the bar.
func state_key() -> String:
	return str(keys().map(look))

## What the image bar has its own of (photo_actions.gd).
func keys() -> Array: return KEYS
func first() -> int: return TARGET
func shown() -> bool: return menu._state.get("has_video", false)

## An action the film cannot take stays out of More, but for the few in ALWAYS. In a place the user gave it, it rests there and
## says what it needs, so the other places do not move.
func draw() -> void:
	for i in keys().size():
		var key: String = keys()[i]
		var item := look(key)
		var placed: bool = menu.bar_keys().has(key) or menu._recent_action == first() + i and not menu._more
		if not item.enabled and not placed and not (key in ALWAYS and shown()): continue
		var tip := caption(key, item)
		if not item.enabled:
			tip = I18n.t(Prefs.action(key)[1])
			if shown(): tip += "\n" + I18n.t(item.needs)
		menu._round(first() + i, icon(key, item), Vector2(0, 0.215), 0.08, item.enabled, false, tip)
		if not item.enabled: menu._buttons.back()["hover_disabled"] = true
		elif item.on: menu._mark_active(menu._buttons.back())

func press(target: int) -> void:
	var key: String = KEYS[target - TARGET]
	var item := look(key)
	if not item.enabled: return
	menu.action_requested.emit("shortcut_" + item.shortcut)
	menu._state = menu._read_state()
	if key in SPOKEN: menu.show_favorite_feedback(value(key, look(key)))
	menu._refresh_action()

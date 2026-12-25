extends "res://scripts/modern_ui/quick_actions.gd"
## The image bar's buttons for what a controller key, the settings or the mode panel already do.
const PHOTO_TARGET := 989720
const PHOTO_KEYS := ["photo.color", "photo.rotate_left", "photo.rotate_right", "photo.mirror", "photo.eyes",
	"photo.reset_view", "photo.turn_180", "photo.background"]
const UNFIT := "Unavailable for this image"

static func owns(target: int) -> bool:
	return target >= PHOTO_TARGET and target < PHOTO_TARGET + PHOTO_KEYS.size()

static func targets() -> Dictionary:
	var result := {}
	for i in PHOTO_KEYS.size(): result[PHOTO_TARGET + i] = PHOTO_KEYS[i]
	return result

func keys() -> Array: return PHOTO_KEYS
func first() -> int: return PHOTO_TARGET
func shown() -> bool: return menu._state.get("has_image", false)

func look(key: String) -> Dictionary:
	var state: Dictionary = menu._state
	var image := shown()
	var flat := int(state.get("geometry", 0)) == 0
	var rotate: bool = image and state.get("bar_shortcuts", {}).get("rotate", false)
	match key:
		"photo.color": return _item("", image, I18n.t(str(state.get("color_grade", {}).get("preset", "Original"))), false, UNFIT)
		"photo.rotate_left": return _item("photo_rotate_left", rotate, "", false, UNFIT if flat else "Flat images only")
		"photo.rotate_right": return _item("photo_rotate_right", rotate, "", false, UNFIT if flat else "Flat images only")
		"photo.mirror":
			var axes: Vector2i = state.get("mirror_axes", Vector2i.ZERO)
			return _switch("mirror_photo", image and state.get("can_mirror", false), axes.x != 0, UNFIT if flat else "Flat images only")
		"photo.eyes": return _switch("", image and state.get("stereo", false), state.get("swap_eyes", false), "For 3D images only")
		"photo.reset_view": return _item("reset_photo", image, "", false, UNFIT)
		"photo.turn_180": return _item("turn_180_photo", image and int(state.get("geometry", 0)) == PROJECTION_360, "", false, "For 360° images only")
		"photo.background":
			var locked: bool = state.get("scene_locked", false)
			var busy: bool = state.get("photo_background_saving", false) or state.get("photo_background_applied", false)
			var issue := str(state.get("background_issue", ""))
			return _item("", image and state.get("can_background", false) and not busy and not locked, "", false,
				"Scene locked while in a room" if locked else "Background set" if state.get("photo_background_applied", false) else issue if not issue.is_empty() else UNFIT)
	return {}

func press(target: int) -> void:
	var key: String = PHOTO_KEYS[target - PHOTO_TARGET]
	var item := look(key)
	if not item.enabled: return
	match key:
		"photo.color": menu._activate(menu.PHOTO_COLOR); return
		"photo.eyes": menu.action_requested.emit("eyes")
		"photo.background": menu.action_requested.emit("global_background")
		_: menu.action_requested.emit("shortcut_" + item.shortcut)
	menu.refresh()

extends SceneTree
## The buttons of the modern bars that stand for controller shortcuts: each runs the shortcut of the same
## name in the real player, wherever it was put, and shows its state or says why it rests. A place the
## user filled never goes blank, and what is on is marked without the look of what is pointed at.
const Video := preload("res://scripts/mpv_video_display.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const Images := preload("res://scripts/modern_ui/photo.gd")
const Photo := preload("res://scripts/photo_display.gd")
const Quick := preload("res://scripts/modern_ui/quick_actions.gd")
const PhotoQuick := preload("res://scripts/modern_ui/photo_actions.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Editor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const I18n := preload("res://scripts/i18n.gd")
const Icons := preload("res://scripts/menu_icons.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const EMPTY := ["", "", "", "", "", "", "", ""]
var video_targets := Player.bar_targets()
var photo_targets := Images.bar_targets()
var checks := 0
var failures: Array[String] = []

class InputMain extends "res://scripts/main.gd":
	var ran := []
	func _ray(_hand: String) -> Variant: return null
	func _head_pose() -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _save_playback_adjustments() -> void: pass
	func _save_screen() -> void: pass
	func _place_menu(_menu: Node3D, _force: bool = false, _remember: bool = true) -> void: pass
	func _execute_shortcut(id: String, hand: String = "right_hand", amount: float = 1.0, delta: float = 1.0 / 72.0) -> void:
		ran.append(id)
		super(id, hand, amount, delta)

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok and message not in failures:
		failures.append(message)
		print("FAIL: ", message)

func target(menu: Node3D, id: int) -> Dictionary:
	for button in menu._buttons:
		if button.target == id and button.node.is_visible_in_tree(): return button
	return {}

func click(menu: Node3D, id: int) -> bool:
	var button := target(menu, id)
	if button.is_empty(): return false
	var from: Vector3 = button.node.to_global(Vector3(0, 0, 0.4))
	var along: Vector3 = -button.node.global_basis.z.normalized()
	var hit: Dictionary = menu.ray_hit(from, along)
	if hit.get("target") != id or not hit.get("enabled", false): return false
	menu.press_pointer("right_hand", from, along, true)
	menu.release_pointer("right_hand", from, along, true)
	return true

func id_of(key: String) -> int: return Quick.TARGET + Quick.KEYS.find(key)

func film(changes := {}) -> Dictionary:
	return Demo.video_state().merged({"mirror_axes": Vector2i.ZERO, "audio_tracks": 2, "audio_track_id": 1, "narration_available": true,
		"audio_options": [{"value": -1, "label": "Auto"}, {"value": 1, "label": "English", "suffix": " · 5.1"}, {"value": 2, "label": "Deutsch"}, {"value": 0, "label": "Off"}],
		"subtitle_options": [{"id": 4, "title": "Signs", "codec": "subrip"}], "color_grade": {"preset": "Warm"},
		"bar_shortcuts": {"reverse": "", "frame": true, "rotate": true, "reset": true, "seek_step_seconds": 5, "preview": "", "preview_chosen": true}}, true).merged(changes, true)

func registry() -> void:
	var known := Bindings.new()
	var menu := Player.new()
	menu._state = film()
	var total := 0
	for group in Prefs.GROUPS: total += int(group[1])
	check(total == Prefs.ACTIONS.size(), "the editor's lines hold every action")
	check(video_targets.size() == Prefs.ACTIONS.size() and Prefs.ACTIONS.keys().all(func(key): return video_targets.values().has(key)), "every action has one target")
	check(Editor.ACTION + Prefs.ACTIONS.size() <= Editor.EMPTY, "the editor's targets do not run into its commands")
	var icons := {}
	for key in Prefs.ACTIONS:
		check(Icons.PATHS.has(Prefs.ACTIONS[key][0]), "icon of " + key)
		check(not icons.has(Prefs.ACTIONS[key][0]), "own icon for " + key)
		icons[Prefs.ACTIONS[key][0]] = true
	for key in Quick.KEYS:
		if key == "video.reverse": continue # a key only plays backwards while it is held; the button keeps it going
		check(not known.definition(menu.quick.look(key).shortcut).is_empty(), key + " names a controller shortcut")
	menu.free()

func placed() -> void:
	var menu := Player.new()
	var state := [film()]
	menu.state_provider = func(): return state[0]
	menu.favorite_provider = func(): return {"enabled": true}
	menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	var events := []
	menu.action_requested.connect(func(operation): events.append(operation))
	var flat := ["video.rotate"]
	var vr := ["video.recenter_head", "video.space_lock"]
	var needs := {"video.rotate": "For flat video only", "video.eyes": "For 3D video only", "video.turn_180": "For 360° video only",
		"video.recenter_head": "For VR video only", "video.space_lock": "For VR video only"}
	for case in [["flat", {}], ["flat 3D", {"stereo": true}], ["VR180", {"geometry": 1, "stereo": true}], ["360", {"geometry": 3}], ["no film", {"has_video": false}]]:
		state[0] = film(case[1])
		var projection := int(state[0].get("geometry", 0))
		for key in Quick.KEYS:
			var name: String = case[0] + " " + key
			var able: bool = case[0] != "no film" and (key not in flat or projection == 0) and (key not in vr or projection != 0) \
				and (key != "video.eyes" or state[0].get("stereo", false)) and (key != "video.turn_180" or projection == 3)
			var id := id_of(key)
			var slots := EMPTY.duplicate()
			slots[2] = key
			menu.ui_prefs.toolbar = slots
			menu._reset_navigation(); menu._forget_recent(); menu.refresh()
			var button := target(menu, id)
			check(not button.is_empty() and button.enabled == able and is_equal_approx(button.rect.get_center().x, Editor.SLOT_X[2]), name + " keeps its place")
			if not able:
				check(button.get("hover_disabled", false) and not click(menu, id) and events.is_empty(), name + " rests")
				if case[0] != "no film": check(menu._tips[id].ends_with(I18n.t(needs[key])), name + " says why: " + menu._tips[id])
			else:
				var wanted: String = "shortcut_" + menu.quick.look(key).shortcut
				check(click(menu, id) and events == [wanted], name + " runs from the bar")
				events.clear()
			menu.ui_prefs.toolbar = EMPTY.duplicate()
			menu._reset_navigation(); menu._forget_recent(); menu.refresh()
			check(target(menu, id).is_empty(), name + " is not on a bar without it")
			menu._activate(Player.MORE)
			check(target(menu, id).is_empty() != able, name + " in More only where it works")
			if not able: continue
			check(click(menu, id) and events.size() == 1 and not menu._more, name + " runs from More")
			check(is_equal_approx(target(menu, id).get("rect", Rect2()).get_center().x, Editor.RECENT_X), name + " stays at hand after More")
			check(click(menu, id) and events.size() == 2 and events[0] == events[1], name + " runs again at once")
			events.clear()
	# Reverse playback is looked for in More: where the film cannot take it, it rests there and says why.
	for why in ["For files on this headset or an SMB share only", ""]:
		state[0] = film({"bar_shortcuts": {"reverse": why} if not why.is_empty() else {}})
		menu.ui_prefs.toolbar = EMPTY.duplicate()
		menu._reset_navigation(); menu._forget_recent(); menu.refresh()
		check(target(menu, id_of("video.reverse")).is_empty(), "reverse is not on a bar without it")
		menu._activate(Player.MORE)
		var button := target(menu, id_of("video.reverse"))
		check(not button.is_empty() and not button.enabled and button.get("hover_disabled", false), "reverse rests in More: " + why)
		check(menu._tips[id_of("video.reverse")].ends_with(I18n.t(why if not why.is_empty() else "Unavailable for this video")), "and says why: " + str(menu._tips.get(id_of("video.reverse"))))
		check(not click(menu, id_of("video.reverse")) and events.is_empty(), "pressed, it does nothing")
	# A preview can be taken back only where the user set one, and a film that cannot give one says why.
	for case in [[{"preview": "", "preview_chosen": false}, true, false], [{"preview": "This video's poster comes from its server"}, false, false]]:
		state[0] = film({"bar_shortcuts": case[0]})
		var slots := EMPTY.duplicate(); slots[0] = "video.set_preview"; slots[1] = "video.auto_preview"
		menu.ui_prefs.toolbar = slots
		menu._reset_navigation(); menu._forget_recent(); menu.refresh()
		check(target(menu, id_of("video.set_preview")).enabled == case[1] and target(menu, id_of("video.auto_preview")).enabled == case[2], "the preview buttons rest where they cannot act: " + str(case[0]))
		if not case[1]: check(menu._tips[id_of("video.set_preview")].ends_with(I18n.t(case[0].preview)), "and say why: " + str(menu._tips[id_of("video.set_preview")]))
		check(menu._tips[id_of("video.auto_preview")].ends_with(I18n.t("No preview picture of your own is set")), "nothing to take back")
		menu.ui_prefs.toolbar = EMPTY.duplicate()
		menu._reset_navigation(); menu._forget_recent(); menu.refresh(); menu._activate(Player.MORE)
		check(target(menu, id_of("video.set_preview")).get("enabled", false) == case[1] and not target(menu, id_of("video.set_preview")).is_empty(), "looked for in More, it is there either way")
		if not case[1]: check(menu._tips[id_of("video.set_preview")].ends_with(I18n.t(case[0].preview)), "and says why there")
	# A place at hand that cannot act for a moment stays under the ray.
	state[0] = film()
	menu.ui_prefs.toolbar = EMPTY.duplicate()
	menu._reset_navigation(); menu.refresh(); menu._activate(Player.MORE)
	click(menu, id_of("video.frame_forward"))
	state[0] = film({"bar_shortcuts": {}})
	menu.refresh_values()
	check(not target(menu, id_of("video.frame_forward")).is_empty(), "the recent step waits in its place")
	state[0] = film()
	menu.refresh_values()
	check(target(menu, id_of("video.frame_forward")).get("enabled", false), "and is back with the film")
	# States: marked like a chosen page, and redrawn when a key changed them.
	for case in [["video.mute", {"volume": 0}], ["video.mirror", {"mirror_axes": Vector2i(1, 0)}], ["video.space_lock", {"geometry": 1, "space_lock": true}],
			["video.eyes", {"stereo": true, "swap_eyes": true}], ["video.narration", {"narration_enabled": true}], ["video.reverse", {"reversing": true}],
			["video.set_preview", {"bar_shortcuts": {"preview": "", "preview_chosen": true}}]]:
		var slots := EMPTY.duplicate()
		slots[0] = case[0]
		menu.ui_prefs.toolbar = slots
		menu._reset_navigation(); menu._forget_recent()
		var before: Dictionary = case[1].duplicate()
		for key in before:
			if key not in ["geometry", "stereo"]: before.erase(key)
		if case[0] == "video.set_preview": before = {"bar_shortcuts": {"preview": "", "preview_chosen": false}}
		state[0] = film(before)
		menu.refresh()
		check(target(menu, id_of(case[0])).base_color.a == 0.0, case[0] + " is quiet while off")
		state[0] = film(case[1])
		menu.refresh_values()
		marked(menu, id_of(case[0]), case[0])
	check(menu.quick.icon("video.mute", {"enabled": true, "on": true}) == "mute" and menu.quick.icon("video.mute", {"enabled": true, "on": false}) == "sound", "mute shows the sound as it is")
	state[0] = film({"geometry": 1})
	menu._read_state(); menu.refresh()
	for pair in [["video.audio_next", "Next audio track\nAudio track: English · 5.1"], ["video.skip_back", "Seek backward: −00:05"], ["video.grade_next", "Next color preset\nPicture quality & color: Warm"],
			["video.space_lock", "Space lock: Off"], ["video.frame_back", "Previous frame"]]:
		check(menu.quick.caption(pair[0], menu.quick.look(pair[0])) == pair[1], pair[0] + " tip: " + menu.quick.caption(pair[0], menu.quick.look(pair[0])))
	# The result a viewer cannot see is named in the status line, as it is after the change.
	var turn_on := func(operation):
		if operation == "shortcut_space_lock_toggle": state[0].space_lock = true
	menu.action_requested.connect(turn_on)
	var slots := EMPTY.duplicate()
	slots[7] = "video.space_lock"
	menu.ui_prefs.toolbar = slots
	menu.refresh()
	click(menu, id_of("video.space_lock"))
	check(menu._status.text == "Space lock: On" and target(menu, id_of("video.space_lock")).has("on_mark"), "the new state is named: " + menu._status.text)
	# The classic bar stays as it was.
	menu.ui_prefs.layout = "classic"
	menu.refresh()
	check(not menu._buttons.any(func(button): return Quick.owns(button.target)), "no shortcut buttons on the classic bar")
	menu.free()

## The mark of a function that is on: the accent and a dot, on the face of any other button.
func marked(menu: Node3D, id: int, name: String) -> void:
	var button := target(menu, id)
	check(button.has("on_mark") and button.base_color.a == 0.0, name + " is marked while on")
	if not button.has("on_mark"): return
	var icon: MeshInstance3D = button.node.get_child(1)
	var dot: MeshInstance3D = button.on_mark
	check(icon.material_override.albedo_color == menu.ACCENT and dot.material_override.albedo_color == menu.ACCENT, name + " has the accent")
	check(dot.position.y + dot.mesh.size.y * 0.5 <= icon.position.y - icon.mesh.size.y * 0.36 and dot.position.y - dot.mesh.size.y * 0.5 >= -button.node.mesh.size.y * 0.5, name + " has its dot under the icon")

func face(menu: Node3D, id: int) -> Color:
	return target(menu, id).node.material_override.get_shader_parameter("surface_color")

## Every place the user filled shows its button, able or resting, whatever is playing.
func filled(menu: Node3D, keys: Array, places: Array, targets: Dictionary, name: String) -> void:
	for i in keys.size():
		if keys[i].is_empty(): continue
		var id: int = targets.find_key(keys[i])
		var shown: Array = menu._buttons.filter(func(button): return button.target == id and button.node.is_visible_in_tree())
		check(shown.size() == 1 and is_equal_approx(shown[0].rect.get_center().x, places[i]) and is_equal_approx(shown[0].rect.get_center().y, 0.215), "%s keeps %s in place %d" % [name, keys[i], i])
		if shown.is_empty() or shown[0].enabled: continue
		var ink: Color = shown[0].node.get_child(1).material_override.albedo_color
		check(ink == menu.MUTED and not shown[0].has("on_mark"), "%s greys %s" % [name, keys[i]])
		check(not str(menu._tips.get(id, "")).is_empty(), "%s names %s" % [name, keys[i]])
		check(not click(menu, id), "%s rests %s" % [name, keys[i]])

func resting() -> void:
	var menu := Player.new()
	var state := [film()]
	menu.state_provider = func(): return state[0]
	menu.favorite_provider = func(): return {"enabled": state[0].get("has_video", false)}
	menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	var events := []
	menu.action_requested.connect(func(operation): events.append(operation))
	var bars := [Prefs.DEFAULT_BAR]
	for at in range(0, Prefs.ACTIONS.size(), 8):
		var keys: Array = Prefs.ACTIONS.keys().slice(at, at + 8)
		keys.resize(8)
		bars.append(keys.map(func(key): return "" if key == null else key))
	for case in [["plain film", {}], ["everything on", Demo.extra_actions().merged({"disc_menu_available": true, "capture": {"available": true, "ready": true}})],
			["recording", {"capture": {"available": true, "recording": true, "duration_ms": 1000}}], ["mirrored phone", {"cast": {"live_mirror": true}}], ["unseekable", {"seekable": false}],
			["no picture tools", {"picture_quality_supported": false, "capture": {}, "audio_play_during_video": false}], ["VR film", {"geometry": 1, "stereo": true}], ["no film", {"has_video": false}]]:
		state[0] = film(case[1])
		for keys in bars:
			menu.ui_prefs.toolbar = keys.duplicate()
			menu._reset_navigation(); menu._forget_recent(); menu.refresh()
			filled(menu, keys, Editor.SLOT_X, video_targets, case[0])
	# The two that needed something off: More leaves them out, and a filled place says what it is.
	state[0] = film({"audio_play_during_video": false, "danmaku": {"available": false}})
	menu.ui_prefs.toolbar = ["video.music", "video.danmaku", "video.disc", "", "", "", "", ""]
	menu._reset_navigation(); menu.refresh()
	check(menu._tips[menu.MUSIC_OPEN] == "Music\nPlay music during video: Off", "music says what turns it on: " + str(menu._tips.get(menu.MUSIC_OPEN)))
	check(menu._tips[menu.DANMAKU_OPEN] == "Danmaku\nUnavailable for this video", "danmaku says why: " + str(menu._tips.get(menu.DANMAKU_OPEN)))
	menu.ui_prefs.toolbar = EMPTY.duplicate()
	menu._reset_navigation(); menu.refresh(); menu._activate(Player.MORE)
	for id in [menu.MUSIC_OPEN, menu.DANMAKU_OPEN]: check(target(menu, id).is_empty(), "More has nothing that cannot be used")
	# Favourite, music and comments are on without a panel of theirs being open.
	state[0] = film(Demo.extra_actions())
	menu.favorite_provider = func(): return {"enabled": true, "selected": true}
	menu.ui_prefs.toolbar = ["video.music", "video.danmaku", "video.favorite", "video.pip", "", "", "", ""]
	menu._reset_navigation(); menu.refresh()
	for id in [menu.MUSIC_OPEN, menu.DANMAKU_OPEN, menu.FAVORITE]: marked(menu, id, "on %d" % id)
	menu._activate(menu.DANMAKU_OPEN)
	check(target(menu, menu.DANMAKU_OPEN).base_color == menu.SELECTED, "the button whose panel is open is filled")
	menu.free()

## The picture button says that quality mode is on, in both layouts, and looks no different under the ray.
func quality() -> void:
	for layout in ["classic", "modern"]:
		var menu := Player.new()
		var state := film({"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": false})
		menu.state_provider = func(): return state
		menu.favorite_provider = func(): return {"enabled": true}
		menu.ui_prefs.layout = layout
		root.add_child(menu)
		menu.visible = true
		menu.set_process(false)
		menu._layout_eye = Vector3(0, 0, 1.6)
		menu.refresh()
		var id: int = menu.PICTURE_OPEN
		var looks := {}
		for on in [false, true]:
			state.picture_quality = on
			menu._reset_navigation()
			menu.refresh_values()
			var button := target(menu, id)
			var icon: MeshInstance3D = button.node.get_child(1)
			check(button.has("on_mark") == on, "%s quality mark follows the mode %s" % [layout, on])
			check((icon.material_override.albedo_color == menu.ACCENT) == on, "%s quality icon %s" % [layout, on])
			check(("Picture quality mode: On" in menu._tips[id]) == on, "%s quality tip %s" % [layout, on])
			looks[on] = [face(menu, id)]
			menu._hover = {"right_hand": id}; menu._update_highlights()
			looks[on].append(face(menu, id))
			check(target(menu, id).has("on_mark") == on and icon.material_override.albedo_color != face(menu, id), "%s quality icon shows under the ray" % layout)
			menu._hover = {}; menu._update_highlights()
			check(face(menu, id) == looks[on][0], "%s quality face comes back" % layout)
		check(looks[true] == looks[false] and looks[true][0] != looks[true][1], "%s: pointing at the picture button looks the same on and off" % layout)
		menu._activate(id)
		check(menu.editing_picture() and target(menu, id).has("on_mark"), layout + " mark stays with the panel open")
		menu._reset_navigation()
		state.picture_quality_available = false
		menu.refresh_values()
		check(not target(menu, id).has("on_mark"), layout + " no mark where the film cannot have it")
		menu.free()

func image(changes := {}) -> Dictionary:
	return Demo.photo_state().merged({"layout": 0, "geometry": 0, "can_mirror": true, "mirror_axes": Vector2i.ZERO, "color_grade": {"preset": "Warm"}, "bar_shortcuts": {"rotate": true}}, true).merged(changes, true)

## The image bar: the layout in the first two places, six for the user, More and the last one used.
func images() -> void:
	var menu := Images.new()
	var state := [image()]
	menu.state_provider = func(): return state[0]
	menu.favorite_provider = func(): return {"enabled": state[0].get("has_image", false)}
	menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	var total := 0
	for group in Prefs.PHOTO_GROUPS: total += int(group[1])
	check(total == Prefs.PHOTO_ACTIONS.size() and photo_targets.size() == total and Prefs.PHOTO_ACTIONS.keys().all(func(key): return photo_targets.values().has(key)), "every image action has one line and one target")
	for key in Prefs.PHOTO_ACTIONS: check(Icons.PATHS.has(Prefs.PHOTO_ACTIONS[key][0]) and not Prefs.ACTIONS.has(key), "icon of " + key)
	var known := Bindings.new()
	for key in PhotoQuick.PHOTO_KEYS:
		var shortcut: String = menu.quick.look(key).get("shortcut", "")
		if not shortcut.is_empty(): check(known.definition(shortcut).get("scope") == "photo", key + " names an image shortcut")
	var places: Array = Editor.SLOT_X.slice(2)
	var bars := [Prefs.DEFAULT_PHOTO_BAR]
	for at in [0, 6, 12]:
		var keys: Array = Prefs.PHOTO_ACTIONS.keys().slice(at, at + 6)
		keys.resize(6)
		bars.append(keys.map(func(key): return "" if key == null else key))
	for case in [["picture", {}], ["wall", {"layout": 2}], ["fragments", {"layout": 3}], ["magazine", {"layout": 4}], ["beside", {"layout": 1}], ["one out of the wall", {"layout": 2, "gallery_focus": 1}], ["portrait", {"portrait_requested": true}],
			["360", {"geometry": 3, "can_background": true}], ["3D", {"stereo": true}], ["loading", {"has_image": false, "loading": true}], ["nothing", {"has_image": false, "count": 0}], ["saved", {"pictures_save": {"state": "saved"}}], ["cannot save", {"can_save_pictures": false}]]:
		state[0] = image(case[1])
		for keys in bars:
			menu.ui_prefs.photo_toolbar = keys.duplicate()
			menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh()
			filled(menu, keys, places, photo_targets, "image " + case[0])
			var layout := target(menu, menu.PHOTO_LAYOUT)
			var second := target(menu, menu.PHOTO_RETURN)
			if second.is_empty(): second = target(menu, menu.PHOTO_SHUFFLE)
			if case[0] in ["wall", "fragments", "one out of the wall", "portrait"]:
				check(is_equal_approx(layout.rect.get_center().x, Editor.SLOT_X[0]) and not second.is_empty() and is_equal_approx(second.rect.get_center().x, Editor.SLOT_X[1]), case[0] + " shares the layout's two places")
			else:
				check(second.is_empty() and layout.rect.position.x >= Editor.SLOT_X[0] - 0.05 and layout.rect.end.x <= Editor.SLOT_X[1] + 0.05 and layout.rect.size.x > 0.17, case[0] + " fills both places with the layout's name")
			var row: Array = menu._buttons.filter(func(button): return button.node.is_visible_in_tree() and is_equal_approx(button.rect.get_center().y, 0.215))
			for i in row.size():
				for j in i: check(not row[i].rect.intersects(row[j].rect.grow(-0.0005)), "%s keeps %d clear of %d" % [case[0], row[i].target, row[j].target])
	# The strength rail hides Next group on a wall: its place rests rather than going blank.
	state[0] = image({"layout": 2})
	menu.ui_prefs.photo_toolbar = Prefs.DEFAULT_PHOTO_BAR.duplicate()
	menu._reset_navigation(); menu.refresh()
	menu._depth_open = true; menu.refresh()
	check(not target(menu, menu.PHOTO_SHUFFLE).is_empty() and not target(menu, menu.PHOTO_SHUFFLE).enabled, "next group rests beside the strength rail")
	# Each runs once from its place, from More and from the place at hand.
	var events := []
	menu.action_requested.connect(func(operation): events.append(operation))
	var sends := {"photo.music": "music_open", "photo.puzzle": "photo_puzzle", "photo.save": "save_pictures", "photo.rotate_left": "shortcut_photo_rotate_left", "photo.rotate_right": "shortcut_photo_rotate_right",
		"photo.mirror": "shortcut_mirror_photo", "photo.eyes": "eyes", "photo.reset_view": "shortcut_reset_photo", "photo.recenter": "recenter", "photo.turn_180": "shortcut_turn_180_photo", "photo.background": "global_background"}
	for key in Prefs.PHOTO_ACTIONS:
		state[0] = image({"photo.eyes": {"stereo": true}, "photo.turn_180": {"geometry": 3}, "photo.background": {"geometry": 3, "can_background": true}}.get(key, {}))
		var id: int = photo_targets.find_key(key)
		for path in ["place", "more"]:
			menu.ui_prefs.photo_toolbar = ["", "", key if path == "place" else "", "", "", ""]
			menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh()
			events.clear()
			if path == "more":
				check(target(menu, id).is_empty(), key + " is not on a bar without it")
				check(click(menu, menu.Transport.MORE) and menu._more, "More opens")
			check(click(menu, id), "%s from its %s" % [key, path])
			if key == "photo.color": check(menu._adjustment == "color_grade" and not menu.tools_open(), "colour opens the image's own panel from %s: %s %d" % [path, menu._adjustment, menu.section])
			elif sends.has(key): check(events == [sends[key]], "%s sends %s from %s: %s" % [key, sends[key], path, events])
			if path == "place" or key == "photo.color": continue
			check(not menu._more and is_equal_approx(target(menu, id).get("rect", Rect2()).get_center().x, Editor.RECENT_X), key + " stays at hand after More")
	# What cannot be used says why, and stays out of More.
	var reasons := {"photo.eyes": "For 3D images only", "photo.turn_180": "For 360° images only", "photo.background": "Unavailable for this image"}
	state[0] = image()
	for key in reasons:
		menu.ui_prefs.photo_toolbar = [key, "", "", "", "", ""]
		menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh()
		check(menu._tips[photo_targets.find_key(key)].ends_with("\n" + reasons[key]), key + " says why: " + menu._tips[photo_targets.find_key(key)])
		menu.ui_prefs.photo_toolbar = ["", "", "", "", "", ""]
		menu.refresh(); menu._activate(menu.Transport.MORE)
		check(target(menu, photo_targets.find_key(key)).is_empty(), key + " not in More")
	state[0] = image({"geometry": 3, "bar_shortcuts": {"rotate": false}, "can_mirror": false})
	menu.ui_prefs.photo_toolbar = ["photo.rotate_left", "photo.mirror", "", "", "", ""]
	menu._reset_navigation(); menu.refresh()
	for case in [["photo.rotate_left", "Flat images only"], ["photo.mirror", "Unavailable for this image"]]:
		check(menu._tips[photo_targets.find_key(case[0])].ends_with("\n" + case[1]), case[0] + " says why: " + menu._tips[photo_targets.find_key(case[0])])
	# States.
	state[0] = image({"mirror_axes": Vector2i(1, 0), "stereo": true, "swap_eyes": true, "audio_active": true})
	menu.favorite_provider = func(): return {"enabled": true, "selected": true}
	menu.ui_prefs.photo_toolbar = ["photo.mirror", "photo.eyes", "photo.favorite", "photo.music", "", ""]
	menu._reset_navigation(); menu.refresh()
	for key in ["photo.mirror", "photo.eyes", "photo.favorite", "photo.music"]: marked(menu, photo_targets.find_key(key), key)
	# Edit, cancel, apply, default; Back leaves the editor first and More next.
	var saves := [0]
	menu.ui_prefs.toolbar_changed.connect(func(): saves[0] += 1)
	menu.ui_prefs.photo_toolbar = Prefs.DEFAULT_PHOTO_BAR.duplicate()
	menu._reset_navigation(); menu.refresh()
	menu._activate(menu.Transport.MORE)
	check(menu.navigate_back() and not menu._more and menu.visible, "Back closes More first")
	menu._activate(menu.Transport.MORE); click(menu, menu.Transport.EDIT)
	check(menu.toolbar_editor.opened() and menu.toolbar_editor.photo and menu.tools_open(), "More leads to the image bar's editor")
	click(menu, Editor.SLOT); click(menu, Editor.ACTION + Prefs.PHOTO_ACTIONS.keys().find("photo.mirror"))
	check(menu.navigate_back() and not menu.toolbar_editor.opened() and saves[0] == 0 and menu.ui_prefs.photo_toolbar == Prefs.DEFAULT_PHOTO_BAR, "Back drops the draft")
	menu._activate(menu.Transport.MORE); click(menu, menu.Transport.EDIT)
	click(menu, Editor.SLOT); click(menu, Editor.ACTION + Prefs.PHOTO_ACTIONS.keys().find("photo.mirror"))
	click(menu, Editor.SLOT + 1); click(menu, Editor.EMPTY)
	click(menu, Editor.APPLY)
	check(menu.ui_prefs.photo_toolbar == ["photo.mirror", ""] + Prefs.DEFAULT_PHOTO_BAR.slice(2) and saves[0] == 1 and menu.ui_prefs.toolbar == Prefs.DEFAULT_BAR, "Done keeps the image bar and leaves the video bar")
	var config := ConfigFile.new()
	menu.ui_prefs.store_toolbar(config)
	var again := Prefs.new()
	config.set_value("ui", "layout", "modern")
	again.restore(config)
	check(again.photo_toolbar == menu.ui_prefs.photo_toolbar, "the image bar comes back after a restart")
	config.set_value("ui", "photo_toolbar", {"version": 1, "slots": ["photo.mirror", "photo.mirror", "video.pip", 4, "", "photo.save"]})
	again.restore(config)
	check(again.photo_toolbar == ["photo.mirror", "", "", "", "", "photo.save"], "a damaged image bar keeps what is sound")
	config.erase_section_key("ui", "photo_toolbar")
	again.restore(config)
	check(again.photo_toolbar == Prefs.DEFAULT_PHOTO_BAR and again.toolbar == Prefs.DEFAULT_BAR, "an older profile starts with the usual image bar")
	menu._activate(menu.Transport.MORE); click(menu, menu.Transport.EDIT); click(menu, Editor.RESET); click(menu, Editor.APPLY)
	check(menu.ui_prefs.photo_toolbar == Prefs.DEFAULT_PHOTO_BAR, "the default comes back")
	# Names in every language.
	state[0] = image({"geometry": 3, "stereo": true, "can_background": true})
	for language in I18n.ids():
		I18n.use(language)
		menu.ui_prefs.photo_toolbar = ["", "", "", "", "", ""]
		menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh(); menu._activate(menu.Transport.MORE)
		var shown: Array = menu._overflow.values()
		check(shown.size() == Prefs.PHOTO_ACTIONS.size() and menu._overflow_bounds.size.y <= 0.55, "%s More has everything: %d, %s" % [language, shown.size(), menu._overflow_bounds.size])
		for i in shown.size():
			fits(menu, shown[i], language + " image More " + menu._overflow.keys()[i])
			check(menu._overflow_bounds.grow(0.001).encloses(shown[i].rect), language + " inside the image More")
		menu._activate(menu.Transport.EDIT); menu._activate(Editor.SLOT)
		for i in Prefs.PHOTO_ACTIONS.size():
			var tile := target(menu, Editor.ACTION + i)
			fits(menu, tile, language + " image editor " + Prefs.PHOTO_ACTIONS.keys()[i])
			check(Rect2(-Editor.PHOTO_BOARD * 0.5, Editor.PHOTO_BOARD).encloses(tile.rect), language + " inside the image editor")
		menu._activate(Editor.CANCEL)
		for layout in [0, 1, 4]:
			state[0] = image({"layout": layout, "geometry": 3, "stereo": true, "can_background": true})
			menu.refresh()
			var strip := target(menu, menu.PHOTO_LAYOUT)
			var caption: Label3D = strip.node.get_child(0)
			var half := 0.0
			for line in caption.text.split("\n"): half = maxf(half, caption.font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size).x * caption.pixel_size * 0.5)
			check(not caption.text.contains("…") and caption.position.x + half <= strip.rect.size.x * 0.5 - 0.004 and caption.position.x - half >= strip.node.get_child(1).position.x + 0.012, "%s layout %d is named in its two places: %s" % [language, layout, caption.text.replace("\n", "/")])
	I18n.use("en")
	state[0] = image()
	menu.ui_prefs.photo_toolbar = Prefs.DEFAULT_PHOTO_BAR.duplicate()
	menu.ui_prefs.layout = "classic"
	menu._reset_navigation(); menu.refresh()
	check(not menu._buttons.any(func(button): return PhotoQuick.owns(button.target) or button.target == menu.Transport.MORE), "the classic image bar is as it was")
	menu.free()

## The image buttons through the real player and a real picture.
func pictured() -> void:
	var main := InputMain.new()
	main.settings_path = OS.get_user_data_dir().path_join("bar-images.cfg")
	var photo := Photo.new(); root.add_child(photo); main.photo = photo; main.photo_active = true
	main.video = Video.new(); root.add_child(main.video); main.video.set_process(false)
	var folder := OS.get_user_data_dir().path_join("bar-images-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder)
	photo.mirror_memory = Photo.MirrorMemory.new(folder)
	photo.mode_memory.directory = folder
	Image.create(16, 8, false, Image.FORMAT_RGB8).save_png(folder.path_join("first.png"))
	photo.open_image("file://" + folder.path_join("first.png"), "first.png", [{"uri": "file://" + folder.path_join("first.png"), "title": "first.png", "kind": "image"}])
	var deadline := Time.get_ticks_msec() + 10000
	while (photo.loading or not photo.can_rotate_image()) and Time.get_ticks_msec() < deadline: await create_timer(0.02).timeout
	main.ui_prefs.layout = "modern"
	var menu := Images.new(); menu.ui_prefs = main.ui_prefs; root.add_child(menu); menu.set_process(false)
	main.photo_menu = menu
	menu.state_provider = func():
		var state: Dictionary = photo.snapshot()
		state["bar_shortcuts"] = {"rotate": photo.can_rotate_image() and not photo.inspect}
		return state
	menu.action_requested.connect(main._on_photo_action)
	menu.visible = true
	menu.refresh()
	check(photo.can_rotate_image() and menu.quick.look("photo.rotate_right").enabled, "a loaded picture can turn")
	menu._activate(photo_targets.find_key("photo.rotate_right"))
	check(main.ran == ["photo_rotate_right"] and photo.screen_rotation == 90, "the button turns the picture as the key does: %s %s" % [main.ran, photo.screen_rotation])
	menu._activate(photo_targets.find_key("photo.rotate_left"))
	check(photo.screen_rotation == 0, "and back")
	menu._activate(photo_targets.find_key("photo.mirror"))
	check(photo.active_mirror().x != 0 and menu.quick.look("photo.mirror").on, "the button mirrors the picture")
	# 180, fisheye and 360 pictures: from the bar, from More, and from a key pressed with grip and trigger held.
	var mirror: int = photo_targets.find_key("photo.mirror")
	var keys: RefCounted = main.controller_bindings
	check(keys.place("mirror_photo", keys.bind("right_hand", "primary_click", Bindings.MODIFIERS), "photo").get("ok", false), "a combination can hold the flip")
	for projection in [1, 2, 3]:
		photo.set_projection(projection); photo.set_picture_mirror(Vector2i.ZERO)
		menu.ui_prefs.photo_toolbar = ["photo.mirror", "", "", "", "", ""]
		menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh()
		check(click(menu, mirror) and photo.active_mirror() == Vector2i.RIGHT and menu.quick.look("photo.mirror").on, "the button flips projection %d" % projection)
		menu.ui_prefs.photo_toolbar = ["", "", "", "", "", ""]
		menu._reset_navigation(); menu._recent_action = menu.NONE; menu.refresh()
		check(click(menu, menu.Transport.MORE) and click(menu, mirror) and photo.active_mirror() == Vector2i.ZERO, "and More flips it back")
		main.ran.clear()
		for key in Bindings.MODIFIERS + ["primary_click"]: main._on_controller_button(key, "right_hand")
		check(main.ran == ["mirror_photo"] and photo.active_mirror() == Vector2i.RIGHT, "the combination flips projection %d: %s %s" % [projection, main.ran, photo.active_mirror()])
		for key in ["primary_click"] + Bindings.MODIFIERS: main._on_controller_release(key, "right_hand")
	photo.set_projection(0)
	main.ran.clear()
	menu._activate(photo_targets.find_key("photo.turn_180"))
	for id in ["rotate_right", "mirror_video", "reset_video", "turn_180_video"]: main._on_photo_action("shortcut_" + id)
	check(main.ran.is_empty(), "video shortcuts and what the image cannot do are refused: %s" % [main.ran])
	main.photo_active = false
	main._bar_shortcut("mirror_photo")
	check(main.ran.is_empty(), "an image shortcut needs an image")
	menu.free(); photo.free(); main.video.free(); main.free()

## Names inside their tiles in every language, on a panel no taller than the settings.
func room() -> void:
	var menu := Player.new()
	var state := film(Demo.extra_actions()).merged({"stereo": true, "geometry": 3, "disc_menu_available": true}, true)
	menu.state_provider = func(): return state
	menu.favorite_provider = func(): return {"enabled": true}
	menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	for language in I18n.ids():
		I18n.use(language)
		for keys in [EMPTY, Prefs.DEFAULT_BAR]:
			menu.ui_prefs.toolbar = keys.duplicate()
			menu._reset_navigation(); menu.refresh()
			menu._activate(Player.MORE)
			check(menu._overflow_bounds.size.y <= 0.65 and menu._overflow_bounds.size.x <= 1.161, "%s More stays low: %s" % [language, menu._overflow_bounds.size])
			var shown: Array = menu._overflow.values()
			for i in shown.size():
				fits(menu, shown[i], language + " More " + menu._overflow.keys()[i])
				check(menu._overflow_bounds.grow(0.001).encloses(shown[i].rect), language + " inside More")
				for j in i: check(not shown[i].rect.intersects(shown[j].rect), language + " apart in More")
				check(not shown[i].rect.intersects(target(menu, Player.EDIT).rect), language + " clear of Edit")
			menu._activate(Player.EDIT)
			menu._activate(Editor.SLOT)
			for i in Prefs.ACTIONS.size():
				var tile := target(menu, Editor.ACTION + i)
				fits(menu, tile, language + " editor " + Prefs.ACTIONS.keys()[i])
				check(Rect2(-Editor.BOARD * 0.5, Editor.BOARD).encloses(tile.rect), language + " inside the editor")
				for j in i: check(not tile.rect.intersects(target(menu, Editor.ACTION + j).rect), language + " apart in the editor")
				check(menu._tips[Editor.ACTION + i] == Editor.title(Prefs.ACTIONS.keys()[i]), language + " whole name on hover")
			menu._activate(Editor.CANCEL)
	I18n.use("en")
	menu.free()

func fits(menu: Node3D, button: Dictionary, name: String) -> void:
	var half: Vector2 = button.node.mesh.size * 0.5
	var caption: Label3D = button.node.get_child(0)
	var icon: MeshInstance3D = button.node.get_child(1)
	var lines := caption.text.split("\n")
	var wide := 0.0
	for line in lines: wide = maxf(wide, caption.font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size).x * caption.pixel_size)
	var size := caption.font_size * caption.pixel_size
	var tall := size * 1.2 * lines.size()
	if caption.autowrap_mode != TextServer.AUTOWRAP_OFF:
		wide = caption.width * caption.pixel_size
		tall = size * 2.4
	check(not caption.text.contains("…") and wide <= half.x * 2 - 0.008, name + " fits across")
	check(size >= (menu.TEXT_AUX - 2) * 0.0012 * 0.99, name + " stays readable")
	check(caption.position.y - tall * 0.5 >= -half.y - 0.002, name + " fits below")
	check(caption.position.y + size * 0.5 * lines.size() <= icon.position.y - icon.mesh.size.y * 0.35 + 0.004, name + " clear of its icon")

## Through the real player: the button leads to the shortcut's own code and to nothing where that says no.
func played() -> void:
	var main := InputMain.new()
	main.settings_path = OS.get_user_data_dir().path_join("bar-shortcuts.cfg")
	var video := Video.new(); root.add_child(video); video.set_process(false); main.video = video
	video.local_uri = "file:///dance.mp4"; video.media.begin(7)
	video.media.format = {"width": 1920, "height": 1080}
	video.flat_pose = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2)); video._apply_geometry(); video.panel.visible = true
	main.ui_prefs.layout = "modern"
	var menu := Player.new(); menu.ui_prefs = main.ui_prefs; root.add_child(menu); menu.set_process(false)
	main.player_menu = menu; main.video_menu = menu
	main.recent_menu = preload("res://scripts/library_menu.gd").new(); main.recent_menu.visible = false
	menu.state_provider = main._menu_state
	menu.action_requested.connect(main._on_menu_action)
	menu.visible = true
	menu.refresh()
	check(menu._state.bar_shortcuts.rotate and menu._state.bar_shortcuts.reset and not menu._state.bar_shortcuts.frame, "the player reports what it can do now: %s" % menu._state.bar_shortcuts)
	menu._activate(id_of("video.rotate"))
	check(main.ran == ["rotate_right"] and video.screen_rotation == 90, "the button turns the picture as the key does")
	menu._activate(id_of("video.mirror"))
	check(video.mirror_horizontal and menu.quick.look("video.mirror").on, "the button mirrors the picture")
	menu._activate(id_of("video.reset_view"))
	check(main.ran.back() == "reset_video", "the button resets the picture")
	main.ran.clear()
	for key in ["video.frame_back", "video.space_lock", "video.turn_180", "video.recenter_head", "video.eyes"]: menu._activate(id_of(key))
	for id in ["frame_back", "space_lock_toggle", "turn_180_video", "recenter_head"]: main._on_menu_action("shortcut_" + id)
	check(main.ran.is_empty() and not video.space_lock.enabled, "what a flat film cannot do is refused twice: %s" % [main.ran])
	main.settings.set_value("screen", "edit_locked", true)
	menu.refresh()
	menu._activate(id_of("video.rotate"))
	check(video.screen_rotation == 90 or video.screen_rotation == 0, "a locked screen does not turn")
	var held: float = video.screen_rotation
	menu._activate(id_of("video.rotate"))
	check(video.screen_rotation == held, "a locked screen stays as it is")
	main.settings.set_value("screen", "edit_locked", false)
	video.geometry = 3; video._apply_geometry()
	menu.refresh()
	menu._activate(id_of("video.space_lock"))
	check(video.space_lock.enabled and menu.quick.look("video.space_lock").on, "the button holds a VR film in space")
	menu._activate(id_of("video.space_lock"))
	var yaw: float = video.view_yaw
	menu._activate(id_of("video.turn_180"))
	check(is_equal_approx(absf(wrapf(video.view_yaw - yaw, -PI, PI)), PI), "the button turns a 360 film round")
	main.ran.clear()
	menu._activate(id_of("video.rotate"))
	check(main.ran.is_empty(), "a VR film has no quarter turns")
	# The picture on show as the film's preview, and back: each button does it, says it and follows it.
	const Fixtures := preload("res://tests/test_layer_thumbnail.gd")
	var bridge := Fixtures.BridgeProbe.new(); bridge.pending = 0
	video.platform = bridge; video.geometry = 0; video._apply_geometry()
	var pair := {"session_id": 7, "slot_token": 9, "color_target": "layer", "pts_us": 12000000, "source_epoch": 1, "width": 1920, "height": 1080}
	video.media.state = "playing"; video.media.last_pair = pair; video._waiting_first = false; video._pending_revision = {}
	video._binding = Fixtures.BindingProbe.new(); video._binding.bind(ShaderMaterial.new(), pair); video.video_layer_shown = true
	menu.ui_prefs.toolbar = ["video.set_preview", "video.auto_preview", "", "", "", "", "", ""]
	menu.refresh()
	check(target(menu, id_of("video.set_preview")).enabled and not target(menu, id_of("video.auto_preview")).enabled, "a film on show can give its preview")
	menu._activate(id_of("video.set_preview"))
	for frame in 4: await process_frame
	menu.refresh_values()
	check(main.ran.back() == "set_preview" and bridge.requests.size() == 1 and menu.quick.look("video.set_preview").on and target(menu, id_of("video.auto_preview")).enabled, "the button sets the preview")
	check(menu._status.text == "Preview picture set", "and says so: " + menu._status.text)
	menu._activate(id_of("video.auto_preview"))
	for frame in 2: await process_frame
	menu.refresh_values()
	check(main.ran.back() == "auto_preview" and not menu.quick.look("video.set_preview").on and menu._status.text == "Automatic preview restored", "the other one takes it back: " + menu._status.text)
	video.media.last_pair = {}; video._binding = preload("res://scripts/pair_texture_binding.gd").new()
	main.ui_prefs.layout = "classic"
	check(not main._menu_state().has("bar_shortcuts"), "the classic bar is not asked for them")
	main.recent_menu.free(); menu.free(); video.free(); main.free()

func run() -> void:
	I18n.use("en")
	registry()
	placed()
	resting()
	quality()
	images()
	room()
	await played()
	await pictured()
	for failure in failures: push_error(failure)
	print("Bar shortcuts: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)

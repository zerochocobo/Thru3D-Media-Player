extends RefCounted
## The co-watch page of the scene menu (Debug builds only for now). Before a room: the viewer's
## name, opening a room here, or joining one with its six digits. In a room: its code, who is in
## it, who knocks, and how the host's scene is coming. Drawn into the menu with the menu's own
## parts, like the decorating page.
const I18n := preload("res://scripts/i18n.gd")
const People := preload("res://scripts/co_watch/people.gd")

const HEIGHT := 1.06
const CODE_LENGTH := 6
const NAME_LENGTH := 16
const ENTRY := 10400
const NAME := 10401
const OPEN := 10402
const JOIN := 10403
const LEAVE := 10404
const ERASE := 10405
const FETCH := 10406
const SKIP_FETCH := 10407
const DIGITS := 10410
const ALLOW := 10430
const DENY := 10440
const REMOVE := 10450
const MIC := 10460
const VOICE_STYLE := 10461
const STYLE_NAMES: Array[String] = ["Own voice", "Deeper", "Brighter", "Robot", "Whisper"]
const NAME_TAG := "co_watch_name"


static func state(menu: Node) -> Dictionary:
	var room: Variant = menu._state.get("co_watch")
	return room if room is Dictionary else {}


static func offered(menu: Node) -> bool:
	return menu.mode == "global" and not state(menu).is_empty()


## The entry under the scene cards: how the room stands.
static func entry_text(menu: Node) -> String:
	var room := state(menu)
	var text := I18n.t("Watch together")
	if str(room.get("state", "")) == "open":
		text += " · %d/%d" % [(room.get("people", []) as Array).size(), People.MAX_PEOPLE]
	return text


static func height(_menu: Node) -> float:
	return HEIGHT


static func status(menu: Node) -> String:
	var room := state(menu)
	if not str(room.get("notice", "")).is_empty():
		return I18n.t(str(room.notice))
	if room.get("limited", false):
		return I18n.t("No direct connection: the host's scene was not synced")
	match str(room.get("share_notice", "")):
		"no_direct": return I18n.t("No direct connection: what the host watches cannot be shown here")
		"unshareable": return I18n.t("What the host watches cannot be shared")
	return ""


static func draw(menu: Node) -> void:
	var room := state(menu)
	match str(room.get("state", "idle")):
		"open": _draw_room(menu, room)
		"opening", "knocking": _draw_waiting(menu, room)
		_: _draw_start(menu, room)


static func _draw_start(menu: Node, room: Dictionary) -> void:
	var left: float = menu.LEFT
	var y: float = menu._top - .25
	# The name goes with every room: asked once, kept on the headset.
	menu._left(I18n.t("Your name"), Vector2(left, y), menu.TEXT_BODY, .30)
	var editing: bool = menu.editor.active(NAME_TAG)
	var shown := str(menu.draft) if editing else str(room.get("name", ""))
	menu._button(NAME, "", Vector2(.13, y), Vector2(1.08, .085))
	menu._buttons.back().caption_grown = true
	var ink: Color = menu.UiTheme.color("label") if not shown.is_empty() else menu.MUTED
	menu._left(shown if not shown.is_empty() else I18n.t("Choose a name others will see"), Vector2(-.52, 0), menu.TEXT_BODY, .98, ink, menu._buttons.back().node)
	var named := not str(room.get("name", "")).is_empty()
	menu._rule(y - .09)
	# Left: a room here. Right: the code of someone else's.
	var top := y - .17
	menu._left(I18n.t("Open a room"), Vector2(left, top), menu.TEXT_TITLE, .62).font = menu.ui_bold_font()
	var allowed: bool = room.get("allowed", false)
	menu._paragraph(I18n.t("Friends join with the room's code and see this scene with you.") if allowed
		else I18n.t("Rooms open in the Grand hall, on the private beach, or in a 3D scene you can walk in."), Vector2(left, top - .09), .62)
	menu._button(OPEN, I18n.t("Open a room"), Vector2(left + .31, top - .43), Vector2(.62, .09), allowed and named, "", true)
	if not named:
		menu._tips[OPEN] = I18n.t("Choose a name first")
	var right := .05
	menu._left(I18n.t("Join a room"), Vector2(right, top), menu.TEXT_TITLE, .62).font = menu.ui_bold_font()
	var code := str(menu.room_code)
	for index in CODE_LENGTH:
		var box := Vector2(right + .045 + index * .1, top - .085)
		menu._decoration(Vector2(.085, .075), box, menu.TILE)
		if index < code.length():
			menu._label(code[index], Vector3(box.x, box.y, .009), menu.TEXT_PAGE_TITLE)
	var keys := ["1", "2", "3", "4", "5", "6", "7", "8", "9", "erase", "0", "join"]
	for index in keys.size():
		var centre := Vector2(right + .105 + (index % 3) * .21, top - .19 - (index / 3) * .085)
		var key: String = keys[index]
		if key == "erase":
			menu._button(ERASE, "", centre, Vector2(.19, .07), not code.is_empty(), "backspace")
		elif key == "join":
			menu._button(JOIN, I18n.t("Join"), centre, Vector2(.19, .07), named and code.length() == CODE_LENGTH, "", true)
			if not named:
				menu._tips[JOIN] = I18n.t("Choose a name first")
		else:
			menu._button(DIGITS + int(key), key, centre, Vector2(.19, .07), code.length() < CODE_LENGTH)


static func _draw_waiting(menu: Node, room: Dictionary) -> void:
	var opening := str(room.get("state", "")) == "opening"
	menu._left(I18n.t("Opening the room…") if opening else I18n.t("Waiting for the host to let you in…"), Vector2(menu.LEFT, menu._top - .30), menu.TEXT_TITLE, 1.30)
	if not opening:
		menu._left(I18n.t("Room %s") % str(room.get("code", "")), Vector2(menu.LEFT, menu._top - .40), menu.TEXT_BODY, 1.30, menu.MUTED)
	menu._button(LEAVE, I18n.t("Cancel"), Vector2(.51, menu._bottom + .14), Vector2(.30, .075))


static func _draw_room(menu: Node, room: Dictionary) -> void:
	var left: float = menu.LEFT
	var y: float = menu._top - .27
	var host: bool = room.get("host", false)
	# The code is what the host reads out: large, in two halves.
	var code := str(room.get("code", ""))
	menu._left(I18n.t("Room code"), Vector2(left, y), menu.TEXT_BODY, .30, menu.MUTED)
	var spaced := "%s %s" % [code.left(3), code.substr(3)] if code.length() == CODE_LENGTH else code
	menu._label(spaced, Vector3(-.22, y, .009), 40).font = menu.ui_bold_font()
	menu._danger(LEAVE, I18n.t("Close room") if host else I18n.t("Leave"), Vector2(.51, y), Vector2(.30, .075), true)
	y -= .11
	# The viewer's voice: on or muted, and how it sounds to the others.
	var voice: Dictionary = room.get("voice", {})
	if voice.get("offered", false):
		var muted := bool(voice.get("muted", false))
		var problem := str(voice.get("problem", ""))
		var refused := problem in ["denied", "permission"]
		menu._button(MIC, I18n.t("Microphone off") if muted or refused else I18n.t("Microphone on"), Vector2(left + .20, y), Vector2(.40, .07))
		if refused:
			menu._tips[MIC] = I18n.t("Microphone not allowed")
		var style := clampi(int(voice.get("style", 0)), 0, STYLE_NAMES.size() - 1)
		menu._button(VOICE_STYLE, I18n.t("Voice: %s") % I18n.t(STYLE_NAMES[style]), Vector2(left + .66, y), Vector2(.44, .07))
		menu._tips[VOICE_STYLE] = I18n.t("Others hear only the changed voice")
		if refused:
			menu._left(I18n.t("Microphone not allowed"), Vector2(.15, y), menu.TEXT_AUX, .50, menu.MUTED)
		y -= .10
	# Someone at the door comes first: the host is the one to answer.
	var knocks: Array = room.get("knocks", [])
	for index in mini(knocks.size(), 2):
		menu._icon("watch_together", Vector3(left + .02, y, .006), .04, menu.ACCENT)
		menu._left(I18n.t("Someone is knocking"), Vector2(left + .06, y), menu.TEXT_BODY, .70, menu.ACCENT)
		menu._button(DENY + index, I18n.t("Turn away"), Vector2(.25, y), Vector2(.22, .065))
		menu._button(ALLOW + index, I18n.t("Let in"), Vector2(.50, y), Vector2(.26, .065), true, "", true)
		y -= .1
	menu._rule(y + .03)
	y -= .05
	var people: Array = room.get("people", [])
	menu._left(I18n.t("In the room · %d/%d") % [people.size(), People.MAX_PEOPLE], Vector2(left, y), menu.TEXT_BODY, .80, menu.MUTED)
	y -= .09
	for index in people.size():
		var person: Dictionary = people[index]
		var dot: MeshInstance3D = menu._decoration(Vector2(.034, .034), Vector2(left + .02, y), People.COLOURS[clampi(int(person.seat), 0, People.COLOURS.size() - 1)])
		dot.material_override.set_shader_parameter("corner_radius", .017)
		var label := str(person.name)
		if person.get("me", false):
			label += " · " + I18n.t("You")
		if person.get("host", false):
			label += " · " + I18n.t("Host")
		menu._left(label, Vector2(left + .06, y), menu.TEXT_BODY, .90)
		if host and not person.get("host", false):
			menu._button(REMOVE + index, I18n.t("Ask to leave"), Vector2(.51, y), Vector2(.30, .065))
		y -= .085
	# A guest: how the host's scene is coming.
	if not host:
		var bytes := int(room.get("too_big", 0))
		var progress := float(room.get("progress", -1.0))
		var line: float = menu._bottom + .16
		if bytes > 0:
			menu._left(I18n.t("The host's scene needs %s. Download it?") % String.humanize_size(bytes), Vector2(left, line), menu.TEXT_BODY, .66)
			menu._button(SKIP_FETCH, I18n.t("Not now"), Vector2(.21, line), Vector2(.24, .07))
			menu._button(FETCH, I18n.t("Download"), Vector2(.50, line), Vector2(.26, .07), true, "", true)
		elif not (room.get("sync", {}) as Dictionary).is_empty():
			_draw_sync(menu, room.sync, left, line)
		elif progress >= 0.0:
			menu._left(I18n.t("Receiving the host's scene %d%%") % roundi(progress * 100.0), Vector2(left, line), menu.TEXT_BODY, 1.30)


## Guest: what is happening to the host's scene, a line of words over a bar. A stage that cannot
## say how far it has got shows a short piece sliding along the bar instead.
static func _draw_sync(menu: Node, sync: Dictionary, left: float, line: float) -> void:
	var fraction := float(sync.get("fraction", -1.0))
	var text := ""
	match str(sync.get("stage", "")):
		"wait": text = I18n.t("Waiting for the host's scene")
		"receive": text = I18n.t("Receiving the host's scene %d%%") % roundi(fraction * 100.0)
		"check": text = I18n.t("Checking the host's scene")
		"prepare": text = I18n.t("Preparing the host's scene")
		"load":
			var detail := str(sync.get("detail", ""))
			text = I18n.t(detail) if not detail.is_empty() else I18n.t("Loading scene")
			if fraction >= 0.0:
				text += " %d%%" % roundi(fraction * 100.0)
	menu._left(text, Vector2(left, line + .03), menu.TEXT_BODY, 1.30)
	var width := 1.30
	menu._decoration(Vector2(width, .012), Vector2(left + width * .5, line - .035), menu.UiTheme.color("preview_track"))
	var span := Vector2(0.0, clampf(fraction, 0.0, 1.0) * width)
	if fraction < 0.0:
		var piece := width * .2
		var at := fposmod(Time.get_ticks_msec() / 1000.0 * .5, 1.0) * (width - piece)
		span = Vector2(at, at + piece)
	if span.y - span.x > .001:
		var fill: MeshInstance3D = menu._decoration(Vector2(span.y - span.x, .012), Vector2(left + (span.x + span.y) * .5, line - .035), menu.UiTheme.color("accent"))
		fill.position.z += .001


static func activate(menu: Node, target: int) -> bool:
	if target == ENTRY:
		menu.view = "room"
		menu.refresh()
		return true
	if menu.view != "room":
		return false
	var room := state(menu)
	if target == NAME:
		_edit_name(menu, str(room.get("name", "")))
	elif target >= DIGITS and target < DIGITS + 10:
		if str(menu.room_code).length() < CODE_LENGTH:
			menu.room_code = str(menu.room_code) + str(target - DIGITS)
	elif target == ERASE:
		menu.room_code = str(menu.room_code).left(-1)
	elif target == OPEN:
		menu.command.emit("co_watch", {"op": "open"})
	elif target == JOIN:
		menu.command.emit("co_watch", {"op": "join", "code": str(menu.room_code)})
	elif target == LEAVE:
		menu.command.emit("co_watch", {"op": "leave"})
	elif target == MIC:
		var voice: Dictionary = room.get("voice", {})
		if str(voice.get("problem", "")) == "denied":
			# Asked once already: only the system's settings can allow it now.
			menu.command.emit("co_watch", {"op": "mute", "on": false})
		else:
			menu.command.emit("co_watch", {"op": "mute", "on": not bool(voice.get("muted", false))})
	elif target == VOICE_STYLE:
		menu.command.emit("co_watch", {"op": "voice_style"})
	elif target == FETCH or target == SKIP_FETCH:
		menu.command.emit("co_watch", {"op": "fetch", "yes": target == FETCH})
	elif target >= ALLOW and target < ALLOW + 2 or target >= DENY and target < DENY + 2:
		var allow := target < DENY
		var knocks: Array = room.get("knocks", [])
		var index := target - (ALLOW if allow else DENY)
		if index < knocks.size():
			menu.command.emit("co_watch", {"op": "allow" if allow else "deny", "peer": int(knocks[index])})
	elif target >= REMOVE and target < REMOVE + People.MAX_PEOPLE:
		var people: Array = room.get("people", [])
		var index := target - REMOVE
		if index < people.size():
			menu.command.emit("co_watch", {"op": "remove", "peer": int(people[index].id)})
	else:
		return false
	menu.refresh()
	return true


static func _edit_name(menu: Node, current: String) -> void:
	menu.draft = current
	menu.editor.begin(NAME_TAG, current, NAME_LENGTH, _typed.bind(menu), _submitted.bind(menu), Callable(), _editing.bind(menu))
	if menu.editor.custom:
		menu.editor.editor.select_all()
	menu.refresh()


static func _typed(value: String, menu: Node) -> void:
	menu.draft = value
	menu.refresh()


static func _submitted(value: String, menu: Node) -> void:
	menu.draft = value
	_save_name(menu)


static func _editing(menu: Node) -> bool:
	return menu.visible and menu.view == "room"


static func _save_name(menu: Node) -> void:
	var value := People.clean_name(menu.editor.finish(NAME_TAG, str(menu.draft)))
	if not value.is_empty():
		menu.command.emit("co_watch", {"op": "name", "value": value})
	menu.refresh()

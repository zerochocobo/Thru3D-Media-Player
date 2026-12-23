extends RefCounted
## The screen settings own navigation; only Done commits the four edges.
const Bars := preload("res://scripts/video_black_bars.gd")
const BASE := 987200
const ACTIONS := ["off","auto","manual","cancel","done","original","estimate","follow","less","more","reset","left","top","right","bottom"]
const SIDES := ["Left","Top","Right","Bottom"]
const BLOCKED := {
	"scene": ["Scene screen", "Switch to a standalone screen to remove black bars."],
	"alpha": ["AI passthrough on", "Unavailable while AI portrait passthrough is on"],
	"chroma": ["Chroma key on", "Unavailable while Chroma key passthrough is on"],
	"packed": ["Alpha video", "Black bar removal is unavailable for videos with transparency."],
	"disc": ["Disc menu", "Start the film to remove black bars."],
}
var menu: Node3D
var _readout: Label3D
var _sides := []

func _init(owner: Node3D) -> void:
	menu = owner

func state() -> Dictionary:
	return menu._state.get("black_bars", {})

func editing() -> bool:
	return state().get("editing", false)

func blocked() -> bool:
	return state().has("reason")

func key() -> Array:
	var info := state()
	return [info.get("mode",""), info.get("reason",""), editing(), info.get("estimating",false), info.get("failed",false), info.get("session",-1)]

func _emit(action: String, value: Variant = null) -> void:
	menu.setting_requested.emit("video_trim", {"action": action, "value": value, "session": state().get("session",-1)})

func cancel() -> void:
	if editing():
		_emit("cancel")
		menu._state.black_bars.editing = false

func activate(target: int) -> bool:
	if target < BASE or target >= BASE + ACTIONS.size() or menu._adjustment != "screen": return false
	var index := target - BASE
	if state().is_empty() or blocked() or (index >= 3) != editing(): return true
	menu.choices.reset()
	if index >= 11: _emit("edge", index - 11)
	else: _emit(ACTIONS[index])
	menu.refresh()
	return true

func _button(action: String, text: String, x: float, y: float, width: float, selected := false, enabled := true) -> Dictionary:
	menu._button(BASE + ACTIONS.find(action), menu._fit_title(text, "", width - 0.016, menu.TEXT_BODY),
		Vector2(x, y), Vector2(width, 0.056), enabled)
	var b: Dictionary = menu._buttons.back()
	menu.set_label_size(b.node.get_child(0), menu.TEXT_BODY)
	if selected: b.base_color = menu.SELECTED
	return b

func row(y: float) -> void:
	var info := state()
	var mode: String = info.get("mode","")
	var reason: Array = BLOCKED.get(info.get("reason",""), [])
	menu.cards.plate(y)
	var left: float = menu.cards.left + menu.cards.PAD
	var label: Label3D = menu._label(menu.I18n.t("Remove black bars"), Vector3(left, y + 0.012, 0.004), menu.TEXT_BODY)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var note := "This video" if mode == "manual" else "Global"
	if not reason.is_empty():
		label.modulate = menu.MUTED
		note = reason[0]
	elif menu._state.get("screen_edit_locked", false):
		note = "Screen locked"
	var scope: Label3D = menu._label(menu.I18n.t(note), Vector3(left, y - 0.021, 0.004), menu.TEXT_AUX)
	scope.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	scope.modulate = menu.MUTED
	for i in 3:
		var button := _button(ACTIONS[i], menu.I18n.t(["Off","Auto","Manual"][i]), -0.058 + i * 0.218, y, 0.208, mode == ACTIONS[i], reason.is_empty())
		if reason.is_empty():
			menu._tips[BASE+i] = menu.I18n.t("This video" if i == 2 else "Global")
		else:
			menu._grey_choice(button, menu.I18n.t(reason[1]))
	menu.cards.segments(3, 0.44, 0.262)

func draw() -> void:
	var info := state()
	var top: float = menu._settings_frame(0.52)
	menu._label(menu.I18n.t("Remove black bars") + " · " + menu.I18n.t("This video"), Vector3(0,top-0.05,0.004),menu.TEXT_TITLE).font = menu.ui_bold_font()
	_sides.resize(4)
	for axis in 2:
		var y := top - 0.134 - axis * 0.088
		for end in 2:
			var side := axis + 2 * end
			_sides[side] = _button(ACTIONS[11+side],menu.I18n.t(SIDES[side]),-0.422 + end * 0.844,y,0.147,info.edge == side)
		var bounds := Vector2(info.draft[axis],1.0-info.draft[axis+2])
		menu.choices.field(null, {"range_slider":true, "key":"trim_x" if axis==0 else "trim_y",
			"value":bounds, "span":Bars.SPAN, "gap":Bars.MIN_SPAN, "tip":""}, Vector2(0,y),0.68,0.069)
	var y := top-0.303
	_button("less","−",-0.439,y,0.112)
	_readout = menu._label("",Vector3(-0.245,y,0.006),menu.TEXT_BODY)
	_button("more","+",-0.056,y,0.112)
	_button("reset",menu.I18n.t("Reset edge"),0.135,y,0.22)
	_button("original",menu.I18n.t("Full frame"),0.382,y,0.226)
	_read(info.edge, info.draft)
	y = top - 0.382
	var estimate := "Detecting bars…" if info.estimating else ("No clear bars" if info.failed else "Detect once")
	_button("estimate",menu.I18n.t(estimate),-0.25,y,0.49,false,not info.estimating)
	_button("follow",menu.I18n.t("Follow global"),0.25,y,0.49)
	y = top - 0.463
	_button("cancel",menu.I18n.t("Cancel"),-0.25,y,0.49)
	_button("done",menu.I18n.t("Done"),0.25,y,0.49,true)
	menu.choices.finish()

func _read(edge: int, margins: Vector4) -> void:
	if not is_instance_valid(_readout): return
	_readout.text = "%s  %.1f%%" % [menu.I18n.t(SIDES[edge]),100.0*margins[edge]]
	for i in 4:
		_sides[i].base_color = menu.SELECTED if i == edge else menu.TILE

func preview(name: String, value: Variant) -> bool:
	if name not in ["trim_x","trim_y"]: return false
	if editing():
		var axis := 0 if name == "trim_x" else 1
		var edge := axis + 2 * int(menu.choices.capture.get("edge",0))
		# This editor stays open across releases. The next drag starts from
		# both current handles, not the bounds from the last layout pass.
		menu.choices.targets[menu.choices.capture.target].value = value
		if state().edge != edge:
			_emit("edge", edge)
			state().edge = edge
		_emit(name.right(1),value)
		var margins: Vector4 = state().draft
		margins[axis] = value.x
		margins[axis+2] = 1.0 - value.y
		state().draft = margins
		_read(edge, margins)
	return true

extends RefCounted
## Scene > Screen style. A single frame choice spans the border and TV tabs.
const Style := preload("res://scripts/screen_style.gd")
const Mood := preload("res://scripts/passthrough_relight_model.gd")
const I18n := preload("res://scripts/i18n.gd")
const TABS := ["Border style", "TV set", "Screen ambient light", "Screen backdrop"]
const SCOPE := Style.SOURCES
const LIGHT_LABELS := ["Off","Screen glow","Picture extension","Radial stretch"]
const FRAMES := {"plain":"Plain screen", "round":"Rounded", "feather":"Edge feather", "line":"Outline", "neon":"Neon",
	"modern":"Modern TV", "silver":"Silver TV", "retro":"Retro TV", "wood":"Wood TV"}
const COLORS := ["Ink black", "White", "Warm white", "Coral", "Rose", "Violet", "Sky blue", "Ice blue", "Mint"]
const TAB := 10600
const TARGET := 10610
const CARD := 10620
const ROW := .118
const NOTICE_HEIGHT := .09
var tab := 0
var scope := "video"
var _previews := {}

func enter(menu: Node) -> void:
	scope = "pc" if menu._state.mood_light.get("pc_open", false) else "web" if menu._state.mood_light.get("browser_open", false) else "video"
	var p: Dictionary = menu._state.mood_light.get(scope, Style.DEFAULTS)
	tab = 1 if p.frame in Style.TV else 0
	menu.view = "mood"
	menu.refresh()

## The user can still save a style for the next floating screen. The built-in
## video screen, a floating web page and the room's lighting have separate rules.
func notice(menu: Node) -> String:
	if tab == 2:
		return I18n.t("This scene uses reflected screen light.") if menu._uses_scene_light() else ""
	if scope == "pc": return ""
	var scene: String = menu._state.get("choice", "")
	if scene == "aegean_terrace" or scene not in menu.BUILTIN_SCENES or menu._scene_active(): return ""
	var cinema := scene in ["cinema", "private_beach"]
	var message: String
	if scope == "web":
		if not cinema: return ""
		message = I18n.t("Web styles only apply to floating windows with the toolbar hidden.")
	else:
		message = I18n.t("The built-in screen doesn't use borders, TVs or backdrops.")
	if menu._state.get("selected") != scene: return message
	return menu._selected_title() + " · " + message

func height(menu: Node) -> float:
	var has_notice := not notice(menu).is_empty()
	return _content_height(menu._state.get("mood_light", {}), has_notice) + (NOTICE_HEIGHT if has_notice else 0.)

func _profile_light(state: Dictionary) -> Dictionary:
	return state.get("lights", {}).get(scope, Style.LIGHT)

func _content_height(state: Dictionary, has_notice: bool) -> float:
	var light := _profile_light(state)
	if tab == 2:
		if has_notice: return .46
		if light.light_style == "off": return .65
		return 1.34 if light.light_style == "glow" else 1.11
	var p: Dictionary = state.get(scope, Style.DEFAULTS)
	if tab == 3: return {"off":.54, "shade":.74, "board":.86}[p.back]
	if tab == 1: return .84 if p.frame in Style.TV else .74
	if p.frame == "feather": return .99 + ROW
	if p.frame in ["neon","line"]: return .99
	# The web notice replaces the plain border's toolbar hint.
	if p.frame == "plain" and (has_notice if scope == "web" else light.light_style != "glow"): return .75
	return .87

func activate(menu: Node, target: int) -> bool:
	if menu.view != "mood": return false
	if target >= TAB and target < TAB + TABS.size():
		tab = target - TAB
	elif target >= TARGET and target < TARGET + SCOPE.size():
		scope = SCOPE[target - TARGET]
	elif target >= CARD and target < CARD + _cards().size():
		if tab == 2 and menu._uses_scene_light(): return true
		var frame: String = _cards()[target - CARD]
		if tab == 1 and frame == "plain" and menu._state.mood_light.get(scope, Style.DEFAULTS).frame not in Style.TV: return true
		menu.command.emit("screen_style", {"scope":scope, "key":"light_style" if tab == 2 else "frame", "value":frame})
	else: return false
	menu.choices.reset()
	menu.refresh()
	return true

func change(menu: Node, key: String, value: Variant) -> bool:
	if not key.begins_with("style_"): return false
	if tab == 2 and menu._uses_scene_light(): return true
	if key == "style_feather_radius":
		key = "style_feather"
		value = float(value) * Style.FEATHER_UNITS
	menu.command.emit("screen_style", {"scope":scope, "key":key.trim_prefix("style_"), "value":value})
	menu.refresh()
	return true

func draw(menu: Node) -> void:
	var state: Dictionary = menu._state.get("mood_light", {})
	if state.is_empty(): return
	var profile: Dictionary = state.get(scope, Style.DEFAULTS)
	var top: float = menu._top
	for i in SCOPE.size():
		var text := I18n.t(["Video","Web page","PC"][i])
		menu._button(TARGET+i, text, Vector2(.04+i*.22,top-.10), Vector2(.205,.065), true, "", scope==SCOPE[i])
		if i == 1 and tab != 2: menu._tips[TARGET+i] = I18n.t("Applies when the browser toolbar is hidden.")
	menu.cards.segments(SCOPE.size())
	for i in TABS.size():
		menu._button(TAB+i, I18n.t(TABS[i]), Vector2(-.51+i*.34,top-.218), Vector2(.32,.075), true, "", tab==i)
	menu.cards.segments(TABS.size())
	var message := notice(menu)
	if not message.is_empty():
		menu._icon("info", Vector3(menu.LEFT+.023, top-.32, .009), .042, menu.ACCENT)
		menu._left(message, Vector2(menu.LEFT+.065, top-.32), menu.TEXT_AUX, 1.27)
		top -= NOTICE_HEIGHT
	if tab == 2:
		if menu._uses_scene_light():
			menu._draw_links(top-.34, [menu._adjust_entry()])
			return
		_draw_cards(menu, _profile_light(state), top-.407)
		_light(menu, state, top-.592)
		return
	if tab == 3:
		_back(menu, profile, top-.35)
		return
	_draw_cards(menu, profile, top-.407)
	var y := top-.595
	if tab == 1:
		if profile.frame in Style.TV:
			_options(menu, profile, y, "stand", "TV stand", ["Wall mount","Twin feet","Pedestal"])
		menu._left(I18n.t("TV sets require a flat, floating screen."), Vector2(menu.LEFT,menu._bottom+.16), menu.TEXT_AUX, 1.3, menu.MUTED)
		return
	match profile.frame:
		"round", "feather":
			_slider(menu, profile, y, "radius", "Corner radius")
			if profile.frame == "feather":
				_rail(menu,"style_feather_radius",profile.feather / Style.FEATHER_UNITS,"Feather radius",y-ROW,
					Style.RANGES.feather / Style.FEATHER_UNITS,Style.DEFAULTS.feather / Style.FEATHER_UNITS)
				_slider(menu, profile, y-2*ROW, "feather_strength", "Feather strength")
		"line", "neon":
			_slider(menu, profile, y, "line_width", "Border width")
			_colors(menu, profile, y-ROW, "line_color", "Border color")
		_:
			if profile.frame in Style.TV:
				menu._left(I18n.t("TV set") + " · " + I18n.t(FRAMES[profile.frame]), Vector2(menu.LEFT,y), menu.TEXT_BODY)
			elif scope == "video" and not menu._uses_scene_light() and _profile_light(state).light_style == "glow":
				_switch(menu, "ambient_soft_edge", state.get("ambient_soft_edge", false), "Soft picture edge", y,
					"A video's outer edge fades into the glow, with no border between them. The glow covers that edge and turns it pale. Off keeps the whole picture sharp, with the glow behind the screen.")
			elif scope == "web" and message.is_empty(): menu._left(I18n.t("Applies when the browser toolbar is hidden."), Vector2(menu.LEFT,y), menu.TEXT_AUX, 1.3, menu.MUTED)
	_quick(menu, profile, menu._bottom+.153)

func _cards() -> Array:
	if tab == 2: return Style.OPTIONS.light_style
	return ["plain"] + Style.TV if tab == 1 else Style.BORDERS

func _draw_cards(menu: Node, profile: Dictionary, y: float) -> void:
	var frames := _cards()
	var current: String = profile.light_style if tab == 2 else profile.frame
	if tab == 1 and current not in Style.TV: current = "plain"
	for i in frames.size():
		var kind: String = frames[i]
		var selected := kind == current
		var title: String = LIGHT_LABELS[i] if tab == 2 else "Off" if tab == 1 and kind == "plain" else FRAMES[kind]
		var label := I18n.t(title)
		var pitch := 1.355 / frames.size()
		menu._button(CARD+i, label, Vector2((i-(frames.size()-1)*.5)*pitch,y), Vector2(pitch-.017,.218), true, "", selected)
		menu._mark_on()
		var button: Dictionary = menu._buttons.back()
		button.caption_grown = true
		var node: Node3D = button.node
		var caption: Label3D = node.get_child(0)
		caption.position.y = -.071
		menu.set_label_size(caption, menu.TEXT_AUX)
		var picture := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(.265,.1325) if tab == 2 else Vector2(.23,.115)
		picture.mesh = quad
		picture.position = Vector3(0,.025,.006)
		picture.material_override = menu._material(Color.WHITE, 12)
		picture.material_override.albedo_texture = _preview("light_"+kind if tab == 2 else kind)
		node.add_child(picture)
		if selected and menu._modern_finish():
			menu._icon("check", Vector3((pitch-.017)*.5-.028, -.071, .006), .026, menu.ACCENT, node)
		menu._tips[CARD+i] = label

## Authored together by tools/screen_styles/render_tv.gd. Keep the imports across redraws.
func _preview(kind: String) -> Texture2D:
	if not _previews.has(kind):
		_previews[kind] = load("res://assets/screen_styles/%s.png" % kind)
	return _previews[kind]

func _quick(menu: Node, profile: Dictionary, y: float) -> void:
	# Only the local profile is changed by a preset. Keep its lighting choice.
	var options := []
	for key in Style.PRESETS:
		options.append({"value":key,"label":Style.PRESETS[key].label})
	menu._left(I18n.t("Quick styles"), Vector2(menu.LEFT,y),menu.TEXT_BODY,.41)
	menu.choices.field(null, {"key":"style_preset","value":Style.preset_of(profile),"choices":options,"compact":true},Vector2(.22,y),.90,.069)

func _back(menu: Node, p: Dictionary, y: float) -> void:
	_options(menu,p,y,"back","Screen backdrop",["Off","Soft shade","Solid panel"])
	if p.back == "off": return
	_slider(menu,p,y-ROW,"extent","Backdrop size")
	_slider(menu,p,y-2*ROW,"opacity","Backdrop opacity")
	if p.back == "board": _colors(menu,p,y-3*ROW,"back_color","Panel color")

func _light(menu: Node, state: Dictionary, y: float) -> void:
	var p := _profile_light(state)
	if p.light_style == "off": return
	if p.light_style != "glow":
		_slider(menu,p,y,"extension_range","Extension range")
		_slider(menu,p,y-ROW,"extension_brightness","Extension brightness")
		y -= 2*ROW
	else:
		_glow_options(menu,p,y)
		y -= 4*ROW
	var wrap_key := "glow_wrap" if p.light_style == "glow" else "extension_wrap"
	_rail(menu,"style_"+wrap_key,p.get(wrap_key,0.),"Wrap angle",y,Style.RANGES[wrap_key],Style.LIGHT[wrap_key],"°")
	y -= ROW
	_switch(menu,"style_floor",p.floor,"Floor shadow",y,"",-.67,-.09)
	if state.get("tint_supported", true):
		_switch(menu,"style_tint",p.tint,"Tint room",y,"",.055,.61)

func _glow_options(menu: Node, p: Dictionary, y: float) -> void:
	_options(menu,p,y,"light_mode","Light source",["Match screen","Fixed light","Breathing"])
	if p.light_mode == "follow":
		_switch(menu,"style_gentle",p.gentle,"Slow color changes",y-ROW)
	else:
		_colors(menu,p,y-ROW,"light_color","Light color")
	for i in 2:
		var key: String = ["ambient_range","ambient_brightness"][i]
		var limits: Vector2 = Mood.PERCENT_LIMITS[key]
		var default_value: float = Mood.PERCENT_DEFAULTS[key]
		_rail(menu,"style_"+key,p[key],["Light range","Light brightness"][i],y-(2+i)*ROW,Vector3(limits.x,limits.y,5),default_value)

func _switch(menu: Node, key: String, value: bool, label: String, y: float, hint: String = "", left: float = -.67, right: float = .61) -> void:
	menu._left(I18n.t(label),Vector2(left,y),menu.TEXT_BODY,right-left-.075)
	menu.choices.field(null,{"key":key,"value":value,"choices":[],"switch":true,"hint":hint if hint != "" else label},Vector2(right,y),.11,.07)

func _slider(menu: Node, p: Dictionary, y: float, key: String, label: String) -> void:
	_rail(menu,"style_"+key,p[key],label,y,Style.RANGES[key],Style.LIGHT[key] if Style.LIGHT.has(key) else Style.DEFAULTS[key])

func _rail(menu: Node, key: String, value: float, label: String, y: float, span: Vector3, preset: float, unit := "%") -> void:
	menu._left(I18n.t(label),Vector2(menu.LEFT,y),menu.TEXT_BODY,.41)
	menu.choices.field(null,{"slider":true,"key":key,"value":value,"span":span,"unit":unit,"decimals":2 if span.z < 1 else 0,
		"tick":preset,"reset_value":preset,"reset_when_changed":true},Vector2(.22,y),.90,.07)

func _options(menu: Node, p: Dictionary, y: float, key: String, label: String, names: Array) -> void:
	var choices := []
	for i in names.size(): choices.append({"value":Style.OPTIONS[key][i],"label":names[i]})
	menu._left(I18n.t(label),Vector2(menu.LEFT,y),menu.TEXT_BODY,.41)
	menu.choices.field(null,{"key":"style_"+key,"value":p[key],"choices":choices,"compact":true},Vector2(.22,y),.90,.07)

func _colors(menu: Node, p: Dictionary, y: float, key: String, label: String) -> void:
	var colors := []
	for i in range(1 if key == "light_color" else 0, COLORS.size()):
		colors.append({"value":i,"label":COLORS[i],"swatch":Color(Style.PALETTE[i])})
	menu._left(I18n.t(label),Vector2(menu.LEFT,y),menu.TEXT_BODY,.41)
	menu.choices.field(null,{"key":"style_"+key,"value":p[key],"choices":colors,"swatches":true},Vector2(.22,y),.90,.07)

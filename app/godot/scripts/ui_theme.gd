extends RefCounted
## Application chrome and vector glyphs only. Never transform media or subtitle samples.
## Default entries preserve the original float expressions exactly.
class Events extends RefCounted:
	signal changed

const DEFAULT := "default"
const KEY := "color_theme"
const CUSTOM := "custom"
const CUSTOM_KEY := "custom_theme"
const EDIT_CUSTOM := "edit_custom_theme"
const MATERIAL_KEY := "panel_material"
const SOLID := "solid"
const GLASS := "glass"
const Custom := preload("res://scripts/custom_palette.gd")
const OPTIONS := [
	{"value": "default", "label": "Obsidian black"},
	{"value": "pearl", "label": "Pearl"},
	{"value": "sand", "label": "Warm sand"},
	{"value": "jade", "label": "Jade mist"},
	{"value": "ocean", "label": "Deep ocean"},
	{"value": "dusk", "label": "Dusk violet"},
	{"value": "smoke", "label": "Smoke gray"},
	{"value": "mist", "label": "Mist gray"},
]
const ORIGINAL := {
	"panel": Color(0.065, 0.075, 0.095, 0.98), "tile": Color(0.105, 0.12, 0.15, 1.0),
	"accent": Color(0.54, 0.93, 0.77), "muted": Color(0.56, 0.62, 0.69),
	"text": Color(0.93, 0.95, 0.98), "label": Color.WHITE,
	"primary_ink": Color(0.045, 0.1, 0.085), "selected": Color(0.16, 0.31, 0.27),
	"hover": Color(0.23, 0.43, 0.38), "primary_hover": Color(0.67, 1.0, 0.86),
	"disabled": Color(0.085, 0.095, 0.115), "primary_disabled": Color(0.26, 0.44, 0.38),
	"disabled_ink": Color(0.56, 0.62, 0.69) * Color(0.7, 0.7, 0.7),
	"tooltip": Color(0.02, 0.025, 0.03, 0.92), "knob": Color.WHITE,
	"track": Color(0.3, 0.35, 0.4), "track_tick": Color(0.7, 0.74, 0.78),
	"divider": Color(0.17, 0.2, 0.24), "placeholder": Color(0.13, 0.15, 0.18),
	"preview_track": Color(0.22, 0.29, 0.30), "folder": Color(0.98, 0.78, 0.36),
	"provider_ink": Color(0.9, 0.9, 0.9), "active_ink": Color(0.75, 0.78, 0.80),
	"warning": Color(0.86, 0.74, 0.42, 0.9), "danger": Color(1.0, 0.45, 0.4),
	"danger_surface": Color(0.42, 0.1, 0.1, 0.9), "danger_hover": Color(0.55, 0.14, 0.14, 0.95),
	"record": Color(1.0, 0.30, 0.28), "muted_hover": Color(0.19, 0.22, 0.26),
	"editor_ink": Color(0.06, 0.18, 0.14), "account_editor_ink": Color(0.04, 0.10, 0.08),
	"inactive_scroll": Color(0.4, 0.45, 0.5), "swatch_ring": Color.WHITE,
	"swatch_check": Color("17232c"), "media_hover": Color(0.09, 0.17, 0.18),
	"outline": Color(0.72, 0.79, 0.82, 0.85), "hover_border": Color(0.38, 0.94, 0.73),
	"favorite": Color(1.0, 0.23, 0.30), "brand_ink": Color(0.87, 0.92, 0.94),
	"domain_ink": Color(0.66, 0.73, 0.78), "low_power": Color(1.0, 0.42, 0.38),
	"plugged": Color(1.0, 0.76, 0.36), "remove_surface": Color(0.24, 0.10, 0.12),
	"remove_ink": Color(1.0, 0.63, 0.63), "scene_check": Color(0.04, 0.1, 0.08),
	"music_danger": Color(1, 0.48, 0.46), "gesture_surface": Color(0.045, 0.075, 0.085),
	"gesture_ink": Color(0.90, 0.94, 0.98), "gesture_accent": Color(0.36, 0.88, 0.72),
	"gesture_target": Color(0.35, 0.48, 0.53), "pip_selected": Color(0.12, 0.25, 0.23),
	"pip_held": Color(1.0, 0.78, 0.35), "browser_feedback": Color("10141b"),
	"browser_rim": Color(0.02, 0.03, 0.04, 0.60), "browser_error": Color("ef8d80"),
	"browser_mark": Color(0.7, 0.85, 0.82), "browser_tab": Color("141a22"),
	"browser_tab_selected": Color("294b42"), "web_title": Color("f0f5fa"),
	"web_icon": Color("77bba9"), "web_input": Color("172535"),
	"web_search": Color("8fa4b8"), "web_input_ink": Color("dce9f2"),
	"web_hint": Color("91a4b7"), "web_resume": Color("d9e1eb"),
	"web_heading": Color("c7d5e3"), "web_arrow": Color("8da5b7"),
	"web_card": Color("15212e"), "web_card_hover": Color("253e4a"),
	"web_caption": Color("dbe6ef"), "web_supported": Color("70dfb6"),
	"seek_panel": Color(0.025, 0.035, 0.045, 0.78), "seek_track": Color(0.42, 0.47, 0.52, 0.85),
	"seek_origin": Color(0.75, 0.78, 0.82, 0.8), "hud_text": Color(0.9, 0.95, 0.97),
	"hud_outline": Color(0.015, 0.02, 0.03), "gauge_tick": Color(0.55, 0.62, 0.68, 0.85),
}

# Each scheme supplies every semantic family; ORIGINAL supplies alpha, never new-theme RGB.
const SCHEMES := {
	"pearl": {"light": true, "knob": "ffffff", "panel": "edf2f8", "tile": "dce5f1", "text": "182d48", "muted": "53667e",
		"accent": "285fc2", "on_accent": "ffffff", "selected": "c3d6f4", "hover": "cbdcf5",
		"accent_hover": "174caa", "disabled": "e1e7ef", "disabled_ink": "7b889a", "track": "9aaec7",
		"border": "9aaec7", "warning": "8a590b", "danger": "b33745", "danger_surface": "f1dce2", "folder": "976514"},
	"sand": {"light": true, "knob": "ffffff", "panel": "f3ece0", "tile": "e7ddcc", "text": "3d3329", "muted": "71614f",
		"accent": "9a4b30", "on_accent": "fff7ed", "selected": "e6c8b5", "hover": "ebd3c2",
		"accent_hover": "803a24", "disabled": "e9e1d6", "disabled_ink": "948878", "track": "b3a18c",
		"border": "b6a38c", "warning": "855915", "danger": "a82f3d", "danger_surface": "efdbd5", "folder": "916514"},
	"jade": {"light": true, "knob": "ffffff", "panel": "e8f1ed", "tile": "d3e4dc", "text": "203d36", "muted": "536e64",
		"accent": "186f58", "on_accent": "f4fff9", "selected": "b5d9ca", "hover": "bedfd1",
		"accent_hover": "105945", "disabled": "dce7e1", "disabled_ink": "81958b", "track": "93b3a4",
		"border": "91ad9f", "warning": "825b11", "danger": "ac354a", "danger_surface": "eddae0", "folder": "826417"},
	"ocean": {"light": false, "knob": "ffffff", "panel": "101e31", "tile": "1b304c", "text": "e6f1ff", "muted": "a1b8d4",
		"accent": "86d5ff", "on_accent": "0c2940", "selected": "294e71", "hover": "305b7d",
		"accent_hover": "b0e7ff", "disabled": "17253b", "disabled_ink": "687e9a", "track": "466483",
		"border": "57799b", "warning": "f5ce7a", "danger": "ff969e", "danger_surface": "522c40", "folder": "efc982"},
	"dusk": {"light": false, "knob": "ffffff", "panel": "241f31", "tile": "373047", "text": "f3edff", "muted": "bcb0cd",
		"accent": "d4b3ff", "on_accent": "33203f", "selected": "57426c", "hover": "604d77",
		"accent_hover": "e6cdff", "disabled": "302b3d", "disabled_ink": "81758f", "track": "6f5c83",
		"border": "8b759e", "warning": "f2cc8b", "danger": "ffa0ad", "danger_surface": "603345", "folder": "e5c58c"},
	# Between the white and the near-black ones: for eyes that find the light panels glaring.
	"smoke": {"light": false, "knob": "ffffff", "panel": "33363c", "tile": "474b53", "text": "fbfcfe", "muted": "c8cdd6",
		"accent": "9ad0ff", "on_accent": "0c2033", "selected": "4c5f73", "hover": "566b80",
		"accent_hover": "c2e3ff", "disabled": "3c4046", "disabled_ink": "9097a1", "track": "747b86",
		"border": "8b929d", "warning": "f5ce7a", "danger": "ffa3aa", "danger_surface": "5c363f", "folder": "efc982"},
	"mist": {"light": true, "knob": "ffffff", "panel": "cfd2d6", "tile": "bfc4cb", "text": "12161c", "muted": "3d4550",
		"accent": "1f4fa8", "on_accent": "ffffff", "selected": "b0c1de", "hover": "b8c8e1",
		"accent_hover": "163c85", "disabled": "c6cacf", "disabled_ink": "6b737e", "track": "7f8894",
		"border": "7f8894", "warning": "6e450a", "danger": "9c2536", "danger_surface": "dfc4ca", "folder": "75500f"},
}
const FAMILIES := {
	"panel": ["panel", "tooltip", "gesture_surface", "browser_feedback"],
	"tile": ["tile", "placeholder", "web_input", "web_card", "browser_tab"],
	"text": ["text", "label", "provider_ink", "active_ink", "brand_ink", "gesture_ink", "web_title", "web_input_ink", "web_resume", "web_caption"],
	"muted": ["muted", "domain_ink", "inactive_scroll", "web_hint", "web_heading", "web_search", "web_arrow", "gesture_target"],
	"accent": ["accent", "gesture_accent", "browser_mark", "web_icon", "web_supported", "hover_border"],
	"knob": ["knob"],
	"on_accent": ["primary_ink", "editor_ink", "account_editor_ink", "swatch_check", "scene_check"],
	"selected": ["selected", "pip_selected", "browser_tab_selected"],
	"hover": ["hover", "media_hover", "muted_hover", "web_card_hover"],
	"accent_hover": ["primary_hover"], "disabled": ["disabled", "primary_disabled"],
	"disabled_ink": ["disabled_ink"], "track": ["track", "preview_track", "divider"],
	"border": ["track_tick", "outline", "swatch_ring"],
	# Playback overlays and webpage dimming have content semantics, independent of UI paper.
	"fixed": ["seek_panel", "seek_track", "seek_origin", "hud_text", "hud_outline", "gauge_tick", "browser_rim"],
	"warning": ["warning", "plugged", "pip_held"], "folder": ["folder"],
	"danger": ["danger", "record", "favorite", "low_power", "remove_ink", "music_danger", "browser_error"],
	"danger_surface": ["danger_surface", "danger_hover", "remove_surface"],
}

static var events := Events.new()
static var current := DEFAULT
static var revision := 0
static var _colors: Dictionary = _live(ORIGINAL)
static var custom_data: Dictionary = {}
## Frosted glass, in the modern layout only: the surfaces keep the chosen colour and let some of the scene
## behind them through (menu_glass.gd), so every colour has its own glass.
static var glass := false
## What the material row shows; empty where there is none (the classic layout).
static var material := ""

static func normalize(value: Variant) -> String:
	return str(value) if value is String and (value in [DEFAULT, CUSTOM] or SCHEMES.has(value)) else DEFAULT

static func set_custom(value: Variant) -> bool:
	var data := Custom.normalize(value)
	if data == custom_data: return false
	custom_data = data
	if current == CUSTOM:
		_colors = _drawn(CUSTOM); revision += 1; events.changed.emit()
	return true

static func custom_seeds(data: Dictionary) -> Dictionary:
	return {"background": Color(ORIGINAL.panel, 1), "accent": ORIGINAL.accent, "text": "auto"} if data.is_empty() else data.duplicate(true)

static func custom_palette(data: Dictionary) -> Dictionary:
	if data.is_empty(): return ORIGINAL.duplicate()
	return _from_scheme(Custom.make(data))

static func save_custom(settings: ConfigFile, value: Variant) -> void:
	set_custom(value)
	settings.set_value("ui", CUSTOM_KEY, custom_data.duplicate(true))
	save_choice(settings, CUSTOM)

static func use(value: Variant, frosted: bool = glass) -> bool:
	var id := normalize(value)
	if current == id and glass == frosted: return false
	current = id; glass = frosted
	_colors = _drawn(id)
	revision += 1
	events.changed.emit()
	return true

static func palette(value: Variant) -> Dictionary:
	var id := normalize(value)
	var result := ORIGINAL.duplicate()
	if id == DEFAULT: return result
	if id == CUSTOM: return custom_palette(custom_data)
	return _from_scheme(SCHEMES[id])

static func _drawn(id: String) -> Dictionary:
	return _frosted(_live(palette(id))) if glass else _live(palette(id))

## Glass. Every surface takes GLASS_SHARE of the blurred scene, whose tones are first drawn together
## (room * gain + floor): a lamp behind a dark panel must not wash out its words, nor a night sky sink a
## light one. So each surface stays between two known colours, and every ink is fitted to both.
const GLASS_SHARE := 0.24 # 0.38 left the words tiring to read (2027-01-02)
const GLASS_DARK := Vector2(0.0, 0.42) # floor, gain
const GLASS_LIGHT := Vector2(0.34, 0.5)
## What the inks keep before the worst scene there can be (all black or all white): on the panel, on a control.
## More than the solid colours ask for: a surface that changes under the words makes them tiring.
const GLASS_TEXT := Vector2(12.0, 7.0)
const GLASS_QUIET := Vector2(7.8, 4.9)
const GLASS_ACCENT := Vector2(6.0, 4.0)
const GLASS_MARK := Vector2(5.5, 3.8) # a warning, a folder
## But nothing comes nearer to the text than this share of its contrast. Without it every accent and every quiet
## word ended up white: no colour left, and nothing to tell a heading from its note.
const GLASS_BELOW := 0.78
const GLASS_OFF := 3.2 # what cannot be used now stays faint
const GLASS_LIT := Vector2(4.5, 3.05) # on a chosen control: words, marks
## The shared scene brings the surfaces closer together, so controls stand this much further off the panel.
const GLASS_LIFT := 1.25
## How solid a sheet is over the real room, which no app may take a picture of: what is behind stays sharp there.
const GLASS_COVER := 0.85
static func glass_tones() -> Vector2: return GLASS_LIGHT if light() else GLASS_DARK
## The floor is in the panel's hue: by night the panel dims without turning gray.
static func glass_tint(panel: Color = _colors.panel) -> Vector3:
	return Vector3(panel.r, panel.g, panel.b) / maxf(maxf(panel.r, panel.g), maxf(panel.b, 0.01))

## [tone] with the darkest (0) or brightest (1) scene behind it.
static func glass_face(tone: Color, room: float, panel: Color = _colors.panel) -> Color:
	var tones := glass_tones(); var tint := glass_tint(panel)
	var grey := tones.y * room
	return Color(tone.lerp(Color(tint.x * tones.x + grey, tint.y * tones.x + grey, tint.z * tones.x + grey), GLASS_SHARE), tone.a)

## What an ink on a surface of this role must read on: the colour itself, or its glass before any scene.
static func faces(tone: Color) -> Array:
	return [glass_face(tone, 0.0), glass_face(tone, 1.0)] if glass and _apart(tone, color("panel")) < glass_reach() + 0.06 else [tone]

static func _apart(a: Color, b: Color) -> float: return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

## Surfaces are the colours this near the panel's; what is farther off (the accent, a colour sample, a picture's
## own plate) stays solid. Measured in the shader, so a hover needs no material of its own.
static func glass_reach() -> float:
	var reach := 0.0
	for role in ["tile", "selected", "hover", "disabled"]: reach = maxf(reach, _apart(color(role), color("panel")))
	return reach + 0.01

static func _frosted(colors: Dictionary) -> Dictionary:
	var panel: Color = colors.panel
	# What each ink was designed to read at: on the panel and a control, and for words also on a lit one.
	var designed := {}
	for family in ["text", "muted", "accent", "disabled_ink", "warning", "danger", "folder"]:
		for role in FAMILIES[family]:
			var ink := Color(colors[role], 1.0)
			designed[role] = [Custom.minimum(ink, [panel, colors.tile]), Custom.minimum(ink, [colors.selected]), Custom.minimum(ink, [colors.hover])]
	for role in FAMILIES.tile + FAMILIES.selected + FAMILIES.hover:
		if role == "web_input": continue
		var tone: Color = colors[role]
		colors[role] = Color(panel.r + (tone.r - panel.r) * GLASS_LIFT, panel.g + (tone.g - panel.g) * GLASS_LIFT, panel.b + (tone.b - panel.b) * GLASS_LIFT, tone.a).clamp()
	var on := {}
	for role in ["panel", "tile", "selected", "hover"]: on[role] = [glass_face(colors[role], 0.0, panel), glass_face(colors[role], 1.0, panel)]
	var end := Color.BLACK if light() else Color.WHITE
	var most := Vector2.ZERO # the text's own, fitted first
	for role in designed:
		var ink: Color = colors[role]
		var wanted := GLASS_TEXT if role in FAMILIES.text else GLASS_QUIET if role in FAMILIES.muted else GLASS_ACCENT if role in FAMILIES.accent else GLASS_MARK
		if role in FAMILIES.disabled_ink: wanted = Vector2.ONE * minf(GLASS_OFF, designed[role][0])
		elif most != Vector2.ZERO and not role in FAMILIES.text: wanted = wanted.min(most * GLASS_BELOW)
		var fitted := Custom.fit(Custom.fit(Color(ink, 1.0), on.panel, end, wanted.x), on.tile, end, wanted.y)
		# A chosen control keeps its inks, so that is met here. Marks and notes on a hovered one are fitted there
		# and then (ink_on): meeting it here would cost them their colour.
		var words: bool = role in FAMILIES.text
		fitted = Custom.fit(fitted, on.selected, end, minf(GLASS_LIT.x if words else GLASS_LIT.y, designed[role][1]))
		if words: fitted = Custom.fit(fitted, on.hover, end, minf(GLASS_LIT.x, designed[role][2]))
		colors[role] = Color(fitted, ink.a)
		if role == "text": most = Vector2(Custom.minimum(fitted, on.panel), Custom.minimum(fitted, on.tile))
	return colors

## What the menus actually draw, for any palette including the viewer's own: controls stand a
## little further off the panel, and the selected and hover fills are quiet tints of the accent,
## so one selected look serves every theme. palette() stays the palette as designed.
const TILE_LIFT := 1.55
# Many choices (segmented picture options, switches) mark the selection by fill alone, with
# white ink: the selected tint must stand clearly off the lifted controls around it.
const SELECTED_TINT := 0.30
const HOVER_TINT := 0.42
static func _live(source: Dictionary) -> Dictionary:
	var colors := source.duplicate()
	var panel: Color = colors.panel
	var accent: Color = colors.accent
	var ink: Color = colors.text
	# Text stays as readable on every derived surface as the palette made it on the panel.
	var floor := minf(4.5, _contrast(ink, panel))
	for role in FAMILIES.tile:
		# The browser's address field keeps its tint: pushed further, a blue field turns loud.
		if role == "web_input": continue
		var tone: Color = colors[role]
		var lift := TILE_LIFT
		var moved := tone
		while true:
			moved = Color(panel.r + (tone.r - panel.r) * lift, panel.g + (tone.g - panel.g) * lift, panel.b + (tone.b - panel.b) * lift).clamp()
			if lift <= 1.0 or _contrast(ink, moved) >= minf(floor, _contrast(ink, tone)): break
			lift = maxf(1.0, lift - 0.11)
		colors[role] = Color(moved, tone.a)
	# Selection and hover never stand less clearly off a control than the palette designed them to.
	var selected := _distinct(panel, accent, SELECTED_TINT, colors.tile, _contrast(source.selected, source.tile), ink, floor)
	var hover := _distinct(panel, accent, HOVER_TINT, colors.tile, _contrast(source.hover, source.tile), ink, floor)
	for role in FAMILIES.selected: colors[role] = Color(selected, colors[role].a)
	for role in FAMILIES.hover: colors[role] = Color(hover, colors[role].a)
	return colors

## The panel tinted towards the accent from [amount] up, until it stands off [tile] at least as
## much as [designed], while text on it stays readable.
static func _distinct(panel: Color, accent: Color, amount: float, tile: Color, designed: float, ink: Color, floor: float) -> Color:
	var tone := _tint(panel, accent, amount, ink, floor)
	while _contrast(tone, tile) < designed and amount < 0.6:
		amount += 0.03
		var next := panel.lerp(accent, amount)
		if _contrast(ink, next) < floor: break
		tone = next
	return tone

static func _tint(panel: Color, accent: Color, amount: float, ink: Color, floor: float) -> Color:
	while amount > 0.02 and _contrast(ink, panel.lerp(accent, amount)) < floor: amount *= 0.75
	return panel.lerp(accent, amount)

static func _from_scheme(scheme: Dictionary) -> Dictionary:
	var result := ORIGINAL.duplicate()
	for family in FAMILIES:
		if family == "fixed": continue
		var tone: Color = scheme[family] if scheme[family] is Color else Color(str(scheme[family]))
		for role in FAMILIES[family]: result[role] = Color(tone, ORIGINAL[role].a)
	# Preset swatches include white; their check must stay dark on the sample itself.
	result.swatch_check = ORIGINAL.swatch_check
	result.outline = Color(scheme.muted if scheme.muted is Color else Color(str(scheme.muted)), ORIGINAL.outline.a)
	return result

## A private browser window's surfaces: the theme's own, tinted, so its texts and icons still read on them.
static func private_tint(surface: Color) -> Color:
	return Color(surface.lerp(Color("5a24b8"), 0.30), surface.a)

static func color(role: String) -> Color:
	assert(_colors.has(role), "Unknown UI theme role: " + role)
	return _colors.get(role, Color.MAGENTA)

static func load_choice(settings: ConfigFile) -> String:
	set_custom(settings.get_value("ui", CUSTOM_KEY, {}))
	return normalize(settings.get_value("ui", KEY, DEFAULT))

static func save_choice(settings: ConfigFile, value: Variant) -> String:
	var id := normalize(value)
	settings.set_value("ui", KEY, id)
	use(id)
	return id

static func save_material(settings: ConfigFile, value: Variant) -> void:
	material = GLASS if value is String and value == GLASS else SOLID
	settings.set_value("ui", MATERIAL_KEY, material)
	# The material is a choice of its own: the colour it is seen in stays, and stays unwritten.
	use(current, material == GLASS)

static func material_row() -> Dictionary:
	return {"title": "Panel material", "key": MATERIAL_KEY, "value": material,
		"choices": [{"value": SOLID, "label": "Solid"}, {"value": GLASS, "label": "Frosted glass"}]}

static func row(value: Variant) -> Dictionary:
	var options := OPTIONS.duplicate(true)
	options.append({"value": CUSTOM, "label": "Custom theme"})
	for option in options:
		var colors := palette(option.value)
		option["swatch"] = Color(colors.panel, 1.0)
		option["swatch_accent"] = Color(colors.accent, 1.0)
	return {"title": "Color theme", "key": KEY, "value": normalize(value), "swatches": true, "choices": options,
		"edit": {"key": EDIT_CUSTOM, "label": "Customize"}}

static func swatch_ink(sample: Color) -> Color:
	return ORIGINAL.swatch_check if _contrast(ORIGINAL.swatch_check, sample) >= _contrast(Color.WHITE, sample) else Color.WHITE

static func light() -> bool:
	if current == CUSTOM: return not custom_data.is_empty() and Custom.luminance(custom_data.background) >= 0.179
	return bool(SCHEMES.get(current, {}).get("light", false))

static func original() -> bool:
	return current == DEFAULT or (current == CUSTOM and custom_data.is_empty())

static func slider_outline() -> Color:
	if current == CUSTOM: return ORIGINAL.swatch_check
	return color("text") if light() else color("primary_ink")

static func playback_color(role: String) -> Color:
	# The original HUD had mint fill and thumb. Preserve it exactly; new themes
	# get a white thumb on the same subdued dark playback HUD.
	if role == "knob": return ORIGINAL.accent if original() else ORIGINAL.knob
	return ORIGINAL.accent if role == "accent" else color(role)

static func site_icon_color(icon: String, source: Color) -> Color:
	if current == CUSTOM and not custom_data.is_empty():
		if icon in ["site_appletv", "site_niconico"]: return color("text")
		var surfaces: Array = []
		for role in ["web_card", "web_card_hover", "tile", "hover", "selected"]: surfaces.append_array(faces(color(role)))
		return Color(Custom.fit(source, surfaces, Color.BLACK if light() else Color.WHITE, 3.0), source.a)
	if not light(): return source
	if icon in ["site_appletv", "site_niconico"]: return color("text")
	# Graphics need 3:1. Keep already readable brand colors exactly, otherwise
	# find the smallest hue-preserving darkening across every card state.
	if _site_icon_readable(source): return source
	var lower := 0.0; var upper := 1.0
	for step in 12:
		var brightness := (lower + upper) * 0.5
		if _site_icon_readable(source.darkened(1.0 - brightness)): lower = brightness
		else: upper = brightness
	return source.darkened(1.0 - lower)

static func _site_icon_readable(ink: Color) -> bool:
	for role in ["web_card", "web_card_hover", "tile", "hover", "selected"]:
		if Custom.minimum(ink, faces(color(role))) < 3.0: return false
	return true

## [ink] itself while it reads on [fill], else moved towards the clearer of the two text colours just far enough.
static func ink_on(ink: Color, fill: Color, ratio: float) -> Color:
	ratio /= maxf(ink.a * ink.a, 0.3) # A translucent ink has to stand out more.
	var under := faces(fill)
	if Custom.minimum(ink, under) >= ratio: return ink
	var end := color("text") if Custom.minimum(color("text"), under) >= Custom.minimum(color("primary_ink"), under) else color("primary_ink")
	if Custom.minimum(end, under) <= Custom.minimum(ink, under): return ink
	return Color(Custom.fit(Color(ink, 1.0), under, Color(end, 1.0), ratio), ink.a)

## A hover under the eyes. They light every control they pass, so it stands off the control's own
## surface ([rest], over the [ground] it is drawn on) by this at most: seen, without a flash at every
## glance. Fills already that quiet stay as they are. A [frame] (a ring around a swatch, a border) is too thin for
## that and goes half the way instead.
const EYE_HOVER_CONTRAST := 1.5
const EYE_FRAME := 0.5
static func eye_hover(rest: Color, fill: Color, frame := false, ground := color("panel")) -> Color:
	# A light panel let through turns darker over a film, towards the fill.
	var base := Color.BLACK.lerp(Color(ground, 1.0), ground.a) if light() else Color(ground, 1.0)
	var under := base.lerp(Color(rest, 1.0), rest.a)
	if frame: return Color(under.lerp(fill, EYE_FRAME), fill.a)
	if _contrast(under, fill) <= EYE_HOVER_CONTRAST: return fill
	var near := 0.0; var far := 1.0
	for step in 10:
		var middle := (near + far) * 0.5
		if _contrast(under, under.lerp(fill, middle)) <= EYE_HOVER_CONTRAST: near = middle
		else: far = middle
	return Color(under.lerp(fill, near), fill.a)

static func _contrast(first: Color, second: Color) -> float:
	var a := first.srgb_to_linear(); var b := second.srgb_to_linear()
	var left := a.r * 0.2126 + a.g * 0.7152 + a.b * 0.0722
	var right := b.r * 0.2126 + b.g * 0.7152 + b.b * 0.0722
	return (maxf(left, right) + 0.05) / (minf(left, right) + 0.05)

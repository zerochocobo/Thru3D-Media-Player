extends RefCounted
## Which language is spoken, then how well it is recognized: the languages on top, and under them the
## versions of the one chosen. State comes from LiveInterpretation.speech_state().
const Card := preload("res://scripts/modern_ui/download_card.gd")
const Live := preload("res://scripts/live_interpretation.gd")
const I18n := preload("res://scripts/i18n.gd")
const COLUMNS := 4
const GAP := 0.010
const CHIP := 0.062
const CARD := 0.104

static func height(speech: Dictionary) -> float:
	return ceili(speech.get("languages", []).size() / float(COLUMNS)) * (CHIP + GAP) + 0.014 + CARD

## Draws downwards from [top], the upper edge.
static func draw(menu: Node3D, left: float, right: float, top: float, speech: Dictionary) -> void:
	var languages: Array = speech.get("languages", [])
	var width := (right - left - GAP * (COLUMNS - 1)) / COLUMNS
	for index in languages.size():
		var row: Dictionary = languages[index]
		var centre := Vector2(left + width * 0.5 + (index % COLUMNS) * (width + GAP), top - CHIP * 0.5 - int(index / COLUMNS) * (CHIP + GAP))
		var chosen: bool = row.value == speech.language
		menu.choices._button({"kind": "choose", "key": "listening_source", "value": row.value}, "", centre, Vector2(width, CHIP), null, chosen)
		var button: Dictionary = menu._buttons.back()
		if not chosen: button.base_color = menu._card_fill()
		button.node.material_override.set_shader_parameter("surface_color", button.base_color)
		button["caption_grown"] = true
		var words: Label3D = button.node.get_child(0)
		words.text = Live.language_name(row.value)
		var cut: bool = menu._fit_label(words, width - (0.075 if row.ready else 0.025))
		if cut: menu._tips[button.target] = Live.language_name(row.value)
		if not row.ready: continue
		# Here already: nothing to fetch.
		var mark: MeshInstance3D = menu._icon("check", Vector3(width * 0.5 - 0.022, 0, 0.004), 0.022, menu.ACCENT, button.node)
		Card._ink(mark)
	var versions: Array = speech.get("versions", [])
	if versions.is_empty(): return
	var under := top - ceili(languages.size() / float(COLUMNS)) * (CHIP + GAP) - 0.014 - CARD * 0.5
	var span := (right - left - GAP * (versions.size() - 1)) / versions.size()
	for index in versions.size():
		var view: Dictionary = versions[index].duplicate()
		# Screen mirroring has one version, so its card is the language itself.
		view.title = Live.language_name(speech.language) if view.id == Live.LIVE else Live.version_name(view.id)
		if view.id == Live.SENSE:
			view.hint = I18n.t("One download for %s") % Live.name_list(Live.languages(Live.SENSE))
		Card.draw(menu, Rect2(left + index * (span + GAP), under - CARD * 0.5, span, CARD), view, "listening_model")

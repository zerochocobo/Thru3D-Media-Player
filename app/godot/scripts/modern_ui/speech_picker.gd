extends RefCounted
## Which language is spoken, then how well it is recognized: a few languages on top, and under them the
## versions of the one chosen. The last place opens all of them, page by page; choosing one comes back.
## State comes from LiveInterpretation.speech_state(), the page from the menu's choices.
const Card := preload("res://scripts/modern_ui/download_card.gd")
const Live := preload("res://scripts/live_interpretation.gd")
const I18n := preload("res://scripts/i18n.gd")
const COLUMNS := 4
const GAP := 0.010
const CHIP := 0.062
const CARD := 0.104
## The first view's languages, with one place more for the rest.
const FIRST := 7
const LINES := 5
const LOW_CHIP := 0.054
const LOW_GAP := 0.008
const PAGER := 0.050
## Narrower than this, three cards do not stand side by side: the third gets a line of its own.
const NARROWEST := 0.33

static func height(speech: Dictionary, width: float, page: int = -1) -> float:
	if page >= 0: return LINES * (LOW_CHIP + LOW_GAP) + PAGER
	var lines := 2 if _across(speech, width) < speech.get("versions", []).size() else 1
	return _rows(speech) * (CHIP + GAP) + 0.014 + CARD + (lines - 1) * (CARD + GAP)

static func _rows(speech: Dictionary) -> int:
	return ceili(mini(speech.get("languages", []).size(), FIRST + 1) / float(COLUMNS))

## How many cards share the first line.
static func _across(speech: Dictionary, width: float) -> int:
	var count: int = speech.get("versions", []).size()
	return count if count < 3 or (width - GAP * (count - 1)) / count >= NARROWEST else 2

## The one chosen, those already here, then the usual ones; in the order of the whole list.
static func first(speech: Dictionary) -> Array:
	var all: Array = speech.get("languages", [])
	if all.size() <= FIRST + 1: return all
	var wanted := all.filter(func(row): return row.value == speech.language)
	for row in all.filter(func(row): return row.ready) + all:
		if wanted.size() < FIRST and row not in wanted: wanted.append(row)
	return all.filter(func(row): return row in wanted)

static func page_of(speech: Dictionary) -> int:
	return maxi(0, speech.languages.find_custom(func(row): return row.value == speech.language)) / (COLUMNS * LINES)

## Draws downwards from [top], the upper edge.
static func draw(menu: Node3D, left: float, right: float, top: float, speech: Dictionary) -> void:
	var all: Array = speech.get("languages", [])
	var width := (right - left - GAP * (COLUMNS - 1)) / COLUMNS
	if menu.choices.page >= 0:
		var per := COLUMNS * LINES
		var pages := ceili(all.size() / float(per))
		menu.choices.page = mini(menu.choices.page, pages - 1)
		var shown := all.slice(menu.choices.page * per, (menu.choices.page + 1) * per)
		for index in shown.size():
			_chip(menu, shown[index], speech, _place(left, top, width, index, LOW_CHIP, LOW_GAP), Vector2(width, LOW_CHIP))
		menu.choices.pager(pages, Vector2((left + right) * 0.5, top - LINES * (LOW_CHIP + LOW_GAP) - PAGER * 0.5), PAGER)
		return
	var few := first(speech)
	for index in few.size(): _chip(menu, few[index], speech, _place(left, top, width, index, CHIP, GAP), Vector2(width, CHIP))
	if few.size() < all.size(): _more(menu, _place(left, top, width, few.size(), CHIP, GAP), Vector2(width, CHIP), page_of(speech))
	var versions: Array = speech.get("versions", [])
	if versions.is_empty(): return
	var under := top - _rows(speech) * (CHIP + GAP) - 0.014 - CARD * 0.5
	var across := _across(speech, right - left)
	# The headset's only version of a language is the language itself.
	var alone := versions.filter(func(view): return view.id != Live.REMOTE).size() < 2
	for index in versions.size():
		var view: Dictionary = versions[index].duplicate()
		view.title = Live.language_name(speech.language) if alone and view.id == Live.BUILTIN else Live.version_name(view.id)
		var shared: Array = Live.Packs.together(speech.language) if view.id == Live.BUILTIN else Live.SENSE_LANGUAGES.keys() if view.id == Live.SENSE else []
		if shared.size() > 1: view.hint = I18n.t("One download for %s") % Live.name_list(shared)
		var line := int(index / across)
		var share := mini(across, versions.size() - line * across)
		var span := (right - left - GAP * (share - 1)) / share
		Card.draw(menu, Rect2(left + (index % across) * (span + GAP), under - CARD * 0.5 - line * (CARD + GAP), span, CARD), view, "listening_model")

static func _place(left: float, top: float, width: float, index: int, tall: float, gap: float) -> Vector2:
	return Vector2(left + width * 0.5 + (index % COLUMNS) * (width + GAP), top - tall * 0.5 - int(index / COLUMNS) * (tall + gap))

static func _chip(menu: Node3D, row: Dictionary, speech: Dictionary, centre: Vector2, size: Vector2) -> void:
	var chosen: bool = row.value == speech.language
	menu.choices._button({"kind": "choose", "key": "listening_source", "value": row.value}, "", centre, size, null, chosen)
	_words(menu, Live.language_name(row.value), size.x - (0.075 if row.ready else 0.025), chosen)
	if not row.ready: return
	# Here already: nothing to fetch.
	Card._ink(menu._icon("check", Vector3(size.x * 0.5 - 0.022, 0, 0.004), 0.022, menu.ACCENT, menu._buttons.back().node))

static func _more(menu: Node3D, centre: Vector2, size: Vector2, page: int) -> void:
	menu.choices._button({"kind": "page", "key": "listening_source", "to": page}, "", centre, size)
	var label := _words(menu, I18n.t("More languages"), size.x - 0.070, false)
	label.position.x -= 0.014
	Card._ink(menu._icon("next", Vector3(size.x * 0.5 - 0.024, 0, 0.004), 0.026, menu.MUTED, menu._buttons.back().node))

static func _words(menu: Node3D, text: String, room: float, chosen: bool) -> Label3D:
	var button: Dictionary = menu._buttons.back()
	if not chosen: button.base_color = menu._card_fill()
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	button["caption_grown"] = true
	var label: Label3D = button.node.get_child(0)
	label.text = text
	if menu._fit_label(label, room): menu._tips[button.target] = text
	return label

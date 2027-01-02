extends RefCounted
## Starred performers of an Emby, Jellyfin or Stash server: the second tab of its favorites, and the heart on a
## performer's own page. The stars are the server's, so its other apps show the same ones.
const I18n := preload("res://scripts/i18n.gd")
const MODE := "people"
const FILMS := 1196 # the browser's ACTION + 196
const PEOPLE := 1197
const STAR := 1198
const TABS := [["Videos", FILMS], ["Performers", PEOPLE]]
const GAP := 0.014
var _owner: WeakRef
var browser: RefCounted:
	get: return _owner.get_ref()
## Whose page was opened last: {"id", "name"}, and "favorite" once the server has said.
var person := {}

func _init(owner: RefCounted) -> void: _owner = weakref(owner)

func offered() -> bool: return browser.capabilities.get("favorite_people", false)

## The favorites, with their two tabs.
func tabbed() -> bool: return offered() and browser.view == "scenes" and browser.query.get("favorites", false)

## The tab that lists people instead of films.
func listed() -> bool: return tabbed() and browser.query.get("mode", "") == MODE

## A performer's own page: a series opened from it, or another filter in its place, is not.
func shown() -> bool:
	return offered() and browser.view == "scenes" and not person.is_empty() and not browser.query.has("mode") \
		and browser.query.get("performers", []) == [str(person.id)]

func open(target: Dictionary) -> void:
	person = {"id": str(target.id), "name": str(target.get("name", ""))}
	if target.has("favorite"): person.favorite = bool(target.favorite)

## A film's list of people does not say who is starred.
func ask() -> void:
	if not shown() or person.has("favorite"): return
	if browser.pending.values().any(func(sent): return sent.action == "person"): return
	browser.request("person", {"scene_id": person.id})

func receive(expected: Dictionary, data: Dictionary) -> void:
	if data.get("state") != "ready" or str(expected.get("scene_id", "")) != str(person.get("id", "")): return
	person.favorite = bool(data.get("person", {}).get("favorite", false))
	if person.favorite and shown(): browser.menu.refresh()

func starred(id: String, selected: bool) -> void:
	if str(person.get("id", "")) == id: person.favorite = selected

func action(target: int) -> bool:
	var browser := self.browser
	if target == STAR and shown():
		if not browser.busy: browser.request("favorite", {"scene_id": person.id, "favorite": not person.get("favorite", false)}); browser.menu.refresh()
		return true
	if target not in [FILMS, PEOPLE] or not tabbed(): return false
	if (target == PEOPLE) == listed(): return true
	browser.query = {"page": 1, "q": "", "all_tags": true, "favorites": true}
	if target == PEOPLE: browser.query.mode = MODE
	browser.browse(); browser.menu.refresh()
	return true

## The left of the line above the covers: from their edge to the sort button, which keeps its place.
func _span() -> Vector2:
	var menu: Node = browser.menu
	var left: float = menu._media_span().x
	return Vector2(left, -0.155 + menu._media_reach() - left)

func draw_tabs() -> void:
	var menu: Node = browser.menu
	var span := _span()
	var width := minf(0.25, (span.y - GAP) / 2)
	for i in TABS.size():
		menu._button(TABS[i][1], I18n.t(TABS[i][0]), Vector2(span.x + width / 2 + i * (width + GAP), 0.365), Vector2(width, 0.065))
		menu._lit((TABS[i][1] == PEOPLE) == listed())
	menu._style_tabs(menu._buttons.slice(-TABS.size()), true)

## The heart comes first, so that it stays in one place whatever the name's length.
func draw_person() -> void:
	var menu: Node = browser.menu
	var span := _span()
	var favorite: bool = person.get("favorite", false)
	menu._button(STAR, "", Vector2(span.x + 0.0325, 0.365), Vector2(0.065, 0.065), not browser.busy, "heart_filled" if favorite else "heart")
	menu._style_action(menu._buttons.back())
	menu._tips[STAR] = I18n.t("Favorited" if favorite else "Favorite")
	if favorite: menu._buttons.back().node.get_child(1).material_override.albedo_color = browser.gallery.FAVORITE_COLOR
	var size: int = menu.TEXT_BODY
	var label: Label3D = menu._label(menu._fit_title(str(person.name), "", span.y - 0.08, size), Vector3(span.x + 0.08, 0.365, 0.004), size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT

## Where the first star comes from, for whoever finds the tab empty.
func draw_hint() -> void:
	var menu: Node = browser.menu
	if not listed() or browser.busy or not browser.entries.is_empty() or not menu.status.is_empty() or not str(browser.query.get("q", "")).is_empty(): return
	var span: Vector2 = menu._media_span()
	var label: Label3D = menu._label(I18n.t("Tap the heart on a performer's page to add them here"), Vector3(span.x + span.y / 2, -0.13, 0.004), menu.TEXT_AUX)
	label.modulate = menu.MUTED
	label.width = (span.y - 0.1) / label.pixel_size; label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

## The letter shown for a performer without a portrait, as on a film's page.
func monogram(row: Dictionary, centre: Vector2, card: Node3D) -> Node3D:
	return browser.gallery.home_page._monogram(str(row.title).strip_edges().left(1).to_upper(), centre, card)

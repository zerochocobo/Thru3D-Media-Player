extends RefCounted
## Where the danmaku of this film come from: the first row of the danmaku panel, and the page behind
## its button, where a show and then an episode are picked. The page shares the playback settings'
## surface, input field and paging buttons in both layouts. The service itself is set up in Settings.
const I18n := preload("res://scripts/i18n.gd")
const Names := preload("res://scripts/danmaku_names.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const ENTRY := 998320    # Settings > Video > Danmaku
const SWITCH := ENTRY + 1
const CHANGE := ENTRY + 2
const ACT := ENTRY + 3   # take the offer, try again, match, or set the service up
const BACK := ENTRY + 4
const QUERY := ENTRY + 5
const FIND := ENTRY + 6
const PREV := ENTRY + 7
const NEXT := ENTRY + 8
const EARLIER := ENTRY + 9
const RESET := ENTRY + 10
const LATER := ENTRY + 11
const RESTORE := ENTRY + 12
const RECENT := ENTRY + 13  # what was searched before
const FIRST := ENTRY + 20
const DROP := FIRST + 20 # forget one of them
const SHOWS := 4
const COLUMNS := 10
const GRID := 50         # numbered episodes on a page
const LINES := 5         # named ones
const ROW := 0.066       # seven of them stay above the classic layout's status line
var menu: Node
var player: Node
var editor: RefCounted
var opened := false
var query := ""
var page := 0
## The show whose episodes are listed; -1 lists the shows.
var show := -1
## The earlier searches are listed in place of what was found.
var recent := false
var _media := ""
var _from_panel := false
var _asked := false

func _init(owner: Node) -> void:
	menu = owner
	editor = preload("res://scripts/system_text_input.gd").new(owner)

func close() -> void:
	if editor.active(): editor.cancel()
	opened = false
	query = ""
	show = -1
	recent = false
	page = 0
	_media = ""

## Back to where the page was opened from.
func _leave() -> void:
	var from := _from_panel
	menu._reset_navigation()
	if from: menu._danmaku_open = true
	else: menu.section = 1

func back() -> void:
	if editor.active(): editor.cancel()
	elif show >= 0:
		page = show / SHOWS
		show = -1
	elif recent and not player.api.shows.is_empty(): _list_searches(false)
	else: _leave()
	menu.refresh()

# --- Words ------------------------------------------------------------------------------

static func episode_label(row: Dictionary) -> String:
	var words := Names.beyond(str(row.title), str(row.name))
	if int(row.episode) > 0 and (words.is_empty() or words.is_valid_int() or words.length() > 12): return I18n.t("Episode %d") % int(row.episode)
	return words.left(40)

static func label(row: Dictionary, with_platform := true) -> String:
	if row.is_empty(): return ""
	return " · ".join([str(row.name), episode_label(row), I18n.t(Names.platform(str(row.from), str(row.get("site", "")))) if with_platform else ""].filter(func(part): return not part.is_empty()))

## The first row of the danmaku panel: {text, act, change, warn}. Buttons without a name are left out.
static func line(state: Dictionary) -> Dictionary:
	var row := {"text": "", "act": "", "change": "Change source", "warn": false}
	if state.get("local", false):
		row.text = I18n.t("Danmaku file beside the video")
		if state.enabled and not str(state.status).is_empty(): row.text += " · " + I18n.t(str(state.status))
		if state.phase == "unset": row.change = ""
		return row
	match str(state.get("phase", "")):
		"unset": row.text = I18n.t("No danmaku service yet"); row.act = "Set up"; row.change = ""
		"busy": row.text = I18n.t(str(state.api_status))
		"loaded": row.text = label(state.source)
		"suggest":
			var sure: bool = state.api_status != ""
			row.text = I18n.t("Different length" if sure else "Is it this?") + " " + label(state.suggestion, false)
			row.act = "Use" if sure else "Yes"
			if not sure: row.change = "Not this one"
		"failed": row.text = I18n.t(str(state.api_status)); row.act = "Retry"; row.warn = true
		"missed" when int(state.get("similar", 0)) > 0 and str(state.api_status) in ["", "No matching danmaku"]:
			row.text = I18n.t("Several are close. Which one is it?")
			row.change = "Choose one"
		"missed": row.text = I18n.t(str(state.api_status) if state.api_status != "" else "No matching danmaku"); row.change = "Search"
		_: row.text = I18n.t("No danmaku loaded yet"); row.act = "Match"; row.change = "Search"
	return row

# --- Presses ----------------------------------------------------------------------------

func _update(value: String) -> void:
	query = value
	menu.refresh()

func _edit() -> void:
	editor.begin("danmaku_query", query, 150, _update,
		func(value): query = value; _search(); menu.refresh(),
		func(_value): menu.refresh(),
		func(): return opened and menu.visible)
	editor.editor.select_all()

func _search() -> void:
	if query.strip_edges().is_empty(): return
	page = 0; show = -1; _asked = true; recent = false
	player.api.search(query, true)

func _list_searches(on: bool) -> void:
	recent = on
	page = 0

func _enable() -> void:
	if not player.enabled: menu.setting_requested.emit("danmaku_enabled", true)

func activate(target: int) -> bool:
	if target < ENTRY or target >= FIRST + GRID or not is_instance_valid(player) or not player.eligible: return false
	var api: Node = player.api
	if target == SWITCH and not api.address.is_empty(): menu.setting_requested.emit("danmaku_api_auto", not api.automatic)
	elif target in [ENTRY, SWITCH] or api.address.is_empty():
		menu.setting_requested.emit("danmaku_settings", "danmaku_service" if api.address.is_empty() else "danmaku")
		return true
	elif target == CHANGE:
		var from: bool = menu._danmaku_open
		menu._reset_navigation()
		menu.section = 1
		opened = true
		_from_panel = from
		_media = api.media_key
		query = api.title()
		_asked = not api.shows.is_empty()
		# A film without a name, and nothing looked for yet: start from what was.
		recent = query.is_empty() and not api.searches.is_empty()
	elif target == ACT:
		_enable()
		if api.phase() == "suggest": api.choose(api.suggestion)
		else: api.match_video()
	elif not opened: return false
	elif _media != api.media_key: close()
	else: _on_page(target, api)
	menu.refresh()
	return true

func _on_page(target: int, api: Node) -> void:
	if target == BACK:
		back()
		return
	if target == QUERY:
		_edit()
		return
	if editor.active(): query = editor.finish(editor.context, query)
	match target:
		FIND: _search()
		RECENT: _list_searches(not recent)
		PREV: page -= 1
		NEXT: page += 1
		EARLIER, LATER, RESET:
			api.set_offset(0 if target == RESET else api.offset + (1 if target == LATER else -1))
			player._reset_timeline()
		RESTORE:
			api.restore_selection()
			_leave()
		_:
			var index := target - FIRST
			if recent: _on_search(target, api)
			elif show < 0:
				index += page * SHOWS
				if index < 0 or index >= api.shows.size(): return
				if api.shows[index].episodes.size() == 1: _take(api, index, 0)
				else: _open_show(api, index)
			else: _take(api, show, index + page * _page_size(api.shows[show]))

func _on_search(target: int, api: Node) -> void:
	if target >= DROP:
		api.drop_search(target - DROP + page * SHOWS)
		if api.searches.is_empty(): _list_searches(false)
		return
	var index := target - FIRST + page * SHOWS
	if index >= api.searches.size(): return
	query = str(api.searches[index].text)
	_search()

func _open_show(api: Node, index: int) -> void:
	show = index
	page = maxi(0, _current(api, api.shows[index])) / _page_size(api.shows[index])

func _take(api: Node, which: int, index: int) -> void:
	if which >= api.shows.size() or index < 0 or index >= api.shows[which].episodes.size(): return
	_enable()
	api.choose(api.row(api.shows[which], api.shows[which].episodes[index]))
	_leave()

## Where the film's own episode, or the one that is loaded, stands in a show.
func _current(api: Node, listed: Dictionary) -> int:
	var loaded := _same(api.source, listed)
	return listed.episodes.find_custom(func(ep): return ep.title == api.source.title if loaded else int(api.film.episode) > 0 and ep.episode == int(api.film.episode))

static func _same(row: Dictionary, listed: Dictionary) -> bool: return not row.is_empty() and row.show == listed.show and row.from == listed.from and row.get("site", "") == listed.site

## Numbers alone say which episode is which; anything else needs its words.
static func _numbered(listed: Dictionary) -> bool:
	var seen := {}
	for ep in listed.episodes:
		if ep.episode <= 0 or seen.has(ep.episode) or not Names.part(ep.title.get_slice("期", 1) if "期" in ep.title else "").is_empty(): return false
		seen[ep.episode] = true
	return true

static func _page_size(listed: Dictionary) -> int: return GRID if _numbered(listed) else LINES

# --- Drawing ----------------------------------------------------------------------------

func draw() -> void:
	var api: Node = player.api
	if _media != api.media_key:
		close()
		menu._draw_playback_page()
		return
	if show >= api.shows.size(): show = -1
	# The page opens with the answer on its way; a hidden film is only looked up when asked.
	if not _asked and not api.busy():
		_asked = true
		if api.shows.is_empty() and not api.discreet and not query.is_empty(): api.search.call_deferred(query)
	if api.searches.is_empty(): recent = false
	var top: float = menu._settings_frame()
	var cards: RefCounted = menu.cards
	cards.open()
	var heading := I18n.t("Danmaku source and timing") if show < 0 else str(api.shows[show].name)
	cards.header(heading, top - 0.055, menu.SETTINGS_CLOSE, BACK)
	cards.open(-0.51, 0.51, ROW)
	var y: float = top - menu.SETTINGS_HEAD - ROW * 0.5
	if show < 0: _draw_shows(api, y)
	else: _draw_episodes(api, api.shows[show], y)
	cards.close()
	menu._finish_settings_page()

func _draw_shows(api: Node, y: float) -> void:
	var cards: RefCounted = menu.cards
	var known: bool = not api.searches.is_empty()
	var typed: Dictionary = cards.button(QUERY, "", y, true, NAN, -0.51, 0.22 if known else 0.30)
	cards._put_row(typed, query if query != "" else I18n.t("Enter a title or ID"), 0.64 if known else 0.72)
	cards._lead(typed, "search")
	if query.is_empty(): typed.node.get_child(0).modulate = menu.MUTED
	if known: _small(RECENT, "history", y, 0.22, 0.30, I18n.t("Recent searches"), recent)
	_key(FIND, I18n.t("Search"), y, not query.strip_edges().is_empty(), 0.30, 0.51)
	cards.close()
	y -= ROW + 0.008
	if recent:
		_draw_searches(api, y)
		return
	var count: int = api.shows.size()
	page = clampi(page, 0, maxi(0, ceili(count / float(SHOWS)) - 1))
	if count == 0:
		var words := ""
		if api.busy(): words = I18n.t(api.status)
		elif api.failed: words = I18n.t(api.status)
		elif _asked and not query.is_empty() and api.attempted: words = I18n.t("Nothing found. Try another title")
		var note: Label3D = menu._label(menu._fit_title(words, "", 0.95, menu.TEXT_BODY), Vector3(0, y - ROW * 1.5, 0.004), menu.TEXT_BODY)
		note.modulate = UiTheme.color("warning") if api.failed and not api.busy() else menu.MUTED
	for index in mini(SHOWS, count - page * SHOWS):
		var listed: Dictionary = api.shows[page * SHOWS + index]
		var single: bool = listed.episodes.size() == 1
		var facts: Array = [str(listed.year) if listed.year > 0 else "", str(listed.kind) if single else I18n.t("%d episodes") % listed.episodes.size(), I18n.t(Names.platform(str(listed.from), str(listed.site)))]
		if _same(api.source, listed): facts.push_front(I18n.t("In use"))
		var row: Dictionary = cards.link(FIRST + index, str(listed.name), y - ROW * index, " · ".join(facts.filter(func(part): return part != "")), "check" if single else "next")
		if _same(api.source, listed): row.base_color = menu.SELECTED
	cards.close()
	y -= ROW * SHOWS
	if count > SHOWS:
		_draw_pager(y, ceili(count / float(SHOWS)))
	y -= ROW
	if not api.source.is_empty():
		cards.close()
		y -= 0.004
		_key(EARLIER, I18n.t("1 s earlier"), y, true, -0.51, -0.31)
		_key(RESET, I18n.t("Danmaku timing") + ("  %+d s" % api.offset if api.offset != 0 else "  0 s"), y, true, -0.31, -0.03)
		_key(LATER, I18n.t("1 s later"), y, true, -0.03, 0.17)
		_key(RESTORE, I18n.t("Back to automatic"), y, true, 0.17, 0.51)

func _draw_searches(api: Node, y: float) -> void:
	var cards: RefCounted = menu.cards
	var count: int = api.searches.size()
	page = clampi(page, 0, ceili(count / float(SHOWS)) - 1)
	for index in mini(SHOWS, count - page * SHOWS):
		var line := y - ROW * index
		var row: Dictionary = cards.button(FIRST + index, "", line, true, NAN, -0.51, 0.43)
		cards._put_row(row, str(api.searches[page * SHOWS + index].text), 0.84)
		cards._lead(row, "history")
		_small(DROP + index, "close", line, 0.43, 0.51, I18n.t("Remove from recent"))
	cards.close()
	if count > SHOWS: _draw_pager(y - ROW * SHOWS, ceili(count / float(SHOWS)))

## A square of a row that holds an icon alone; its name is in the tip.
func _small(target: int, icon: String, y: float, from: float, to: float, tip: String, on := false) -> void:
	var row: Dictionary = menu.cards.button(target, "", y, true, NAN, from, to)
	if on: row.base_color = menu.SELECTED
	menu._icon(icon, Vector3(0, 0, 0.004), 0.034, menu.MUTED if not on else UiTheme.color("text"), row.node)
	row["fixed_ink"] = true
	menu._tips[target] = tip

## A small button on a line shared with others: its name in its middle.
func _key(target: int, text: String, y: float, enabled: bool, from: float, to: float) -> void:
	var row: Dictionary = menu.cards.button(target, "", y, enabled, NAN, from, to)
	var name: Label3D = row.node.get_child(0)
	row["caption_grown"] = true
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name.position.x = 0.0
	menu.cards.put(name, text, to - from - 0.03)

func _draw_pager(y: float, pages: int) -> void:
	var cards: RefCounted = menu.cards
	_key(PREV, I18n.t("Previous page"), y, page > 0, -0.51, -0.13)
	cards.plate(y, NAN, -0.13, 0.13)
	var at: Label3D = menu._label("%d / %d" % [page + 1, pages], Vector3(0, y, 0.004), menu.TEXT_BODY)
	at.modulate = menu.MUTED
	_key(NEXT, I18n.t("Next page"), y, page + 1 < pages, 0.13, 0.51)

func _draw_episodes(api: Node, listed: Dictionary, y: float) -> void:
	var cards: RefCounted = menu.cards
	var size := _page_size(listed)
	var count: int = listed.episodes.size()
	var pages := ceili(count / float(size))
	page = clampi(page, 0, pages - 1)
	var current := _current(api, listed)
	var shown := mini(size, count - page * size)
	var from := page * size
	if size == GRID:
		for line_index in ceili(shown / float(COLUMNS)): cards.plate(y - ROW * line_index)
		var cell := 1.02 / COLUMNS
		for index in shown:
			var ep: Dictionary = listed.episodes[from + index]
			menu._button(FIRST + index, str(ep.episode), Vector2(-0.51 + cell * (index % COLUMNS + 0.5), y - ROW * (index / COLUMNS)), Vector2(cell - 0.014, ROW - 0.016))
			menu._buttons.back().base_color = menu.SELECTED if from + index == current else cards.fill()
			cards.lift(menu._buttons.back())
	else:
		for index in shown:
			var ep: Dictionary = listed.episodes[from + index]
			var words := Names.episode_title(str(ep.title))
			var row: Dictionary = cards.button(FIRST + index, "", y - ROW * index)
			cards._put_row(row, words if not words.is_valid_int() else I18n.t("Episode %d") % int(words), 0.94)
			if from + index == current: row.base_color = menu.SELECTED
	cards.close()
	var under := y - ROW * (LINES if pages > 1 else ceili(shown / float(COLUMNS if size == GRID else 1)))
	if pages > 1:
		_draw_pager(under, pages)
		under -= ROW
	if int(api.film.episode) > 0: cards.caption(I18n.t("You are watching episode %d. Press one to load it") % int(api.film.episode), under)

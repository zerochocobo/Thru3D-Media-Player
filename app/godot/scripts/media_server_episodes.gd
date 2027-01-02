extends RefCounted
## Grouped Emby episode picker. A group lives with its detail/history snapshot.
## Only the numeric input and outstanding request are transient.
const I18n := preload("res://scripts/i18n.gd")
const SIZE := 25
const THRESHOLD := 50
const PREV := 39000
const NEXT := 39001
const PAGE := 39002
const JUMP := 39003
const RANGE := 39004
const CELL := 39010
const DIGIT := 39040
const CLEAR := 39050
const ERASE := 39051
const CANCEL := 39052
const ACCEPT := 39053

var _owner: WeakRef
var browser: RefCounted:
	get: return _owner.get_ref()
## Keep neighbouring media out of the selected episode's playback metadata.
var group := {}
var mode := 0
var digits := ""
var loading := false
var _value: Label3D
var _confirm := {}

func _init(owner: RefCounted) -> void:
	_owner = weakref(owner)

func needs_identity(node: Dictionary) -> bool:
	return browser.numbers_episodes() and node.get("recent_source") == "local" and not node.has("type")

## Freeze the selected file, not the list being browsed. The latter can be a
## history, a search, or even the history behind a different "Latest" card.
func playback_episode() -> Dictionary:
	var selected: Dictionary = browser.selection
	if not browser.numbers_episodes(): return {}
	if selected.get("type") != "Episode" and not needs_identity(selected): return {}
	# A Jellyfin episode without a number or a season keeps playing on through its list, as it always has.
	if browser.server.get("provider") != "emby" and selected.get("type") == "Episode" and not identified(selected): return {}
	var uri := str(selected.get("uri", ""))
	if not uri.begins_with("medialib://" + str(browser.server.id) + "/scene/"): return {}
	if browser.detail.get("parts", []).any(func(part): return part.get("id") == selected.get("id")): return {}
	var episode := {}
	for key in ["id", "uri", "title", "kind", "type", "series_id", "season_id", "series_title", "season_number", "episode_number", "special_number", "year", "source_id", "basename", "video_3d_format", "duration_ms"]:
		if selected.has(key): episode[key] = selected[key]
	return episode

static func identified(episode: Dictionary) -> bool:
	return int(episode.get("episode_number", 0)) > 0 and not str(episode.get("series_id", "")).is_empty() and not str(episode.get("season_id", "")).is_empty()

## Until the season arrives only use consecutive numbers around the selection.
## A gap in history says nothing about which episodes are available on Emby.
static func ordered(episode: Dictionary, rows: Array, complete: bool) -> Array[Dictionary]:
	var result: Array[Dictionary] = [episode]
	if not identified(episode): return result
	var current := int(episode.episode_number)
	var prefix := str(episode.uri).get_slice("/scene/", 0) + "/scene/"
	var by_number := {}
	for row in rows:
		if row.get("type") != "Episode" or row.get("series_id") != episode.series_id or row.get("season_id") != episode.season_id: continue
		var number := int(row.get("episode_number", 0))
		if number <= 0 or row.get("unavailable", false) or not str(row.get("uri", "")).begins_with(prefix): continue
		if number == current:
			if row.get("id") == episode.id: by_number[current] = episode
		elif row.get("id") != episode.id and not by_number.has(number):
			by_number[number] = row
	if complete and not by_number.has(current): return []
	by_number[current] = episode
	var numbers := by_number.keys()
	numbers.sort()
	var first := 0
	var last := numbers.size() - 1
	if not complete:
		first = numbers.find(current); last = first
		while first > 0 and numbers[first - 1] == numbers[first] - 1: first -= 1
		while last + 1 < numbers.size() and numbers[last + 1] == numbers[last] + 1: last += 1
	result.clear()
	for index in range(first, last + 1): result.append(by_number[numbers[index]])
	return result

func cancel() -> void:
	loading = false
	mode = 0
	digits = ""
	_confirm = {}

func _page(number: int) -> int:
	return 1 + (number - 1) / SIZE

func _item(items: Array, number: int) -> Dictionary:
	for item in items:
		if int(item.episode_number) == number: return item
	return {}

func matches(detail: Dictionary, batch: Dictionary) -> bool:
	var item := _item(batch.get("items", []), int(detail.get("episode_number", 0)))
	return not item.is_empty() and item.id == detail.get("id") and item.season_id == detail.get("season_id") and item.series_id == detail.get("series_id")

func start(previous: Dictionary) -> void:
	group = {}
	var detail: Dictionary = browser.detail
	if browser.server.get("provider") != "emby" or not browser.gallery.rich_detail() or browser.menu.compact: return
	if detail.get("type") != "Episode" or not detail.has("episode_number") or not detail.has("season_id") or not detail.has("series_id"): return
	if not previous.is_empty() and matches(detail, previous):
		group = previous
		# Keep the original browsing list for a known episode. A jump outside
		# that list needs a compact list containing the new URI.
		if not browser.entries.any(func(item): return item.get("id") == detail.id):
			browser.entries = previous.items.duplicate(true)
			browser.total = browser.entries.size()
			browser.end_reached = true
			browser.loaded_page = 0
		return
	if not browser.folder_path.is_empty():
		var folder: Dictionary = browser.folder_path.back()
		var count := int(folder.get("child_count", -1))
		if folder.get("id") == detail.season_id and count > 0 and count <= THRESHOLD: return
	_request(_page(int(detail.episode_number)))

func _request(page: int, jump := 0) -> void:
	var detail: Dictionary = browser.detail
	var args := {"scene_id":detail.id, "season_id":detail.season_id, "series_id":detail.series_id, "page":page, "jump":jump}
	if not group.is_empty():
		args.count = int(group.count)
		args.last = int(group.last)
	browser.request("episode_group", args)
	loading = browser.pending.values().any(func(req): return req.action == "episode_group")

func receive(req: Dictionary, data: Dictionary) -> void:
	loading = false
	if not browser.gallery.rich_detail() or browser.detail.get("id") != req.scene_id or browser.detail.get("season_id") != req.season_id: return
	var batch: Dictionary = data.get("episode_group", {}) if data.get("state") == "ready" else {}
	if batch.is_empty() or int(batch.page) != int(req.page) or int(batch.count) <= THRESHOLD:
		# The initial probe is optional. A failed explicit jump keeps the last page.
		if not group.is_empty():
			browser.menu.status = str(data.get("error", "Server unavailable"))
			browser.menu.refresh()
		return
	if group.is_empty() and not matches(browser.detail, batch): return
	group = batch
	if int(req.jump) > 0:
		_select(int(req.jump))
		return
	browser.menu.refresh()

func _select(number: int) -> void:
	var item := _item(group.items, number)
	if item.is_empty():
		browser.menu.status = "Episode unavailable"
	elif item.id != browser.detail.id:
		# Switch in place with no extra history frame. Keep the old detail until
		# the new one actually arrives, including on network failure.
		browser.cancel()
		browser.request("detail", {"scene_id":item.id, "episode_switch":true})
	browser.menu.refresh()

func close_pad() -> bool:
	if mode == 0: return false
	mode = 0
	digits = ""
	browser.menu.refresh()
	return true

func _limit() -> int:
	return _page(int(group.last)) if mode == PAGE else int(group.last)

func _valid() -> bool:
	return digits.to_int() > 0 and digits.to_int() <= _limit()

func _input_label() -> String:
	return ("%s   %s   /   %d" % [I18n.t("Go to page" if mode == PAGE else "Jump to episode"), "—" if digits.is_empty() else digits, _limit()])

func action(target: int) -> bool:
	if target < PREV or target > ACCEPT or group.is_empty(): return false
	if browser.busy or loading: return true
	var page := int(group.page)
	var block := 1 + ((page - 1) / 4) * 4
	if target in [PAGE, JUMP]:
		mode = target if mode != target else 0
		digits = ""
		browser.menu.refresh()
		return true
	if mode != 0:
		if target == CANCEL: return close_pad()
		if target == ACCEPT and _valid():
			var number := digits.to_int()
			var jump := number if mode == JUMP else 0
			var dest := _page(number) if mode == JUMP else number
			mode = 0
			digits = ""
			if dest == page and jump != 0: _select(jump); return true
			if dest != page: _request(dest, jump)
			browser.menu.refresh()
			return true
		if target == CLEAR: digits = ""
		elif target == ERASE: digits = digits.left(maxi(0, digits.length() - 1))
		elif target >= DIGIT and target < DIGIT + 10 and digits.length() < str(_limit()).length():
			if not digits.is_empty() or target != DIGIT: digits += str(target - DIGIT)
		if is_instance_valid(_value) and not _confirm.is_empty():
			_value.text = _input_label()
			browser.menu._set_button_enabled(_confirm, _valid())
			browser.menu._repainted([_value, _confirm.node])
		return true
	if target >= CELL and target < CELL + SIZE:
		_select((page - 1) * SIZE + target - CELL + 1)
		return true
	var dest := block + target - RANGE
	if target == PREV: dest = block - 1
	elif target == NEXT: dest = block + 4
	if dest > 0 and dest != page and dest <= _page(int(group.last)):
		_request(dest)
		browser.menu.refresh()
	return true

## Match the existing one-section-at-a-time scroll. Header + picker together
## fit the detail viewport, even with a five-row group and the numeric keypad.
func draw(layout: RefCounted, top: float) -> float:
	if group.is_empty() or browser.server.get("provider") != "emby": return top
	var menu: Node = browser.menu
	var height: float = 0.68 + layout.SECTION_GAP
	var node: Node3D = layout._section("episodes", top, height)
	var left: float = layout.edge_left()
	var right: float = layout.edge_right()
	var centre := (left + right) / 2
	var page := int(group.page)
	var pages := _page(int(group.last))
	var idle: bool = not browser.busy and not loading
	var heading := I18n.t("Episodes") + "   ·   " + str(int(group.count))
	if loading: heading += "    " + I18n.t("Loading…")
	var label: Label3D = menu._label(heading, Vector3(left, -0.034, 0.007), layout.HEADING_SIZE, node)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.font = menu.ui_bold_font()
	if pages > 4:
		menu._button(PAGE, "%d / %d" % [page, pages], Vector2(right - 0.466, -0.034), Vector2(0.252, 0.067), idle, "", false, node)
		menu._lit(mode == PAGE)
		menu._tips[PAGE] = I18n.t("Go to page")
		menu._icon("edit", Vector3(0.098, 0, 0.008), 0.029, menu.MUTED, menu._buttons.back().node)
		menu._button(JUMP, I18n.t("Jump to episode"), Vector2(right - 0.16, -0.034), Vector2(0.32, 0.067), idle, "", false, node)
		menu._lit(mode == JUMP)
	if mode != 0:
		_draw_pad(menu, node, centre)
		return top + height
	var block := 1 + ((page - 1) / 4) * 4
	var inset := 0.10 if pages > 4 else 0.0
	var pitch := (right - left - 2 * inset + 0.016) / mini(4, pages - block + 1)
	if pages > 4:
		menu._button(PREV, "", Vector2(left + 0.041, -0.128), Vector2(0.082, 0.076), idle and block > 1, "previous", false, node)
		menu._button(NEXT, "", Vector2(right - 0.041, -0.128), Vector2(0.082, 0.076), idle and block + 4 <= pages, "next", false, node)
	for i in mini(4, pages - block + 1):
		var number := block + i
		var first := (number - 1) * SIZE + 1
		var last := mini(number * SIZE, int(group.last))
		var text := str(first) if first == last else "%d–%d" % [first, last]
		menu._button(RANGE + i, text, Vector2(left + inset + (i + 0.5) * pitch - 0.008, -0.128), Vector2(pitch - 0.016, 0.076), idle, "", false, node)
		menu._lit(number == page)
	var cell := (right - left + 0.016) / 5
	for i in mini(SIZE, int(group.last) - (page - 1) * SIZE):
		var number := (page - 1) * SIZE + i + 1
		var item := _item(group.items, number)
		var at := Vector2(left + (i % 5 + 0.5) * cell - 0.008, -0.232 - (i / 5) * 0.101)
		var selected: bool = item.get("id") == browser.detail.id
		menu._button(CELL + i, str(number), at, Vector2(cell - 0.016, 0.083), idle and not item.is_empty(), "", false, node)
		if item.is_empty(): continue
		menu._lit(selected)
		var button: Node3D = menu._buttons.back().node
		menu._tips[CELL + i] = str(item.get("title", ""))
		var progress: Dictionary = browser.gallery.playback_node() if selected else item
		var duration := int(progress.get("duration_ms", 0))
		var position := int(progress.get("position_ms", 0))
		if position > 0 and duration > 0:
			menu._progress_on(button, clampf(float(position) / duration, 0.0, 1.0), Vector2(0, -0.034), cell - 0.05)
		elif progress.get("watched", false):
			menu._icon("check", Vector3(0.09, 0, 0.008), 0.031, menu.MUTED, button)
	return top + height

func _draw_pad(menu: Node, node: Node3D, x: float) -> void:
	_value = menu._label(_input_label(), Vector3(x, -0.126, 0.008), 23, node)
	for i in 12:
		var key: int = [1,2,3,4,5,6,7,8,9,-1,0,-2][i]
		var target := CLEAR if key == -1 else ERASE if key == -2 else DIGIT + key
		var text := I18n.t("Clear") if key == -1 else "" if key == -2 else str(key)
		var at := Vector2(x + (i % 3 - 1) * 0.211, -0.22 - (i / 3) * 0.10)
		menu._button(target, text, at, Vector2(0.195, 0.084), true, "backspace" if key == -2 else "", false, node)
	menu._button(CANCEL, I18n.t("Cancel"), Vector2(x - 0.16, -0.63), Vector2(0.30, 0.084), true, "", false, node)
	menu._button(ACCEPT, I18n.t("Confirm"), Vector2(x + 0.16, -0.63), Vector2(0.30, 0.084), _valid(), "", false, node)
	_confirm = menu._buttons.back()

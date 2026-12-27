extends RefCounted
## The page's own dialogs, which Gecko hands to us: a `<select>` list, alert() and confirm().
## Drawn as a dialog over the page, which stays visible; the page waits until it is answered.
const I18n := preload("res://scripts/i18n.gd")
const BASE := 986800
const CLOSE := BASE
const PREVIOUS := BASE + 1
const NEXT := BASE + 2
const DONE := BASE + 3
const CANCEL := BASE + 4
## "Never for this site" in the save-password dialog.
const NEVER := BASE + 5
## The settings popup's saved-passwords button: opens the manager in its window.
const MANAGE := BASE + 6
const ROW := BASE + 10
const PAGE_SIZE := 6
var owner: WeakRef
## Per window: {prompt id, page shown, ticks in a multiple list}.
var _views := {}
var scroll_step := 0.0
## The window showing the saved-passwords manager (0: none).
var logins_window := 0
## Held logins whose dialog was closed with Not now; the toolbar's lock opens them again.
var closed_offers := {}

func _init(browser: RefCounted) -> void: owner = weakref(browser)

## Pick mode's element menu: what each action is called and drawn with.
const ELEMENT_ACTIONS := {"save_image": ["Save image", "download"], "save_video": ["Save video", "download"],
	"save_audio": ["Save audio", "download"], "open_link": ["Open link", "external_link"],
	"save_link": ["Save link target", "download"], "copy_link": ["Copy link", "copy"],
	"copy_source": ["Copy media address", "copy"], "copy_link_text": ["Copy link text", "copy"]}

func prompt(id: int) -> Dictionary:
	var browser: RefCounted = owner.get_ref()
	if not browser or not browser.active(): return {}
	var state: Dictionary = browser.window_state(id)
	var value: Variant = state.get("prompt", {})
	if value is Dictionary and int(value.get("id", 0)) > 0: return value
	if logins_window == id:
		var logins := []
		for login in browser.data.get("logins", []):
			logins.append({"id": str(login.guid), "label": str(login.site) + (" · " + str(login.username) if not str(login.username).is_empty() else ""),
				"selected": false, "disabled": false, "group": false, "depth": 0})
		return {"id": 1, "kind": "logins", "title": I18n.t("Saved passwords"), "message": I18n.t("No saved passwords"), "items": logins}
	# An extension's question belongs to the browser: it shows in the window in use.
	var extension: Dictionary = browser.extensions.ask()
	if id == browser.focused_window and not extension.is_empty():
		return {"id": int(extension.id), "kind": "extension", "ask": extension, "title": str(extension.get("name", "")), "message": ""}
	var offer: Variant = state.get("login_offer", {})
	if offer is Dictionary and int(offer.get("id", 0)) > 0 and not closed_offers.has(int(offer.id)):
		return {"id": int(offer.id), "kind": "login_save", "update": offer.get("update", false), "title": str(offer.get("site", "")), "message": str(offer.get("username", ""))}
	# The page's own dialog first; otherwise the element a pick-mode click landed on.
	var element: Variant = state.get("element", {})
	if not element is Dictionary or int(element.get("id", 0)) <= 0: return {}
	var items := []
	for action in element.get("actions", []):
		if ELEMENT_ACTIONS.has(str(action)):
			items.append({"id": str(action), "label": I18n.t(ELEMENT_ACTIONS[str(action)][0]), "icon": ELEMENT_ACTIONS[str(action)][1],
				"selected": false, "disabled": false, "group": false, "depth": 0, "tip": str(element.get("address", ""))})
	return {"id": int(element.id), "kind": "element", "title": str(element.get("title", "")), "message": "", "items": items}
func active(id: int) -> bool: return not prompt(id).is_empty()

func _view(id: int) -> Dictionary:
	var current := prompt(id)
	var view: Dictionary = _views.get(id, {})
	var key := str(current.get("kind", "")) + ":" + str(int(current.get("id", 0)))
	if str(view.get("prompt", "")) != key:
		var ticked := {}
		var items: Array = current.get("items", [])
		var first := 0
		for index in items.size():
			if items[index].get("selected", false):
				ticked[str(items[index].id)] = true
				if ticked.size() == 1: first = index
		# Open on the page holding the current choice.
		view = {"prompt": key, "page": first / PAGE_SIZE, "ticked": ticked}
		_views[id] = view
	return view

func page_count(id: int) -> int:
	return maxi(1, ceili(prompt(id).get("items", []).size() / float(PAGE_SIZE)))

func turn(id: int, amount: int) -> void:
	var view := _view(id)
	view.page = clampi(int(view.page) + amount, 0, page_count(id) - 1)
	owner.get_ref().refresh_windows()

func scroll(id: int, amount: float, delta: float) -> void:
	if not is_finite(amount) or not is_finite(delta) or absf(amount) <= 0.2:
		scroll_step = 0.0; return
	if scroll_step * amount > 0: scroll_step = 0.0
	scroll_step -= amount * delta * 4.0
	if absf(scroll_step) >= 1.0:
		turn(id, 1 if scroll_step > 0 else -1); scroll_step = 0.0

## A dialog over the page, which stays visible behind it (the settings popup's way of drawing).
const PANEL_Z := 0.028
const CONTENT_Z := 0.04
const PITCH := 0.115
## One line of what an extension may do.
const GRANT_PITCH := 0.058
func draw(host: Node) -> void:
	var browser: RefCounted = owner.get_ref()
	var current := prompt(host.window_id)
	var view := _view(host.window_id)
	var kind := str(current.get("kind", ""))
	var items: Array = current.get("items", [])
	var bounds: Rect2 = host.page_rect()
	var centre := bounds.get_center()
	var width := clampf(bounds.size.x * 0.62, 0.72, 0.96)
	var count := page_count(host.window_id)
	var page := clampi(int(view.page), 0, count - 1)
	view.page = page
	# The saved-passwords manager ticks logins to delete, like a multiple list.
	var multiple := kind in ["multiple", "logins"]
	var grants: Array = browser.extensions.lines(current.ask) if kind == "extension" else []
	var dialog := kind in ["alert", "confirm", "login_save", "extension", "web_vr"] or (kind == "logins" and items.is_empty())
	var rows := 0 if dialog else mini(PAGE_SIZE, items.size() - page * PAGE_SIZE)
	var footer := dialog or count > 1 or multiple
	var body := maxf(0.24, grants.size() * GRANT_PITCH + 0.06)
	var height := 0.13 + (body if dialog else rows * PITCH) + (0.13 if footer else 0.0) + 0.03
	# A long list keeps clear of the toolbar: it hangs from the page's top edge instead.
	var top := minf(centre.y + height / 2, bounds.position.y + bounds.size.y - 0.01)
	var left := centre.x - width / 2
	var first_node: int = host.get_child_count()
	var panel: MeshInstance3D = host._quad(Vector2(width, height), Vector3(centre.x, top - height / 2, PANEL_Z), host.PANEL, 30)
	host.add_child(panel); host._decorations.append(panel); host._pointer_panels.append(panel)
	var heading_text := str(current.get("title", ""))
	if heading_text.is_empty() and kind in ["single", "multiple"]: heading_text = str(current.get("message", ""))
	if heading_text.is_empty() and kind == "element": heading_text = I18n.t("Pick mode")
	if kind == "login_save": heading_text = I18n.t("Update password for %s?" if current.get("update", false) else "Save password for %s?") % str(current.get("title", ""))
	if kind == "web_vr": heading_text = I18n.t("Open %s in VR?") % heading_text
	if kind == "login_select": heading_text = I18n.t("Choose account") + " · " + str(current.get("title", ""))
	if kind == "extension":
		# A long name gives way; the question around it stays readable.
		var question: String = browser.extensions.heading(str(current.ask.get("kind", "")))
		heading_text = question % host._fit_title(heading_text, "", width - 0.18 - host.text_width(question.replace("%s", ""), 24), 24)
	var heading: Label3D = host._label(host._fit_title(heading_text, "", width - 0.18, 24), Vector3(left + 0.04, top - 0.065, CONTENT_Z), 24)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	host._button(CLOSE, "", Vector2(left + width - 0.06, top - 0.065), Vector2(0.08, 0.08), true, "close")
	host._buttons.back().node.position.z = CONTENT_Z
	host._tips[CLOSE] = I18n.t("Cancel")
	var bottom := top - height + 0.08
	if dialog:
		var text := str(current.get("message", ""))
		if kind == "web_vr": text = I18n.t("The website sees how your head and controllers move. Leave with the left controller's menu button.")
		if kind == "login_save": text = I18n.t("User name: %s") % text if not text.is_empty() else ""
		var message: Label3D = host._label(text, Vector3(centre.x, top - 0.13 - 0.12, CONTENT_Z), 22)
		message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		message.width = (width - 0.10) / message.pixel_size
		for index in grants.size():
			var y := top - 0.13 - body / 2 + ((grants.size() - 1) / 2.0 - index) * GRANT_PITCH
			host._icon("check", Vector3(left + 0.065, y, CONTENT_Z), 0.03, host.ACCENT)
			var grant: Label3D = host._label(host._fit_title(grants[index], "", width - 0.14, 20), Vector3(left + 0.10, y, CONTENT_Z), 20)
			grant.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var buttons := [[DONE, "Confirm"]] if kind == "alert" else [[CANCEL, "Close"]] if kind == "logins" \
			else [[NEVER, "Never for this site"], [CANCEL, "Not now"], [DONE, "Update" if current.get("update", false) else "Save"]] if kind == "login_save" \
			else [[CANCEL, browser.extensions.buttons(str(current.ask.get("kind", "")))[0]], [DONE, browser.extensions.buttons(str(current.ask.get("kind", "")))[1]]] if kind == "extension" \
			else [[CANCEL, "Cancel"], [DONE, "Confirm"]]
		# Three buttons share the dialog's width; one or two keep the usual size.
		var size := Vector2(minf(0.30, (width - 0.08) / buttons.size() - 0.02), 0.09)
		for index in buttons.size():
			var x := centre.x + (index - (buttons.size() - 1) / 2.0) * (size.x + 0.03)
			host._button(buttons[index][0], host._fit_title(I18n.t(buttons[index][1]), "", size.x - 0.03, 22), Vector2(x, bottom), size, true, "", buttons[index][0] == DONE)
			host._buttons.back().node.position.z = CONTENT_Z
		_raise(host, first_node, panel)
		return
	var row_width := width - 0.06
	for index in rows:
		var item: Dictionary = items[page * PAGE_SIZE + index]
		var target := ROW + index
		var ticked: bool = view.ticked.has(str(item.id))
		var indent := 0.05 * mini(int(item.get("depth", 0)), 3)
		var y := top - 0.13 - PITCH / 2 - index * PITCH
		if item.get("group", false):
			var caption: Label3D = host._label(host._fit_title(str(item.label), "", row_width - 0.06, 20), Vector3(left + 0.05 + indent, y, CONTENT_Z), 20)
			caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; caption.modulate = host.MUTED
			continue
		host._button(target, "", Vector2(centre.x, y), Vector2(row_width, 0.10), not item.get("disabled", false), "", ticked and not multiple)
		var row: Dictionary = host._buttons.back()
		row.node.position.z = CONTENT_Z
		var ink: Color = row.foreground if not item.get("disabled", false) else host.MUTED
		var start := -row_width / 2 + 0.04 + indent
		if multiple:
			host._icon("check" if ticked else "checkbox", Vector3(start, 0, 0.006), 0.04, host.ACCENT if ticked else ink, row.node)
			start += 0.06
		elif item.has("icon"):
			host._icon(str(item.icon), Vector3(start + 0.01, 0, 0.006), 0.045, host.ACCENT, row.node)
			start += 0.07
		var text := str(item.label)
		if text.is_empty() and kind == "login_select": text = I18n.t("No user name")
		var label: Label3D = host._label(host._fit_title(text, "", row_width / 2 - start - 0.03, 22), Vector3(start, 0, 0.006), 22, row.node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = ink
		host._tips[target] = str(item.get("tip", "")) if not str(item.get("tip", "")).is_empty() else str(item.label)
	if count > 1:
		host._button(PREVIOUS, "", Vector2(left + 0.08, bottom), Vector2(0.09, 0.09), page > 0, "previous")
		host._buttons.back().node.position.z = CONTENT_Z
		host._label("%d/%d" % [page + 1, count], Vector3(left + 0.20, bottom, CONTENT_Z), 20)
		host._button(NEXT, "", Vector2(left + 0.32, bottom), Vector2(0.09, 0.09), page + 1 < count, "next")
		host._buttons.back().node.position.z = CONTENT_Z
	if multiple:
		var deleting := kind == "logins"
		host._button(DONE, I18n.t("Delete" if deleting else "Done"), Vector2(left + width - 0.17, bottom), Vector2(0.26, 0.09),
			not deleting or not view.ticked.is_empty(), "", true)
		host._buttons.back().node.position.z = CONTENT_Z
	_raise(host, first_node, panel)

## Above the page's eye-buffer hole, as the settings popup is; the panel stays under its contents.
func _raise(host: Node, first_node: int, panel: Node) -> void:
	for index in range(first_node, host.get_child_count()):
		var node := host.get_child(index)
		if node != panel: _raise_tree(host, node)
func _raise_tree(host: Node, node: Node) -> void:
	# Measured from a button's own priority (11), so icons and text keep drawing over their row.
	if (node is MeshInstance3D and node.material_override) or node is Label3D: host._depth_overlay_priority(node, 31, 11)
	for child in node.get_children(): _raise_tree(host, child)

## The toolbar's lock: shows the held login's dialog again.
func reopen_offer(id: int) -> void:
	var offer: Variant = owner.get_ref().window_state(id).get("login_offer", {})
	if offer is Dictionary: closed_offers.erase(int(offer.get("id", 0)))
	_views.erase(id)
	owner.get_ref().refresh_windows()

## Answers the focused window's prompt; true when the target belongs to this panel.
func action(target: int) -> bool:
	if target < BASE or target >= ROW + PAGE_SIZE: return false
	var browser: RefCounted = owner.get_ref()
	var id: int = browser.focused_window
	if target == MANAGE:
		# The manager draws over the page in place of the settings popup.
		logins_window = id; _views.erase(id)
		var host: Node = browser.windows.get(id)
		if host: host.depth_settings = false; host.depth_choices.reset()
		browser.refresh_windows()
		return true
	var current := prompt(id)
	if current.is_empty(): return true
	var view := _view(id)
	var kind := str(current.get("kind", ""))
	match target:
		PREVIOUS: turn(id, -1)
		NEXT: turn(id, 1)
		CLOSE, CANCEL: _answer(id, current, "dismiss", [])
		NEVER: _answer(id, current, "never", [])
		DONE:
			if kind in ["multiple", "logins"]:
				if kind == "logins" and view.ticked.is_empty(): return true
				_answer(id, current, "confirm", view.ticked.keys())
			else: _answer(id, current, "confirm", [])
		_:
			var items: Array = current.get("items", [])
			var index := int(view.page) * PAGE_SIZE + target - ROW
			if index >= items.size() or items[index].get("disabled", false) or items[index].get("group", false): return true
			var key := str(items[index].id)
			if kind in ["multiple", "logins"]:
				if view.ticked.has(key): view.ticked.erase(key)
				else: view.ticked[key] = true
				browser.refresh_windows()
			else: _answer(id, current, "confirm", [key])
	return true

func dismiss(id: int) -> void:
	var current := prompt(id)
	if current.is_empty(): return
	_answer(id, current, "dismiss", [])
	owner.get_ref().refresh_windows()

func _answer(id: int, current: Dictionary, response: String, ids: Array) -> void:
	var browser: RefCounted = owner.get_ref()
	var state: Dictionary = browser.window_state(id)
	if current.get("kind") == "logins":
		if response == "confirm" and not ids.is_empty():
			browser.menu.platform.web_browser_command(JSON.stringify({"action": "logins_remove", "window": id, "guids": ids}))
			# Drop them now; the next status poll brings the list the browser kept.
			browser.data["logins"] = browser.data.get("logins", []).filter(func(item): return not str(item.guid) in ids)
			_views.erase(id)
		else: logins_window = 0
		browser.next_poll = 0; browser.refresh_windows()
		return
	if current.get("kind") == "extension":
		browser.extensions.answer(int(current.id), response == "confirm")
		_views.erase(id); scroll_step = 0.0
		browser.refresh_windows()
		return
	if current.get("kind") == "login_save":
		# Not now and closing keep the login behind the toolbar's lock; Save and Never settle it.
		if response == "dismiss": closed_offers[int(current.id)] = true
		else:
			browser.menu.platform.web_browser_command(JSON.stringify({"action": "login_offer", "window": id,
				"tab": int(state.get("tab_id", 0)), "offer": int(current.id), "response": "save" if response == "confirm" else "never"}))
			state.erase("login_offer")
			if int(data_focus(browser)) == id: browser.data.erase("login_offer")
		_views.erase(id); scroll_step = 0.0
		browser.next_poll = 0; browser.refresh_windows()
		return
	var field := "element" if current.get("kind") == "element" else "prompt"
	if field == "element":
		browser.menu.platform.web_browser_command(JSON.stringify({"action": "element_action", "window": id,
			"tab": int(state.get("tab_id", 0)), "element": int(current.id), "choice": str(ids[0]) if response == "confirm" and not ids.is_empty() else "dismiss"}))
	else:
		browser.menu.platform.web_browser_command(JSON.stringify({"action": "prompt", "window": id,
			"tab": int(state.get("tab_id", 0)), "prompt": int(current.id), "response": response, "ids": ids}))
	# Hide it now; the next status poll confirms the browser took the answer.
	state.erase(field)
	if int(data_focus(browser)) == id: browser.data.erase(field)
	_views.erase(id); scroll_step = 0.0
	browser.next_poll = 0; browser.refresh_windows()

static func data_focus(browser: RefCounted) -> int: return int(browser.data.get("focused_window", 1))

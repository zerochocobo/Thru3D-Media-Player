extends RefCounted
## Firefox extensions: the third tab of the history panel, and the words of their permission dialogs.
## The native browser installs them from Mozilla's store and reports them in its status ("extensions").
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const BASE := 986900
## The toolbar's puzzle button, "Get extensions", and the row's buttons.
const TOOL := BASE
const STORE := BASE + 1
const RUN := BASE + 10
const SWITCH := BASE + 20
const OPTIONS := BASE + 30
const TRASH := BASE + 40
const REMOVE := BASE + 50
const LAST := BASE + 60
const MAX_SITES := 3
var owner: WeakRef
## The extension whose Remove is waiting for its second press.
var removing := ""

func _init(browser: RefCounted) -> void: owner = weakref(browser)
func state() -> Dictionary:
	var value: Variant = owner.get_ref().data.get("extensions", {})
	return value if value is Dictionary else {}
func items() -> Array: return state().get("items", [])
## Every headset package has them, PICO's mainland store included: extensions are tools, not one of the
## featured sites it leaves out. The PC version has Edge's (pcvr/extensions_panel.gd).
func available() -> bool: return not state().is_empty()
func ask() -> Dictionary:
	var value: Variant = state().get("ask", {})
	return value if value is Dictionary and int(value.get("id", 0)) > 0 else {}

func draw(host: Node, list: Array, page: int, page_size: int) -> void:
	if list.is_empty():
		host._icon("puzzle", Vector3(0.13, 0.12, 0.008), 0.12, host.MUTED)
		host._button(STORE, I18n.t("Get extensions"), Vector2(0.13, -0.06), Vector2(0.44, 0.10), true, "", true)
		return
	for index in mini(page_size, list.size() - page * page_size):
		var item: Dictionary = list[page * page_size + index]
		var y := 0.28 - index * 0.15
		var enabled: bool = item.get("enabled", false)
		var blocked := str(item.get("blocked", ""))
		var usable: bool = enabled and (item.get("action", false) or item.get("options", false))
		host._button(RUN + index, "", Vector2(-0.055, y), Vector2(0.91, 0.12), usable)
		var row: Dictionary = host._buttons.back()
		_draw_icon(host, row.node, item, Vector2(-0.40, 0), 0.075, enabled)
		var name_label: Label3D = host._label(host._fit_title(str(item.get("name", "")), "", 0.74, 22), Vector3(-0.34, 0.022, 0.006), 22, row.node)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_label.modulate = UiTheme.color("text") if enabled else host.MUTED
		var note := I18n.t("Blocked by Mozilla") if blocked == "blocked" else I18n.t("Not compatible with this browser") if blocked == "incompatible" \
			else str(item.get("description", ""))
		var line: Label3D = host._label(host._fit_title(note, "", 0.74, 17), Vector3(-0.34, -0.028, 0.006), 17, row.node)
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		line.modulate = host.MUTED if blocked.is_empty() else UiTheme.color("browser_error")
		host._tips[RUN + index] = (str(item.get("name", "")) + " " + str(item.get("version", ""))).strip_edges() + "\n" + str(item.get("description", ""))
		if removing == str(item.get("id", "")):
			# Cancel takes the trash can's place, so pressing twice there removes nothing.
			host._button(REMOVE + index, host._fit_title(I18n.t("Remove"), "", 0.22, 22), Vector2(0.538, y), Vector2(0.248, 0.12), true, "", true)
			host._button(TRASH + index, "", Vector2(0.73, y), host.TOOL_SIZE, true, "close")
			host._tips[TRASH + index] = I18n.t("Cancel")
			continue
		host._button(SWITCH + index, "", Vector2(0.474, y), host.TOOL_SIZE, blocked.is_empty())
		host.depth_choices._switch_pill(host._buttons.back().node, 0.0, enabled, blocked.is_empty())
		host._tips[SWITCH + index] = I18n.t("On" if enabled else "Off")
		host._button(OPTIONS + index, "", Vector2(0.602, y), host.TOOL_SIZE, enabled and item.get("options", false), "settings")
		host._tips[OPTIONS + index] = I18n.t("Settings")
		host._button(TRASH + index, "", Vector2(0.73, y), host.TOOL_SIZE, true, "trash")
		host._tips[TRASH + index] = I18n.t("Remove")
	host._button(STORE, host._fit_title(I18n.t("Get extensions"), "", 0.33, 22), Vector2(0.61, -0.45), Vector2(0.36, 0.10))

func _draw_icon(host: Node, parent: Node3D, item: Dictionary, at: Vector2, size: float, enabled: bool) -> void:
	var texture: Texture2D = owner.get_ref().library.preview({"preview_path": item.get("icon", "")})
	if texture == null:
		host._icon("puzzle", Vector3(at.x, at.y, 0.006), 0.05, host.ACCENT if enabled else host.MUTED, parent); return
	var scale := size / maxf(texture.get_width(), texture.get_height())
	var area: MeshInstance3D = host._quad(Vector2(texture.get_width(), texture.get_height()) * scale, Vector3(at.x, at.y, 0.006), Color.WHITE, 12)
	var material: StandardMaterial3D = host._material(Color.WHITE, 13)
	material.albedo_texture = texture
	if not enabled: material.albedo_color = Color(0.5, 0.5, 0.5)
	area.material_override = material
	parent.add_child(area)

func action(target: int) -> bool:
	if target < BASE or target >= LAST: return false
	var browser: RefCounted = owner.get_ref()
	if not browser.active(): return true
	if target == TOOL:
		if available(): browser.toggle_overlay("extensions")
		return true
	var panel: RefCounted = browser.history
	if not panel.active(browser.focused_window) or panel.mode != "extensions": return true
	if target == STORE:
		panel.reset()
		browser.start_page.leave(browser.focused_window)
		_send({"action": "extensions_store"})
		browser.refresh_windows()
		return true
	var list := items()
	var index: int = panel.page * panel.PAGE_SIZE + (target - RUN) % 10
	if target < RUN or index >= list.size(): return true
	var item: Dictionary = list[index]
	var id := str(item.get("id", ""))
	match RUN + (target - RUN) / 10 * 10:
		RUN, OPTIONS:
			if not item.get("enabled", false): return true
			panel.reset()
			browser.start_page.leave(browser.focused_window)
			_send({"action": "extension_run" if target < SWITCH else "extension_options", "id": id})
		SWITCH:
			var on: bool = not item.get("enabled", false)
			_send({"action": "extension_enable", "id": id, "on": on})
			item.enabled = on # The next status poll confirms it.
		TRASH: removing = "" if removing == id else id
		REMOVE:
			if removing != id: return true
			removing = ""
			_send({"action": "extension_remove", "id": id})
			list.remove_at(index)
	browser.refresh_windows()
	return true

func _send(request: Dictionary) -> void:
	var browser: RefCounted = owner.get_ref()
	browser.menu.platform.web_browser_command(JSON.stringify(request.merged({"window": browser.focused_window})))
	browser.next_poll = 0

## Answers the extension question on screen; the dialog goes at once.
func answer(id: int, allow: bool) -> void:
	_send({"action": "extension_answer", "ask": id, "allow": allow})
	state().erase("ask")

static func heading(kind: String) -> String:
	return I18n.t({"update": "“%s” needs new permissions", "optional": "“%s” asks for more permissions"}.get(kind, "Add “%s”?"))
static func buttons(kind: String) -> Array:
	return {"update": ["Not now", "Update"], "optional": ["Deny", "Allow"]}.get(kind, ["Cancel", "Add"])

## What each permission lets an extension do. Firefox names only these to its users too: the rest
## (storage, alarms, menus) reach neither pages nor data.
const GROUPS := [[["tabs", "webNavigation", "history", "sessions", "topSites", "bookmarks", "find"], "See your tabs and browsing activity"],
	[["userScripts"], "Run scripts from other people on websites"],
	[["declarativeNetRequest", "declarativeNetRequestWithHostAccess"], "Block content on websites"],
	[["downloads", "downloads.open"], "Download files"],
	[["clipboardRead", "clipboardWrite"], "Use the clipboard"],
	[["proxy", "privacy", "browserSettings"], "Change proxy and privacy settings"],
	[["browsingData"], "Clear browsing data"]]
## Those from "debugger" on exist only in the PC version's Edge extensions.
const NAMED := ["declarativeNetRequestFeedback", "devtools", "geolocation", "management", "nativeMessaging", "notifications", "pkcs11", "tabHide", "trialML",
	"debugger", "desktopCapture", "tabCapture", "pageCapture", "contentSettings"]
static func lines(request: Dictionary) -> Array:
	var result := []
	var sites := []
	var everywhere := false
	for pattern in request.get("origins", []):
		var site := host_of(str(pattern))
		if site.is_empty(): everywhere = true
		elif not sites.has(site): sites.append(site)
	if everywhere: result.append(I18n.t("Read and change data on all websites"))
	elif not sites.is_empty():
		var named := ", ".join(sites.slice(0, MAX_SITES))
		if sites.size() > MAX_SITES: named += " +%d" % (sites.size() - MAX_SITES)
		result.append(I18n.t("Read and change data on %s") % named)
	var asked: Array = request.get("permissions", [])
	for group in GROUPS:
		if group[0].any(func(name): return asked.has(name)): result.append(I18n.t(group[1]))
	var other := asked.filter(func(name): return name in NAMED)
	if not other.is_empty(): result.append(I18n.t("Other: %s") % ", ".join(other))
	if request.get("data", []).any(func(name): return str(name) != "none"): result.append(I18n.t("Send data to its developer"))
	return result if not result.is_empty() else [I18n.t("No special permissions")]
## The site of a match pattern such as *://*.example.com/*; empty for every site.
static func host_of(pattern: String) -> String:
	if pattern == "<all_urls>" or not pattern.contains("://"): return ""
	var site := pattern.get_slice("://", 1).get_slice("/", 0)
	return "" if site == "*" or site.is_empty() else site.trim_prefix("*.")

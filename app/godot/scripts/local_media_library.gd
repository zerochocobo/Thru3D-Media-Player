extends RefCounted
## The media-server view of the local media library, opened from its entry in Local files or its
## flat list. It answers as server "local": the home, poster wall and detail pages are the
## media-server ones; this adds localized titles and the shared library tools at the
## left of the header actions. Playable items keep file://
## addresses. The folders page and the picker are in Local files (local_library_pages.gd). Leaving
## it in any way leaves Media servers at its server list: the side list's Media servers never shows
## the library (2026-12-04, a page left behind without its server ignored every press).
const I18n := preload("res://scripts/i18n.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const SERVER := "local"
const FILES := 1193 # the browser's ACTION + 193
const FOLDERS := 1194

var _owner: WeakRef
static var _busy := {} # what keeps the decoder busy: a video, a web video, a mirrored screen

func _init(owner: RefCounted) -> void: _owner = weakref(owner)
func browser() -> RefCounted: return _owner.get_ref()

func active() -> bool:
	var owner := browser()
	return owner != null and str(owner.server.get("id", "")) == SERVER

static func server_entry() -> Dictionary:
	return {"id": SERVER, "name": I18n.t("Local media library"), "provider": "local",
		# Category tabs arrive with the home page, only for categories the library has.
		"capabilities": {"navigation": [], "facets": [], "filters": [],
			"sorts": ["created_at", "title", "date", "rating100", "random"], "favorite_scope": "server", "search": true,
			"home_layout": "libraries", "artwork": true, "home_latest": true, "local_library": true}}

## Scanning and the background covers wait while a video plays, so playback keeps the disk and decoder.
static func set_playing(platform: Object, value: bool) -> void: set_busy(platform, "video", value)

func paused() -> bool: return not _busy.is_empty()

static func set_busy(platform: Object, reason: String, value: bool) -> void:
	var before := not _busy.is_empty()
	if value: _busy[reason] = true
	else: _busy.erase(reason)
	var now := not _busy.is_empty()
	if now == before or not Methods.supports(platform, "media_server_request"): return
	platform.media_server_request(JSON.stringify({"action": "local_playing", "server_id": SERVER, "playing": now}))

func open() -> void:
	var owner := browser()
	owner.forget_section(); owner.cancel()
	owner.server = server_entry(); owner.capabilities = owner.server.capabilities
	owner.history.clear(); owner.textures.clear(); owner.failed_covers.clear()
	owner.open_home()

## Back from the home: Local files, where the library's entry is.
func leave() -> void:
	var menu: Node = browser().menu
	menu.local_library.leave_library()
	menu._activate(menu.NAV_BASE + menu.Section.LOCAL)

## The other view of the library, remembered for the next time.
func show_files() -> void:
	var menu: Node = browser().menu
	menu.local_library.save_mode("files")
	menu._activate(menu.NAV_BASE + menu.Section.LOCAL)
	menu.local_library.open()

## Called by the browser on leaving Media servers: nothing of the library is kept for coming back.
func forget() -> void:
	var owner := browser()
	owner.cancel(); owner.server = {}; owner.view = "servers"
	owner.home_data = {}; owner.entries = []; owner.detail = {}; owner.history.clear(); owner.folder_path = []

## Extra fields for the home request: the files opened recently, so the home row shows them.
func home_extra() -> Dictionary:
	var owner := browser()
	var recent: Array = []
	if owner.menu.catalog:
		for item in owner.menu.catalog.list_recent():
			var uri := str(item.get("uri", ""))
			if not uri.begins_with("file://") or item.get("kind", "video") == "image": continue
			recent.append({"uri": uri, "position_ms": int(item.get("position_ms", 0)), "duration_ms": int(item.get("duration_ms", 0))})
			if recent.size() >= 48: break
	return {"recent": recent}

## After the home page arrives: an empty library opens its folders page.
func home_loaded() -> void:
	var owner := browser()
	localize_home(owner.home_data)
	var state: Dictionary = owner.home_data.get("local", {})
	# Not back here from that page: it would only come straight back.
	if int(state.get("built", 0)) == 0 and owner.menu.local_library.scanning.is_empty(): open_settings(false)

## The folders page lives in Local files; Back from it returns here when the user opened it.
func open_settings(from_here := true) -> void:
	var menu: Node = browser().menu
	menu._activate(menu.NAV_BASE + menu.Section.LOCAL)
	menu.local_library.open_settings(from_here)

## The same order as the flat list: view, folders, update.
func draw_header(top: float) -> void:
	var menu: Node = browser().menu
	menu._button(FILES, "", Vector2(0.19, top), Vector2(0.09, 0.07), true, "file_list"); menu._tips[FILES] = I18n.t("File list view")
	menu._button(FOLDERS, "", Vector2(0.31, top), Vector2(0.09, 0.07), true, "folder_settings"); menu._tips[FOLDERS] = I18n.t("Library folders")
	menu.local_library.draw_update(Vector2(0.43, top), Vector2(0.09, 0.07))

func action(target: int) -> bool:
	if not active(): return false
	if target == FILES: show_files(); return true
	if target == FOLDERS: open_settings(); return true
	return false

## Library names and the numbered titles native code writes in English.
func localize(node: Dictionary) -> Dictionary:
	if node.has("local_library"): node.title = I18n.t(str(node.title))
	if str(node.get("type", "")) == "Season" and node.has("index_number"):
		var number := int(node.index_number)
		var default_title := "Specials" if number == 0 else "Season %d" % number
		if str(node.get("title", "")) == default_title: node.title = I18n.t("Specials") if number == 0 else I18n.t("Season %d") % number
	if node.has("part_number") and str(node.get("part_label", "")) == "Part %d" % int(node.part_number):
		var label := I18n.t("Part %d") % int(node.part_number)
		node.title = str(node.title).trim_suffix(" · " + str(node.part_label)) + " · " + label
		node.part_label = label
	for key in ["parts"]:
		for part in node.get(key, []): if part is Dictionary: localize(part)
	return node

func localize_home(data: Dictionary) -> void:
	for key in ["libraries", "recent_opened", "resume"]:
		for node in data.get(key, []): if node is Dictionary: localize(node)
	for group in data.get("latest", []):
		if not group is Dictionary: continue
		if group.get("library") is Dictionary: localize(group.library)
		for node in group.get("items", []): if node is Dictionary: localize(node)

func choose(row: Dictionary) -> bool:
	if row.has("local_settings"): open_settings(); return true
	if active() and row.has("refresh_server"):
		browser().back()
		browser().menu.local_library.start_update()
		return true
	return false

func back() -> bool: return false

## The file pressed here was gone and has left the library: it leaves the pages too.
func forgotten(uri: String) -> void:
	var owner := browser()
	var status: String = owner.menu.status
	var kept := func(item): return not item is Dictionary or str(item.get("uri", "")) != uri
	var pages: Array = owner.history + [owner._section_return.get("context", {})]
	var left: Array = owner.entries.filter(kept)
	owner.total -= owner.entries.size() - left.size(); owner.entries = left
	for context in pages:
		if not context.has("entries"): continue
		left = context.entries.filter(kept)
		context.total -= context.entries.size() - left.size(); context.entries = left
	for key in ["recent", "resume", "recent_opened"]:
		if owner.home_data.has(key): owner.home_data[key] = owner.home_data[key].filter(kept)
	for group in owner.home_data.get("latest", []):
		if group is Dictionary and group.has("items"): group.items = group.items.filter(kept)
	if owner.view == "detail" and str(owner.detail.get("uri", "")) == uri: owner.back()
	owner.menu.status = status; owner.menu.refresh()

## Pressed here: says when the file is gone instead of opening the player on nothing.
func gone(node: Dictionary) -> bool:
	return active() and browser().menu.local_library.gone(str(node.get("uri", "")))

## Re-read the visible page without taking the user back to the top of the library.
## Pages kept for Back must also stop serving the pre-scan index.
func updated(quiet: bool) -> void:
	var owner := browser()
	if quiet and owner.view != "home": return
	for page in owner.history: page.local_refresh = true
	# Retire reads from the old index without cancelling playback, artwork or input.
	for id in owner.pending.keys():
		if owner.pending[id].action in ["home", "home_latest", "browse", "candidates"]:
			owner.menu.platform.media_server_cancel(id)
			owner.pending.erase(id)
			owner._browse_sent.erase(id)
	owner.folder_artwork.clear()
	refresh_view()

func refresh_view() -> void:
	var owner := browser()
	match owner.view:
		"home", "libraries":
			owner.request("home", {"library_id": owner.library_id, "keep_latest": true})
		"scenes":
			owner.request("browse", owner.query.merged({"page": 1}, true))
		"facets", "candidates":
			owner.request("candidates", {"kind": owner.kind, "q": owner.candidate_q, "page": 1, "library_id": owner.library_id})
		"detail":
			if not owner.detail.is_empty() and not owner.busy: owner.request("detail", {"scene_id": str(owner.detail.id)})

extends RefCounted
## Account-scoped view over the global favorites store. Never keep a second list of titles or URIs.
const Location := preload("res://scripts/media_location.gd")
const I18n := preload("res://scripts/i18n.gd")
const STAR_ROW := 963000
const SYNC := 1195
const FIELDS := ["id","title","shelf_group","child_count","unread","rtl","format","analysis","ready",
	"author","series_id","volume","read_page","completed","page_count","read_date","size","basename"]
var _owner: WeakRef
var browser: RefCounted:
	get: return _owner.get_ref()
var menu: Node:
	get: return browser.menu
var store: RefCounted:
	get: return menu.collections.store
var pending := {}
var _revision := -1
var _next := 0
var _retry := {}
var _due := {}
var _offset := {}

func _init(host: RefCounted) -> void:
	_owner = weakref(host)

static func metadata(item: Dictionary) -> Dictionary:
	var data := {}
	for field in FIELDS:
		if item.has(field) and typeof(item[field]) in [TYPE_STRING,TYPE_INT,TYPE_FLOAT,TYPE_BOOL]:
			data[field] = item[field].left(256) if item[field] is String else item[field]
	return data

static func record(account: String, item: Dictionary) -> Dictionary:
	var id := str(item.get("id",""))
	var series := id.begins_with("s-")
	var title := str(item.get("title","")).left(256)
	var location := {"type":"server","server_id":account,"folder_path":[]}
	if series:
		location.folder_path.append({"id":id,"title":title})
	else:
		location.item_id = id
		if not str(item.get("series_id","")).is_empty():
			location.folder_path.append({"id":"s-"+str(item.series_id),"title":str(item.series_id)})
	var uri := Location.folder_uri(location) if series else str(item.get("uri",""))
	return {"uri":uri,"title":title,"kind":"folder" if series else "book","location":location,
		"shelf":metadata(item),"reading":{"mode":"single" if item.get("kind") == "pdf" else "book"}}

static func node(account: String, entry: Dictionary) -> Dictionary:
	var uri := str(entry.get("uri",""))
	var data := metadata(entry.shelf) if entry.get("shelf") is Dictionary else {}
	if entry.get("kind") == "folder":
		if entry.get("location",{}).get("server_id") != account or data.get("shelf_group") != "series" or not str(data.get("id","")).begins_with("s-"): return {}
		data.merge({"container":true,"has_cover":true,"title":entry.title},true)
	elif entry.get("kind") == "book" and uri.begins_with("medialib://"+account+"/book/"):
		var pages := uri.ends_with(".pages")
		data.merge({"title":entry.title,"uri":uri,"id":"b-"+uri.get_file().get_basename(),
			"kind":"pdf" if pages else "book","has_cover":true},true)
		data.merge({"format":"Comic" if pages else "EPUB","ready":true,"basename":entry.title})
	else: return {}
	return data

func listed() -> bool:
	return browser.view == "scenes" and browser.query.has("starred")

func _entries(account: String) -> Dictionary:
	var values := {}
	if not store or store.locked: return values
	for entry in store.list_favorites():
		var item := node(account,entry)
		if not item.is_empty(): values[str(item.id)] = item
	return values

func fill() -> void:
	if not listed(): return
	var account := str(browser.server.id)
	var series: bool = browser.query.starred == "series"
	browser.entries = []
	for item in _entries(account).values():
		if bool(item.get("container",false)) != series: continue
		if not series and menu.catalog and preload("res://scripts/media_privacy.gd").record_allowed(item.uri):
			var recent: Dictionary = menu.catalog.lookup(item.uri)
			var reading: Dictionary = recent.get("reading",{})
			if not reading.is_empty(): item.reading = reading.duplicate()
			if int(reading.get("pages",0)) > 0 and reading.has("last"):
				item.page_count = reading.pages; item.read_page = reading.last
				item.completed = int(reading.last) == int(reading.pages)
		browser.entries.append(item)
	browser.total = browser.entries.size(); browser.end_reached = true; browser.loaded_page = 1

func open(kind := "") -> void:
	if not store: return
	if store.locked:
		menu.collections.open_password("unlock",open.bind(kind)); return
	if not listed(): browser._remember()
	browser.cancel()
	var account := str(browser.server.id)
	if kind.is_empty():
		kind = "series" if _entries(account).values().any(func(item): return item.get("container",false)) else "books"
	browser.folder_path = []; browser.view = "scenes"
	# A saved series can belong to another library on this account.
	browser.library_id = ""
	browser.query = {"page":1,"mode":"stars","starred":kind,"q":""}
	_due[account] = true; _next = 0
	menu._reset_navigation(); menu.status = ""; fill(); menu.refresh()

func toggle(item: Dictionary) -> void:
	if not store or str(item.get("id","")).left(2) not in ["s-","b-"]: return
	if store.locked:
		menu.collections.open_password("unlock",toggle.bind(item.duplicate(true))); return
	var data := record(str(browser.server.id),item)
	if not store.toggle(data.uri,data.title,data.kind,data.location,data.shelf,data.reading):
		menu.status = store.last_error
	fill(); menu.refresh()

func star_button(target: int, item: Dictionary, center: Vector2, parent: Node3D = null) -> void:
	if not store or str(item.get("id","")).left(2) not in ["s-","b-"]: return
	var selected: bool = store.contains(record(str(browser.server.id),item).uri)
	menu._button(target,"",center,Vector2(0.066,0.062),true,"star_filled" if selected else "star",false,parent)
	var button: Dictionary = menu._buttons.back()
	button.node.position.z += 0.021
	# Beside its cover rather than on it, the star still hides with a line out of view.
	if target >= STAR_ROW and target < STAR_ROW + 100: button["list_row"] = menu.ROW_BASE + target - STAR_ROW
	menu._tips[target] = I18n.t("Remove favorite" if selected else "Favorite")

func action(target: int) -> bool:
	if target >= STAR_ROW and target < STAR_ROW+100:
		var index: int = menu._row_index(target-STAR_ROW)
		if index >= 0 and index < menu.rows.size(): toggle(browser.cover_node(menu.rows[index]))
		return true
	match target-browser.ACTION:
		84: open()
		85: open("series")
		86: open("books")
		87: toggle(browser.detail)
		88:
			if not browser.folder_path.is_empty(): toggle(browser.folder_path.back())
		89:
			var detail: Dictionary = browser.detail
			if not str(detail.get("series_id","")).is_empty():
				browser.shelf.browse_group({"id":"s-"+str(detail.series_id),"title":detail.get("series_title",detail.series_id),"shelf_group":"series","container":true})
		_: return false
	return true

func enabled(account: String) -> bool:
	return browser.display_preferences.get(account,{}).get("sync_stars",false) == true

func toggle_sync() -> void:
	if not store: return
	var account := str(browser.server.id)
	var on := not enabled(account)
	if on and store.protected: return
	browser.display_preferences[account] = browser._display_settings().merged({"sync_stars":on},true)
	browser._save_display_preferences()
	if on:
		_due[account] = true; _next = 0
	else:
		_cancel(account); _offset.erase(account); _retry.erase(account); _due.erase(account)
		if menu.status == "Favorites sync failed": menu.status = ""

func _cancel(account := "") -> void:
	for id in pending.keys():
		if account.is_empty() or pending[id].account == account:
			if is_instance_valid(menu.platform): menu.platform.media_server_cancel(id)
			pending.erase(id)

func locked() -> void:
	_cancel()
	var saved: Dictionary = menu._playback_context.get("shelf",{})
	if not saved.is_empty():
		if saved.page.query.has("starred"): menu._playback_context.clear()
		else: saved.history = saved.history.filter(func(page): return not page.query.has("starred"))
	if browser._section_return.get("context", {}).get("query", {}).has("starred"): browser.forget_section()
	if not browser.shelf.active(): return
	if browser.query.has("starred"):
		browser.cancel()
		browser.entries.clear(); browser.total = 0; browser.detail.clear()
		browser.folder_path.clear(); browser.query = {"page":1,"q":""}; browser.view = "home"
	browser.history = browser.history.filter(func(page):return not page.query.has("starred"))

func poll() -> void:
	if not store: return
	if store.protected or store.locked or store.read_only or store.busy:
		if not pending.is_empty(): _cancel()
		return
	var now := Time.get_ticks_msec()
	if now < _next and _revision == store.revision: return
	_next = now + 1000
	if _revision != store.revision:
		_revision = store.revision
		for account in browser.display_preferences:
			if enabled(account): _due[account] = true
	for account in _retry.keys():
		if now >= int(_retry[account]): _due[account] = true; _retry.erase(account)
	if _due.is_empty() or not menu.PlatformMethods.supports(menu.platform,"media_server_request"): return
	for account in _due.keys():
		if not enabled(account): _due.erase(account); continue
		if pending.values().any(func(req):return req.account == account): continue
		_due.erase(account)
		var local := _entries(account)
		var settings: Dictionary = browser.display_preferences[account]
		var id := int(menu.platform.media_server_request(JSON.stringify({"action":"komga_stars","server_id":account,"offset":_offset.get(account,0),
			"local":local.keys(),"known":settings.get("star_hashes",[]),"generation":_revision})))
		if id > 0: pending[id] = {"account":account,"local":local,"revision":_revision}
		else: _error(account)
		break

func _error(account: String) -> void:
	_retry[account] = Time.get_ticks_msec()+60000
	if browser.server.get("id") == account and menu.visible and menu.section == menu.Section.MEDIA_SERVER:
		menu.status = "Favorites sync failed"; menu.refresh()

func receive(id: int,payload: String) -> bool:
	if not pending.has(id): return false
	var req: Dictionary = pending[id]; pending.erase(id)
	var account := str(req.account)
	if not enabled(account) or not store or store.protected or store.locked: return true
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary or result.get("server_id") != account or result.get("state") != "ready" or int(result.get("generation",-1)) != req.revision:
		_error(account); return true
	var current := _entries(account)
	var remove := []
	var add := []
	# Rebase edits made during the request against what the server acknowledged.
	var acknowledged: Dictionary = req.local
	for key in result.get("removed",[]):
		if acknowledged.has(key) and current.has(key): remove.append(record(account,current[key]).uri)
		acknowledged.erase(key)
	for item in result.get("added",[]):
		if not current.has(item.id): add.append(record(account,item))
		acknowledged[item.id] = item
	if not store.apply_shelf_changes(remove,add):
		_error(account); return true
	browser.display_preferences[account].star_hashes = acknowledged.keys().map(func(key):return str(key).sha256_text())
	browser._save_display_preferences()
	_retry.erase(account)
	if result.get("more",false): _offset[account] = int(result.get("offset",0))
	else: _offset.erase(account)
	if result.get("more",false) or store.revision != req.revision: _due[account] = true; _next = 0
	if browser.server.get("id") == account and browser.shelf.active():
		if menu.status == "Favorites sync failed": menu.status = ""
		if listed(): fill()
		if menu.visible and menu.section == menu.Section.MEDIA_SERVER and not menu.has_pointer_capture(): menu.refresh()
	return true

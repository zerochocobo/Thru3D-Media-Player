extends RefCounted
## Books keep their own identifiers and progress. The shared browser owns input, scrolling and covers.
const I18n := preload("res://scripts/i18n.gd")
const FORMAT := ["", "EPUB", "PDF", "DIVINA"]
const READING := ["", "IN_PROGRESS", "UNREAD", "READ"]
const TABS := {"home":"Home", "all":"Books", "series":"Book series", "readlists":"Read lists", "collections":"Collections"}
var inspecting := false
var stars: RefCounted
var awaiting_return := false
var _opened_id := ""
var _opened_server := ""
var _latest_dirty := false
var _refresh_at := 0
var _owner: WeakRef
var browser: RefCounted:
	get: return _owner.get_ref()
var menu: Node:
	get: return browser.menu

func _init(host: RefCounted) -> void:
	_owner = weakref(host)
	stars = preload("res://scripts/komga_favorites.gd").new(host)

func active() -> bool:
	return browser.server.get("provider") == "komga"

## Stored beside the account's display settings, independently of its poster/list layout.
func library_mode(fallback := "all") -> String:
	var modes: Variant = browser._display_settings().get("book_views", {})
	var mode: Variant = modes.get(browser.library_id) if modes is Dictionary else null
	return mode if mode in ["all", "series"] else fallback

func remember_mode(mode: String) -> void:
	if browser.library_id.is_empty() or mode not in ["all", "series"] or mode == library_mode(""): return
	var settings: Dictionary = browser._display_settings()
	var modes: Variant = settings.get("book_views", {})
	if not modes is Dictionary: modes = {}
	modes[browser.library_id] = mode
	browser.display_preferences[str(browser.server.id)] = settings.merged({"book_views":modes}, true)
	browser._save_display_preferences()

func selected_tab() -> String:
	var mode := str(browser.query.get("mode", "all"))
	if mode == "folders" and not browser.folder_path.is_empty():
		return str(browser.folder_path.front().get("shelf_group", "all"))
	return "all" if mode in ["library", "ondeck"] else mode

func browse_group(item: Dictionary) -> void:
	browser._remember()
	browser.folder_path.append(item)
	browser.query = {"page":1, "q":"", "mode":"folders", "parent_id":item.id}
	if item.shelf_group == "series":
		browser.query.merge({"sort":"volume","direction":"ASC"})
	browser.browse()

func fixed_order() -> bool:
	if stars.listed(): return true
	var parent := str(browser.query.get("parent_id",""))
	return parent.begins_with("r-") or parent.begins_with("c-") or browser.query.get("mode") in ["ondeck","collections","readlists"]

func filters() -> Array[Dictionary]:
	var q: Dictionary = browser.query
	var result: Array[Dictionary] = []
	if q.get("mode") != "series":
		result.append({"title":I18n.t("Format") + " · " + I18n.t(["All","EPUB","PDF","Comic"][maxi(0,FORMAT.find(q.get("format","")))]), "toggle":"format"})
		result.append({"title":I18n.t("Ready to read") + " · " + I18n.t("Yes" if q.get("ready",false) else "All"), "toggle":"ready"})
	result.append({"title":I18n.t("Reading status") + " · " + I18n.t(["All","Reading","Unread","Finished reading"][maxi(0,READING.find(q.get("reading","")))]), "toggle":"reading"})
	result.append({"title":I18n.t("Clear filters"), "icon":"trash", "reset":true})
	return result

func skip_details() -> bool:
	return browser._display_settings().get("skip_book_details", false) == true

func toggle_skip_details() -> void:
	inspecting = false
	browser.display_preferences[str(browser.server.id)] = browser._display_settings().merged({"skip_book_details": not skip_details()}, true)
	browser._save_display_preferences()

func open(item: Dictionary) -> void:
	if skip_details() and not inspecting and item.get("ready", false):
		_read(item, stars.listed() and item.get("reading",{}).get("mode") == "book")
		return
	inspecting = false
	browser._remember()
	browser.cancel()
	browser.view = "book_info"
	browser.detail = item.duplicate(true)
	menu._reset_navigation()
	request_info()
	menu.refresh()

func request_info() -> void:
	browser.request("book_info", {"scene_id":browser.detail.id, "parent_id":browser.query.get("parent_id","")})

func _read(item: Dictionary, as_book := false) -> void:
	_opened_id = str(item.id)
	_opened_server = str(browser.server.id)
	_refresh_at = 0
	_latest_dirty = true
	awaiting_return = true
	if item.kind == "pdf" and not as_book:
		var row := item.duplicate(true)
		if not browser.folder_path.is_empty(): row.rtl = browser.folder_path.back().get("rtl","")
		menu.archives.open(row)
	else:
		browser._play(item,-1)

## Preserve scroll and search while the server catches up with the last turn.
func poll_return() -> void:
	if not menu.visible or menu.section != menu.Section.MEDIA_SERVER or menu.archives.opened: return
	if not active() or _opened_server != browser.server.get("id"):
		awaiting_return = false; return
	if browser.busy: return
	var now := Time.get_ticks_msec()
	if _refresh_at == 0: _refresh_at = now + 1600
	if now < _refresh_at: return
	if browser.view == "home" and _latest_dirty:
		browser.request("home_latest",{"library_id":browser.library_id})
		_latest_dirty = false; awaiting_return = false
	elif not _opened_id.is_empty() and browser.view in ["scenes","book_info"]:
		browser.request("book_refresh",{"scene_id":_opened_id})
		_opened_id = ""

func refreshed(book: Dictionary) -> void:
	if book.is_empty(): return
	# Going back from details restores a snapshot of the shelf, including its progress.
	var lists := [browser.entries]
	if browser.view == "book_info" and not browser.history.is_empty():
		lists.append(browser.history.back().entries)
	for entries in lists:
		for node in entries:
			if node.get("id") == book.id: node.merge(book,true)
	if browser.detail.get("id") == book.id: browser.detail.merge(book,true)
	if menu.visible: menu.refresh()

func info(item: Dictionary) -> Dictionary:
	if item.get("container",false):
		var unread := int(item.get("unread",-1))
		var caption := str(item.get("child_count","")) if unread < 0 else (I18n.t("%d unread") % unread)
		return {"card_detail":caption if caption != "-1" else "", "subtitle":caption if caption != "-1" else "", "ratio":-1.0}
	var description := I18n.t(str(item.get("format","")))
	if not item.get("ready",false):
		description = I18n.t({"UNKNOWN":"Book analysis pending","OUTDATED":"Book analysis pending","ERROR":"Book analysis failed","UNSUPPORTED":"Unsupported file type"}.get(item.get("analysis"),"Book unavailable"))
	var page := int(item.get("read_page",0))
	var count := int(item.get("page_count",0))
	var ratio := 1.0 if item.get("completed",false) else (clampf(float(page) / count,0,1) if count > 0 and page > 0 else -1.0)
	if item.get("ready",false) and str(browser.query.get("parent_id","")).begins_with("s-") and not str(item.get("volume","")).is_empty():
		description += " · #" + str(item.volume)
	if ratio >= 0.0: description += " · %d%%" % roundi(ratio * 100)
	if not str(item.get("author","")).is_empty(): description += " · " + str(item.author)
	return {"card_detail":description,"subtitle":description,"ratio":ratio}

func tile(card: MeshInstance3D, target: int, item: Dictionary, size: Vector2) -> void:
	stars.star_button(stars.STAR_ROW+target-menu.ROW_BASE,item,Vector2(card.position.x,card.position.y)+size*0.5-Vector2(0.047,0.045),menu._list)
	var lines: Array = browser.wrapped_lines(str(item.title),size.x - 0.028,17,2)
	if lines.size() > 2: lines[1] = menu._fit_title(str(lines[1]) + "…","",size.x - 0.028,17)
	var bottom := -size.y / 2
	var title: Label3D = menu._label("\n".join(lines.slice(0,2)),Vector3(0,bottom + 0.060,0.007),17,card)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var data := info(item)
	var meta: Label3D = menu._label(menu._fit_title(data.subtitle,"",size.x - 0.022,14),Vector3(0,bottom + 0.021,0.007),14,card)
	meta.modulate = menu.MUTED
	menu._progress_on(card, data.ratio, Vector2(0,bottom + 0.096),size.x - 0.024)
	menu._tips[target] = str(item.title) + "\n" + str(data.subtitle)

func can_sample() -> bool:
	return browser.view == "home" or (browser.view == "scenes" and browser.query.get("mode","all") in ["all","series","library"] and str(browser.query.get("parent_id","")).is_empty())

func draw_header(top: float) -> void:
	if browser.view not in ["home","scenes"]: return
	menu._button(browser.ACTION+84,"",Vector2(0.43,top),Vector2(0.09,0.07),not browser.busy,"star_filled" if stars.listed() else "star")
	menu._tips[browser.ACTION+84] = I18n.t("Favorites")
	if can_sample():
		menu._button(browser.ACTION+90,"",Vector2(0.31,top),Vector2(0.09,0.07),not browser.busy,"shuffle")
		menu._lit(browser.query.get("sample",false))
		menu._tips[browser.ACTION+90] = I18n.t("Random batch" if browser.query.get("sample",false) else "Random")
	elif not browser.folder_path.is_empty():
		stars.star_button(browser.ACTION+88,browser.folder_path.back(),Vector2(0.31,top))

func sample() -> void:
	if not can_sample() or browser.busy: return
	var again: bool = browser.query.get("sample",false)
	if not again: browser._remember()
	if browser.view == "home": browser.query = {"mode":"all","q":""}
	if not browser.query.has("mode"): browser.query.mode = "all"
	browser.query.previous = browser.entries.map(func(item):return item.id) if again else []
	browser.query.sample = true
	browser.browse()

func action(target: int) -> bool:
	if stars.action(target): return true
	match target - browser.ACTION:
		90, 91: sample()
		17:
			if skip_details() and browser.view in ["home", "scenes"]:
				inspecting = not inspecting
				menu.refresh()
		80, 81, 82, 83:
			if browser.view != "book_info" or browser.busy: return true
			var item: Dictionary = browser.detail
			if target == browser.ACTION + 81: item = item.get("alternate",{})
			if target == browser.ACTION + 82: item = item.get("next",{})
			if not item.is_empty() and item.get("ready",false):
				_read(item, target == browser.ACTION + 83)
		_: return false
	return true

func draw_info() -> void:
	var item: Dictionary = browser.detail
	if item.is_empty(): return
	stars.star_button(browser.ACTION+87,item,Vector2(0.43,0.62 if browser.focused() else 0.46))
	if not str(item.get("series_id","")).is_empty():
		menu._button(browser.ACTION+89,I18n.t("Open series"),Vector2(0.64,0.62 if browser.focused() else 0.46),Vector2(0.26,0.07),not browser.busy)
	browser.gallery._picture(item, Vector2(-0.26,0.0), Vector2(0.40,0.60))
	var lines: Array = browser.wrapped_lines(str(item.title),0.78,24,3)
	var title: Label3D = menu._label("\n".join(lines.slice(0,3)), Vector3(0.01,0.30,0.007),24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var data := info(item)
	var meta: Label3D = menu._label(menu._fit_title(data.subtitle,"",0.78,17),Vector3(0.01,0.18,0.007),17)
	meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	meta.modulate = menu.MUTED
	var summary: Array = browser.wrapped_lines(str(item.get("summary","")).strip_edges(),0.78,17,7)
	var prose: Label3D = menu._label("\n".join(summary.slice(0,7)),Vector3(0.01,0.12,0.007),17)
	prose.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	prose.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	var ready: bool = item.get("ready",false) and not browser.busy
	# PDF, DIVINA and image-compatible EPUB have server pages. The other edition has its own ID.
	var paged: bool = item.get("kind") == "pdf"
	if paged:
		menu._button(browser.ACTION + 80,I18n.t("Comic mode"),Vector2(0.19,-0.20),Vector2(0.36,0.085),ready,"image",true)
		menu._button(browser.ACTION + 83,I18n.t("Book mode"),Vector2(0.59,-0.20),Vector2(0.36,0.085),ready,"book")
	else:
		menu._button(browser.ACTION + 80,I18n.t("Continue reading" if data.ratio > 0 else "Read book"),Vector2(0.19,-0.20),Vector2(0.36,0.085),ready,"book",true)
	if item.has("alternate"):
		var label := str(item.alternate.format) if paged else I18n.t("Comic mode") + " · " + str(item.alternate.format)
		menu._button(browser.ACTION + 81,label,Vector2(0.12,-0.34) if paged else Vector2(0.59,-0.20),Vector2(0.22,0.075) if paged else Vector2(0.36,0.085),ready)
	if item.has("next"):
		var width := 0.50 if paged and item.has("alternate") else 0.76
		menu._button(browser.ACTION + 82,menu._fit_title(I18n.t("Up next") + " · " + str(item.next.title),"",width-0.06,18),Vector2(0.77-width/2,-0.34),Vector2(width,0.075),not browser.busy)

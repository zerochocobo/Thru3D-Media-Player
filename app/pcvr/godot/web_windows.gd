extends RefCounted
## The browser's windows. Window 1 is the page object that also keeps bookmarks, history and the chosen route.
## Each further window is a browser host of its own over the same profile: a page that hangs holds up no other.
## A tab that moves to another window is loaded there anew, for a page cannot leave the program that shows it.
## Private windows are of one kind and ordinary ones of another: nothing moves between them. The private ones share
## one sign-in in memory, which WebView2 forgets with the last of their pages (Browser.cs).
const Page := preload("res://pcvr/web.gd")
const Host := preload("res://pcvr/services.gd")
const MOST := 4
var _files: WeakRef
var _more := {} # windows 2 and up; kept once made, open or not
var _opened := 0
var _failures := 0
var _was := []
var focused := 1
var issue := "" # what the last window command could not do
var _session := 0 # from the first private window to the last
var _saved := [] # what closed private windows downloaded, listed until the last one closes

func _init(files: Node) -> void: _files = weakref(files)

func first() -> RefCounted: return _files.get_ref().pc_web
func page(id: int) -> RefCounted: return first() if id==1 else _more.get(id)
func every() -> Array: return [first()]+_more.values()
func shown(id: int) -> bool:
	var web := page(id)
	return web!=null and web.active
func ids() -> Array: return range(1,MOST+1).filter(shown)
func current() -> RefCounted: return page(focused) if shown(focused) else first()

func secret(id: int) -> bool: return shown(id) and page(id).incognito>0
func secrets() -> Array: return ids().filter(secret)

func of_tab(tab: int) -> int:
	for id in ids():
		if page(id).state.get("tab_list",[]).any(func(row): return int(row.id)==tab) or int(page(id).state.get("tab_id",0))==tab: return id
	return 0

## The page a request is for, or null when its window or tab is gone.
func target(q: Dictionary) -> RefCounted:
	var id := int(q.get("window",0))
	if id==0 and q.has("tab"): id = of_tab(int(q.tab))
	if id==0: return current()
	return page(id) if id==1 or shown(id) else null

func state() -> Dictionary:
	var open := ids()
	# Every WebView2 that opens a page here can open a private one: both go by the same controller options.
	if open.is_empty(): return first().state.merged({"private_windows":true})
	if not open.has(focused): focused = open[0]
	var out: Dictionary = page(focused).state.duplicate()
	out.max_windows = MOST
	out.private_windows = true
	if not issue.is_empty(): out.operation_error = issue
	if open==[1]:
		if not _saved.is_empty(): out.downloads = _saved+out.get("downloads",[])
		return out
	out.merge({"focused_window":focused,"windows":[],"tab_list":[],"downloads":_saved.duplicate()},true)
	for id in open:
		var one: Dictionary = page(id).state
		for row in one.get("tab_list",[]): out.tab_list.append(row.merged({"window":id},true))
		out.downloads.append_array(one.get("downloads",[]))
		var slot := one.duplicate()
		for key in ["tab_list","downloads"]: slot.erase(key)
		slot.id = id
		out.windows.append(slot)
	return out

## A window with one page. Its tabs' numbers are never used by another window.
func _open(id: int,address: String,private := false) -> void:
	var like: Dictionary = current().viewport
	if id!=1 and not _more.has(id): _more[id] = Page.new()
	var web := page(id)
	var keeper := first()
	_opened += 1
	web.base = 1000*_opened
	web.slot = id-1
	web.viewport = like.duplicate()
	if id!=1:
		web.keeper = keeper
		web.menu_ref = keeper.menu_ref
		web.record_history = keeper.record_history
		web.focused = keeper.focused
	if private:
		web.fresh = secrets().is_empty()
		if web.fresh: _session += 1
		web.incognito = _session
		web.wait = _parting.bind(_session)
	web.action("navigate","about:blank")
	if not web.active: web.incognito = 0
	web.state.start_page = address=="about:blank" # shown at once, while the browser starts
	if address!="about:blank": web.enqueue({"action":"navigate","text":address})
	focused = id

## The browser of an earlier private session may take a moment to end, and its sign-in with it.
func _parting(session: int) -> bool: return every().any(func(web): return web.parting(session))

## The windows left of a private session are all still starting: without the one that closes it would be over.
func _awaited(session: int) -> bool:
	var rest := every().filter(func(web): return web.active and web.incognito==session)
	return not rest.is_empty() and not rest.any(func(web): return web.state.has("navigation"))

func _shut(id: int) -> void:
	var web := page(id)
	if not secret(id):
		web.close()
		return
	_saved.append_array(web.state.get("downloads",[]).filter(func(row): return row.get("state")=="done"))
	web.close(_awaited.bind(web.incognito))
	if secrets().is_empty(): _saved.clear()

func _free() -> int:
	for id in range(1,MOST+1): if not shown(id): return id
	return 0

func _move(from: int,moving: Callable,to: int) -> void:
	var source := page(from)
	var all: Array = source.state.get("tab_list",[])
	var rows: Array = all.filter(moving)
	if rows.is_empty(): return
	if shown(to): focused = to # what is on show there stays on show
	else:
		var lead: Array = rows.filter(func(row): return int(row.id)==int(source.state.get("tab_id",0)))
		var front: Dictionary = lead[0] if not lead.is_empty() else rows[0]
		rows.erase(front)
		_open(to,str(front.url),secret(from))
		source.enqueue({"action":"close_tab","tab":int(front.id)})
	for row in rows:
		page(to).enqueue({"action":"new","text":str(row.url),"show":false})
		source.enqueue({"action":"close_tab","tab":int(row.id)})
	if all.all(moving): _shut(from)

func focus_window(id: int) -> void:
	if id==focused or not shown(id): return
	if current().state.get("keyboard_visible",false): current().action("blur")
	focused = id

## True when this was about the windows themselves.
func command(q: Dictionary) -> bool:
	var op := str(q.get("action",""))
	var id := int(q.get("window",focused))
	if op in ["focus","new_window","new_private_window","detach","move_tab","merge","merge_window","close_window","close","close_tab","new","select"]: issue = ""
	match op:
		"focus": focus_window(id)
		"new_window","new_private_window":
			var to := _free()
			if to==0: issue = "window_limit"
			else: _open(to,"about:blank",op=="new_private_window")
		"detach","move_tab","merge","merge_window":
			if not shown(id): return true
			var to := int(q.get("destination",0))
			if to<=0:
				var others := ids().filter(func(other): return other!=id and secret(other)==secret(id))
				to = _free() if op in ["detach","move_tab"] else int(others[0]) if not others.is_empty() else 0
			if shown(to) and secret(to)!=secret(id): return true
			if to<1 or to>MOST or to==id or op=="merge_window" and not shown(to): issue = "window_limit"
			else: _move(id,func(row): return op=="merge_window" or int(row.id)==int(q.get("tab",0)),to)
		"close_window":
			if shown(id): _shut(id)
		"close","close_tab":
			# The last page of one of several windows, or of a private one, takes the window with it.
			if not shown(id) or ids().size()<2 and not secret(id) or page(id).state.get("tab_list",[]).size()>1: return false
			if of_tab(int(q.get("tab",0)))==id: _shut(id)
		_: return false
	return true

func action(op: String) -> void:
	match op:
		"pause","hibernate":
			for web in every(): web.action(op)
		"resume":
			_same_route()
			var open := ids()
			if open.is_empty(): current().action(op)
			for id in open: page(id).action(op)
		"close_all": close()
		"close_window": _shut(focused)
		_: current().action(op)

func navigate(url: String) -> void:
	_same_route()
	if ids().is_empty(): focused = 1
	current().action("navigate",url)

## Window 1 looks after itself; the others go by what it was told.
func _same_route() -> void:
	var keeper := first()
	if keeper.previous_policy==Host.active_policy or not _more.values().any(func(web): return web.active): return
	close()
	keeper._policy.clear()
	keeper._library.close()
	keeper.previous_policy = Host.active_policy

func focus(value: bool) -> void:
	for web in every(): web.focus(value)

func record(value: bool) -> void:
	for web in every(): web.record_history = value

func close() -> void:
	for web in every(): web.close()
	focused = 1
	issue = ""
	_saved.clear()

func pump() -> void:
	var keeper := first()
	keeper.pump()
	if keeper.failures!=_failures:
		_failures = keeper.failures
		for web in _more.values(): web.close()
	for web in _more.values(): web.pump()
	if not _saved.is_empty() and secrets().is_empty(): _saved.clear()
	# A window whose browser failed is gone. The others say why.
	var open := ids()
	for id in _was:
		if not open.has(id) and not open.is_empty() and page(id) and not str(page(id).state.get("operation_error","")).is_empty(): issue = str(page(id).state.operation_error)
	_was = open

func shutdown() -> void:
	close()
	for web in _more.values(): web.shutdown()
	first().shutdown()

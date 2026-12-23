extends "res://pcvr/services.gd"
## The headset's site adapters for web pages. Reports from the page go in; port commands,
## the state the browser panel reads and the chosen stream come out. Never blocks the UI.
var state := {}
var resolved := {}
var _events := []
var _actions := []
var _calls := []
var _outbox := []
var _visible := {}
var _page := {}
var _next := 0
var _wanted := 0 # the resolver id being followed, zero when idle
var _opening := 0
var _uri := ""
var _reset := false
var _sent := {}
var _leases := []
var _held := {} # a page request waiting for that site's sign-in from the browser
var _held_until := 0

func report(items: Array) -> void:
	for item in items:
		if item.get("native")=="reset": reset()
		else: _events.append(item)
	if _events.size()>4096: _events = _events.slice(-2048)

func act(command: Dictionary) -> bool:
	if command.get("action")=="page_beta_visibility": _visible = command
	if child.is_empty(): return false
	_actions.append(command)
	_next = 0
	return true

## The current page, as long as an adapter may offer something on it.
func live(page: Dictionary) -> bool:
	return not state.is_empty() and state.get("tab_id")==page.get("tab_id") and state.get("navigation")==page.get("navigation") and _offers(state)

static func _offers(value: Dictionary) -> bool:
	for key in value:
		if str(key).ends_with("_beta_available") and value[key]: return true
	return value.get("videos",[]).any(func(item): return item.get("sports_kind","") in ["hls","vod"])

func resolve(id: int,url: String,selection: String) -> void:
	cancel()
	resolved = {"id":id,"state":"resolving"}
	_calls.append({"op":"web_resolve","url":url,"selection":selection})

## The page's own address, through the bundled extractor. Its site's sign-in is asked for
## here and nowhere else, passes through memory once and is never written or logged.
func resolve_page(id: int,url: String,ask: Callable) -> void:
	resolve(id,url,"")
	_calls[-1].merge({"page":true,"runtime":program().get_base_dir().path_join("web-video"),
		"work":ProjectSettings.globalize_path("user://pcvr-web-video"),"cookies":[]})
	if not ask.is_valid(): return
	_held = _calls.pop_back()
	_held_until = Time.get_ticks_msec()+8000
	ask.call({"action":"site_session","url":url,"request":id})

func session(answer: Variant) -> void:
	if _held.is_empty() or not answer is Dictionary or int(answer.get("id",-1))!=int(resolved.get("id",0)): return
	_held.cookies = answer.get("cookies",[])
	_calls.append(_held)
	_held = {}

func cancel() -> void:
	_held = {}
	_calls = _calls.filter(func(c): return c.op=="web_release")
	if _wanted or _opening or _sent.get("op") in ["web_resolve","web_open"]: _calls.append({"op":"web_cancel"})
	_wanted = 0
	_opening = 0
	resolved = {}

## A new browser process numbers its tabs and ports from the start again.
func reset() -> void:
	_events.clear()
	_actions.clear()
	_outbox.clear()
	_page = {}
	state = {}
	_reset = not child.is_empty()

func shutdown() -> void:
	close()
	_calls.clear()

func _fail(code: String) -> void:
	_held = {}
	_wanted = 0
	_opening = 0
	if not resolved.is_empty(): resolved.merge({"state":"error","error_code":code},true)

func _finish(answer: Dictionary) -> void:
	var sent := _sent
	_sent = {}
	if child.is_empty(): # the process ended; pages offer the button again when next loaded
		_events.clear()
		_actions.clear()
		_page = {}
		_outbox = [{"restart":true}]
		_fail("browser_session_unavailable")
		_leases.clear()
		state = {}
		return
	var current: bool = sent.get("id",0)==resolved.get("id",-1)
	match sent.op:
		"web_events":
			_outbox.append_array(answer.get("commands",[]))
			state = answer.get("state",{})
		"web_resolve":
			if current: _wanted = int(answer.get("id",0))
			if current and not _wanted: _fail("browser_playback_required")
		"web_status":
			var result: Dictionary = answer.get("result",{})
			if not current or int(result.get("id",0))!=_wanted: return
			match result.get("state"):
				"ready":
					_wanted = 0
					_uri = str(result.uri)
					resolved = result.merged({"id":resolved.id,"state":"opening"},true)
					_calls.append({"op":"web_open","uri":_uri})
				"error":
					_wanted = 0
					resolved = result.merged({"id":resolved.id},true)
		"web_open":
			if current: _opening = int(answer.get("id",0))
			if current and not _opening: _fail("network_failed")
		"web_opened":
			var result: Dictionary = answer.get("result",{})
			if int(result.get("id",0))!=_opening:
				# Cancelled while the answer was on its way; the stream is already ours to return.
				if result.get("state")=="ready": _calls.append({"op":"web_release","video":result.video})
				return
			if result.get("state")=="opening": return
			_opening = 0
			if result.get("state")!="ready":
				_fail(str(result.get("error_code","network_failed")))
				return
			# The one playing now, and the one before it while the player changes over.
			_leases.append(result.video)
			if _leases.size()>3: _calls.append({"op":"web_release","video":_leases.pop_front()})
			resolved.stream = {"url":result.video,"audio":result.get("audio",""),"playlist":result.get("playlist",false),
				"audio_playlist":result.get("audio_playlist",false),"live":result.get("live",false)}
			resolved.projection = result.get("projection") if result.get("projection") is Dictionary else {}
			resolved.state = "ready"

func pump(page: Dictionary,shown: bool,enqueue: Callable) -> void:
	if thread:
		var answer: Variant = poll()
		if answer==null: return
		_finish(answer)
	for item in _outbox:
		enqueue.call({"action":"site_restart"} if item.has("restart") else {"action":"site_post","port":item.port,"data":item.data})
	_outbox.clear()
	var now := Time.get_ticks_msec()
	if not _held.is_empty() and now>_held_until: _fail("browser_session_unavailable")
	# Nothing runs until a supported page has reported or an address was asked for.
	if child.is_empty():
		_calls = _calls.filter(func(c): return c.op=="web_resolve")
		if _events.is_empty() and _calls.is_empty(): return
	var packet := {}
	if now>=_next and shown and page.has("navigation"):
		_next = now+150
		var here := {"tab":page.tab_id,"url":page.url,"title":page.get("title",""),"navigation":page.navigation,"active":true}
		if not _events.is_empty() or not _actions.is_empty() or here!=_page or _reset:
			if child.is_empty() or _reset or here.navigation!=_page.get("navigation") or here.tab!=_page.get("tab"):
				if not _visible.is_empty(): _actions.append(_visible)
			_page = here
			packet = here.merged({"op":"web_events","events":_events,"actions":_actions,"reset":_reset,
				"tabs":page.get("tab_list",[]).map(func(t): return t.id)})
			_events = []
			_actions = []
			_reset = false
	if packet.is_empty():
		if not _calls.is_empty(): packet = _calls.pop_front()
		elif (_wanted or _opening) and now%100<50: packet = {"op":"web_status" if _wanted else "web_opened"}
		else: return
	packet.id = resolved.get("id",0)
	_sent = packet.duplicate()
	_sent.erase("cookies")
	if not begin(packet): _finish({})

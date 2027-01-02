extends Node
## Comments from a LogVar danmaku API the viewer runs. One request at a time per player; a retired
## reply cannot replace the next film's. The service numbers its episodes anew whenever it restarts,
## so what is remembered is the show, its platform and the episode, never an id.
signal updated
signal loaded(parts: Dictionary)
signal tested(ok: bool)

const Names := preload("res://scripts/danmaku_names.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const STORE := "user://danmaku_api.cfg"
const PART_MS := 360000
const KEEP := 1000
const SEARCHES := 12
const TIMEOUT := 30.0
const LIMIT_TRIES := 3
const EMPTY_TRIES := 2
const LOADING := "Loading danmaku…"
const SEARCHING := "Searching…"
const MISSED := "No matching danmaku"
const EMPTY := "No danmaku for this episode"
const AUTOMATIC := ["match", "look", "saved", "auto"]
var store := STORE
var address := ""
var automatic := false
var film := {"names": [], "season": -1, "episode": 0, "part": "", "year": 0}
var duration := 0
## The episode on screen, and one that may be the right one. {id, show, name, from, site, year, episode, title}
var source := {}
var suggestion := {}
## The last search: [{show, name, from, site, year, kind, season, names, episodes: [{id, title, episode}]}]
var shows := []
var status := ""
var failed := false
var revision := 0
var attempted := false
## A film from a locked or hidden place. Nothing about it is sent until the viewer asks, or remembered.
var discreet := false
## A piece of a film: comments only when the viewer picks them.
var excerpt := false
## A web page whose title names no episode may be about anything: only looked up when asked.
var vague := false
## What was searched and led somewhere, the latest first: [{text, at, network}]
var searches := []
var media_key := ""
var offset := 0
var test_status := ""
var test_address := ""
var limit_wait_ms := 21000 # the service lets three new episodes through a minute
var again_ms := 2000
var _http: HTTPRequest
var _probe: HTTPRequest
# Parse the entire response off the render thread. A generation covers both network and CPU work.
var _worker := Thread.new()
var _generation := 0
var _job := {}
var _candidate := {}
var _held := {} # comments already here for an episode the viewer has yet to confirm
var _pending := ""
var _sent := {}
var _tries := 0
var _again_ms := 0
var _query := ""
var _typed := false
var _wanted := {}
var _renewing := ""
# The URL may contain a private path. Keep it out of the main settings, snapshots and diagnostics.
var _preferences := ConfigFile.new()
var _series_key := ""
var _network := false
var _uri := ""

func _ready() -> void:
	set_process(false)
	if _preferences.load(store) == OK:
		address = normalize(str(_preferences.get_value("api", "url", "")))
		automatic = not address.is_empty() and bool(_preferences.get_value("api", "auto", false))
		var kept: Variant = _preferences.get_value("searches", "list", [])
		if kept is Array: searches = kept.filter(func(row): return row is Dictionary and not str(row.get("text", "")).is_empty()).slice(0, SEARCHES)

## The address as it is asked, or nothing. A plain name or IP and a pasted request both do.
static func normalize(value: String) -> String:
	var text := Names.plain(value).replace("。", ".")
	var scheme := ""
	if "://" in text:
		scheme = text.get_slice("://", 0).to_lower()
		text = text.substr(text.find("://") + 3)
		if scheme not in ["http", "https"]: return ""
	text = RegEx.create_from_string("(?i)/api/v2(?:/.*)?$").sub(text, "").rstrip("/")
	if text != text.strip_escapes() or RegEx.create_from_string("[\\s@?#\\\\]|://").search(text): return ""
	var host := text.get_slice("/", 0).to_lower()
	var found := RegEx.create_from_string("^(\\[[0-9a-f:.]+\\]|[^:\\[\\]]+)(?::(\\d{1,5}))?$").search(host)
	if not found: return ""
	var port := found.get_string(2)
	if port != "" and int(port) not in range(1, 65536): return ""
	if scheme == "": scheme = "http" if port != "" or at_home(host) else "https"
	return scheme + "://" + host + text.substr(host.length())

## On this network, or on one's own through a VPN.
static func at_home(host: String) -> bool:
	var name := host.trim_prefix("[").get_slice("]", 0) if host.begins_with("[") else host.get_slice(":", 0)
	if name.is_valid_ip_address():
		if ":" in name: return name == "::1" or name.left(2) in ["fc", "fd"] or name.begins_with("fe80")
		var second := int(name.get_slice(".", 1))
		return name.begins_with("10.") or name.begins_with("192.168.") or name.begins_with("127.") or name.begins_with("169.254.") \
			or (name.begins_with("172.") and second in range(16, 32)) or (name.begins_with("100.") and second in range(64, 128))
	return not "." in name or name.ends_with(".local") or name.ends_with(".lan") or name.ends_with(".home.arpa")

static func host_of(url: String) -> String: return url.get_slice("://", 1).get_slice("/", 0)

## Titles leave this network unencrypted.
static func exposed(url: String) -> bool: return url.begins_with("http://") and not at_home(host_of(url))

## [page]: shown by a web page, which can show another film at the same address. [secret]: in a private window.
func begin(info: Dictionary, uri: String, page := false, secret := false) -> void:
	reset()
	_uri = uri
	film = Names.identity(info)
	media_key = uri.sha256_text()
	_network = not Privacy.is_local(uri)
	discreet = secret or Privacy.discreet(uri)
	vague = page and int(film.episode) <= 0
	# The viewer's own naming rule may leave the time out; the folder still tells.
	excerpt = Names.excerpt(str(info.get("name", ""))) or uri.get_base_dir().ends_with("/Movies/Thru3D")
	if not film.names.is_empty(): _series_key = ("%s/%d" % [Names.key(film.names[0]), maxi(1, film.season)]).sha256_text()
	elif uri.get_slice("://", 0) in ["file", "smb", "cloud", "usb"]: _series_key = ("dir:" + uri.get_base_dir()).sha256_text()
	# A show is known by its name, also where the film's own address is only good for once.
	if discreet or not Privacy.settings_allowed(uri): _series_key = ""
	if _may_remember(uri) and not page: offset = clampi(int(_entry("files", media_key).get("offset", 0)), -600, 600)
	else: media_key = "-" + media_key

func _may_remember(uri: String) -> bool: return Privacy.persist_allowed(uri) and not discreet

func reset() -> void:
	cancel()
	film = Names.identity({})
	media_key = ""
	_series_key = ""
	discreet = false
	excerpt = false
	vague = false
	_uri = ""
	duration = 0
	source = {}
	suggestion = {}
	shows = []
	status = ""
	failed = false
	offset = 0
	attempted = false
	_held = {}

func cancel() -> void:
	_pending = ""
	_again_ms = 0
	_tries = 0
	_renewing = ""
	_generation += 1
	if _http:
		_http.cancel_request()
		_http.queue_free()
		_http = null
	_job = {}

func _exit_tree() -> void:
	cancel()
	end_test()
	if _worker.is_started(): _worker.wait_to_finish()

func _notify(message: String, trouble := false) -> void:
	if OS.is_debug_build() and not message.is_empty():
		print("[DanmakuAPI] status=", message)
	status = message
	failed = trouble
	revision += 1
	updated.emit()

func busy() -> bool: return not _pending.is_empty()

## What the panel's first row says: unset, busy, loaded, suggest, failed, missed or idle.
func phase() -> String:
	if address.is_empty(): return "unset"
	if busy(): return "busy"
	if not source.is_empty(): return "loaded"
	if failed: return "failed"
	if not suggestion.is_empty(): return "suggest"
	return "missed" if attempted else "idle"

func configure(url: String, on: bool) -> bool:
	var clean := normalize(url)
	if clean.is_empty() and not url.strip_edges().is_empty():
		_notify("Invalid address", true)
		return false
	on = on and not clean.is_empty()
	_preferences.set_value("api", "url", clean)
	_preferences.set_value("api", "auto", on)
	if not _save():
		_preferences.set_value("api", "url", address)
		_preferences.set_value("api", "auto", automatic)
		_notify("Save failed", true)
		return false
	automatic = on
	if clean != address:
		cancel()
		address = clean
		source = {}
		suggestion = {}
		shows = []
		_held = {}
		loaded.emit({})
	# Comments on screen stay when only loading them by itself is switched.
	elif not on and _pending in AUTOMATIC: cancel()
	if source.is_empty(): attempted = false
	_notify("")
	return true

func _save() -> bool: return _preferences.save(store) == OK

## A comment file beside the film wins over a guess, never over the viewer's own choice.
func prefer_local() -> void:
	if _pending in AUTOMATIC and source.is_empty():
		cancel()
		_notify("")

## Back to what the service matches by itself.
func restore_selection() -> void:
	cancel()
	var kept := _entry("files", media_key)
	for field in ["show", "from", "site", "query", "episode", "title"]: kept.erase(field)
	_store("files", media_key, kept)
	_store("shows", _series_key, {})
	_save()
	source = {}
	loaded.emit({})
	match_video()

func _entry(section: String, key: String) -> Dictionary:
	if key.is_empty() or key.begins_with("-"): return {}
	var value: Variant = _preferences.get_value(section, key, {})
	return value.duplicate() if value is Dictionary else {}

func _store(section: String, key: String, value: Dictionary) -> void:
	if key.is_empty() or key.begins_with("-"): return
	if value.has("show") or int(value.get("offset", 0)) != 0:
		value.at = int(Time.get_unix_time_from_system())
		value.network = _network
		_preferences.set_value(section, key, value)
		var keys := _preferences.get_section_keys(section)
		if keys.size() > KEEP:
			var oldest := keys[0]
			for other in keys:
				if int(_entry(section, other).get("at", 0)) < int(_entry(section, oldest).get("at", 0)): oldest = other
			_preferences.erase_section_key(section, oldest)
	elif _preferences.has_section_key(section, key): _preferences.erase_section_key(section, key)

## Clears what was remembered about films, with the other per-film settings.
func forget(network_only: bool) -> void:
	for section in ["files", "shows"]:
		if not _preferences.has_section(section): continue
		for key in _preferences.get_section_keys(section):
			if not network_only or _entry(section, key).get("network", true): _preferences.erase_section_key(section, key)
	_save()

## A search is kept like the history of what was played, and cleared with it.
func _note_search(text: String) -> void:
	text = text.strip_edges().left(160)
	if text.is_empty() or discreet or not Privacy.record_allowed(_uri): return
	searches = searches.filter(func(row): return row.text != text)
	searches.push_front({"text": text, "at": int(Time.get_unix_time_from_system()), "network": _network})
	searches = searches.slice(0, SEARCHES)
	_keep_searches()

func drop_search(index: int) -> void:
	if index < 0 or index >= searches.size(): return
	searches.remove_at(index)
	_keep_searches()

func forget_searches(network_only: bool) -> void:
	searches = searches.filter(func(row): return network_only and not row.get("network", true))
	_keep_searches()

func _keep_searches() -> void:
	_preferences.set_value("searches", "list", searches if not searches.is_empty() else null)
	_save()

## The viewer's choice for this film, or for its series with the episode moved on.
func _saved() -> Dictionary:
	var own := _entry("files", media_key)
	if own.has("show"): return own
	var series := _entry("shows", _series_key)
	if not series.has("show") or int(film.episode) <= 0: return {}
	series.episode = int(film.episode) + int(series.get("shift", 0))
	return series if series.episode > 0 else {}

func has_selection() -> bool: return not address.is_empty() and not _saved().is_empty()

func _remember(row: Dictionary) -> void:
	var listed := shows.any(func(show): return show.show == row.show and show.from == row.from)
	var choice := {"show": row.show, "from": row.from, "site": row.get("site", ""), "query": _query if listed and not _query.is_empty() else str(row.name)}
	var own := choice.merged({"episode": row.episode, "title": row.title})
	if offset != 0: own.offset = offset
	_store("files", media_key, own)
	if int(film.episode) > 0 and int(row.episode) > 0:
		_store("shows", _series_key, choice.merged({"shift": int(row.episode) - int(film.episode)}))
	if listed: _note_search(_query) # which saves as well
	if not (media_key.begins_with("-") and _series_key.is_empty()): _save()

func match_video() -> void:
	cancel()
	attempted = true
	shows = []
	suggestion = {}
	_wanted = _saved()
	if not _wanted.is_empty(): _look("saved", str(_wanted.query))
	else: _match()

func _match() -> void:
	if film.names.is_empty(): _notify(MISSED)
	else: _send("match", "/match", {"fileName": Names.query(film)})

## What a search for this film starts with.
func title() -> String:
	if not shows.is_empty() and not _query.is_empty(): return _query
	var saved := _saved()
	if not saved.is_empty(): return str(saved.query)
	if not film.names.is_empty(): return str(film.names[0])
	# Nobody said what this is: most likely more of what was looked for last.
	return str(searches[0].text) if not searches.is_empty() and not discreet else ""

## [typed]: by the viewer, not the film's own title.
func search(text: String, typed := false) -> void:
	cancel()
	_typed = typed
	attempted = true
	shows = []
	_look("search", text.strip_edges())

func _look(action: String, text: String) -> void:
	_query = text
	_send(action, "/search/episodes?anime=" + text.uri_encode())

## An episode of [member shows], or the suggestion.
func choose(row: Dictionary) -> void:
	cancel()
	attempted = true
	_fetch(row, "manual")

func _fetch(row: Dictionary, action: String) -> void:
	_candidate = row
	if not _held.is_empty() and _held.id == row.id:
		_accept(action, _held.data)
		return
	_send(action, "/comment/%d?format=json&duration=true" % int(row.id))

func set_offset(value: int) -> void:
	offset = clampi(value, -600, 600)
	if not media_key.is_empty() and not media_key.begins_with("-"):
		_store("files", media_key, _entry("files", media_key).merged({"offset": offset}, true))
		_save()
	_notify("")

func _send(action: String, path: String, data := {}, again := false) -> void:
	var tries := _tries
	var renewing := _renewing
	cancel()
	_renewing = renewing
	if again: _tries = tries
	if address.is_empty():
		_notify("Invalid address", true)
		return
	_pending = action
	_sent = {"action": action, "path": path, "data": data}
	if OS.is_debug_build():
		print("[DanmakuAPI] request=", action, " duration_ms=", duration)
	_http = _request(self, address, path, data, _reply.bind(_generation, action))
	if not _http: _trouble("Connection failed")
	else: _notify(SEARCHING if action == "search" else LOADING)

static func _request(host: Node, base: String, path: String, data: Dictionary, done: Callable) -> HTTPRequest:
	var http := HTTPRequest.new()
	host.add_child(http)
	# Never on HTTPRequest's own thread: giving up on a request, or its time running out, then holds the
	# whole player until the server answers, and waiting for the answer keeps one core fully busy.
	http.use_threads = false
	http.max_redirects = 0
	http.timeout = TIMEOUT
	http.body_size_limit = 16 * 1024 * 1024
	http.request_completed.connect(done)
	var post := not data.is_empty()
	if http.request(base + "/api/v2" + path, ["Content-Type: application/json"], HTTPClient.METHOD_POST if post else HTTPClient.METHOD_GET, JSON.stringify(data) if post else "") == OK: return http
	http.queue_free()
	return null

func _reply(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, ticket: int, action: String) -> void:
	if ticket != _generation: return
	if _http: _http.queue_free()
	_http = null
	if OS.is_debug_build():
		print("[DanmakuAPI] response=", action, " result=", result, " http=", code, " bytes=", body.size())
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_job = {"ticket": ticket, "action": action, "body": body}
		set_process(true)
	elif result == HTTPRequest.RESULT_SUCCESS and code == 404 and _sent.path.begins_with("/comment/"): _renew(action)
	elif result == HTTPRequest.RESULT_SUCCESS and code == 429: _later(LIMIT_TRIES, limit_wait_ms, "Too many requests. Trying again shortly", "Too many requests")
	else:
		var message := trouble(result, code)
		if result != HTTPRequest.RESULT_SUCCESS or code >= 500: _later(1, again_ms, LOADING, message)
		else: _trouble(message)

static func trouble(result: int, code: int) -> String:
	if result == HTTPRequest.RESULT_TIMEOUT: return "Timed out"
	if result == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED: return "This address does not work. Check it for missing or wrong characters"
	if result != HTTPRequest.RESULT_SUCCESS: return "Connection failed"
	if code in [401, 403]: return "The server refused the address. Check that it is complete"
	if code == 429: return "Too many requests"
	if code >= 500: return "Service error"
	return "This address does not work. Check it for missing or wrong characters"

func _trouble(message: String) -> void:
	_pending = ""
	_notify(message, true)

func _later(most: int, wait: int, message: String, otherwise: String) -> void:
	if _tries >= most:
		_trouble(otherwise)
		return
	_tries += 1
	_again_ms = Time.get_ticks_msec() + wait
	set_process(true)
	_notify(message)

## The service has restarted since it gave this number out: ask for the show again, once.
func _renew(action: String) -> void:
	if _renewing != "" or not _candidate.has("show"):
		_missing(EMPTY)
		return
	_renewing = action
	_wanted = _candidate.duplicate()
	var listed := shows.any(func(show): return show.show == _candidate.show)
	_look("saved", _query if listed and not _query.is_empty() else str(_candidate.name))

func _missing(message: String) -> void:
	_pending = ""
	_renewing = ""
	suggestion = {}
	_notify(message)

func _process(_delta: float) -> void:
	if _again_ms > 0 and Time.get_ticks_msec() >= _again_ms:
		_send(_sent.action, _sent.path, _sent.data, true)
	if _worker.is_started():
		if _worker.is_alive(): return
		var reply: Dictionary = _worker.wait_to_finish()
		if reply.ticket == _generation: _accept(reply.action, reply.data)
	if not _job.is_empty():
		var next := _job
		_job = {}
		if _worker.start(_parse.bind(next)) != OK: _trouble("Danmaku unavailable")
	elif _again_ms == 0 and not _worker.is_started(): set_process(false)

static func _parse(job: Dictionary) -> Dictionary:
	var parser := JSON.new()
	var data: Variant = parser.data if parser.parse(job.body.get_string_from_utf8()) == OK else {}
	if not data is Dictionary or data.get("success", true) != true: data = {}
	if job.action in ["search", "look", "saved"]: data = pack_shows(data)
	elif job.action != "match": data = pack_comments(data)
	return {"ticket": job.ticket, "action": job.action, "data": data}

static func pack_shows(data: Dictionary) -> Dictionary:
	if not data.get("animes") is Array: return {}
	var result := []
	var total := 0
	for item in data.animes:
		if not item is Dictionary or not item.get("episodes") is Array: continue
		var title := str(item.get("animeTitle", "")).left(160)
		var show := Names.show(title)
		show.merge({"show": title, "name": show.title, "episodes": []})
		if show.kind == "": show.kind = str(item.get("typeDescription", "")).left(20)
		for ep in item.episodes:
			if not ep is Dictionary or int(str(ep.get("episodeId", 0))) <= 0: continue
			var words := str(ep.get("episodeTitle", "")).left(160)
			show.episodes.append({"id": int(str(ep.episodeId)), "title": words, "episode": Names.episode_number(words)})
			total += 1
			if total >= 5000: break
		if not show.episodes.is_empty():
			# One show may be listed once for every site it is on, under one title.
			show.site = Names.site(show.episodes[0].title)
			result.append(show)
		if total >= 5000: break
	return {"shows": result}

static func pack_comments(data: Dictionary) -> Dictionary:
	if not data.get("comments") is Array: return {}
	var parts := {}
	for row in data.comments.slice(0, 100000):
		if not row is Dictionary or not row.get("m") is String or not row.get("p") is String: continue
		var fields: PackedStringArray = row.p.split(",", true, 3)
		if fields.size() < 3 or not fields[0].is_valid_float(): continue
		var seconds := float(fields[0])
		if not is_finite(seconds) or seconds < 0 or seconds > 86400: continue
		var body: String = row.m.strip_edges().left(256)
		if body.is_empty(): continue
		var at := roundi(seconds * 1000)
		var part := floori(float(at) / PART_MS) + 1
		if not parts.has(part): parts[part] = []
		parts[part].append([at, body, clampi(int(fields[2]), 0, 0xffffff)])
	if not parts.is_empty():
		for index in range(1, int(parts.keys().max()) + 1):
			if not parts.has(index): parts[index] = []
	for items in parts.values(): items.sort_custom(func(a, b): return a[0] < b[0])
	return {"parts": parts, "seconds": int(str(data.get("videoDuration", 0)))}

static func row(show: Dictionary, episode: Dictionary) -> Dictionary:
	return {"id": episode.id, "show": show.show, "name": show.name, "from": show.from, "site": Names.site(episode.title), "year": show.year,
		"episode": episode.episode, "title": episode.title}

## The remembered episode of the remembered show in the last search.
func _pick(wanted: Dictionary) -> Dictionary:
	var listed: Array = shows.filter(func(show): return show.show == wanted.show and show.from == wanted.from)
	for show in listed.filter(func(show): return show.site == wanted.get("site", "")) + listed.filter(func(show): return show.site != wanted.get("site", "")):
		var same: Array = show.episodes.filter(func(ep): return ep.title == wanted.get("title", ""))
		if same.is_empty() and int(wanted.episode) > 0:
			same = show.episodes.filter(func(ep): return ep.episode == int(wanted.episode) and not Names.extra(ep.title))
		if not same.is_empty(): return row(show, same[0])
	return {}

## The first show that is surely this film, in the service's own order.
func _best() -> Dictionary:
	for show in shows:
		# Some shows name the season only in their episodes.
		if not Names.same_show(film, show) and (show.season >= 0 or not Names.same_show(film.merged({"season": 1}, true), show)): continue
		var same: Array = show.episodes.filter(func(ep): return (int(film.episode) == 0 or ep.episode == int(film.episode)) and Names.fits(film, show, ep.title))
		if same.size() == 1: return row(show, same[0])
	return {}

func _accept(action: String, data: Dictionary) -> void:
	if data.is_empty():
		_trouble("Incompatible API response")
		return
	match action:
		"search", "look", "saved":
			# This film's season first, each part in the service's own order.
			var near: Array = data.shows.filter(func(show): return Names.same_show(film, show))
			shows = near + data.shows.filter(func(show): return show not in near)
			_pending = ""
			if action == "search":
				if _typed and not shows.is_empty(): _note_search(_query)
				_notify(MISSED if shows.is_empty() else "")
			elif action == "saved":
				var again := _pick(_wanted)
				var loading := _renewing if _renewing != "" else "auto"
				if not again.is_empty():
					# Where the viewer picked the show, how long it says it is does not matter.
					again.picked = _renewing == "" or _candidate.get("picked", false)
					_fetch(again, loading)
				elif _renewing != "": _missing(EMPTY)
				else: _match()
			else:
				var best := _best()
				if not best.is_empty(): _fetch(best, "auto")
				else: _notify(MISSED if suggestion.is_empty() else "")
		"match": _matched(data)
		_: _loaded(action, data)

func _matched(data: Dictionary) -> void:
	_pending = ""
	var item: Variant = data.matches[0] if data.get("matches") is Array and not data.matches.is_empty() else {}
	if item is Dictionary and int(str(item.get("episodeId", 0))) > 0:
		var title := str(item.get("animeTitle", "")).left(160)
		var words := str(item.get("episodeTitle", "")).left(160)
		var show := Names.show(title)
		show.merge({"show": title, "name": show.title})
		if show.kind == "": show.kind = str(item.get("typeDescription", "")).left(20)
		var offered := row(show, {"id": int(str(item.episodeId)), "title": words, "episode": Names.episode_number(words)})
		if data.get("isMatched", false) == true and data.matches.size() == 1 and Names.fits(film, show, words):
			_fetch(offered, "auto")
			return
		if int(film.episode) == 0 or offered.episode == int(film.episode): suggestion = offered
	_look("look", film.names[0])

func _loaded(action: String, data: Dictionary) -> void:
	if data.parts.is_empty():
		# A site that did not answer the service looks the same as an episode without comments, and often does the next time.
		_later(EMPTY_TRIES, limit_wait_ms, LOADING, EMPTY)
		return
	_pending = ""
	_renewing = ""
	if action == "auto" and not _candidate.get("picked", false) and duration > 0 and data.seconds > 0 and absf(duration - data.seconds * 1000.0) > maxf(90000, duration * 0.05):
		_held = {"id": _candidate.id, "data": data}
		suggestion = _candidate
		_notify("Different length")
		return
	_held = {}
	suggestion = {}
	if action == "manual": _remember(_candidate)
	source = _candidate
	if OS.is_debug_build():
		var count := 0
		for part in data.parts.values(): count += part.size()
		print("[DanmakuAPI] loaded=", count, " parts=", data.parts.size(), " seconds=", data.seconds)
	loaded.emit(data.parts)
	_notify("")

## Tries [url] without touching the film's own requests or the saved address.
func test(url: String) -> void:
	end_test()
	test_address = normalize(url)
	if test_address.is_empty():
		_test_done("Invalid address")
		return
	test_status = "Testing…"
	# A search for nothing is turned down at once, by the service itself. A real one keeps every site it asks busy.
	_probe = _request(self, test_address, "/search/episodes?anime=", {}, _test_reply)
	if not _probe: _test_done("Connection failed")

func testing() -> bool: return _probe != null

func end_test() -> void:
	if _probe:
		_probe.cancel_request()
		_probe.queue_free()
	_probe = null
	test_status = ""

func _test_reply(result: int, code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	_probe.queue_free()
	_probe = null
	if OS.is_debug_build(): print("[DanmakuAPI] response=test result=", result, " http=", code, " bytes=", body.size())
	if result == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED and test_address.begins_with("http://"):
		# The same server wants https: use that from the start.
		for header in headers:
			if not header.to_lower().begins_with("location:"): continue
			var secure := normalize(header.substr(9))
			if secure.begins_with("https://") and host_of(secure).get_slice(":", 0) == host_of(test_address).get_slice(":", 0):
				test(secure)
				return
	var head := body.slice(0, 512).get_string_from_ascii()
	if result == HTTPRequest.RESULT_SUCCESS and code in [200, 400]:
		_test_done("" if "\"animes\"" in head or "\"errorCode\"" in head else "This address does not work. Check it for missing or wrong characters")
	else: _test_done(trouble(result, code))

func _test_done(message: String) -> void:
	test_status = message
	tested.emit(message.is_empty())

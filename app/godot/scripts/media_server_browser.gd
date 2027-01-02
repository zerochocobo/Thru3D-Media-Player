extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
## One ray-driven browser; native clients supply capabilities and normalized nodes.
const I18n := preload("res://scripts/i18n.gd")
const EpisodeLabel := preload("res://scripts/episode_label.gd")
const LineWrap := preload("res://scripts/line_wrap.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const Reports := preload("res://scripts/media_server_playback.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const ArtworkTrack := preload("res://scripts/media_artwork_track.gd")
const ACTION := 1000
const KEY := 1400
const DEFAULT_SORTS := ["created_at", "title", "date", "duration", "rating100"]
const SORTS := DEFAULT_SORTS + ["random", "volume", "progress"]
const SORT_NAMES := ["Date added", "Title", "Release date", "Duration", "Rating", "Random", "Volume number", "Last read"]
const SORT_ACTIONS := [ACTION + 170, ACTION + 171, ACTION + 172, ACTION + 173, ACTION + 174, ACTION + 178, ACTION + 179, ACTION + 193]
const DETAIL_MORE := ACTION + 188
const DELETE_FILE := ACTION + 189
const CONFIRM_DELETE := ACTION + 190
const CANCEL_DELETE := ACTION + 191
const DELETE_NAMES := 4 # lines of the confirmation that name what goes; the rest is a count
const AUTO_COVERS := ACTION + 192
const SKIP_BOOK_DETAILS := ACTION + 194
const FILTER_NAMES := {"genres": "Genres", "tags": "Tags", "performers": "Performers", "studios": "Studios"}
const Gallery := preload("res://scripts/media_server_gallery.gd")
var gallery: RefCounted = Gallery.new(self)
var episodes := preload("res://scripts/media_server_episodes.gd").new(self)
var people := preload("res://scripts/media_server_people.gd").new(self)
var shelf := preload("res://scripts/komga_shelf.gd").new(self)
var backdrop := preload("res://scripts/media_server_backdrop.gd").new(self)
var artwork := preload("res://scripts/media_server_animation.gd").new(self)
var local := preload("res://scripts/local_media_library.gd").new(self)
var actor_name := ""
var menu: Node
var view := "servers"
var server := {}
var capabilities := {"navigation": [], "facets": [], "filters": ["watched"], "sorts": ["created_at", "title"], "favorite_scope": "local", "search": true}
var home_data := {}
var query := {"page": 1, "q": "", "all_tags": true}
var servers: Array = []
var entries: Array = []
var candidates: Array = []
var detail := {}
var kind := "tags"
var exclude := false
var candidate_page := 1
var candidate_q := ""
var candidate_total := 0
var total := 0
var loaded_page := 0
var _skipped_items := 0
var generation := 0
var pending := {}
var _browse_sent := {} # request id -> ticks, for the media_server_browse record
var labels := {}
var covers := {}
var textures := {}
var failed_covers := {}
var selection := {}
var keyboard := ""
var text := ""
var saved: Array = []
var favorites := {}
var setup := false
var busy := false
var chips: Array = []
var removing := {}
var history: Array = []
var folder_path: Array = []
var library_id := ""
var end_reached := false
var total_open := false # more may follow, but the server did not say how many
var candidate_end := false
var display_preferences := {}
var folder_artwork := {}
var folder_counts := preload("res://scripts/media_server_folder_counts.gd").new()
var _cover_refusals := {}
var sort_query := {}
var detail_actions := ""
var sources_open := false
var settings_open := false
var display_preferences_path := "user://settings/server_views.cfg"
var _location_pending := {}
## Cover loading (2026-12-02): a cover that arrives fills its picture in place instead of
## rebuilding the page, JPEG decoding runs on worker threads, and lines next to the drawn ones are
## fetched ahead. Each full page rebuild cost a visible hitch per cover while scrolling.
const COVER_REQUESTS := 4
const HOME_PRELOAD_LIMIT := 2 # Leave room for newly visible covers during a fling.
const TEXTURE_LIMIT := 96
const TEXTURE_PIXELS := 40 * 512 * 512
const DECODES_PER_FRAME := 3
var _waiting := {} # image key -> pictures to fill when it is ready
var _redraw_keys := {} # image keys shown by drawing sites that cannot fill in place
var _cover_queue := {} # image key -> request, in priority order, waiting for a free request
var _prefetch := {} # image key -> request for lines just outside the drawn window
var _home_preloads := {} # lower priority than live cards and the next banner slide
## Pictures the local library is still making: image key -> {"req", "at"}; asked for again later.
var _cover_retry := {}
const COVER_RETRY_MS := 3000
var _decoding := {} # image key -> WorkerThreadPool task
var _decoded := {}
var _decode_lock := Mutex.new()
var _refresh_due := false
# Same-run navigation only; never written to history or account preferences.
var _section_return := {}
## Compact playback may need the part list or the identity of a local-only
## history entry before it can distinguish a film from an episode.
var _play_after_detail := {}
const PART_MARKER := "(?i)(?:^|[ ._-])(?:cd|part|pt|disc|disk)[ ._-]?[0-9]{1,9}(?=[ ._-]|$)"

## One short measurement window per Emby opening. No ids, URLs, titles or payloads.
## Frame gaps include time outside GDScript (rendering, Android and the XR runtime).
const HOME_PARSE_THRESHOLD := 64 * 1024
var _home_parsing := {}
var _home_stats := {}
var _home_sent := {}
var _home_last_frame := 0
var _home_finish_at := 0
var _home_phase := ""

func _begin_home_stats(start: int) -> void:
	_home_stats = {"provider": "emby", "longest_frame_ms": 0, "draws": 0, "cover_failures": 0, "cache_hits": 0}
	_home_last_frame = start
	_home_finish_at = start + 60000000
	_home_phase = "open"

func _finish_home_stats(reason: String) -> void:
	if _home_stats.is_empty(): return
	_home_stats.end = reason
	Log.record("media_server_home", _home_stats)
	_home_stats = {}
	_home_sent.clear()

func _sample_home_frame() -> void:
	var now := Time.get_ticks_usec()
	var elapsed := (now - _home_last_frame) / 1000.0
	if elapsed > _home_stats.longest_frame_ms:
		_home_stats.longest_frame_ms = elapsed
		_home_stats.longest_phase = _home_phase
	_home_last_frame = now
	if now >= _home_finish_at or not menu.visible:
		_finish_home_stats("settled" if _home_sent.is_empty() else "waiting")
	else:
		_home_phase = "covers" if _home_sent.is_empty() else "waiting"

## Large summaries include artwork and overviews. Keep the request pending while parsing
## so navigation and cancellation still invalidate it through the usual generation check.
func _poll_home_parsing() -> void:
	for id in _home_parsing.keys():
		var job: Dictionary = _home_parsing[id]
		if not WorkerThreadPool.is_task_completed(job.task): continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		_home_parsing.erase(id)
		if job.generation != generation or not pending.has(id): continue
		_apply_reply(id, job.result[0], job.arrived)

func _notification(what: int) -> void:
	# Only destruction joins unfinished JSON jobs. Navigation never waits for a worker.
	if what == NOTIFICATION_PREDELETE:
		for job in _home_parsing.values(): WorkerThreadPool.wait_for_task_completion(job.task)

func leave_section() -> void:
	if menu.section != menu.Section.MEDIA_SERVER or not _section_return.is_empty(): return
	if local.active(): local.forget(); return
	if view in ["servers", "remove_servers", "confirm_remove"]:
		cancel(); return
	var reads: Array = []
	for body in pending.values():
		# Mutations must not be repeated when the user comes back from settings.
		if body.action in ["home", "browse", "candidates", "detail"]:
			var read: Dictionary = body.duplicate(true)
			read.erase("generation"); read.erase("server_id")
			reads.append(read)
	_section_return = {"context": context_state(), "status": "" if busy and reads.is_empty() else menu.status, "reads": reads, "location": _location_pending.duplicate(true)}
	cancel(); keyboard = ""

func forget_section() -> void:
	_section_return.clear()

func open_section() -> void:
	if _section_return.is_empty():
		load_servers(); return
	var previous: Dictionary = _section_return
	_section_return = {}
	cancel(); restore_context(previous.context)
	if not menu.restore_directory_position:
		menu.scroll = 0.0; menu._position_to_restore = {}
	menu.status = previous.status
	_location_pending = previous.location
	for read in previous.reads:
		var action_name := str(read.action)
		read.erase("action")
		request(action_name, read)

func open_location(location: Dictionary) -> void:
	forget_section()
	cancel(); server = {"id": str(location.server_id)}
	if str(location.server_id) == local.SERVER: server = local.server_entry(); capabilities = server.capabilities
	var accounts: Array = servers
	if Methods.supports(menu.platform, "account_list"):
		var saved: Variant = JSON.parse_string(menu.platform.account_list("server"))
		if saved is Array: accounts = saved
	for account in accounts:
		if account is Dictionary and str(account.get("id", "")) == str(location.server_id):
			server = account.duplicate(true); break
	_location_pending = location.duplicate(true)
	view = "home"; entries.clear(); detail.clear(); home_data.clear(); folder_path.clear()
	request("home", {"library_id": str(location.get("library_id", ""))})

func _init(owner: Node) -> void:
	menu = owner
	menu.tree_exiting.connect(_forget_cover_slots)
	load_display_preferences()
	var config := ConfigFile.new()
	if config.load("user://settings/server_filters.cfg") == OK:
		var value: Variant = config.get_value("filters", "items", [])
		if value is Array: saved = value.slice(0, 100)
	if config.load("user://settings/server_favorites.cfg") == OK:
		for id in config.get_section_keys("favorites") if config.has_section("favorites") else []:
			var value: Variant = config.get_value("favorites", id, [])
			if value is Array: favorites[id] = value.filter(func(item): return item is Dictionary and str(item.get("uri", "")).begins_with("medialib://" + str(id) + "/scene/")).slice(0, 1000)

func cancel() -> void:
	episodes.cancel()
	_finish_home_stats("left")
	artwork.clear()
	# The fill callbacks reference this browser. A cancelled request will never
	# deliver its image, even when this was the last page before the menu closed.
	_forget_cover_slots()
	_prefetch.clear()
	_home_preloads.clear()
	_cover_retry.clear()
	_refresh_due = false
	settings_open = false
	detail_actions = ""
	menu.system_text_input.cancel("media_server_search")
	_location_pending.clear()
	_browse_sent.clear()
	sort_query.clear()
	gallery.capture.clear()
	_play_after_detail = {}
	generation += 1
	for id in pending.keys():
		# A sent DELETE may finish after navigation. Keep its result for local cleanup.
		if pending[id].action == "delete_file": continue
		if menu.platform: menu.platform.media_server_cancel(int(id))
		pending.erase(id)
	busy = false

func clear_poster_memory() -> void:
	artwork.clear_cache()
	for id in pending.keys():
		if pending[id].action != "cover": continue
		if menu.platform: menu.platform.media_server_cancel(id)
		pending.erase(id)
	covers.clear()
	textures.clear()
	failed_covers.clear()
	_forget_cover_slots(); _prefetch.clear(); _home_preloads.clear()

func load_servers() -> void:
	shelf.inspecting = false
	forget_section()
	cancel(); view = "servers"; server = {}; history.clear(); keyboard = ""; sources_open = false
	menu._reset_navigation()
	request("servers")

func request(action_name: String, extra: Dictionary = {}) -> void:
	if not menu.platform:
		menu.status = "Headset only"; return
	var body := {"action": action_name, "server_id": str(server.get("id", "")), "generation": generation}
	if action_name == "home" and local.active(): body.merge(local.home_extra(), true)
	body.merge(extra, true)
	if action_name == "browse" and body.get("mode") == "folders" and not folder_path.is_empty() and (server.get("provider") == "fnos" or server.get("provider") == "emby" and _whole_folder(body)):
		var parent: Dictionary = folder_path.back()
		if parent.get("id") == body.get("parent_id") and parent.get("type") in ["Series", "Season"]:
			body.parent_type = parent.type
			body.series_id = parent.get("series_id", "")
			if server.provider == "emby":
				# The chosen order stays. The type lets the client ask another way when the folder comes back empty.
				if not _emby_show_folder(body): body.manual_sort = true
				if parent.has("season_number"): body.season_number = parent.season_number
				if int(parent.get("child_count", -1)) > 0: body.parent_count = parent.child_count
				if body.series_id == "" and parent.type == "Season" and folder_path.size() >= 2 and folder_path[-2].get("type") == "Series":
					body.series_id = folder_path[-2].id
	if not _home_stats.is_empty() and action_name in ["home", "home_latest", "home_resume"]:
		_home_sent[action_name] = Time.get_ticks_usec()
	var id: int = menu.platform.media_server_request(JSON.stringify(body))
	if id > 0:
		pending[id] = body
		if action_name == "browse": _browse_sent[id] = Time.get_ticks_msec()
		if action_name not in ["cover", "folder_artwork", "home_latest", "home_resume", "episode_group", "book_refresh", "person"]: busy = true; menu.status = "Loading…"
	elif action_name == "home_resume": return # An optional row must not replace the library status.
	elif action_name == "folder_artwork": _cache_folder_artwork(str(extra.get("scene_id", "")), {})
	else: menu.status = "Server unavailable"

## Servers that pass on when something was last watched: the newer progress wins, and the home page lists
## what was watched on other devices.
func keeps_progress() -> bool:
	return server.get("provider") in ["emby", "jellyfin", "stash"]

## Servers whose episode numbers EmbyClient passes on: a season plays on by number.
func numbers_episodes() -> bool:
	return server.get("provider") in ["emby", "jellyfin"]

## The groups of a Stash server, and one of them opened: its films keep the order the group gives them.
func groups_listed() -> bool:
	return server.get("provider") == "stash" and library_id == "groups" and query.get("mode", "") == "library" and str(query.get("parent_id", "")).is_empty()
func group_opened() -> bool:
	return server.get("provider") == "stash" and not str(query.get("parent_id", "")).is_empty()

func emby_home() -> bool:
	return server.get("provider") == "emby" and gallery.home()

func open_home(entering_server := false) -> void:
	var start := Time.get_ticks_usec()
	cancel(); view = "home"; entries = []; home_data = {}; folder_path = []; history.clear()
	if server.get("provider") == "emby": _begin_home_stats(start)
	query = {"page": 1, "q": "", "all_tags": true}; labels.clear(); actor_name = ""; library_id = ""; gallery.library_start = 0; gallery.recent_start = 0; gallery.home_strip = "libraries"; gallery.home_page.reset()
	if entering_server and shelf.active(): query.restore_shelf = true
	menu._reset_navigation(); request("home", {"library_id": library_id}); menu.refresh()
	if not _home_stats.is_empty(): _home_stats.open_ms = (Time.get_ticks_usec() - start) / 1000.0

func browse(reset: bool = true, previous_order: Array = []) -> void:
	cancel()
	if shelf.active() and shelf.stars.listed():
		shelf.stars.fill(); menu.refresh(); return
	# Stash's groups are no library of films: a tag, a search or "All" leaves them.
	if server.get("provider") == "stash" and not query.has("mode"): library_id = ""
	if not query.has("mode") and not library_id.is_empty() and not query.get("all_libraries", false) and capabilities.get("home_layout", "") == "libraries":
		query.mode = "library"
		for library in home_data.get("libraries", []):
			if str(library.id) == library_id: query.collection_type = str(library.get("collection_type", ""))
	if not query.has("sort"): query.sort = str(_display_settings().get("sort", "title" if _fnos_folder() else "created_at"))
	if str(query.sort) not in available_sorts(): query.sort = "created_at" if "created_at" in available_sorts() else available_sorts().front() if not available_sorts().is_empty() else "created_at"
	if not query.has("direction"): query.direction = str(_display_settings().get("direction", "ASC" if query.sort == "title" else "DESC"))
	if query.direction not in ["ASC", "DESC"]: query.direction = "DESC"
	if reset: query.page = 1
	if query.sort == "random":
		if reset or not query.has("random_seed"): query.random_seed = randi_range(1, 2147483647)
	else: query.erase("random_seed")
	query.library_id = "" if query.get("all_libraries", false) else library_id
	if local.active():
		# Keep the same choice for subsequent pages and for the captured playback queue.
		query.erase("local_default_order")
		if not _display_settings().has("sort") and query.sort == "created_at" and query.direction == "DESC" \
				and str(query.get("q", "")).is_empty() and (query.library_id == "lib-folders" or not str(query.get("parent_id", "")).is_empty()):
			query.local_default_order = true
	view = "scenes"; entries = []; loaded_page = 0; _skipped_items = 0; end_reached = false; total_open = false
	if query.get("favorites", false) and capabilities.get("favorite_scope", "local") != "server" and not people.listed():
		entries = _local_favorites_query(); total = entries.size(); end_reached = true
		menu.status = ""; menu._reset_navigation(); menu.refresh(); return
	if server.get("provider") != "emby": textures.clear()
	failed_covers.clear()
	var request_query := query
	if server.get("provider") == "emby" and query.page == 1 and not _emby_show_folder(query):
		# This hint is not part of the saved query, navigation or playback queue.
		# An earlier fallback only asks for another check. Never force local order.
		if _display_settings().get("verify_sort", false) and _display_settings().get("sort") == query.sort:
			request_query = query.merged({"verify_sort": true})
		elif previous_order.size() >= 2:
			request_query = query.merged({"previous_order": previous_order})
	menu._reset_navigation(); request("browse", request_query); people.ask(); menu.refresh()

func _append_unique(target: Array, incoming: Array) -> int:
	var seen := {}
	for item in target: seen[str(item.get("id", ""))] = true
	var added := 0
	for item in incoming:
		if item is Dictionary and not seen.has(str(item.get("id", ""))):
			seen[str(item.get("id", ""))] = true; target.append(item); added += 1
	return added

static func _filtered(expected: Dictionary) -> bool:
	for field in ["genres", "tags", "exclude_tags", "performers", "studios"]:
		if expected.get(field) is Array and not expected[field].is_empty(): return true
	return expected.get("favorites", false) or expected.has("watched") or int(expected.get("min_rating", 0)) > 0 or not str(expected.get("unclassified", "")).is_empty()

## Whether a page lists the open folder as it is: no search and no filter.
func _whole_folder(expected: Dictionary) -> bool:
	return expected.get("mode", "") == "folders" and not folder_path.is_empty() and str(expected.get("parent_id", "")) == str(folder_path.back().get("id", "")) \
		and str(expected.get("q", "")).is_empty() and not _filtered(expected)

func _emby_show_folder(body: Dictionary) -> bool:
	return server.get("provider") == "emby" and _whole_folder(body) and folder_path.back().get("type") in ["Series", "Season"] \
		and not _display_settings().has("sort") and body.get("sort", "created_at") == "created_at" and body.get("direction", "DESC") == "DESC"

## Why a listed picture could not be shown; the 1st, 10th, 100th... of each kind, so a wall of them leaves room for the rest.
func _record_refused_cover(expected: Dictionary, data: Dictionary) -> void:
	var kind := str(expected.get("image_type", "Primary")).left(16)
	var refusal := str(data.get("cover_refusal", "")).left(60)
	var key := "|".join([str(server.get("id", "")), kind, refusal, str(data.get("error", "")).left(40)])
	_cover_refusals[key] = int(_cover_refusals.get(key, 0)) + 1
	var count: int = _cover_refusals[key]
	if count not in [1, 10, 100, 1000, 10000]: return
	Log.record("media_server_cover_failed", {"provider": str(server.get("provider", "")), "image_type": kind, "width": int(expected.get("max_width", 0)),
		"error": str(data.get("error", "")).left(60), "refusal": refusal, "count": count})

## One record per folder or library page: what was asked and what came back, never titles, paths or the search text.
func _record_browse(expected: Dictionary, data: Dictionary, sent: int) -> void:
	var kinds := {}
	var incoming: Variant = data.get("entries", [])
	if not incoming is Array: incoming = []
	for node in incoming:
		var kind := str(node.get("kind", "other")) if node is Dictionary else "other"
		if kind not in ["container", "video", "image"]: kind = "other"
		kinds[kind] = int(kinds.get(kind, 0)) + 1
	var fields := {"provider": str(server.get("provider", "")), "mode": str(expected.get("mode", "")),
		"collection_type": str(expected.get("collection_type", "")).left(24), "page": int(expected.get("page", 1)),
		"in_folder": not str(expected.get("parent_id", "")).is_empty(), "folder_depth": folder_path.size(),
		"all_libraries": bool(expected.get("all_libraries", false)), "searched": not str(expected.get("q", "")).is_empty(),
		"filtered": _filtered(expected), "sort": str(expected.get("sort", "")).left(16), "direction": str(expected.get("direction", "")).left(4), "state": str(data.get("state", "")), "returned": incoming.size(), "kinds": kinds,
		"total": int(data.get("total", -1))}
	if sent >= 0: fields.elapsed_ms = Time.get_ticks_msec() - sent
	if int(data.get("skipped", 0)) > 0: fields.skipped = int(data.skipped)
	# What the list of folders said this one holds, beside what it returned.
	if _whole_folder(expected) and int(folder_path.back().get("child_count", -1)) >= 0: fields.announced = int(folder_path.back().child_count)
	if data.get("total_open", false): fields.total_open = true # the server gave no usable total
	if data.get("lean", false): fields.lean = true # the folder timed out and was listed again by name only
	if data.get("show_order") in ["episodes", "seasons", "folder"]: fields.show_order = data.show_order
	if data.get("show_asked") is String: fields.show_asked = data.show_asked.left(80) # an empty series or season: each way tried and its rows
	if data.get("sort_check") in ["server", "local", "incomplete", "no_values", "limit", "failed"]: fields.sort_check = data.sort_check
	# why rows were skipped, as counts; never an id.
	if data.get("id_check") is Dictionary:
		var check := {}
		for key in ["rows", "missing", "long", "chars", "longest"]:
			var value = data.id_check.get(key)
			if (value is int or value is float) and value >= 0 and value < 1000000: check[key] = int(value)
		fields.id_check = check
	if data.get("state") != "ready":
		fields.error = str(data.get("error", "")).left(60)
		if int(data.get("http_status", 0)) > 0: fields.http_status = int(data.http_status)
	Log.record("media_server_browse", fields)

func receive(id: int, payload: String) -> bool:
	if shelf.stars.receive(id,payload): return true
	if artwork.receive(id, payload): return true
	if not pending.has(id): return false
	var arrived := Time.get_ticks_usec()
	var action_name: String = pending[id].action
	if action_name in ["home", "home_latest", "home_resume"] and server.get("provider") == "emby":
		if _home_sent.has(action_name):
			_home_stats[action_name + "_wait_ms"] = (arrived - int(_home_sent[action_name])) / 1000.0
			_home_stats[action_name + "_chars"] = payload.length()
			_home_phase = action_name
		if payload.length() >= HOME_PARSE_THRESHOLD:
			var result := [null]
			var task := WorkerThreadPool.add_task(func(): result[0] = JSON.parse_string(payload), false, "Emby home JSON")
			_home_parsing[id] = {"task": task, "result": result, "generation": generation, "arrived": arrived}
			return true
	return _apply_reply(id, JSON.parse_string(payload), arrived)

func _apply_reply(id: int, data: Variant, arrived: int) -> bool:
	var action_name: String = pending[id].action
	if not _home_sent.has(action_name): return _receive_data(id, data)
	var start := Time.get_ticks_usec()
	_home_sent.erase(action_name)
	_home_phase = action_name
	var handled := _receive_data(id, data)
	if not _home_stats.is_empty():
		_home_stats[action_name + "_parse_ready_ms"] = (start - arrived) / 1000.0
		_home_stats[action_name + "_apply_ms"] = (Time.get_ticks_usec() - start) / 1000.0
		_home_stats[action_name + "_ok"] = data is Dictionary and data.get("state") == "ready"
		if _home_sent.is_empty(): _home_finish_at = Time.get_ticks_usec() + 3000000
	return handled

func _receive_data(id: int, data: Variant) -> bool:
	var expected: Dictionary = pending[id]; pending.erase(id)
	var sent: int = _browse_sent.get(id, -1); _browse_sent.erase(id)
	if expected.action == "delete_file":
		_receive_delete(expected, data)
		return true
	if not data is Dictionary or int(data.get("generation", -1)) != generation or data.get("server_id", "") != expected.server_id: return true
	if expected.action == "episode_group":
		episodes.receive(expected, data)
		return true
	if expected.action == "person":
		people.receive(expected, data)
		return true
	if expected.action == "book_refresh":
		if shelf.active() and data.get("state") == "ready": shelf.refreshed(data.get("book",{}))
		return true
	if expected.action == "home_resume":
		if view != "home" or not keeps_progress(): return true
		if data.get("state") == "ready":
			var resumed: Array = data.get("resume", [])
			if not _home_stats.is_empty(): _home_stats.resume_count = resumed.size()
			if _merge_resume(resumed):
				entries = home_recent_entries()
				menu.refresh()
		elif not _home_stats.is_empty(): _home_stats.resume_status = int(data.get("http_status", 0))
		return true
	if expected.action == "browse": _record_browse(expected, data, sent)
	if expected.action not in ["cover", "folder_artwork", "home_latest"]: busy = false
	if expected.action == "detail" and not _play_after_detail.is_empty() and str(expected.get("scene_id", "")) == str(_play_after_detail.node.get("id", "")):
		_play_with_parts(data.get("detail", {}) if data.get("state") == "ready" else {}); return true
	if expected.action == "home_latest":
		# Optional rows: a failure leaves the home page as it is.
		if data.get("state") == "ready" and view == "home":
			home_data.latest = data.get("latest", [])
			if local.active(): local.localize_home(home_data)
			menu.refresh()
		return true
	if expected.action == "cover":
		var key := _request_image_key(expected)
		if data.get("state") == "ready" and not str(data.get("path", "")).is_empty():
			if expected.get("existing_only", false): failed_covers.erase(key)
			covers[key] = str(data.path); _cover_arrived(key)
		elif expected.get("existing_only", false):
			# An unfinished local picture is normal. Keep its live slot for local_covers,
			# without polling, rebuilding the page or blacklisting the server's image.
			if not data.get("waiting", false) or not _cover_wanted(key): _waiting.erase(key)
		elif emby_home() and not _cover_wanted(key):
			# An offscreen miss (including "Cover pending") must neither loop in
			# the preload queue nor suppress a real attempt once the card appears.
			_home_preloads.erase(key)
		elif str(data.get("error", "")) == "Cover pending":
			# The card keeps waiting and fills in place once the picture exists.
			var req: Dictionary = expected.duplicate()
			for field in ["action", "server_id", "generation"]: req.erase(field)
			_cover_retry[key] = {"req": req, "at": Time.get_ticks_msec() + COVER_RETRY_MS}
		else:
			failed_covers[key] = true
			if not _home_stats.is_empty(): _home_stats.cover_failures += 1
			_record_refused_cover(expected, data)
			if emby_home() and not _redraw_keys.has(key):
				_retry_home_picture(key)
				_pump_covers()
				return true
			# Older drawing sites need to rebuild the page to try the next variant.
			var shown := _waiting.has(key) or _redraw_keys.has(key)
			_waiting.erase(key); _redraw_keys.erase(key); _prefetch.erase(key)
			if shown: menu.refresh(); return true
		_pump_covers(); return true
	if data.get("state") != "ready":
		if expected.action == "folder_artwork": _cache_folder_artwork(str(expected.scene_id), {})
		else: menu.status = str(data.get("error", "Server unavailable"))
		menu.refresh(); return true
	if expected.action not in ["cover", "folder_artwork", "home_latest"]: menu.status = ""
	match expected.action:
		"servers": servers = data.get("servers", [])
		"home":
			# Read again in place: the newest rows stay until their own answer, or the page would shrink and lose its scroll.
			if expected.get("keep_latest", false) and home_data.has("latest"): data.latest = home_data.latest
			if server.get("provider") == "stash": for library in data.get("libraries", []): library.title = I18n.t(str(library.title))
			home_data = data; capabilities = data.get("capabilities", capabilities); library_id = str(data.get("library_id", "")); total = int(data.get("total", 0))
			if not _location_pending.is_empty():
				var location: Dictionary = _location_pending.duplicate(true); _location_pending.clear()
				library_id = str(location.get("library_id", "")); folder_path = location.get("folder_path", []).duplicate(true)
				query = {"page": 1, "q": "", "mode": shelf.library_mode() if shelf.active() else "library"}
				for library in home_data.get("libraries", []):
					if str(library.id) == library_id: query.collection_type = str(library.get("collection_type", ""))
				if not folder_path.is_empty():
					query.parent_id = str(folder_path.back().id); query.mode = "folders"
					if shelf.active() and query.parent_id.begins_with("s-"):
						folder_path.back().shelf_group = "series"
						query.merge({"sort":"volume","direction":"ASC"})
				view = "scenes"; browse(); return true
			# A single Komga library has no library tile. Restore only on entry, never on Home/Back.
			if shelf.active() and query.erase("restore_shelf") and home_data.get("libraries", []).size() == 1 and not shelf.library_mode("").is_empty():
				query.mode = shelf.library_mode()
				browse(); return true
			entries = []
			if gallery.home(): _append_unique(entries, home_recent_entries())
			else: _append_unique(entries, _resume_entries()); _append_unique(entries, home_data.get("recent", []))
			# Each library's newest items follow on their own, so the libraries show at once.
			if gallery.home() and keeps_progress() and capabilities.get("home_resume", false): request("home_resume")
			if gallery.home() and capabilities.get("home_latest", false): request("home_latest")
			if local.active(): local.home_loaded()
		"book_info":
			detail = data.get("detail", {})
			view = "book_info"
		"browse":
			var incoming: Array = data.get("entries", [])
			if local.active(): incoming = incoming.map(func(node): return local.localize(node) if node is Dictionary else node)
			var page := int(expected.get("page", 1))
			if page == 1 and server.get("provider") == "emby" and data.get("sort_check") in ["server", "local"]:
				var settings := _display_settings()
				var verify: bool = data.sort_check == "local"
				if settings.get("sort") == expected.get("sort") and settings.get("verify_sort", false) != verify:
					if verify: settings.verify_sort = true
					else: settings.erase("verify_sort")
					_save_display_preferences()
			if expected.get("sort") == "random":
				var ids := {}
				if page > 1:
					for node in entries: ids[str(node.id)] = true
				for node in incoming:
					var item_id := str(node.id)
					if ids.has(item_id):
						end_reached = true; menu.status = "Server query unsupported"; menu.refresh(); return true
					ids[item_id] = true
			# Skipped records still occupy server positions. Keep them out of the visible
			# count while advancing by the number of records the server actually returned.
			var filtered_out := int(data.get("filtered_out", 0))
			var skipped := int(data.get("skipped", 0)) + filtered_out
			if page == 1: entries = []; _skipped_items = 0; total = 0
			var server_total := int(data.get("total", total + _skipped_items))
			_skipped_items += skipped
			var visible_total := maxi(0, server_total - _skipped_items)
			if page == 1 or server.get("provider") == "emby": total = visible_total
			else: total = maxi(total - skipped, visible_total)
			var added := _append_unique(entries, incoming)
			loaded_page = page; query.page = page; total_open = data.get("total_open", false)
			var fully_filtered := incoming.is_empty() and filtered_out > 0
			end_reached = incoming.size() + skipped < 48 or entries.size() >= total or (added == 0 and not fully_filtered)
			if page > 1 and not incoming.is_empty() and added == 0: menu.status = "Server query unsupported"
			if page == 1 and server.get("provider") == "emby" and _whole_folder(expected):
				folder_counts.note(str(server.get("id", "")), folder_path.back(), entries.size() if end_reached else maxi(total, entries.size()))
		"candidates":
			var incoming: Array = data.get("entries", [])
			if int(expected.get("page", 1)) == 1: candidates = []
			var added := _append_unique(candidates, incoming)
			total_open = data.get("total_open", false)
			candidate_total = int(data.get("total", 0)); candidate_page = int(expected.get("page", 1))
			candidate_end = incoming.size() < 48 or candidates.size() >= candidate_total or added == 0
		"detail":
			var previous: Dictionary = {}
			if expected.get("episode_switch", false):
				previous = episodes.group
				var next: Dictionary = data.get("detail", {})
				if next.get("id") != expected.scene_id or not episodes.matches(next, previous):
					menu.status = "Episode unavailable"; menu.refresh(); return true
				gallery.detail_page.reset()
			detail = data.get("detail", {}); view = "detail"
			# Why a server that allows deletion is not offered it: a fixed word, never a path.
			if not str(detail.get("delete_refused", "")).is_empty():
				Log.record("media_server_delete", {"provider": str(server.get("provider", "")), "refused": str(detail.delete_refused).left(16)})
			if keeps_progress() and not expected.get("episode_switch", false):
				_complete_detail(detail)
			if local.active(): local.localize(detail)
			gallery.image_start = 0; gallery.actor_start = 0; gallery.selected_image = 0
			gallery.selected_part = clampi(int(detail.get("part_index", 0)), 0, maxi(0, detail.get("parts", []).size() - 1)); gallery.part_start = gallery.selected_part
			gallery.selected_versions.clear()
			gallery.detail_start = 0; gallery.tag_start = 0; gallery.overview_start = 0; gallery.chapter_start = 0
			var resume_part := false
			_detail_progress(detail, expected)
			for part in detail.get("parts", []): _detail_progress(part, expected)
			for local in _local_resume():
				if not keeps_progress() and local.id == detail.get("id"): detail.position_ms = local.position_ms
				for index in detail.get("parts", []).size():
					if _same_part(detail.parts[index], str(local.id), str(local.get("uri", ""))):
						if not keeps_progress(): detail.parts[index].position_ms = local.position_ms
						if not resume_part:
							gallery.selected_part = index; gallery.part_start = mini((index / 2) * 2, maxi(0, detail.parts.size() - 2)); resume_part = true
			if expected.has("recent_uri"):
				for index in detail.get("parts", []).size():
					if _same_part(detail.parts[index], str(expected.scene_id), str(expected.recent_uri)):
						gallery.selected_part = index; gallery.part_start = mini((index / 2) * 2, maxi(0, detail.parts.size() - 2))
			_restore_version_progress(str(expected.get("recent_uri", "")))
			episodes.start(previous)
		"favorite":
			if str(detail.get("id", "")) == str(data.get("scene_id", "")):
				detail.favorite = bool(data.get("favorite", false))
			people.starred(str(data.get("scene_id", "")), bool(data.get("favorite", false)))
			_favorite_changed(str(data.get("scene_id", "")), bool(data.get("favorite", false)))
		"folder_artwork": _cache_folder_artwork(str(expected.scene_id), data.get("image_variants", {}))
		"remove":
			var removed := str(expected.server_id)
			if shelf.stars.enabled(removed):
				shelf.stars._cancel(removed); display_preferences.erase(removed); _save_display_preferences()
			if menu._playback_context.get("shelf",{}).get("server",{}).get("id") == removed: menu._playback_context.clear()
			saved = saved.filter(func(item): return item is Dictionary and item.get("server_id") != removed)
			_save_filters(); favorites.erase(removed); _save_favorites()
			covers.clear(); textures.clear(); failed_covers.clear(); removing = {}; load_servers()
	if expected.action == "detail" and menu.compact: menu.set_compact(true)
	menu.refresh()
	return true

## The files of one Stash scene share its id and differ in their address only.
static func _same_part(part: Dictionary, id: String, uri: String) -> bool:
	return str(part.get("uri", "")) == uri if part.has("source_id") else str(part.get("id", "")) == id

## Some servers omit the parent identifiers or UserData on the individual item.
## Reuse only a matching row in the current account, never a sibling or another cut.
func _complete_detail(item: Dictionary) -> void:
	if item.is_empty() or item.has("parts"): return
	for row in entries:
		if item.get("id") != row.get("id") or item.get("uri", "") != row.get("uri"): continue
		if item.get("type") == "Episode" and row.get("type") == "Episode":
			for field in ["series_id", "season_id", "season_number", "episode_number"]:
				if item.has(field) and row.has(field) and item[field] != row[field]: return
			for field in ["series_id", "season_id", "season_number", "episode_number", "special_number", "search_season", "search_episode", "series_title"]:
				if not item.has(field) and row.has(field): item[field] = row[field]
		if item.get("position_unknown", false) and not row.get("position_unknown", false) and row.has("position_ms"):
			item.position_ms = row.position_ms
			item.erase("position_unknown")
			item.erase("server_played_ms")
			if row.has("server_played_ms"): item.server_played_ms = row.server_played_ms
		return

func _detail_progress(item: Dictionary, expected: Dictionary) -> void:
	var uri := str(item.get("uri", ""))
	var saved: Dictionary = menu.Presentation.local_record(menu.catalog, uri)
	if item.get("id") == expected.get("scene_id") and expected.has("recent_position_ms"):
		# A refresh can return a newer value than the one on the clicked card.
		var stamp := int(expected.get("recent_played_ms", 0))
		if not item.has("server_played_ms") or item.get("position_unknown", false) or stamp > int(item.server_played_ms):
			item.position_ms = int(expected.recent_position_ms)
			if stamp > 0:
				item.server_played_ms = stamp
				item.erase("position_unknown")
	if menu.Presentation.use_local_progress(item, saved): item.position_ms = int(saved.get("position_ms", 0))

## Keep the richer metadata from the ordinary history query. Resume can supply missing items,
## but an old resume row must never revive a more recently completed title.
func _merge_resume(resumed: Array) -> bool:
	var rows: Array = home_data.get("recent_opened", [])
	var by_id := {}
	for row in rows: by_id[row.id] = row
	var changed := false
	for item in resumed:
		if not item is Dictionary or item.get("container", false) or not item.has("id"): continue
		if not by_id.has(item.id):
			rows.append(item); by_id[item.id] = item; changed = true
			continue
		var old: Dictionary = by_id[item.id]
		var stamp := int(item.get("server_played_ms", 0))
		if item.get("position_unknown", false): continue
		var old_stamp := int(old.get("server_played_ms", 0))
		if not old.get("position_unknown", false):
			if stamp < old_stamp: continue
			if stamp == old_stamp and (old.get("watched", false) or int(old.get("position_ms", 0)) > 0): continue
		old.position_ms = item.position_ms
		old.watched = item.get("watched", false)
		old.erase("position_unknown")
		old.erase("server_played_ms")
		if stamp > 0: old.server_played_ms = stamp
		changed = true
	home_data.recent_opened = rows
	return changed

func _local_resume() -> Array:
	var result: Array = []
	if not menu.catalog: return result
	var prefix := "medialib://" + str(server.get("id", "")) + "/scene/"
	for item in menu.catalog.list_recent():
		if str(item.get("uri", "")).begins_with(prefix) and int(item.get("position_ms", 0)) > 0 and (int(item.get("duration_ms", 0)) <= 0 or int(item.position_ms) < int(item.duration_ms) - 1000):
			var node: Dictionary = item.duplicate(true); node.id = str(item.uri).trim_prefix(prefix).get_slice("?", 0); node.resume_source = "local"; node.kind = "video"
			result.append(node)
	return result

func _resume_entries() -> Array:
	var result: Array = []; _append_unique(result, _local_resume()); _append_unique(result, home_data.get("resume", []))
	return result.slice(0, 1)

func home_recent_entries() -> Array:
	if shelf.active(): return []
	# The local library's recent files are file:// addresses that native code already matched.
	if local.active(): return home_data.get("recent_opened", []).filter(func(node): return node is Dictionary and not node.get("container", false)).slice(0, 32)
	var result: Array = []
	var prefix := "medialib://" + str(server.get("id", "")) + "/scene/"
	var remote: Array = home_data.get("recent_opened", home_data.get("resume", []))
	var metadata := {}
	var times := {}
	var seen_local := {}
	for node in remote:
		if node is Dictionary and str(node.get("uri", "")).begins_with(prefix): metadata[str(node.get("id", ""))] = node
	if menu.catalog:
		for local in menu.catalog.list_recent():
			var uri := str(local.get("uri", ""))
			if not uri.begins_with(prefix) or local.get("kind", "video") == "image": continue
			var id := uri.trim_prefix(prefix).get_slice("?", 0)
			if seen_local.has(id): continue
			seen_local[id] = true
			var node: Dictionary = metadata.get(id, {}).duplicate(true)
			if not menu.Presentation.use_local_progress(node, local): continue
			node.merge(local, true); node.id = id; node.kind = "video"; node.recent_source = "local"
			node.erase("position_unknown"); node.erase("server_played_ms")
			times[id] = menu.Presentation.progress_time_ms(local)
			result.append(node)
	var undated: Array = []
	for node in remote:
		if not node is Dictionary or not str(node.get("uri", "")).begins_with(prefix) or node.get("container", false): continue
		var id := str(node.get("id", ""))
		if times.has(id): continue
		var stamp := int(node.get("server_played_ms", 0))
		times[id] = stamp
		if stamp == 0 and keeps_progress():
			undated.append(node)
			continue
		var index := result.size()
		if stamp > 0:
			index = 0
			while index < result.size() and times[result[index].id] >= stamp: index += 1
		result.insert(index, node)
	# Even a full local history should leave one strip of space for remote-only
	# items on a NAS that supplies no dates. Never evict a newer *dated* remote.
	if not undated.is_empty():
		if result.size() >= 32 and result.slice(0, 32).all(func(row): return row.get("recent_source") == "local"):
			result.resize(32 - mini(4, undated.size()))
		result.append_array(undated)
	return result.slice(0, 32)

func _restore_version_progress(recent_uri: String) -> void:
	var records: Array = menu.catalog.list_recent() if menu.catalog else []
	for base in [detail] + detail.get("parts", []):
		var versions: Array = base.get("versions", [])
		for version in versions:
			var local: Dictionary = menu.Presentation.local_record(menu.catalog, str(version.uri))
			if not local.is_empty(): version.position_ms = int(local.get("position_ms", 0))
		var ordered: Array = [{"uri": recent_uri}] + records
		for record in ordered:
			var found := false
			for version in versions:
				if str(record.get("uri", "")) == str(version.uri):
					gallery.selected_versions[str(base.id)] = str(version.source_id); found = true; break
			if found: break

func open_versions() -> void:
	if busy or gallery.versions().size() < 2: return
	_remember(); cancel(); view = "versions"; menu._reset_navigation(); menu.refresh()

func reading_context() -> Dictionary:
	return {"page":context_state(),"history":history.duplicate(true),"server":server.duplicate(true),
		"home":home_data.duplicate(true),"capabilities":capabilities.duplicate(true)}

func restore_reading(saved: Dictionary) -> void:
	if server.get("id") != saved.server.id and not servers.any(func(s): return s.get("id") == saved.server.id): return
	cancel()
	server = saved.server.duplicate(true); capabilities = saved.capabilities.duplicate(true)
	home_data = saved.home.duplicate(true); history = saved.history.duplicate(true)
	restore_context(saved.page.duplicate(true))

func context_state() -> Dictionary:
	return {"view": view, "query": query.duplicate(true), "entries": entries.duplicate(true), "candidates": candidates.duplicate(true), "detail": detail.duplicate(true), "kind": kind,
		"episode_group": episodes.group.duplicate(true) if view == "detail" else {},
		"skipped_items": _skipped_items,
		"total": total, "total_open": total_open, "loaded_page": loaded_page, "candidate_page": candidate_page, "candidate_total": candidate_total, "candidate_q": candidate_q, "labels": labels.duplicate(true), "folder_path": folder_path.duplicate(true), "scroll": menu.scroll, "end": end_reached, "candidate_end": candidate_end,
		"position": menu.capture_position(), "library_id": library_id, "actor_name": actor_name, "person": people.person.duplicate(), "gallery": gallery.state()}

func restore_context(previous: Dictionary) -> void:
	episodes.group = previous.get("episode_group", {})
	_skipped_items = int(previous.get("skipped_items", 0))
	view = previous.view; query = previous.query; entries = previous.entries; candidates = previous.candidates; detail = previous.detail; kind = previous.kind
	total = previous.total; total_open = previous.get("total_open", false); loaded_page = previous.loaded_page; candidate_page = previous.candidate_page; candidate_total = previous.candidate_total; candidate_q = previous.candidate_q
	labels = previous.labels; folder_path = previous.folder_path; end_reached = previous.end; candidate_end = previous.candidate_end
	library_id = str(previous.get("library_id", "")); actor_name = str(previous.get("actor_name", "")); people.person = previous.get("person", {}); gallery.restore(previous.get("gallery", {}))
	if shelf.active() and shelf.stars.listed(): shelf.stars.fill()
	menu.scroll = previous.scroll; menu._position_to_restore = previous.get("position", {})

func _remember() -> void:
	history.append(context_state())
	if history.size() > 12: history.pop_front()

func back() -> void:
	if settings_open: settings_open = false; menu.refresh(); return
	if sorting(): sort_query.clear(); menu.refresh(); return
	if not detail_actions.is_empty():
		if not busy: detail_actions = ""; menu.refresh()
		return
	if gallery.rich_detail() and episodes.close_pad(): return
	if local.back(): return
	cancel(); keyboard = ""
	if not history.is_empty():
		var previous: Dictionary = history.pop_back()
		# What was ticked in a list of tags or people stays ticked on the filters page. Leaving that page without Apply drops it.
		if view == "candidates": previous.query = query; previous.labels = labels
		menu._reset_navigation(); restore_context(previous); menu.status = ""
		if local.active() and previous.get("local_refresh", false): local.refresh_view()
		people.ask()
		menu.refresh()
	elif view == "home":
		if local.active(): local.leave()
		else: load_servers()
	elif view in ["remove_servers", "confirm_remove"]: removing = {}; load_servers()
	else: open_home()

func grid() -> bool:
	if media_content(): return scene_view() != "list"
	if view == "scenes": return menu.view_mode == "grid" and keyboard.is_empty()
	return view in ["servers", "home", "scenes", "facets", "libraries"] and keyboard.is_empty()

func visible_lines() -> int:
	if media_content(): return (1 if tile_mode() == "poster" and scene_size() == 2 else (3 if tile_mode() == "thumb" and scene_size() < 2 else 2)) if grid() else 6
	return 2 if grid() else (4 if view == "filters" else (8 if view == "metadata" and focused() else 5))

func pitch() -> float:
	if media_content(): return tile_size().y + 0.025 if grid() else 0.12
	return 0.29 if grid() else (0.10 if view == "filters" else 0.105)

func list_top() -> float:
	if focused(): return 0.29 if grid() else 0.25
	return 0.18 if grid() else 0.15

func bar_span() -> Vector2:
	return Vector2(list_top() + (0.035 if not grid() else 0.0), visible_lines() * pitch() - 0.015)

func media_content() -> bool:
	return not menu.compact and view == "scenes" and keyboard.is_empty() and capabilities.get("artwork", false)

func focused() -> bool:
	return not menu.compact and not server.is_empty() and capabilities.get("artwork", false) and view not in ["servers", "remove_servers", "confirm_remove"]

## Stash and XBVR keep landscape stills, not posters: their walls open as thumbnails with the words
## at the size those pages always had, and the detail page gives the still a wide frame.
func wide_covers() -> bool: return capabilities.get("cover_shape", "") == "wide"

func scene_view() -> String:
	if people.listed(): return "poster"
	var usual := "thumb" if wide_covers() else "poster"
	var value := str(_display_settings().get("mode", usual))
	return value if value in ["poster", "thumb", "list"] else usual

func scene_size() -> int:
	var value: Variant = _display_settings().get("size", 1)
	return value if value is int and value >= 0 and value <= 2 else 1

func _display_settings() -> Dictionary:
	var value: Variant = display_preferences.get(str(server.get("id", "")), {})
	return value if value is Dictionary else {}

func load_display_preferences() -> void:
	var config := ConfigFile.new()
	display_preferences = {}
	if config.load(display_preferences_path) == OK:
		var value: Variant = config.get_value("views", "items", {})
		if value is Dictionary: display_preferences = value

func columns() -> int:
	return ([5, 4, 3] if menu._media_reach() == 0.0 else [7, 6, 5])[scene_size()] if media_content() and grid() else menu._grid_columns()

func tile_size() -> Vector2:
	var width: float = (menu._media_span().y - (columns() - 1) * 0.025) / columns()
	return Vector2(width, width * 1.05 + 0.055 if tile_mode() == "poster" else width * 0.5625 + 0.07) + Vector2(0, _tile_words() - 0.065)

## The band under a wall picture that holds its title and facts.
func _tile_words() -> float: return 0.082 if wide_covers() else 0.065

func movie_folders() -> bool:
	if not media_content() or query.get("mode", "") != "folders": return false
	if query.get("collection_type", "") == "movies": return true
	return home_data.get("libraries", []).any(func(item): return str(item.get("id", "")) == library_id and item.get("collection_type", "") == "movies")

func tile_mode() -> String:
	return "thumb" if movie_folders() and scene_view() != "list" else scene_view()

func _folder_key(id: String) -> String: return str(server.get("id", "")) + "/" + id

func _cache_folder_artwork(id: String, images: Dictionary) -> void:
	var key := _folder_key(id)
	folder_artwork.erase(key)
	folder_artwork[key] = images
	while folder_artwork.size() > 256: folder_artwork.erase(folder_artwork.keys()[0])

func _folder_image_variants(node: Dictionary) -> Dictionary:
	var variants: Dictionary = node.get("image_variants", {}).duplicate()
	var inherited: Dictionary = folder_artwork.get(_folder_key(str(node.get("id", ""))), {})
	for type in ["Thumb", "Backdrop"]:
		if not variants.has(type) and inherited.has(type): variants[type] = inherited[type]
	return variants

func _request_folder_artwork(node: Dictionary) -> void:
	if not movie_folders() or not node.get("container", false) or node.get("type", "") != "Folder": return
	if node.get("image_variants", {}).has("Thumb") or folder_artwork.has(_folder_key(str(node.id))): return
	if int(node.get("child_count", -1)) == 0 or int(node.get("child_count", -1)) > 1: return
	var active: Array = pending.values().filter(func(p): return p.action == "folder_artwork")
	if menu.visible and active.size() < 2 and not active.any(func(p): return p.scene_id == node.id): request("folder_artwork", {"scene_id": str(node.id)})

func set_display(mode: String, size: int = -1) -> void:
	if not media_content() or mode not in ["poster", "thumb", "list"]: return
	var anchor: Dictionary = menu.capture_position()
	display_preferences[str(server.id)] = _display_settings().merged({"mode": mode, "size": scene_size() if size < 0 else clampi(size, 0, 2)}, true)
	_save_display_preferences()
	menu._drag = {}; menu._fling = 0.0; menu._hover.clear(); menu._hide_tooltip()
	menu._position_to_restore = anchor; menu.refresh()

func _save_display_preferences() -> void:
	var config := ConfigFile.new(); config.set_value("views", "items", display_preferences)
	DirAccess.make_dir_recursive_absolute(display_preferences_path.get_base_dir())
	if config.save(display_preferences_path) != OK: menu.status = "Unable to save display preferences"

func available_sorts() -> Array:
	if people.listed() or group_opened(): return [] # by name; in the group's own order
	var result: Array = capabilities.get("sorts", DEFAULT_SORTS).filter(func(value): return value in SORTS)
	if shelf.active():
		if shelf.fixed_order(): return []
		if not str(query.get("parent_id","")).begins_with("s-"): result.erase("volume")
		if query.get("mode") != "series": result.append("progress")
	if query.get("favorites", false) and capabilities.get("favorite_scope", "local") != "server": result.erase("date")
	return result

func sort_caption(short: bool = false) -> String:
	if (local.active() and query.get("local_default_order", false)) or _emby_show_folder(query): return I18n.t("Default")
	var sort := str(query.get("sort", "created_at"))
	var name := I18n.t(SORT_NAMES[maxi(0, SORTS.find(sort))])
	if short: name = menu._fit_title(name, "", 0.28, 17)
	return name if sort == "random" else name + (" ↑" if query.get("direction", "DESC") == "ASC" else " ↓")

func sorting() -> bool:
	return not sort_query.is_empty() and view == "scenes" and not menu.compact and keyboard.is_empty()

func modal_open() -> bool:
	return settings_open or sorting() or (not menu.compact and not detail_actions.is_empty())

func can_delete_detail() -> bool:
	return has_detail_actions() and not detail.get("delete_plan", {}).is_empty() \
		and not pending.values().any(func(req): return req.action == "delete_file")

func has_detail_actions() -> bool:
	return view == "detail" and not menu.compact and server.get("provider") == "emby" \
		and (not detail.get("delete_plan", {}).is_empty() or not str(detail.get("delete_refused", "")).is_empty())

# What the server listed for this film: its folder, or the film with its subtitles and pictures.
func _delete_wording() -> Array:
	var plan: Dictionary = detail.get("delete_plan", {})
	if plan.get("folder", false): return ["Delete folder", "Permanently deletes the folder and all contents"]
	return ["Delete file", "Permanently deletes the original file" if int(plan.get("count", 1)) <= 1 else "Permanently deletes these files"]

func _confirm_delete() -> void:
	if busy or not can_delete_detail(): return
	var target := {"scene_id": str(detail.id), "token": str(detail.delete_plan.token), "uri": str(detail.uri)}
	menu.file_delete_preparing.emit(target.uri)
	request("delete_file", target)
	if not busy: detail_actions = ""
	menu.refresh()

func _receive_delete(expected: Dictionary, data: Variant) -> void:
	var current: bool = int(expected.generation) == generation and str(server.get("id", "")) == str(expected.server_id)
	var valid: bool = data is Dictionary and data.get("server_id") == expected.server_id and int(data.get("generation", -1)) == int(expected.generation)
	var deleted: bool = valid and data.get("state") == "ready" and data.get("deleted", false) and data.get("scene_id") == expected.scene_id
	var record := {"provider": "emby", "deleted": deleted}
	if data is Dictionary and not deleted:
		record.error = str(data.get("error", "")).left(60)
		if int(data.get("http_status", 0)) > 0: record.http_status = int(data.http_status)
	Log.record("media_server_delete", record)
	if current:
		busy = false; detail_actions = ""; detail.erase("delete_plan")
	if deleted:
		menu.file_deleted.emit(expected.uri)
		if str(server.get("id", "")) == expected.server_id:
			var matches := func(item): return str(item.get("id", "")) != expected.scene_id
			var remaining := entries.filter(matches)
			total -= entries.size() - remaining.size(); entries = remaining
			for context in history + [_section_return.get("context", {})]:
				if not context.has("entries"): continue
				remaining = context.entries.filter(matches)
				context.total -= context.entries.size() - remaining.size(); context.entries = remaining
			for key in ["recent", "resume", "recent_opened"]:
				if home_data.has(key): home_data[key] = home_data[key].filter(matches)
			if current and view == "detail" and detail.get("id") == expected.scene_id: back()
	if current:
		menu.status = "File deleted" if deleted else "Delete result needs checking"
		if valid and not deleted: menu.status = str(data.get("error", menu.status))
		menu.refresh()

func _apply_sort() -> void:
	var sort := str(sort_query.get("sort", "created_at")); var direction := str(sort_query.get("direction", "DESC"))
	sort_query.clear()
	var previous_order := []
	if server.get("provider") == "emby" and loaded_page > 0:
		for item in entries.slice(0, 8): previous_order.append(str(item.id))
	query.sort = sort; query.direction = direction
	display_preferences[str(server.id)] = _display_settings().merged({"sort": sort, "direction": direction}, true)
	_save_display_preferences(); browse(true, previous_order)

func display_node(node: Dictionary, mode: String = "") -> Dictionary:
	if mode.is_empty(): mode = tile_mode()
	var variants: Dictionary = _folder_image_variants(node) if movie_folders() and node.get("container", false) else node.get("image_variants", {})
	var image: Dictionary = node.get("cover_image", {})
	for type in (["Primary", "Thumb", "Backdrop"] if mode == "poster" else ["Thumb", "Backdrop", "Primary"]):
		if not variants.has(type): continue
		var candidate: Dictionary = variants[type].merged({"max_width": 128 if mode == "list" else 512})
		if failed_covers.has(_request_image_key(_image_request({"cover_image": candidate}))): continue
		image = candidate; break
	if not image.is_empty(): image = image.merged({"max_width": 128 if mode == "list" else 512})
	# A film from the on-device favorites or history names no picture; such a server still has its one still.
	return node.merged({"cover_image": image, "has_cover": not image.is_empty() or node.get("has_cover", wide_covers())}, true)

func filename(row: Dictionary) -> String:
	var node: Dictionary = row.get("scene", row.get("container_node", {}))
	return str(node.get("basename", "")) if not str(node.get("basename", "")).is_empty() else str(row.title)

func rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not keyboard.is_empty(): return result
	match view:
		"servers":
			for item in servers: result.append({"title": str(item.name), "detail": menu.account_panel.provider_name(str(item.get("provider", ""))), "icon": menu.Icons.provider(str(item.get("provider", "")), "media_library"), "server_account": item})
		"remove_servers":
			for item in servers: result.append({"title": str(item.name), "detail": menu.account_panel.provider_name(str(item.get("provider", ""))), "icon": "trash", "remove_server": item})
		"confirm_remove":
			result.append({"title": I18n.t("Remove server") + ": " + str(removing.get("name", "")), "detail": menu.account_panel.provider_name(str(removing.get("provider", ""))), "icon": "trash", "confirm_remove": true})
			result.append({"title": I18n.t("Cancel"), "icon": "up", "cancel_remove": true})
		"home":
			if gallery.home():
				for item in home_data.get("libraries", []): result.append({"title": str(item.title), "library": item})
				for item in home_recent_entries(): result.append(_node_row(item).merged({"recent_opened": true}))
			else:
				for item in _resume_entries(): result.append(_node_row(item).merged({"resume": true}))
				for item in home_data.get("recent", []).slice(0, 4): result.append(_node_row(item))
		"scenes":
			for item in entries: result.append(_node_row(item))
		"libraries":
			for item in home_data.get("libraries", []): result.append({"title": str(item.title), "detail": "", "icon": "library", "library": item})
		"facets":
			if kind in capabilities.get("unclassified", []): result.append({"title": I18n.t("Uncategorized"), "detail": "", "icon": "folder", "unclassified": kind})
			for item in candidates: result.append({"title": str(item.name), "detail": str(item.count) if int(item.get("count", -1)) >= 0 else "", "icon": "list", "facet": item})
		"filters":
			if shelf.active(): return shelf.filters()
			for category in capabilities.get("facets", []): result.append({"title": I18n.t(FILTER_NAMES.get(category, category)), "detail": str(query.get(category, []).size() + query.get("exclude_" + category, []).size()), "icon": "list", "category": category})
			if capabilities.get("descendants", false) and not query.get("favorites", false): result.append({"title": I18n.t("Include child tags"), "detail": "", "icon": "check" if query.get("descendants", false) else "circle", "toggle": "descendants"})
			for flag in capabilities.get("filters", []):
				if groups_listed() or (query.get("favorites", false) and capabilities.get("favorite_scope", "local") != "server"):
					if flag in ["watched", "resolution"]: continue
				var caption := ""
				match flag:
					"watched": caption = I18n.t("Watched") + ": " + I18n.t("All" if not query.has(flag) else ("Yes" if query[flag] else "No"))
					"min_rating": caption = I18n.t("Minimum rating") + ": " + str(query.get(flag, "—"))
					"min_duration": caption = I18n.t("Minimum duration") + ": " + ("—" if not query.has(flag) else "%d min" % (int(query[flag]) / 60))
					"resolution": caption = I18n.t("Resolution") + ": " + str(query.get(flag, "—")).replace("FOUR_K", "4K").replace("SIX_K", "6K").replace("EIGHT_K", "8K")
				if not caption.is_empty(): result.append({"title": caption, "icon": "history" if flag == "watched" else "info", "toggle": flag})
			result.append({"title": I18n.t("Clear filters"), "icon": "trash", "reset": true})
		"candidates":
			for item in candidates:
				var id := str(item.id); var included: bool = id in query.get(kind, []); var excluded: bool = id in query.get("exclude_" + kind, [])
				result.append({"title": str(item.name), "detail": "−" if excluded else ("+" if included else ""), "icon": "check" if included else ("minus" if excluded else "circle"), "selected": included or excluded, "candidate": item})
		"versions":
			var selected: Dictionary = gallery.playback_node()
			for version in gallery.versions():
				var active: bool = version.source_id == selected.get("source_id", "")
				result.append({"title": str(version.version_name), "detail": str(version.get("basename", "")), "tip": str(version.version_name) + "\n" + str(version.get("basename", "")), "icon": "check" if active else "video", "selected": active, "version": version})
		"detail", "metadata":
			if not detail.is_empty():
				var playback: Dictionary = gallery.playback_node()
				result.append({"title": I18n.t("Continue watching" if int(playback.get("position_ms", 0)) > 0 else "Play / resume"), "icon": "play", "play_scene": playback})
				if gallery.versions().size() > 1: result.append({"title": I18n.t("Version") + ": " + str(playback.get("version_name", "")), "icon": "video", "open_versions": true})
				result.append({"title": I18n.t("Favorited" if _is_favorite(detail) else "Favorite"), "icon": "heart", "favorite": true})
				for category in capabilities.get("facets", []):
					for item in detail.get(category, []): result.append({"title": str(item.name), "detail": I18n.t(FILTER_NAMES.get(category, category)), "icon": "plus", "detail_filter": item, "category": category})
				for marker in gallery.playback_node().get("markers", []): result.append({"title": _time(int(marker.position_ms)) + "  " + str(marker.title), "icon": "seek_forward", "marker": marker})
		"saved":
			for item in saved:
				if item is Dictionary and item.get("server_id") == server.get("id") and item.get("query") is Dictionary: result.append({"title": str(item.get("name", "")), "icon": "list", "saved_filter": item})
		"options":
			if home_data.get("libraries", []).size() > 1: result.append({"title": I18n.t("Libraries"), "icon": "library", "open_libraries": true})
			result.append({"title": I18n.t("Update library" if local.active() else "Refresh"), "icon": "refresh", "refresh_server": true})
			result.append({"title": I18n.t("Saved searches"), "icon": "list", "open_saved": true})
			if local.active(): result.append({"title": I18n.t("Library settings"), "icon": "settings", "local_settings": true})
			else: result.append({"title": I18n.t("Edit"), "icon": "edit", "edit_server": true})
	return result

func _node_row(item: Dictionary) -> Dictionary:
	if item.get("kind") == "person": return {"title": str(item.title), "detail": "", "icon": "human", "person": item}
	if shelf.active() and not item.get("container",false): return {"title":str(item.title), "scene":item, "icon":"book", "detail":shelf.info(item).subtitle}
	if item.get("container", false) and server.get("provider") == "emby": item = folder_counts.shown(str(server.get("id", "")), item)
	if item.get("container", false): return {"title": str(item.title), "detail": str(int(item.get("child_count", -1))) if int(item.get("child_count", -1)) >= 0 and not item.get("count_unsure", false) else "", "icon": "folder", "container_node": item}
	if item.get("kind") == "image": return {"title": str(item.get("title", "")), "detail": "", "icon": "image", "kind": "image", "uri": str(item.get("uri", "")), "scene": item}
	if item.get("kind") in ["audio", "book", "pdf"]:
		return {"title": str(item.get("title", "")), "detail": "", "icon": "audio" if item.kind == "audio" else "book", "kind": str(item.kind), "uri": str(item.get("uri", "")), "scene": item}
	return {"title": EpisodeLabel.numbered(item), "detail": _time(int(item.get("duration_ms", 0))) if int(item.get("duration_ms", 0)) > 0 else "", "icon": "video", "scene": item}

func _time(ms: int) -> String:
	var seconds := maxi(0, ms / 1000)
	return "%d:%02d" % [seconds / 60, seconds % 60]

func choose(row: Dictionary) -> void:
	if local.choose(row): return
	if row.has("open_versions"): open_versions(); return
	elif row.has("version"):
		var base_id: String = str(gallery.base_playback_node().get("id", ""))
		var source_id: String = str(row.version.source_id)
		back(); gallery.selected_versions[base_id] = source_id
	elif row.has("remove_server"): removing = row.remove_server.duplicate(true); view = "confirm_remove"; menu._reset_navigation()
	elif row.has("confirm_remove"):
		if busy: return
		cancel(); server = removing.duplicate(true); request("remove")
	elif row.has("cancel_remove"): removing = {}; view = "remove_servers"; menu._reset_navigation()
	elif row.has("server_account"):
		server = row.server_account.duplicate(true)
		capabilities = server.get("capabilities", {"navigation": [], "facets": [], "filters": [], "sorts": ["created_at", "title"], "favorite_scope": "local", "search": true})
		library_id = ""
		# Plain keys contain the account and item. Typed artwork also includes the
		# variant, tag (when supplied) and size. Retry failures on a new visit.
		if server.get("provider") != "emby": textures.clear()
		failed_covers.clear()
		open_home(true)
		if server.get("provider") == "emby": return # open_home already refreshed the menu
	elif row.has("resume"): _play(row.scene, int(row.scene.get("position_ms", -1)))
	elif row.has("container_node"):
		if shelf.active(): shelf.browse_group(row.container_node); return
		_remember(); folder_path.append(row.container_node); _open_whole(); query.parent_id = row.container_node.id; query.mode = "folders"; browse()
	elif row.has("person"): open_actor(row.person)
	elif row.has("library"):
		_remember(); library_id = str(row.library.id); actor_name = ""; labels.clear(); folder_path.clear()
		query = {"page": 1, "q": "", "mode": shelf.library_mode() if shelf.active() else "library", "collection_type": str(row.library.get("collection_type", ""))}; browse()
	elif row.has("facet") or row.has("detail_filter") or row.has("unclassified"):
		if row.get("category", "") == "performers" and capabilities.get("artwork", false):
			open_actor(row.get("detail_filter", row.get("facet", {}))); return
		_remember()
		if row.has("unclassified"): query.unclassified = row.unclassified
		else:
			var category := str(row.get("category", kind)); var item: Dictionary = row.get("facet", row.get("detail_filter", {}))
			query[category] = [str(item.id)]; query.erase("exclude_" + category); query.erase("unclassified"); labels[category + "/" + str(item.id)] = str(item.name)
		query.erase("mode"); query.erase("parent_id"); folder_path.clear(); browse()
	elif row.has("scene"):
		if shelf.active(): shelf.open(row.scene); return
		# Pictures, songs and books of the local library open straight away, without a detail page.
		if row.scene.get("kind") in ["image", "audio", "book", "pdf"]:
			_play(row.scene, -1); return
		var args := {"scene_id": str(row.scene.id)}
		if row.get("recent_opened", false):
			if not row.scene.get("position_unknown", false): args.recent_position_ms = int(row.scene.get("position_ms", 0))
			if row.scene.has("server_played_ms"): args.recent_played_ms = int(row.scene.server_played_ms)
			args.recent_uri = str(row.scene.get("uri", "")); entries = home_recent_entries()
		_remember(); cancel(); detail = {}; view = "detail"; gallery.detail_page.reset(); menu._reset_navigation(); request("detail", args)
	elif row.has("category"):
		_remember(); cancel(); kind = str(row.category); exclude = false; view = "candidates"; candidate_q = ""; candidate_page = 1; get_candidates()
	elif row.has("candidate"): set_filter(kind, row.candidate, exclude)
	elif row.has("play_scene") or row.has("marker"):
		var node: Dictionary = gallery.playback_node()
		_play(node, int(row.marker.position_ms) if row.has("marker") else int(node.get("position_ms", -1)))
	elif row.has("favorite"): _toggle_favorite()
	elif row.has("saved_filter"):
		_remember(); query = row.saved_filter.query.duplicate(true); library_id = str(query.get("library_id", library_id)); labels = row.saved_filter.get("labels", {}).duplicate(true); browse()
	elif row.has("reset"):
		var context := {}
		for key in ["mode", "parent_id", "favorites"]:
			if query.has(key): context[key] = query[key]
		query = {"page": 1, "q": "", "all_tags": true}; query.merge(context); labels.clear()
	elif row.has("toggle"):
		var key: String = row.toggle
		match key:
			"format": cycle(key, shelf.FORMAT)
			"reading": cycle(key, shelf.READING)
			"ready": cycle(key, [false,true])
			"descendants": query[key] = not query.get(key, false)
			"watched":
				if not query.has(key): query[key] = true
				elif query[key]: query[key] = false
				else: query.erase(key)
			_: cycle(key, {"min_duration": [0, 600, 1200, 1800, 3600], "min_rating": [0, 20, 40, 60, 80], "resolution": ["", "FOUR_K", "SIX_K", "EIGHT_K"]}[key])
	elif row.has("open_libraries"): _remember(); cancel(); view = "libraries"; menu._reset_navigation()
	elif row.has("refresh_server"):
		folder_artwork.clear()
		open_home()
		if server.get("provider") == "emby": return
	elif row.has("open_saved"): _remember(); cancel(); view = "saved"; menu._reset_navigation()
	elif row.has("edit_server"): cancel(); menu.account_panel.open("server", true)
	menu.refresh()

func play_card(item: Dictionary) -> void:
	var node: Dictionary = gallery.card_progress(item)
	_play(node, int(node.get("position_ms", -1)))

func _play(node: Dictionary, position: int, load_parts: bool = true) -> void:
	# A series or folder has no address of its own: the player would be handed nothing to open.
	if node.get("container", false) and str(node.get("uri", "")).is_empty(): open_container(node, ""); return
	if node.get("kind") == "audio":
		# A song plays in the background music player, as one chosen in a folder does; the menu stays.
		if local.gone(node): return
		menu.directory_song_requested.emit(str(node.get("uri", "")), str(node.get("title", "")))
		menu.refresh(); return
	if load_parts and _needs_playback_detail(node):
		cancel(); _play_after_detail = {"node": node.duplicate(true), "position": position}
		request("detail", {"scene_id": str(node.id)}); menu.refresh(); return
	if local.gone(node): return
	menu.collections.selected_location = preload("res://scripts/media_location.gd").capture(menu, node)
	menu.collections.selected_entry = node.duplicate(true)
	selection = node.duplicate(true); selection.start_ms = position
	menu.remember_playback_context()
	# A PDF from the books opens in the reading mode; books go by their file name, whose extension picks the reader.
	var title := str(node.get("title", "Video"))
	if node.get("kind") in ["book", "pdf"]:
		menu.collections.selected_entry.kind = "book"; title = str(node.get("basename", title))
	menu.dismiss(); menu.chosen.emit(str(node.uri), title)

func _needs_playback_detail(node: Dictionary) -> bool:
	if node.get("kind", "video") in ["image", "audio", "book", "pdf"] or str(node.get("id", "")).is_empty() or server.get("provider") == "fnos": return false
	if episodes.needs_identity(node): return true
	var uri := str(node.get("uri", ""))
	if detail.get("parts", []).any(func(part): return part.get("uri", "") == uri or part.get("versions", []).any(func(version): return version.get("uri", "") == uri)): return false
	if node.get("position_unknown", false) and view != "detail": return true
	if int(node.get("part_count", 1)) > 1: return true
	var marker := RegEx.create_from_string(PART_MARKER)
	return marker.search(str(node.get("basename", ""))) != null or marker.search(str(node.get("title", ""))) != null

func _play_with_parts(loaded: Dictionary) -> void:
	var node: Dictionary = _play_after_detail.node; var position: int = _play_after_detail.position
	_play_after_detail = {}; menu.status = ""
	var parts: Array = loaded.get("parts", [])
	var chosen := {}
	for part in parts:
		if _same_part(part, str(node.id), str(node.get("uri", ""))): chosen = part; break
	if chosen.is_empty() and not parts.is_empty() and str(loaded.get("id", "")) == str(node.id): chosen = parts[0]
	if chosen.is_empty():
		if loaded.get("id") == node.id:
			var recover_local: bool = episodes.needs_identity(node)
			var newer: bool = recover_local and not menu.Presentation.use_local_progress(loaded, node)
			if loaded.get("uri") == node.get("uri") and (node.get("position_unknown", false) or newer):
				_complete_detail(loaded)
				node = gallery.card_progress(loaded)
				position = int(node.get("position_ms", -1))
			elif recover_local:
				node = loaded.merged(node, true) # retain the opened URI (including version) and local position
		_play(node, position, false); return
	# The current view stays as it was; only the part list feeds the playback queue.
	detail = loaded; gallery.selected_versions.clear()
	var playing: Dictionary = gallery.version_node(chosen)
	if node.get("position_unknown", false) or position < 0: position = int(playing.get("position_ms", -1))
	_play(playing, position, false)

func open_actor(actor: Dictionary) -> void:
	_remember(); actor_name = str(actor.get("name", "")); labels.clear(); folder_path.clear()
	query = {"page": 1, "q": "", "performers": [str(actor.id)], "all_libraries": true}
	labels["performers/" + str(actor.id)] = actor_name
	people.open(actor)
	browse()

func playback_entries() -> Array:
	var parts: Array = detail.get("parts", [])
	var uri := str(selection.get("uri", ""))
	if uri.is_empty() and (view == "detail" or menu.compact) and menu.current_file_provider.is_valid(): uri = str(menu.current_file_provider.call())
	if parts.any(func(part): return part.get("uri", "") == uri or part.get("versions", []).any(func(version): return version.get("uri", "") == uri)):
		return parts.map(func(part): return gallery.version_node(part))
	var episode: Dictionary = episodes.playback_episode()
	if not episode.is_empty():
		return episodes.ordered(episode, episodes.group.get("items", []) + entries, false)
	return entries.map(func(item): return selection if selection.has("source_id") and str(item.get("uri", "")).get_slice("?", 0) == str(selection.get("uri", "")).get_slice("?", 0) else item)

func image_entries() -> Array:
	var source: Array = entries
	# From the home page, a picture pages through its "Latest" row, not through the last list browsed.
	if view == "home":
		source = []
		for group in home_data.get("latest", []): if group is Dictionary: source.append_array(group.get("items", []))
	return source.filter(func(item): return item.get("kind") == "image" and not str(item.get("uri", "")).is_empty())

func photo_directory_context() -> Dictionary:
	if loaded_page <= 0 or server.is_empty(): return {}
	var captured := query.duplicate(true)
	captured.library_id = library_id
	return {"type": "server", "server_id": str(server.id), "query": captured}

## What a search, a star or a filter found is opened whole. On an Emby-like server the seasons of a starred
## series carry no star, and those of an actor's series no actor, so the same filter would leave it empty.
func _open_whole() -> void:
	query.q = ""
	_folder_order()
	if not emby_like() and server.get("provider") != "stash": return
	for key in ["favorites", "all_libraries", "unclassified", "min_rating"]: query.erase(key)
	for category in FILTER_NAMES:
		query.erase(category); query.erase("exclude_" + category)

## fnOS folders hold the numbered parts of one title more often than new arrivals, so they open by name until
## the user picks an order. The page left behind had its own default, which must not stay.
func _folder_order() -> void:
	# Back restores the parent's old query. Read the latest preference on entering a
	# local child without moving the list the user left behind.
	if local.active() and _display_settings().has("sort"): query.erase("sort"); query.erase("direction")
	if server.get("provider", "") == "fnos" and not _display_settings().has("sort"): query.erase("sort"); query.erase("direction")

func _fnos_folder() -> bool:
	if server.get("provider", "") != "fnos" or not str(query.get("q", "")).is_empty(): return false
	return query.get("mode", "") == "folders" or (query.get("mode", "") == "library" and query.get("collection_type", "") in ["", "homevideos", "photos", "mixed", "mixedcontent"])

func emby_like() -> bool:
	return server.get("provider", "") in ["emby", "jellyfin", "fnos"]

func _is_favorite(node: Dictionary) -> bool:
	if capabilities.get("favorite_scope", "local") == "server": return bool(node.get("favorite", false))
	return favorites.get(str(server.get("id", "")), []).any(func(item): return str(item.id) == str(node.get("id", "")))

func _toggle_favorite() -> void:
	if detail.is_empty() or busy: return
	var selected := not _is_favorite(detail)
	if capabilities.get("favorite_scope", "local") == "server": request("favorite", {"scene_id": detail.id, "favorite": selected}); return
	var id := str(server.get("id", "")); var current: Array = favorites.get(id, []).duplicate(true)
	if selected:
		var item := {}
		for key in ["id", "uri", "title", "basename", "duration_ms", "width", "height", "year", "rating", "watched", "genres", "tags", "performers", "studios"]:
			if detail.has(key): item[key] = detail[key]
		current.append(item)
	else: current = current.filter(func(item): return str(item.id) != str(detail.id))
	var previous: Array = favorites.get(id, []).duplicate(true)
	favorites[id] = current.slice(0, 1000)
	if _save_favorites(): _favorite_changed(str(detail.id), selected)
	else: favorites[id] = previous

func _local_favorites_query() -> Array:
	var result: Array = favorites.get(str(server.get("id", "")), []).duplicate(true)
	result = result.filter(func(item):
		if not str(query.get("q", "")).is_empty() and not str(item.get("title", "")).containsn(str(query.q)): return false
		if int(item.get("duration_ms", 0)) < int(query.get("min_duration", 0)) * 1000 or int(item.get("rating", 0)) < int(query.get("min_rating", 0)): return false
		if query.has("watched") and (not item.has("watched") or bool(item.watched) != bool(query.watched)): return false
		for category in FILTER_NAMES:
			var ids: Array = item.get(category, []).map(func(facet): return str(facet.get("id", "")))
			var include: Array = query.get(category, []); var exclude_ids: Array = query.get("exclude_" + category, [])
			if not include.is_empty() and (not include.all(func(id): return id in ids) if category == "tags" and query.get("all_tags", true) else not include.any(func(id): return id in ids)): return false
			if exclude_ids.any(func(id): return id in ids): return false
		return true)
	var sort_key := str(query.get("sort", "created_at"))
	if sort_key == "title": result.sort_custom(func(a, b): return str(a.title).naturalnocasecmp_to(str(b.title)) < 0)
	elif sort_key in ["duration", "rating100", "date"]:
		var key: String = {"duration": "duration_ms", "rating100": "rating", "date": "year"}[sort_key]
		result.sort_custom(func(a, b): return int(a.get(key, 0)) > int(b.get(key, 0)))
	if (sort_key == "title" and query.get("direction", "ASC") == "DESC") or (sort_key != "title" and query.get("direction", "DESC") == "ASC"): result.reverse()
	return result

func _favorite_changed(id: String, selected: bool) -> void:
	for item in entries:
		if str(item.get("id", "")) == id: item.favorite = selected
	for previous in history:
		for item in previous.entries:
			if str(item.get("id", "")) == id: item.favorite = selected
		if previous.query.get("favorites", false) and not selected:
			var before: int = previous.entries.size()
			previous.entries = previous.entries.filter(func(item): return str(item.get("id", "")) != id)
			previous.total = maxi(0, int(previous.total) - before + previous.entries.size())

func _save_favorites() -> bool:
	var config := ConfigFile.new()
	for id in favorites: config.set_value("favorites", str(id), favorites[id])
	DirAccess.make_dir_recursive_absolute("user://settings")
	if config.save("user://settings/server_favorites.cfg") != OK:
		menu.status = "Unable to save favorites"; return false
	return true

func _save_filters() -> void:
	var config := ConfigFile.new(); config.set_value("filters", "items", saved)
	DirAccess.make_dir_recursive_absolute("user://settings")
	if config.save("user://settings/server_filters.cfg") != OK: menu.status = "Unable to save filters"

func cycle(key: String, values: Array) -> void:
	var at: int = values.find(query.get(key, values[0])); var next: Variant = values[(at + 1) % values.size()]
	if next == values[0]: query.erase(key)
	else: query[key] = next

func set_filter(category: String, item: Dictionary, negative: bool) -> void:
	var key := ("exclude_" if negative else "") + category; var other := ("" if negative else "exclude_") + category
	var ids: Array = query.get(key, []).duplicate(); var id := str(item.id)
	if id in ids: ids.erase(id)
	else: ids.append(id)
	# Nothing is both without tags and tagged.
	if not negative and query.get("unclassified", "") == category: query.erase("unclassified")
	query[key] = ids; var opposite: Array = query.get(other, []).duplicate(); opposite.erase(id); query[other] = opposite
	labels[category + "/" + id] = str(item.name)

## Back from the filtered list leads to the list the filters were opened from, not through their pages again.
func _apply_filters() -> void:
	while not history.is_empty() and history.back().view in ["filters", "candidates"]: history.pop_back()
	browse()

func get_candidates(append: bool = false) -> void:
	if not append: cancel(); candidates = []; candidate_page = 1; candidate_end = false; menu._reset_navigation()
	request("candidates", {"kind": kind, "q": candidate_q, "page": candidate_page + 1 if append else 1, "library_id": library_id})

func more() -> void:
	if busy: return
	if view == "scenes" and not end_reached and entries.size() < total:
		var next := query.duplicate(true); next.page = loaded_page + 1
		if server.get("provider") == "emby": next.start_index = entries.size() + _skipped_items
		request("browse", next)
	elif view in ["facets", "candidates"] and not candidate_end and candidates.size() < candidate_total: get_candidates(true)

## The poster wall keeps its drawn rows while scrolling (see LibraryMenu._recycled): only the line
## that scrolls in is drawn. Rebuilding the page at each line hitched on long libraries.
func recycles_rows() -> bool:
	return view == "scenes" and keyboard.is_empty() and not gallery.fixed() and not modal_open() \
		and not settings_open and detail_actions.is_empty()

func scroll_changed() -> void:
	if view not in ["scenes", "facets", "candidates"] or busy or menu._max_scroll() <= 0: return
	if menu.scroll >= menu._max_scroll() - 2.0: more()

func _navigate(section: String) -> void:
	history.clear(); labels.clear(); folder_path.clear(); keyboard = ""; candidate_q = ""; actor_name = ""
	query = {"page": 1, "q": "", "all_tags": true}
	if section == "home": open_home()
	elif shelf.active():
		shelf.remember_mode(section)
		query.mode = section
		browse()
	elif section in FILTER_NAMES:
		cancel(); kind = section; view = "facets"; get_candidates(); menu.refresh()
	else:
		if section == "folders": query.mode = "folders"; _folder_order()
		if section == "favorites":
			query.favorites = true
			# The stars of the whole server, also when pressed inside its film library.
			if emby_like(): library_id = ""
			if capabilities.get("favorite_scope", "local") != "server":
				cancel(); view = "scenes"; entries = favorites.get(str(server.id), []).duplicate(true); total = entries.size(); end_reached = true; menu._reset_navigation(); menu.refresh(); return
		browse()

func action(target: int) -> bool:
	if not menu.compact and not detail_actions.is_empty():
		if busy: return true
		if target == DELETE_FILE and detail_actions == "more" and can_delete_detail(): detail_actions = "confirm"
		elif target == CONFIRM_DELETE and detail_actions == "confirm": _confirm_delete(); return true
		elif target in [ACTION, DETAIL_MORE, CANCEL_DELETE]: detail_actions = ""
		menu.refresh(); return true
	if target == DETAIL_MORE and not busy and has_detail_actions():
		detail_actions = "more"; menu._drag.clear(); menu._fling = 0.0; menu.refresh(); return true
	if target < ACTION: return false
	if local.action(target): settings_open = false; return true
	if settings_open:
		if target in [ACTION, ACTION + 180, ACTION + 181]: settings_open = false
		elif target >= ACTION + 182 and target <= ACTION + 184:
			backdrop.mode = ["off", "static", "slideshow"][target - ACTION - 182]
			menu.setting_changed.emit("library_backdrop", backdrop.mode)
		elif target in [ACTION + 185, ACTION + 186, ACTION + 187]:
			var interval := Reports.DEFAULT_INTERVAL_MS if target == ACTION + 187 else report_interval_ms() + (-500 if target == ACTION + 185 else 500)
			menu.setting_changed.emit(Reports.INTERVAL_KEY, Reports.normalize_interval(interval))
		elif target == SKIP_BOOK_DETAILS and shelf.active():
			shelf.toggle_skip_details()
		elif target == shelf.stars.SYNC and shelf.active():
			shelf.stars.toggle_sync()
		elif target == AUTO_COVERS:
			artwork.auto_covers = not artwork.auto_covers
			menu.setting_changed.emit("autoplay_animated_covers", artwork.auto_covers)
		menu.refresh(); return true
	if target == ACTION + 180 and (view in ["servers", "home"] or (shelf.active() and view == "scenes")) and keyboard.is_empty():
		settings_open = true; gallery.capture.clear(); menu._drag.clear(); menu._fling = 0.0
		menu.refresh(); return true
	if sorting():
		if target in SORT_ACTIONS:
			var sort: String = SORTS[SORT_ACTIONS.find(target)]
			if sort in available_sorts(): sort_query.sort = sort
		elif sort_query.sort != "random" and target in [ACTION + 175, ACTION + 176]: sort_query.direction = "ASC" if target == ACTION + 175 else "DESC"
		elif target == ACTION + 11: _apply_sort(); return true
		elif target in [ACTION, ACTION + 4, ACTION + 177]: sort_query.clear()
		menu.refresh(); return true
	if target == ACTION + 19 and focused():
		sources_open = not sources_open; menu.refresh(); return true
	if media_content() and target in [ACTION + 160, ACTION + 161, ACTION + 162, ACTION + 163]:
		if target == ACTION + 163: set_display(scene_view(), (scene_size() + 1) % 3)
		else: set_display(["poster", "thumb", "list"][target - ACTION - 160])
		return true
	if not keyboard.is_empty(): return _keyboard_action(target)
	if shelf.active() and shelf.action(target): return true
	if people.action(target): return true
	if gallery.action(target): return true
	if target >= ACTION + 200 and target < ACTION + 200 + chips.size():
		var chip: Dictionary = chips[target - ACTION - 200]
		if chip.key == "unclassified": query.erase("unclassified")
		else: var ids: Array = query.get(chip.key, []).duplicate(); ids.erase(chip.id); query[chip.key] = ids
		browse(); return true
	if target >= ACTION + 100 and target < ACTION + 100 + _navigation().size():
		_navigate(_navigation()[target - ACTION - 100]); return true
	match target - ACTION:
		0: back()
		1, 14: cancel(); menu.account_panel.open("server", target == ACTION + 14)
		2: _remember(); keyboard = "search"; text = candidate_q if view in ["candidates", "facets"] else str(query.get("q", ""))
		3: _remember(); cancel(); view = "filters"; menu._reset_navigation()
		4:
			if view != "scenes" or busy or available_sorts().is_empty(): return true
			sort_query = {"sort": str(query.get("sort", "created_at")), "direction": str(query.get("direction", "DESC"))}
			menu._drag.clear(); menu._fling = 0.0
		6: more()
		7:
			if kind in capabilities.get("exclude_facets", []): exclude = not exclude
		8:
			if capabilities.get("tag_match_all", false): query.all_tags = not query.get("all_tags", true)
		9: keyboard = "save"; text = ""
		10: _remember(); cancel(); view = "saved"; menu._reset_navigation()
		11: _apply_filters()
		12:
			if busy: return true
			if view == "servers": load_servers()
			elif view == "home": open_home()
			elif view == "detail" and not detail.is_empty(): request("detail", {"scene_id": str(detail.id)})
			elif view == "book_info" and shelf.active() and not detail.is_empty(): shelf.request_info()
			elif view in ["facets", "candidates"]: get_candidates()
			elif loaded_page > 0 and entries.size() < total and not end_reached: more()
			else: browse()
		13: cancel(); view = "remove_servers"; menu._reset_navigation()
		15: _remember(); cancel(); view = "options"; menu._reset_navigation()
		17: _navigate("favorites")
		18:
			cancel(); menu.account_panel.close(); menu.account_panel.kind = "server"; menu.account_panel.start("server", str(server.get("provider", "")), str(server.get("id", "")))
	if target in [ACTION + 2, ACTION + 9]: _begin_text_input()
	menu.refresh(); return true

func _begin_text_input() -> void:
	menu.system_text_input.begin("media_server_search", text, 200, _draft_changed, _input_submitted, _input_cancelled)

func _draft_changed(value: String) -> void:
	if keyboard.is_empty(): return
	text = value; menu.refresh()

func _input_submitted(value: String) -> void:
	if keyboard.is_empty(): return
	text = value; _keyboard_action(ACTION + 26)

func _input_cancelled(value: String) -> void:
	if not keyboard.is_empty(): text = value; menu.refresh()

func _keyboard_action(target: int) -> bool:
	match target - ACTION:
		27: _begin_text_input()
		28, 29:
			var value := ""
			if target == ACTION + 28:
				value = text + (menu.platform.media_clipboard_text() if Methods.supports(menu.platform, "media_clipboard_text") else DisplayServer.clipboard_get())
			text = menu.SystemTextInput.clean(value, 200)
			if menu.system_text_input.active("media_server_search"): menu.system_text_input.set_text("media_server_search", text)
			else: _begin_text_input()
		25: keyboard = ""; if not history.is_empty(): history.pop_back()
		26:
			text = menu.system_text_input.finish("media_server_search", text)
			var purpose := keyboard; keyboard = ""
			if purpose == "save":
				if not text.strip_edges().is_empty():
					saved = saved.filter(func(item): return not (item is Dictionary and item.get("server_id") == server.get("id") and item.get("name") == text.strip_edges()))
					saved.append({"server_id": server.id, "name": text.strip_edges(), "query": query.duplicate(true), "labels": labels.duplicate(true)})
					saved.back().query.erase("random_seed")
					if saved.size() > 100: saved.pop_front()
					_save_filters()
			elif view in ["candidates", "facets"]: candidate_q = text; get_candidates()
			elif shelf.active() or people.listed() or groups_listed():
				query.q = text
				browse()
			else:
				query.q = text; query.erase("mode"); query.erase("parent_id"); folder_path.clear()
				# Words are looked for on the whole server, also from inside one of its libraries.
				if emby_like() and not text.strip_edges().is_empty(): library_id = ""; query.erase("collection_type")
				browse()
	if target == ACTION + 25: menu.system_text_input.cancel("media_server_search")
	menu.refresh(); return true

func _navigation() -> Array:
	return ["home"] + (["all"] if capabilities.get("all_items", true) else []) + capabilities.get("navigation", []).slice(0, 3)

func cover_node(row: Dictionary) -> Dictionary:
	var node: Dictionary = row.get("scene", row.get("container_node", row.get("person", {})))
	return display_node(node) if media_content() else node

func cover(row: Dictionary) -> Texture2D:
	return image_texture(cover_node(row))

func _image_request(node: Dictionary) -> Dictionary:
	var image: Dictionary = node.get("cover_image", {})
	if image.is_empty(): return {"scene_id": str(node.get("id", ""))}
	return {"scene_id": str(image.get("id", "")), "image_type": str(image.get("image_type", "Primary")), "image_index": int(image.get("image_index", 0)), "image_tag": str(image.get("image_tag", "")), "max_width": int(image.get("max_width", 512))}

func _request_image_key(value: Dictionary) -> String:
	var key := str(value.get("server_id", server.get("id", ""))) + "/" + str(value.get("scene_id", ""))
	if value.has("image_type"): key += "/" + JSON.stringify([value.image_type, value.get("image_index", 0), value.get("image_tag", ""), value.get("max_width", 512)])
	return key

## [node]'s cover, or null while it loads. Without [wait] a later arrival redraws the page (and a
## cover on disk decodes at once); with [wait] ({"fill": Callable(texture) -> Array, "picture":
## node}) the cover decodes on a worker and fills that picture in place.
func image_texture(node: Dictionary, wait: Dictionary = {}) -> Texture2D:
	if node.is_empty() or not node.get("has_cover", true): return null
	return _image_texture(_image_request(node), wait)

## File rows share the local server's cache and decode budget, without changing the active
## server or opening a video. A thumbnail-cache notification only needs a memory lookup.
func local_file_texture(image: Dictionary, wait: Dictionary) -> Texture2D:
	var req := _image_request({"cover_image": image})
	req.server_id = local.SERVER
	req.existing_only = true
	if not wait.is_empty(): wait.local_file = req
	return _image_texture(req, wait)

## A batch names just the freshly stored pictures. At the end of a pass check all remaining
## visible slots once, including the last partial batch and any concurrent server writes.
func local_covers_updated(added: Variant) -> void:
	if menu.section == menu.Section.MEDIA_SERVER:
		# Wake only visible local pictures already waiting for the next timed retry.
		for key in _cover_retry:
			if not str(key).begins_with(local.SERVER + "/"): continue
			if added is Array and _cover_retry[key].req.scene_id not in added: continue
			_cover_retry[key].at = 0
		return
	prune_home_waits()
	for key in _waiting:
		var req: Dictionary = _waiting[key][0].get("local_file", {})
		if req.is_empty() or covers.has(key) or textures.has(key): continue
		if added is Array and req.scene_id not in added: continue
		_cover_queue[key] = req
	_pump_covers(false)

func _image_texture(req: Dictionary, wait: Dictionary) -> Texture2D:
	if str(req.scene_id).is_empty(): return null
	var key := _request_image_key(req)
	if textures.has(key):
		if not _home_stats.is_empty(): _home_stats.cache_hits += 1
		var held: Texture2D = textures[key]
		textures.erase(key); textures[key] = held # Most recently used last.
		return held
	if req.get("existing_only", false) and wait.is_empty(): return null
	if covers.has(key):
		if wait.is_empty():
			var image := Image.new()
			if image.load(str(covers[key])) == OK: return _hold_texture(key, image)
			covers.erase(key)
		else:
			_wait_for(key, wait); _decode(key); return null
	_wait_for(key, wait)
	if (req.get("existing_only", false) or not failed_covers.has(key)) and not _cover_queue.has(key): _cover_queue[key] = req
	_pump_covers(false)
	return null

func _wait_for(key: String, wait: Dictionary) -> void:
	if wait.is_empty(): _redraw_keys[key] = true
	else:
		if not _waiting.has(key): _waiting[key] = []
		_waiting[key].append(wait)

## Dropping an offscreen card must not leave a queued download or a closure holding
## its old button. Let already running requests finish for the cache.
func prune_home_waits() -> void:
	for key in _waiting.keys():
		var live: Array = _waiting[key].filter(func(wait): return is_instance_valid(wait.picture))
		if not live.is_empty():
			_waiting[key] = live
			continue
		_waiting.erase(key)
		_cover_queue.erase(key)
		_cover_retry.erase(key)

## A revision can be missing on the server. Each live card chooses its own next
## variant, including cards sharing the same image with a different aspect ratio.
func _retry_home_picture(key: String) -> void:
	var waits: Array = _waiting.get(key, [])
	_waiting.erase(key)
	_prefetch.erase(key)
	var changed: Array = []
	for wait in waits:
		if not is_instance_valid(wait.picture) or not wait.picture.is_inside_tree() or not wait.has("fallback"): continue
		var alternate: Dictionary = wait.fallback.call()
		if alternate.is_empty() or failed_covers.has(_request_image_key(_image_request(alternate))): continue
		var ready := image_texture(alternate, wait)
		if ready: changed.append_array(wait.fill.call(ready))
	if not changed.is_empty(): menu._repainted(changed)

func _hold_texture(key: String, image: Image) -> Texture2D:
	var texture := ImageTexture.create_from_image(image)
	var pixels := texture.get_width() * texture.get_height()
	for held in textures.values(): pixels += held.get_width() * held.get_height()
	while not textures.is_empty() and (textures.size() >= TEXTURE_LIMIT or pixels > TEXTURE_PIXELS):
		var oldest: Variant = textures.keys()[0]
		pixels -= textures[oldest].get_width() * textures[oldest].get_height(); textures.erase(oldest)
	textures[key] = texture
	return texture

## A drawing site still shows the picture this key is for, or it is fetched ahead.
func _cover_wanted(key: String) -> bool:
	if _redraw_keys.has(key) or _prefetch.has(key): return true
	for wait in _waiting.get(key, []):
		if is_instance_valid(wait.picture) and wait.picture.is_inside_tree(): return true
	return false

## Sends queued cover requests, drawn pictures first and then (with [ahead]) the lines fetched
## ahead. A page being drawn queues its pictures before any line ahead may take a request.
func _pump_covers(ahead: bool = true) -> void:
	if not menu.visible or not menu.platform: return
	var sent := {}
	for value in pending.values():
		if value.action == "cover": sent[_request_image_key(value)] = true
	if sent.size() >= COVER_REQUESTS: return
	for source: Dictionary in ([_cover_queue, _prefetch] if ahead else [_cover_queue]):
		for key in source.keys():
			if sent.size() >= COVER_REQUESTS: return
			var req: Dictionary = source[key]
			# The file can become ready while the reply to an earlier miss is in flight.
			if sent.has(key) and req.get("existing_only", false): continue
			if source == _cover_queue: _cover_queue.erase(key)
			if sent.has(key) or covers.has(key) or textures.has(key) or not _cover_wanted(key): continue
			if failed_covers.has(key) and not req.get("existing_only", false): continue
			request("cover", req); sent[key] = true
	if not ahead or _home_preloads.is_empty(): return
	# Disk hits also go through this budget. Never submit an entire page of
	# speculative decodes ahead of a newly visible picture.
	for key in _home_preloads.keys():
		if textures.has(key) or failed_covers.has(key) or _waiting.has(key) or _decoding.has(key):
			_home_preloads.erase(key)
		elif covers.has(key):
			if _decoding.size() >= HOME_PRELOAD_LIMIT: continue
			_home_preloads.erase(key)
			_decode(key)
		elif sent.size() < HOME_PRELOAD_LIMIT and not sent.has(key):
			request("cover", _home_preloads[key])
			sent[key] = true

func _cover_arrived(key: String) -> void:
	if _waiting.has(key) or _prefetch.has(key): _decode(key)
	if _redraw_keys.has(key): _refresh_due = true

func _decode(key: String) -> void:
	if _decoding.has(key) or not covers.has(key): return
	_decoding[key] = WorkerThreadPool.add_task(_decode_task.bind(key, str(covers[key])), false, "Media server cover")

func _decode_task(key: String, path: String) -> void:
	var image := Image.new()
	var loaded := image.load(path) == OK
	_decode_lock.lock(); _decoded[key] = image if loaded else null; _decode_lock.unlock()

## Each frame: finished decodes become textures and fill their pictures; a page whose covers can
## only appear by redrawing redraws once.
func poll() -> void:
	shelf.stars.poll()
	if not _home_stats.is_empty(): _sample_home_frame()
	if not _home_parsing.is_empty(): _poll_home_parsing()
	if shelf.awaiting_return: shelf.poll_return()
	gallery.tick()
	if not _cover_retry.is_empty():
		var now := Time.get_ticks_msec()
		for key in _cover_retry.keys():
			if int(_cover_retry[key].at) > now: continue
			var req: Dictionary = _cover_retry[key].req; _cover_retry.erase(key)
			if (_waiting.has(key) or _redraw_keys.has(key)) and _cover_wanted(key) and not _cover_queue.has(key): _cover_queue[key] = req
	if not _cover_queue.is_empty() or not _prefetch.is_empty() or not _home_preloads.is_empty(): _pump_covers()
	var made := 0
	for key in _decoding.keys():
		if made >= DECODES_PER_FRAME: break
		var task: int = _decoding[key]
		if not WorkerThreadPool.is_task_completed(task): continue
		WorkerThreadPool.wait_for_task_completion(task); _decoding.erase(key)
		_decode_lock.lock(); var image: Variant = _decoded.get(key); _decoded.erase(key); _decode_lock.unlock()
		_prefetch.erase(key)
		if not covers.has(key):
			# Cache clearing invalidates the old task. A synchronous reader can also
			# have removed a missing file and started a fresh request for this key.
			if not _cover_queue.has(key) and not _cover_retry.has(key) and not pending.values().any(func(req): return req.action == "cover" and _request_image_key(req) == key):
				_waiting.erase(key)
			continue
		if image == null:
			covers.erase(key)
			if emby_home() and not _redraw_keys.has(key):
				if not _cover_wanted(key): continue
				if not _home_stats.is_empty(): _home_stats.cover_failures += 1
				failed_covers[key] = true
				_retry_home_picture(key)
			else: _waiting.erase(key)
			continue
		made += 1
		# A page that cannot wait may have loaded it meanwhile.
		_fill(key, textures[key] if textures.has(key) else _hold_texture(key, image))
	if _refresh_due and menu.visible:
		_refresh_due = false; menu.refresh()

func _fill(key: String, texture: Texture2D) -> void:
	var waits: Array = _waiting.get(key, []); _waiting.erase(key)
	if _redraw_keys.has(key): _refresh_due = true; return
	var changed: Array = []
	for wait in waits:
		if not is_instance_valid(wait.picture) or not wait.picture.is_inside_tree(): continue
		changed.append_array(wait.fill.call(texture))
	if not changed.is_empty(): menu._repainted(changed)

## Waiting pictures belong to the page being replaced.
func _forget_cover_slots() -> void:
	_waiting.clear(); _redraw_keys.clear(); _cover_queue.clear()

## Shows [texture] on [picture] fitted to [area]; image-led cards lift on hover. Returns the nodes
## that changed, the hidden placeholder [mark] included.
func show_cover(picture: MeshInstance3D, texture: Texture2D, area: Vector2, node: Dictionary, button: Dictionary = {}, mark: Node3D = null, eye: Dictionary = {}) -> Array:
	var material = menu._material(Color.WHITE, 12); material.albedo_texture = texture
	picture.material_override = material; _fit_picture(picture, texture, area)
	if not button.is_empty():
		gallery.style_hover_picture(picture, node, button)
		# An animated original of a stereo frame plays the same eye its still shows.
		if not eye.is_empty() and not button.get("artwork", {}).is_empty(): button.artwork.eye = eye
	var changed: Array = [picture]
	if is_instance_valid(mark): mark.visible = false; changed.append(mark)
	return changed

## [image_texture] for a picture drawn now: shows the cover if it is ready, otherwise fills
## [picture] in place when it arrives. [mark] draws the placeholder shown meanwhile.
func cover_picture(picture: MeshInstance3D, node: Dictionary, area: Vector2, button: Dictionary = {}, mark: Callable = Callable(), eye: Dictionary = {}, home_mode := "") -> bool:
	var placeholder: Array = [null]
	var selected := [node]
	var fill := func(texture: Texture2D) -> Array:
		var changed := show_cover(picture, gallery.eye_texture(texture, eye), area, selected[0], button, placeholder[0], eye)
		for item in changed: menu._apply_overlay_node(item)
		return changed
	var wait := {"fill": fill, "picture": picture}
	if not home_mode.is_empty():
		wait.fallback = func() -> Dictionary:
			selected[0] = display_node(node, home_mode)
			return selected[0]
	var texture := image_texture(node, wait)
	if texture:
		show_cover(picture, gallery.eye_texture(texture, eye), area, node, button, null, eye); return true
	if mark.is_valid(): placeholder[0] = mark.call()
	return false

func prioritize_covers() -> void:
	var nodes: Array = []
	var ahead: Array = []
	if gallery.fixed(): nodes = gallery.priority_nodes()
	elif view == "home" or (view == "scenes" and (grid() or media_content())):
		var cols: int = menu._cols()
		var first: int = menu._first_line() * cols
		var drawn: int = menu._drawn_slots()
		for row in menu.rows.slice(first, first + drawn):
			var node: Dictionary = row.get("scene", row.get("container_node", {}))
			if not node.is_empty(): nodes.append(node)
		# One line above and two below the drawn window load ahead of the scroll.
		if view == "scenes":
			for row in menu.rows.slice(maxi(0, first - cols), first) + menu.rows.slice(first + drawn, first + drawn + 2 * cols):
				var node: Dictionary = row.get("scene", row.get("container_node", {}))
				if not node.is_empty(): ahead.append(node)
	elif view in ["detail", "metadata", "book_info"] and not detail.is_empty(): nodes.append(detail)
	var visible_keys: Array = nodes.map(func(node): return _request_image_key(_image_request(display_node(node) if media_content() else node)))
	if emby_home(): visible_keys.append_array(_home_preloads.keys())
	_home_preloads.clear()
	var visible_folders: Array = nodes.map(func(node): return str(node.get("id", ""))) if movie_folders() else []
	_prefetch.clear()
	for node in ahead:
		var shown: Dictionary = display_node(node) if media_content() else node
		if not shown.get("has_cover", true): continue
		var req := _image_request(shown)
		if str(req.scene_id).is_empty(): continue
		var key := _request_image_key(req)
		if textures.has(key) or failed_covers.has(key): continue
		_prefetch[key] = req
		if covers.has(key): _decode(key)
	for id in pending.keys():
		var req: Dictionary = pending[id]
		if (req.action == "cover" and _request_image_key(req) not in visible_keys and not _prefetch.has(_request_image_key(req))) or (req.action == "folder_artwork" and str(req.scene_id) not in visible_folders):
			if menu.platform: menu.platform.media_server_cancel(int(id))
			pending.erase(id)
	for node in nodes: _request_folder_artwork(node)

## Card plans are replaced as a unit and drained after live pictures and the banner.
func preload_cover(node: Dictionary, home_card := false) -> void:
	if node.is_empty() or not node.get("has_cover", true): return
	var req := _image_request(node)
	if str(req.scene_id).is_empty(): return
	var key := _request_image_key(req)
	if textures.has(key) or failed_covers.has(key): return
	if home_card:
		if not _waiting.has(key) and not _decoding.has(key) and not _prefetch.has(key) and not _cover_retry.has(key):
			_home_preloads[key] = req
		return
	_prefetch[key] = req
	if covers.has(key): _decode(key)
	else: _pump_covers()

## Whether [node]'s cover can show without waiting (loaded, or known to be missing).
func cover_ready(node: Dictionary) -> bool:
	var key := _request_image_key(_image_request(node))
	return textures.has(key) or failed_covers.has(key)

## A home "Latest" row's "All": the library, newest first.
func open_latest(library: Dictionary) -> void:
	if shelf.active():
		_remember()
		query = library.get("shelf",{}).duplicate(true)
		query.q = ""
		browse()
		return
	_remember(); library_id = str(library.get("id", "")); actor_name = ""; labels.clear(); folder_path.clear()
	query = {"page": 1, "q": "", "mode": "library", "collection_type": str(library.get("collection_type", "")), "sort": "created_at", "direction": "DESC"}
	if local.active(): _folder_order()
	browse(); menu.refresh()

## A series or folder from a home row opens inside its library.
func open_container(node: Dictionary, library: String) -> void:
	if not library.is_empty(): library_id = library
	choose({"container_node": node})

## Rows scrolled in or out without a page redraw (recycled poster wall).
func rows_moved() -> void:
	prioritize_covers(); _pump_covers()

func _fit_picture(picture: MeshInstance3D, texture: Texture2D, area: Vector2) -> void:
	var size := texture.get_size()
	if size.x <= 0 or size.y <= 0: return
	# Home and detail row cards fill their frame, cropping the centre (Emby's cards do the same).
	var parent := picture.get_parent()
	if parent and parent.has_meta("cover_fill") and picture.material_override is BaseMaterial3D:
		picture.set_meta("cover_fill", true); picture.mesh.size = area
		ArtworkTrack.apply_fill(picture.material_override, size, area); return
	picture.mesh.size = size * minf(area.x / size.x, area.y / size.y)

func tile(target: int, row: Dictionary, center: Vector2) -> void:
	if media_content():
		_media_tile(target, row, center); return
	menu._button(target, "", center, Vector2(0.30, 0.27), true, "", false, menu._list)
	var node: MeshInstance3D = menu._buttons.back().node
	var picture: MeshInstance3D = menu._quad(Vector2(0.278, 0.192), Vector3(0, 0.026, 0.003), menu.TILE, 12); node.add_child(picture)
	var mark := func() -> Node3D:
		var glyph: MeshInstance3D = menu._icon(str(row.get("icon", "video")), Vector3(0, 0.026, 0.006), 0.14 if row.has("server_account") else 0.064, menu.MUTED, node)
		# Keep the mark above the picture panel in the ordered transparent UI pass.
		glyph.material_override.render_priority = 13
		return glyph
	cover_picture(picture, cover_node(row), Vector2(0.278, 0.192), menu._buttons.back(), mark)
	var title: Label3D = menu._label(menu._fit_title(str(row.title), "", 0.265, 22), Vector3(0, -0.087, 0.006), 22, node)
	if title.text != str(row.title): menu._tips[target] = str(row.title)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var info: Dictionary = menu.Presentation.info(row, menu.catalog)
	var metadata := str(row.get("detail", ""))
	if view == "scenes": metadata = str(info.card_detail)
	var meta: Label3D = menu._label(menu._fit_title(metadata, "", 0.265, 16), Vector3(0, -0.119, 0.006), 16, node); meta.modulate = menu.MUTED
	menu._progress_on(node, float(info.ratio), Vector2(0, -0.068), 0.265)

func _media_tile(target: int, row: Dictionary, center: Vector2) -> void:
	var size := tile_size()
	menu._button(target, "", center, size, true, "", false, menu._list)
	var card: MeshInstance3D = menu._buttons.back().node
	var words := _tile_words()
	var area := size - Vector2(0.016, 0.125 if shelf.active() else words)
	var picture: MeshInstance3D = menu._quad(area, Vector3(0, 0.051 if shelf.active() else (words - 0.013) / 2, 0.004), menu.TILE, 12); card.add_child(picture)
	cover_picture(picture, cover_node(row), area, menu._buttons.back(),
		func() -> Node3D: return people.monogram(row, Vector2(0, 0.026), card) if row.has("person") else menu._icon(str(row.get("icon", "video")), Vector3(0, 0.026, 0.006), 0.055, menu.MUTED, card))
	if shelf.active():
		shelf.tile(card,target,cover_node(row),size)
		return
	var wide := wide_covers()
	var title_size := 22 if wide else 20
	var title: Label3D = menu._label(menu._fit_title(str(row.title), "", size.x - 0.025, title_size), Vector3(0, -size.y / 2 + (0.046 if wide else 0.034), 0.006), title_size, card)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var info: Dictionary = menu.Presentation.info(row, menu.catalog)
	var meta_size: int = menu.TEXT_AUX if wide else 14
	var meta: Label3D = menu._label(menu._fit_title(str(info.card_detail), "", size.x - 0.025, meta_size), Vector3(0, -size.y / 2 + (0.017 if wide else 0.012), 0.006), meta_size, card); meta.modulate = menu.MUTED
	menu._progress_on(card, float(info.ratio), Vector2(0, -size.y / 2 + words - 0.015), size.x - 0.024)
	if title.text != str(row.title): menu._tips[target] = str(row.title)

## [most] is how many lines the caller shows; it gets one more when the text goes on.
func wrapped_lines(value: String, width: float, size: int, most := 0) -> Array[String]:
	return LineWrap.lines(value, width, menu.text_width.bind(size), most)

func media_row(target: int, row: Dictionary, center: Vector2) -> void:
	menu._button(target, "", center, Vector2(menu._media_span().y, 0.112), true, "", false, menu._list)
	var card: MeshInstance3D = menu._buttons.back().node
	var reach: float = menu._media_reach()
	if shelf.active():
		shelf.stars.star_button(shelf.stars.STAR_ROW+target-menu.ROW_BASE,cover_node(row),center+Vector2(0.64+reach,0),menu._list)
	gallery._picture(display_node(row.get("scene", row.get("container_node", {})), "list"), Vector2(-0.62 - reach, 0), Vector2(0.085, 0.098), card)
	var name := str(row.get("title", "")).strip_edges()
	if name.is_empty(): name = filename(row)
	var room := 1.19 + reach * 2.0
	var lines := wrapped_lines(name, room, 20, 2)
	if lines.size() > 2: lines[1] = menu._fit_title(lines[1] + "…", "", room, 20)
	var title: Label3D = menu._label("\n".join(lines.slice(0, 2)), Vector3(-0.555 - reach, 0.044, 0.007), 20, card)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	var info: Dictionary = shelf.info(cover_node(row)) if shelf.active() else menu.Presentation.info(row, menu.catalog)
	var meta: Label3D = menu._label(menu._fit_title(str(info.subtitle), "", 1.18 + reach * 2.0, 14), Vector3(-0.555 - reach, -0.039, 0.007), 14, card)
	meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; meta.modulate = menu.MUTED
	menu._progress_on(card, float(info.ratio), Vector2(0.04, -0.052), 1.22 + reach * 2.0)
	if lines.size() > 2:
		var original := filename(row)
		menu._tips[target] = name + ("\n" + original if not original.is_empty() and original != name else "")

func draw() -> void:
	if focused() and menu._sources_key(): _draw_sources_button()
	_forget_cover_slots()
	if not keyboard.is_empty():
		_home_preloads.clear()
		_draw_keyboard()
		return
	prioritize_covers()
	var top: float = 0.62 if focused() else 0.46
	var back_x: float = menu._media_back_x() if focused() else menu._back_x()
	# The list of servers is a page of its own: the modern layout heads it like any other source.
	var headed: bool = view == "servers" and not focused() and menu._draw_page_title(str(server.get("name", I18n.t("Media servers"))))
	if not headed: menu._button(ACTION, "", Vector2(back_x, top), Vector2(0.09, 0.07), view != "servers", "up"); menu._style_action(menu._buttons.back())
	var management := view in ["servers", "remove_servers", "confirm_remove"]
	var caption := I18n.t("Remove server") if view in ["remove_servers", "confirm_remove"] else str(server.get("name", I18n.t("Media servers")))
	var heading_x: float = back_x + (0.08 if focused() else 0.09)
	var heading_width := 0.64 if view == "servers" else (0.73 if focused() else 0.77)
	if shelf.active() and not management:
		heading_width -= 0.18
		if shelf.stars.listed(): caption = I18n.t("Favorites") + " · " + caption
		elif query.get("sample",false): caption = I18n.t("Random") + " · " + caption
	if people.tabbed(): caption = I18n.t("Favorites") + " · " + caption
	if not management:
		menu._icon(menu.Icons.provider(str(server.get("provider", "")), "media_library"), Vector3(heading_x + 0.025, top, 0.004), 0.055, UiTheme.color("provider_ink"))
		heading_x += 0.070; heading_width -= 0.070
		if local.active(): heading_width = 0.125 - heading_x # Leave a gap before the view switch.
	var heading: Label3D = menu._label("" if headed else menu._fit_title(caption, "", heading_width, 22), Vector3(heading_x, top, 0.004), 22); heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if menu._modern_finish(): heading.font = menu.ui_bold_font()
	var tools: int = menu._buttons.size()
	if view == "servers":
		for item in [[1, "plus"], [14, "edit"], [12, "refresh"], [13, "trash"], [180, "settings"]]: menu._button(ACTION + item[0], "", Vector2(0.31 + (0.12 * ([1, 14, 12, 13, 180].find(item[0]))), 0.46), Vector2(0.09, 0.07), not busy or int(item[0]) in [1, 14, 180], item[1])
		if headed: menu._pack_tools(menu._buttons.slice(-5), 0.0)
		menu._tips[ACTION + 180] = I18n.t("Settings")
	elif not management:
		if local.active(): local.draw_header(top)
		if focused() and (view == "home" or (shelf.active() and view == "scenes")):
			menu._button(ACTION + 180, "", Vector2(0.91, top), Vector2(0.09, 0.07), true, "settings"); menu._tips[ACTION + 180] = I18n.t("Settings")
		if (not shelf.active() or (not shelf.fixed_order() and view in ["home","scenes"])) and (capabilities.get("search", true) or query.get("favorites", false) or view in ["facets", "candidates"]): menu._button(ACTION + 2, "", Vector2(0.55, top), Vector2(0.09, 0.07), view != "filters", "search")
		if shelf.active():
			shelf.draw_header(top)
			if shelf.skip_details() and view in ["home","scenes"]:
				menu._button(ACTION + 17, "", Vector2(0.67, top), Vector2(0.09,0.07), not busy, "info")
				menu._lit(shelf.inspecting)
				menu._tips[ACTION + 17] = I18n.t("Show book details")
		else: menu._button(ACTION + 17, "", Vector2(0.67, top), Vector2(0.09, 0.07), not busy and view != "filters", "heart"); menu._lit(people.tabbed()); menu._tips[ACTION + 17] = I18n.t("Favorites" if capabilities.get("favorite_scope", "local") == "server" else "On-device favorites")
		menu._button(ACTION + 15, "", Vector2(0.79, top), Vector2(0.09, 0.07), view != "filters", "more"); menu._tips[ACTION + 15] = I18n.t("Server options")
		menu._style_tools(menu._buttons.slice(tools))
		var tabs: Array = [] if view in ["detail", "picture", "overview", "versions"] and capabilities.get("artwork", false) else _navigation()
		for i in tabs.size():
			var name: String = {"home": "Home", "all": "All", "folders": "Folders"}.get(tabs[i], FILTER_NAMES.get(tabs[i], tabs[i]))
			if shelf.active(): name = shelf.TABS.get(tabs[i],name)
			menu._button(ACTION + 100 + i, I18n.t(name), Vector2(-0.37 - (menu._media_reach() if focused() else 0.0) + i * 0.263, 0.49 if focused() else 0.345), Vector2(0.25, 0.063), view != "filters")
			menu._lit((view == "home" and tabs[i] == "home") or (view == "scenes" and tabs[i] == (shelf.selected_tab() if shelf.active() else ("folders" if query.get("mode", "") == "folders" else "" if people.tabbed() or groups_listed() else "all"))) or (view == "facets" and tabs[i] == kind))
		if not tabs.is_empty(): menu._style_tabs(menu._buttons.slice(-tabs.size()), true)
		if media_content() and people.tabbed(): people.draw_tabs()
		elif media_content() and people.shown(): people.draw_person()
		elif view not in ["detail", "overview"] or not capabilities.get("artwork", false): _draw_context()
	chips = []
	for category in FILTER_NAMES:
		for prefix in ["", "exclude_"]:
			for id in query.get(prefix + category, []): chips.append({"key": prefix + category, "id": id, "label": ("− " if prefix != "" else "") + str(labels.get(category + "/" + id, id))})
	if query.has("unclassified"): chips.append({"key": "unclassified", "id": "", "label": I18n.t("Uncategorized")})
	if view == "scenes" and not people.listed():
		if media_content():
			for i in 3:
				menu._button(ACTION + 160 + i, "", Vector2(0.33 + menu._media_reach() + i * 0.1, 0.365), Vector2(0.085, 0.065), true, (["book","image","list"] if shelf.active() else ["poster", "image", "list"])[i]); menu._lit(scene_view() == ["poster", "thumb", "list"][i]); menu._tips[ACTION + 160 + i] = I18n.t(["Books" if shelf.active() else "Poster view", "Thumbnail view", "List view"][i])
				if scene_view() == ["poster", "thumb", "list"][i]:
					var node: MeshInstance3D = menu._buttons.back().node
					node.material_override.set_shader_parameter("surface_color", menu.SELECTED)
					if not menu._modern_finish(): node.add_child(menu._quad(Vector2(0.028, 0.003), Vector3(0, -0.025, 0.006), menu.ACCENT, 14))
			menu._group_filters(menu._buttons.slice(-3))
			menu._button(ACTION + 163, I18n.t(["Small", "Medium", "Large"][scene_size()]), Vector2(0.655 + menu._media_reach(), 0.365), Vector2(0.14, 0.065), scene_view() != "list")
			menu._tips[ACTION + 163] = I18n.t("Poster size")
			menu._style_action(menu._buttons.back())
		else: menu.draw_view_modes(0.245, 0.44)
		menu._button(ACTION + 3, "", Vector2(0.81 + menu._media_reach() if media_content() else 0.79, 0.365 if media_content() else 0.245), Vector2(0.08, 0.06), not busy and (not shelf.active() or not shelf.fixed_order()), "filter"); menu._style_action(menu._buttons.back()); menu._tips[ACTION + 3] = I18n.t("Filters")
		if shelf.active() and shelf.stars.listed():
			for i in 2:
				menu._button(ACTION+85+i,I18n.t(["Book series","Individual books"][i]),Vector2(-0.27-menu._media_reach()+i*0.34,0.365),Vector2(0.32,0.065))
				menu._lit(query.starred == ["series","books"][i])
		elif shelf.active() and query.get("sample",false):
			menu._button(ACTION+91,I18n.t("Random batch"),Vector2(0.045+menu._media_reach(),0.365),Vector2(0.37,0.065),not busy)
		elif not group_opened():
			menu._button(ACTION + 4, sort_caption(true) if media_content() else "", Vector2(0.045 + menu._media_reach() if media_content() else 0.68, 0.365 if media_content() else 0.245), Vector2(0.37, 0.065) if media_content() else Vector2(0.08, 0.06), not busy and not available_sorts().is_empty(), "" if media_content() else "sort")
			if media_content(): menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
			menu._style_action(menu._buttons.back())
			menu._tips[ACTION + 4] = I18n.t("Sort") + " · " + sort_caption()
		for i in mini(3, chips.size()): menu._button(ACTION + 200 + i, menu._fit_title(str(chips[i].label), "", 0.32, 14) + " ×", Vector2(-0.27 + i * 0.42, -0.595 if media_content() else -0.435), Vector2(0.40, 0.055))
	if view == "candidates":
		if kind in capabilities.get("exclude_facets", []): menu._button(ACTION + 7, I18n.t("Exclude" if exclude else "Include"), Vector2(0.1, -0.44), Vector2(0.24, 0.065))
		if kind == "tags" and capabilities.get("tag_match_all", false): menu._button(ACTION + 8, I18n.t("Match all" if query.get("all_tags", true) else "Match any"), Vector2(0.40, -0.44), Vector2(0.30, 0.065))
	if view in ["scenes", "facets", "candidates"]:
		var count := candidate_total if view in ["facets", "candidates"] else total; var loaded := candidates.size() if view in ["facets", "candidates"] else entries.size()
		var bottom: float = -0.655 if media_content() else -0.515
		var has_more := not candidate_end if view in ["facets", "candidates"] else not end_reached
		var tally: Label3D = menu._label("%d+" % loaded if total_open and has_more else "%d / %d" % [loaded, loaded if total_open else count], Vector3(-0.36, bottom, 0.004), 15)
		if menu._modern_finish():
			tally.position.x = menu._media_span().x if focused() else menu._footer_left()
			tally.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; menu.set_label_size(tally, menu.TEXT_AUX)
		var foot: int = menu._buttons.size()
		if loaded < count and has_more: menu._button(ACTION + 6, I18n.t("More"), Vector2(0.73, bottom), Vector2(0.18, 0.065), not busy); menu._style_action(menu._buttons.back())
		if view == "scenes" and not (shelf.active() and (shelf.stars.listed() or query.get("sample",false))):
			menu._button(ACTION + 9, "", Vector2(0.52, bottom), Vector2(0.08, 0.065), not busy, "bookmark_add"); menu._tips[ACTION + 9] = I18n.t("Save search"); menu._style_action(menu._buttons.back())
		menu._align_end(menu._buttons.slice(foot))
	if view in ["filters", "candidates"]:
		# Without the large panel the last candidate reaches a little lower.
		menu._button(ACTION + 11, I18n.t("Apply"), Vector2(0.55, -0.345 if view == "filters" or focused() else -0.355), Vector2(0.30, 0.065)); menu._style_action(menu._buttons.back())
	if not menu.status.is_empty() and menu.status != "Server authentication required":
		menu._label(I18n.t(menu.status), Vector3(0.15, -0.57, 0.004), 15)
		if not busy and menu.status != "File deleted": menu._button(ACTION + 12, "", Vector2(0.79, -0.565), Vector2(0.08, 0.06), true, "refresh")
	if menu.status == "Server authentication required" and not management:
		_draw_sign_in_required()
	elif view == "book_info" and shelf.active(): shelf.draw_info()
	elif gallery.home():
		gallery.draw_home()
		if not _home_stats.is_empty():
			_home_stats.draws += 1
			_home_stats.libraries = home_data.get("libraries", []).size()
			_home_stats.latest_rows = home_data.get("latest", []).size()
			var cards := 0
			for strip in gallery.home_page.strips.values(): cards += strip.cards.size()
			_home_stats.cards = cards
	elif gallery.rich_detail() and not detail.is_empty(): gallery.draw_detail()
	elif view == "picture": gallery.draw_picture()
	elif view == "overview": gallery.draw_overview()
	elif view == "home": _draw_home()
	elif view == "filters": _draw_filters()
	elif view in ["detail", "metadata"] and not detail.is_empty(): _draw_detail()
	else:
		menu._draw_rows()
		people.draw_hint()
	if sorting(): _draw_sort()
	elif settings_open: _draw_settings()
	elif not detail_actions.is_empty() and not menu.compact: _draw_detail_actions()

func _draw_detail_actions() -> void:
	var wording := _delete_wording()
	if detail_actions == "more":
		if can_delete_detail():
			_dialog_panel(Vector2(0.50, 0.13), Vector2(0.62, 0.005), CANCEL_DELETE)
			_dialog_button(DELETE_FILE, I18n.t(wording[0]), Vector2(0.62, 0.005), Vector2(0.44, 0.075), false, "trash")
		else:
			_dialog_panel(Vector2(0.87, 0.26), Vector2(0.26, 0.015), CANCEL_DELETE)
			var reason := I18n.t("Emby did not say which files it would delete.") + "\n" + I18n.t("Please delete it on the Emby web page.")
			match str(detail.get("delete_refused", "")):
				"outside": reason = I18n.t("Emby would also delete files outside this video's folder.")
				"part": reason = I18n.t("This video has several parts and Emby would delete only one.")
			var label: Label3D = menu._label(reason, Vector3(0.23, 0.0, 0.043), 18)
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.width = 0.70 / label.pixel_size
			label.render_priority = 32
			_dialog_button(CANCEL_DELETE, "", Vector2(0.65, 0.095), Vector2(0.055, 0.055), false, "close")
		return
	var plan: Dictionary = detail.get("delete_plan", {})
	var names: Array = plan.get("names", [])
	var shown: Array = names.slice(0, DELETE_NAMES)
	var hidden := int(plan.get("count", names.size())) - shown.size()
	var extra := maxi(0, shown.size() + (1 if hidden > 0 else 0) - 1) * 0.045
	_dialog_panel(Vector2(1.02, 0.39 + extra), Vector2(0.12, 0.04), CANCEL_DELETE)
	var y := 0.17 + extra / 2
	var lines := [[I18n.t(wording[0]), y, 22], [EpisodeLabel.full(detail), y - 0.07, 19]]
	y -= 0.125
	for name in shown: lines.append([str(name), y, 16]); y -= 0.045
	if hidden > 0: lines.append([I18n.t("and %d more") % hidden, y, 16]); y -= 0.045
	lines.append([I18n.t(wording[1]), y - 0.01, 16])
	for line in lines:
		var label: Label3D = menu._label(menu._fit_title(line[0], "", 0.91, line[2]), Vector3(0.12, line[1], 0.043), line[2]); label.render_priority = 32
	var foot := -0.095 - extra / 2
	_dialog_button(CANCEL_DELETE, I18n.t("Cancel"), Vector2(-0.11, foot), Vector2(0.38, 0.065), false, "", not busy)
	_dialog_button(CONFIRM_DELETE, I18n.t("Delete"), Vector2(0.35, foot), Vector2(0.38, 0.065), false, "trash", not busy)

func report_interval_ms() -> int:
	var preferences: Dictionary = menu.settings_provider.call() if menu.settings_provider.is_valid() else {}
	return Reports.normalize_interval(preferences.get(Reports.INTERVAL_KEY, Reports.DEFAULT_INTERVAL_MS))

func _draw_settings() -> void:
	_dialog_panel(Vector2(1.02, 0.79), Vector2(0.12, -0.05), ACTION + 181)
	var title: Label3D = menu._label(I18n.t("Settings"), Vector3(-0.325, 0.25, 0.043), 21)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.render_priority = 32
	_dialog_button(ACTION + 181, "", Vector2(0.56, 0.25), Vector2(0.06, 0.06), false, "close")
	if shelf.active():
		_draw_settings_toggle(SKIP_BOOK_DETAILS, I18n.t("Skip book details"), 0.14, shelf.skip_details())
		var private_store: bool = menu.collections.store and menu.collections.store.protected
		_draw_settings_toggle(shelf.stars.SYNC,I18n.t("Sync Komga favorites"),0.035,shelf.stars.enabled(str(server.id)))
		if private_store and not shelf.stars.enabled(str(server.id)): menu._buttons.back().enabled = false
		var hint := I18n.t("Protected favorites stay on this device" if private_store else "Saves IDs to Komga. Server admins may see them.")
		var notice: Label3D = menu._label(hint,Vector3(-0.325,-0.046,0.043),14)
		notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; notice.render_priority = 32
	else:
		var interval := report_interval_ms()
		var label: Label3D = menu._label(I18n.t("Playback report interval"), Vector3(-0.325, 0.14, 0.043), 18)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.render_priority = 32
		_dialog_button(ACTION + 185, "−", Vector2(-0.28, 0.035), Vector2(0.09, 0.08), false, "", interval > 500)
		var value: Label3D = menu._label(I18n.t("%.1f s") % (interval / 1000.0), Vector3(0.08, 0.035, 0.043), 23)
		value.render_priority = 32
		_dialog_button(ACTION + 186, "+", Vector2(0.44, 0.035), Vector2(0.09, 0.08), false, "", interval < 20000)
		_dialog_button(ACTION + 187, "", Vector2(0.56, 0.035), Vector2(0.06, 0.06), false, "refresh", interval != Reports.DEFAULT_INTERVAL_MS)
		menu._tips[ACTION + 187] = I18n.t("Reset")
	var background: Label3D = menu._label(I18n.t("Library background"), Vector3(-0.325, -0.12, 0.043), 18)
	background.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; background.render_priority = 32
	for i in 3:
		_dialog_button(ACTION + 182 + i, I18n.t(["Off", "Still image", "Slideshow"][i]), Vector2(-0.19 + i * 0.31, -0.23), Vector2(0.29, 0.08), backdrop.mode == ["off", "static", "slideshow"][i])
	_draw_settings_toggle(AUTO_COVERS, I18n.t("Auto-play animated covers"), -0.366, artwork.auto_covers)

func _draw_settings_toggle(target: int, caption: String, y: float, selected: bool) -> void:
	if menu._modern_finish():
		# One row, all of it the switch.
		_dialog_button(target, menu._fit_title(caption, "", 0.74, 18), Vector2(0.12, y), Vector2(0.93, 0.085), false, "switch_on" if selected else "switch_off")
		var row: Dictionary = menu._buttons.back()
		row.caption_grown = true
		var name: Label3D = row.node.get_child(0); var mark: MeshInstance3D = row.node.get_child(1)
		name.position = Vector3(-0.445, 0, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		mark.position = Vector3(0.415, 0, 0.004); mark.mesh.size = Vector2.ONE * 0.075
		mark.material_override.albedo_color = menu.ACCENT if selected else menu.MUTED
		return
	var label: Label3D = menu._label(caption, Vector3(-0.325, y, 0.043), 18)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.render_priority = 32
	_dialog_button(target, I18n.t("On" if selected else "Off"), Vector2(0.45, y), Vector2(0.20, 0.08), selected)

func _draw_sources_button() -> void:
	menu._button(ACTION + 19, "", Vector2(-0.59, 0.62), Vector2(0.16, 0.07), true, "menu")
	menu._lit(sources_open); menu._tips[ACTION + 19] = I18n.t("Main menu")
	if sources_open: menu._buttons.back().node.material_override.set_shader_parameter("surface_color", menu.SELECTED)

func _dialog_panel(size: Vector2, center: Vector2, dismiss: int) -> void:
	for button in menu._buttons: button.enabled = false
	var dim: MeshInstance3D = menu._quad(menu._backdrop.mesh.size, menu._backdrop.position + Vector3(0, 0, 0.02), Color(0, 0, 0, 0.15), 24)
	# UI plates become opaque in compositor captures; the dimmer must retain its alpha.
	dim.material_override = menu._material(Color(0, 0, 0, 0.15), 24)
	menu.add_child(dim); menu._decorations.append(dim)
	menu._text_button(dismiss, "", Vector2(menu._backdrop.position.x, menu._backdrop.position.y), menu._backdrop.mesh.size)
	menu._buttons.back().node.position.z = 0.026
	var panel: MeshInstance3D = menu._quad(size, Vector3(center.x, center.y, 0.032), menu.PANEL, 30)
	menu.add_child(panel); menu._decorations.append(panel); menu._block_rays(panel, size)
	menu._modern_panel(panel)

func _draw_sort() -> void:
	var sorts := available_sorts(); var rows := ceili(sorts.size() / 2.0)
	var direction_y := 0.16 - rows * 0.09 - 0.035
	var apply_y := direction_y if sort_query.sort == "random" else direction_y - 0.13
	var size := Vector2(1.02, 0.31 - apply_y + 0.065)
	_dialog_panel(size, Vector2(0.12, 0.31 - size.y / 2), ACTION + 177)
	var label: Label3D = menu._label(I18n.t("Sort"), Vector3(-0.325, 0.25, 0.043), 21); label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.render_priority = 32
	_dialog_button(ACTION + 177, "", Vector2(0.56, 0.25), Vector2(0.06, 0.06), false, "close")
	for index in sorts.size():
		var i: int = SORTS.find(sorts[index])
		_dialog_button(SORT_ACTIONS[i], I18n.t(SORT_NAMES[i]), Vector2(-0.115 + (index % 2) * 0.46, 0.16 - (index / 2) * 0.09), Vector2(0.42, 0.065), sort_query.sort == SORTS[i])
	if sort_query.sort != "random":
		for i in 2:
			_dialog_button(ACTION + 175 + i, I18n.t("Ascending" if i == 0 else "Descending") + (" ↑" if i == 0 else " ↓"), Vector2(-0.115 + i * 0.46, direction_y), Vector2(0.42, 0.065), sort_query.direction == ("ASC" if i == 0 else "DESC"))
	_dialog_button(ACTION + 11, I18n.t("Apply"), Vector2(0.12, apply_y), Vector2(0.30, 0.065)); menu._style_action(menu._buttons.back())

func _dialog_button(target: int, text_value: String, center: Vector2, size: Vector2, selected: bool = false, icon: String = "", enabled: bool = true) -> void:
	menu._button(target, text_value, center, size, enabled, icon)
	menu._lit(selected)
	var node: MeshInstance3D = menu._buttons.back().node
	node.position.z = 0.04; node.material_override.render_priority = 31
	node.material_override.set_shader_parameter("surface_color", menu._buttons.back().base_color)
	for child in node.get_children():
		if child is MeshInstance3D and child.material_override: child.material_override.render_priority = 32
	menu.set_label_size(node.get_child(0), 18)
	(node.get_child(0) as Label3D).render_priority = 32
	if icon == "close" and menu._modern_finish(): menu._quiet_face(menu._buttons.back())

func _draw_sign_in_required() -> void:
	menu._label(I18n.t("Server authentication required"), Vector3(0.16, 0.045, 0.009), 26)
	menu._button(ACTION + 18, I18n.t("Sign in again"), Vector2(0.16, -0.08), Vector2(0.46, 0.10), not busy, "", true); menu._style_action(menu._buttons.back())

func _draw_context() -> void:
	var context := ""
	for library in home_data.get("libraries", []):
		if str(library.id) == library_id: context = str(library.title)
	if view in ["facets", "candidates"]: context = I18n.t(FILTER_NAMES.get(kind, kind))
	elif view in ["detail", "metadata", "picture"]: context = EpisodeLabel.full(detail) if detail.has("title") else "…"
	elif view == "versions": context = I18n.t("Version") + " · " + EpisodeLabel.full(detail)
	elif view == "filters": context = I18n.t("Filters")
	elif view == "saved": context = I18n.t("Saved searches")
	elif query.get("favorites", false): context = I18n.t("Favorites" if capabilities.get("favorite_scope", "local") == "server" else "On-device favorites")
	elif query.get("all_libraries", false): context = actor_name
	if shelf.active():
		var selections: Array[String] = []
		if not str(query.get("q","")).is_empty(): selections.append(str(query.q))
		if not str(query.get("format","")).is_empty(): selections.append(I18n.t("Comic" if query.format == "DIVINA" else str(query.format)))
		if query.get("ready",false): selections.append(I18n.t("Ready to read"))
		if not str(query.get("reading","")).is_empty(): selections.append(I18n.t({"READ":"Finished reading","IN_PROGRESS":"Reading","UNREAD":"Unread"}.get(query.reading,"")))
		if not selections.is_empty(): context = " · ".join(selections)
	if not folder_path.is_empty(): context += " / " + " / ".join(folder_path.map(func(node): return str(node.title)))
	var modern: bool = menu._modern_finish()
	var size: int = menu.TEXT_AUX if modern else 15
	var left: float = -0.48 if not modern else menu._media_span().x if focused() else menu._footer_left()
	var label: Label3D = menu._label(menu._fit_title(context, "", 0.30 + menu._media_reach() * 2.0 if media_content() else (0.84 if view == "scenes" else 1.0), size), Vector3(left, 0.365 if media_content() else (0.395 if focused() else 0.245), 0.004), size); label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = menu.MUTED

func _draw_home() -> void:
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list); menu._bar_thumb = null
	var resume := _resume_entries(); var row_offset := 0
	var latest_y := 0.11
	if not resume.is_empty():
		menu._label(I18n.t("Continue watching"), Vector3(-0.25, 0.195, 0.004), 21)
		var item: Dictionary = resume[0]; var row := _node_row(item)
		menu._button(menu.ROW_BASE, "", Vector2(0.16, 0.065), Vector2(1.24, 0.18), true, "", false, menu._list)
		var node: MeshInstance3D = menu._buttons.back().node
		var frame: MeshInstance3D = menu._quad(Vector2(0.18, 0.14), Vector3(-0.50, 0, 0.004), menu.TILE, 12); node.add_child(frame)
		var texture := cover(row)
		if texture:
			var material = menu._material(Color.WHITE, 12); material.albedo_texture = texture; frame.material_override = material; _fit_picture(frame, texture, Vector2(0.18, 0.14))
			menu._buttons.back()["artwork"] = artwork.binding(cover_node(row), frame, texture)
		else: menu._icon("video", Vector3(-0.5, 0, 0.005), 0.055, menu.MUTED, node)
		var title: Label3D = menu._label(menu._fit_title(EpisodeLabel.full(item), "", 0.70, 23), Vector3(-0.37, 0.041, 0.005), 23, node); title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var duration := int(item.get("duration_ms", 0)); var position := int(item.get("position_ms", 0))
		var caption: Label3D = menu._label(_time(position) + (" / " + _time(duration) if duration > 0 else ""), Vector3(-0.37, -0.008, 0.005), 17, node); caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; caption.modulate = menu.MUTED
		menu._icon("play", Vector3(0.51, 0.0, 0.006), 0.047, menu.ACCENT, node)
		if duration > 0: node.add_child(menu._quad(Vector2(0.68 * clampf(float(position) / duration, 0, 1), 0.008), Vector3(-0.37 + 0.34 * clampf(float(position) / duration, 0, 1), -0.05, 0.006), menu.ACCENT, 14))
		row_offset = 1; latest_y = -0.085
	menu._label(I18n.t("Recently added"), Vector3(-0.27, latest_y, 0.004), 21)
	menu._button(ACTION + 101, I18n.t("All") + " · " + str(total) + " ›", Vector2(0.64, latest_y), Vector2(0.34, 0.05))
	for i in mini(4, home_data.get("recent", []).size()): tile(menu.ROW_BASE + i + row_offset, menu.rows[i + row_offset], Vector2(-0.36 + i * 0.333, latest_y - 0.16))
	if menu.rows.is_empty() and not busy and menu.status.is_empty(): menu._label(I18n.t("No items"), Vector3(0.16, -0.05, 0.004), 18)

func _draw_filters() -> void:
	var background: MeshInstance3D = menu._decoration(Vector2(1.16, 0.68), Vector2(0.16, -0.03), menu.PANEL)
	background.position.z = -0.001; background.visible = not menu._modern_finish()
	background.material_override.render_priority = 9
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list); menu._bar_thumb = null
	var first: int = menu._first_line()
	for i in range(first, mini(menu.rows.size(), first + menu._drawn_slots())):
		var row: Dictionary = menu.rows[i]; var k := i - first
		menu._button(menu.ROW_BASE + k, "", Vector2(0.16, list_top() - k * pitch()), Vector2(1.04, 0.088), true, "", false, menu._list)
		var node: MeshInstance3D = menu._buttons.back().node
		var caption: Label3D = menu._label(menu._fit_title(str(row.title), "", 0.88, 22), Vector3(-0.47, 0, 0.006), 22, node); caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if not str(row.get("detail", "")).is_empty():
			var count: Label3D = menu._label(str(row.detail), Vector3(0.47, 0, 0.006), 17, node); count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; count.modulate = menu.MUTED
	_draw_bar(); menu._place_list()

func _draw_detail() -> void:
	if view == "metadata" and focused(): gallery.detail_page.draw_info(); return
	var artwork_node := cover_node({"scene": detail})
	var texture := image_texture(artwork_node)
	var panel: MeshInstance3D = menu._decoration(Vector2(0.32, 0.38), Vector2(-0.30, -0.035), menu.TILE)
	if texture:
		var material = menu._material(Color.WHITE, 12); material.albedo_texture = texture; panel.material_override = material
		_fit_picture(panel, texture, Vector2(0.32, 0.38))
		gallery.bind_poster(artwork_node, panel, texture)
	var description: Label3D = menu._label("\n".join(wrapped_lines(str(detail.get("description", "")).left(100), 0.33, 14)), Vector3(-0.3, -0.265, 0.004), 14)
	description.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list); menu._bar_thumb = null
	var first: int = menu._first_line()
	for i in range(first, mini(menu.rows.size(), first + menu._drawn_slots())):
		var row: Dictionary = menu.rows[i]; var k := i - first
		menu._button(menu.ROW_BASE + k, menu._fit_title(str(row.title), "", 0.67, 18), Vector2(0.40, list_top() - k * pitch()), Vector2(0.73, 0.082), not busy, "", false, menu._list)
	_draw_bar(); menu._place_list()

func _draw_bar(at := INF) -> void:
	if menu._max_scroll() > 0:
		var span := bar_span(); var x := at if is_finite(at) else 0.75 if view == "filters" else 0.835
		menu._button(menu.SCROLLBAR, "", Vector2(x, span.x - span.y * 0.5), Vector2(0.04, span.y)); menu._style_scrollbar(menu._buttons.back())
		var thumb: float = span.y * visible_lines() / menu._line_count(); menu._bar_thumb = menu._decoration(Vector2(menu._bar_width(), thumb), Vector2(x, span.x - thumb * 0.5), menu._bar_color())

func _draw_keyboard() -> void:
	menu._label(I18n.t("Save search" if keyboard == "save" else "Search"), Vector3(0.15, 0.46, 0.004), 23)
	menu._button(ACTION + 27, text.right(60) + "│", Vector2(0.15, 0.33), Vector2(1.24, 0.09))
	for item in [[25, "Cancel"], [28, "Paste"], [29, "Clear"], [26, "Save" if keyboard == "save" else "Search"]]:
		menu._button(ACTION + item[0], I18n.t(item[1]), Vector2(-0.36 + [25,28,29,26].find(item[0]) * 0.33, 0.12), Vector2(0.30, 0.08))
		menu._style_action(menu._buttons.back())

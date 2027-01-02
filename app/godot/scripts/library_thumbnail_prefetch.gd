extends RefCounted
## Previews for the settled storage view: the visible page, then the next one, a few at a time.
## Navigation never waits on a job, and turning a page does not undo a picture already on its way.
const Cache := preload("res://scripts/thumbnail_cache.gd")
const Artwork := preload("res://scripts/library_directory_artwork.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const References := preload("res://scripts/thumbnail_references.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Methods := preload("res://scripts/platform_methods.gd")
## A cap of twenty per folder, once the default, ended on the second page (2026-12-27).
const UNLIMITED := 0
const LIMITS := [10, 20, 50, 100, UNLIMITED]
const DEFAULT_LIMIT := UNLIMITED
const FILE_SETTLE := 400
const FOLDER_SETTLE := 1000
const INDICATOR_DELAY := 300
const MEMORY_PEAK := 32 * 1024 * 1024
const VIDEO_MEMORY_PEAK := 64 * 1024 * 1024
## Pictures read at the same time. A source that answers slowly, fails or costs the headset its usual
## frames goes back to one, and gets the others again after a run of quick ones. Frames never stop it:
## the user wants low-end headsets to get their previews too.
const LANES := {"local": 3, "smb": 2, "dlna": 2, "cloud": 1}
const QUICK_MS := 1000
const SLOW_MS := 1500
const QUICK_RUN := 4
const RETREAT_MS := 1500
const CLOUD_START_INTERVAL_MS := 1500
const CLOUD_PER_MINUTE := 8
## The small pictures a cloud drive already has of its files: no download address, no original. The first
## connection may take seconds.
const CLOUD_SMALL_INTERVAL_MS := 250
const CLOUD_SMALL_PER_MINUTE := 60
const CLOUD_SMALL_PATIENCE := 7000
const HOST_FULL_MS := 5000
const PASSING := ["directory_loading", "foreground_busy", "view_inactive", "source_disabled", "declared_cover_active", "index_loading"]
const BACKOFF_SCOPES := 64
const FILE_FAILURE_POLICY := 2
const FILE_NEGATIVE_SECONDS := 86400
const FOLDER_NEGATIVE_SECONDS := 600
const DIAGNOSTIC_MAX_RECENT := 24
var menu: Node
var enabled := true
var smb_enabled := true
var dlna_enabled := true
var cloud_enabled := true
var limit := DEFAULT_LIMIT
var may_run: Callable
## A cloud folder's cover is read through the same connections as an open film; the small pictures are not.
var covers_may_run: Callable
var budget := preload("res://scripts/background_resource_budget.gd").new()
var used := 0
var _visit := ""
var _visit_id := 0
var _attempted := {}
var _refresh_scope := ""
var _refresh_candidates := {}
var _refreshed := {}
var _view := ""
var _view_at := 0
## The view whose next page has nothing left to read.
var _ahead_done := []
var _jobs: Array[Job] = []
var _serial := 0
## Jobs the platform accepted when it last refused one more: the PC reads one at a time.
var _host_lanes := 0
var _host_full_at := -HOST_FULL_MS
var _backoff_by_scope := {}
var _pace_by_endpoint := {}
var _disposed := false
var _writer_lock := Mutex.new()
var _cloud_last_start := -CLOUD_START_INTERVAL_MS
var _cloud_starts := {}
var _cloud_small_last := -CLOUD_SMALL_INTERVAL_MS
var _cloud_small_starts := {}
var _diagnostic_status := {}
var _diagnostic_recent: Array[Dictionary] = []
var _diagnostic_totals := {}
var _diagnostic_admission := {}

class Job extends RefCounted:
	var id := -1
	var serial := 0
	var host: Object
	var item: Dictionary
	var visit := 0
	var scope := ""
	var source := ""
	var endpoint := ""
	var cache_generation := 0
	var sample_limit := 0
	var started := 0
	var poll_at := 0
	var patience := 3300
	var reading_at := -1
	var ahead := false
	var retry := ""
	var cancelled := false
	var cancel_reason := ""
	var child: Dictionary
	var result: Dictionary
	var memory_only := false
	var writer := -1
	var stage_path := ""
	var private_image: Image
	var encoded_size := 0

func _init(host: Node) -> void:
	menu = host
	budget.frame_cadence_only = true

static func normalized_limit(value: Variant) -> int:
	var requested := int(value)
	if requested <= 0: return UNLIMITED
	for choice in LIMITS:
		if requested <= choice: return int(choice)
	return UNLIMITED # 200, the largest there used to be, asked for everything too

func configure(wanted: bool, count: int, smb_wanted: bool = true, dlna_wanted: bool = true, protect_frames: bool = true, cloud_wanted: bool = true) -> void:
	var next := normalized_limit(count)
	if next != UNLIMITED and (limit == UNLIMITED or next < limit): cancel()
	enabled = wanted
	smb_enabled = smb_wanted
	dlna_enabled = dlna_wanted
	cloud_enabled = cloud_wanted
	if budget.protect_preview_frames != protect_frames:
		budget.stop()
		budget.protect_preview_frames = protect_frames
	limit = next
	_ahead_done = []
	if not _source_enabled(): cancel()

func _source_enabled() -> bool:
	match menu.section:
		menu.Section.LOCAL: return enabled
		menu.Section.SMB: return smb_enabled
		menu.Section.DLNA: return dlna_enabled
		menu.Section.CLOUD: return cloud_enabled
	return false

func tick(delta: float) -> void:
	var folder := _current_folder()
	if not folder.is_empty() and folder != _visit:
		cancel("directory_changed")
		_visit = folder
		_visit_id += 1
		used = 0
		_attempted.clear()
		_refresh_candidates.clear()
		_refreshed.clear()
		if _refresh_scope != folder: _refresh_scope = ""
		_view = ""
	var block := "scope_unavailable" if folder.is_empty() else _blocked_reason()
	var allowed := block.is_empty()
	var choices := _visible_choices() if allowed else []
	var now := Time.get_ticks_msec()
	var signature := JSON.stringify(choices.map(func(item): return item.ticket))
	if signature != _view:
		_view = signature
		_view_at = now
	budget.preview_job_active = not _jobs.is_empty()
	budget.tick(menu, delta, allowed and (_room() > 0 or not _jobs.is_empty()))
	if block == "interacting":
		# The readers run on; what they bring waits until the list stands still.
		_note_status(block)
		return
	if not allowed:
		cancel(block)
	elif not _jobs.is_empty():
		var peak := 0
		for job in _jobs: peak = maxi(peak, _memory_peak(job.item))
		if not budget.can_continue(peak): cancel("resource_budget")
	_drain(now)
	_show_reading(choices, now)
	if allowed: _start_next(choices, folder, now)
	else: _note_status(block)

## At most one start per frame.
func _start_next(choices: Array, folder: String, now: int) -> void:
	if _room() <= 0: _note_idle("folder_limit"); return
	var backoff: Dictionary = _backoff_by_scope.get(folder, {})
	if now < int(backoff.get("worker_until", 0)): _note_idle("worker_busy"); return
	if now - _view_at < FILE_SETTLE: _note_idle("settling"); return
	if _jobs.is_empty() and Cache.reading(): _note_idle("cache_reading"); return
	var peak := 0
	for job in _jobs: peak += _memory_peak(job.item)
	if not budget.can_start(peak + MEMORY_PEAK):
		_note_idle("memory_limit" if budget.reason in ["ready", "frame_budget"] else budget.reason)
		return
	if _refresh_scope == folder:
		if menu.directory_artwork.busy(): _note_idle("fingerprint_check"); return
		for item in choices:
			if item.kind != "folder" and not _refreshed.has(item.ticket) and _eligibility(item) != "cached":
				_refresh_candidates[item.ticket] = true
		_refresh_scope = ""
	var cooling := now < int(backoff.get("until", 0))
	if cooling and (_refresh_candidates.is_empty() or backoff.get("probe_used", false)):
		_note_idle("backoff")
		return
	var source := _source_name()
	var endpoint := _endpoint()
	if _frames_short(): _retreat(endpoint, source, 0)
	if free_lanes() <= 0: return
	var small_wait := ""
	if source == "cloud":
		small_wait = _cloud_wait(true, endpoint, now)
		var cover_wait := _cloud_wait(false, endpoint, now)
		choices = choices.filter(func(item): return (small_wait if item.has("thumb") else cover_wait).is_empty())
		if choices.is_empty() and not cover_wait.is_empty() and not small_wait.is_empty(): _note_idle(small_wait); return
	if now < int(_pace(endpoint, source).next) and (source != "cloud" or _frames_short()):
		_note_idle("frame_budget" if _frames_short() else "network_spacing")
		return
	var refused := {}
	var next := _pick(choices, cooling, peak, refused)
	if not next.is_empty():
		_start(next, choices, 0, endpoint)
		if cooling and not _jobs.is_empty(): backoff.probe_used = true
		return
	if cooling: _note_idle("backoff"); return
	if not small_wait.is_empty(): _note_idle(small_wait); return
	next = _pick_folder(choices, peak, refused)
	if not next.is_empty():
		if now - _view_at >= FOLDER_SETTLE: _start(next, choices, _samples(source), endpoint)
		return
	var here := [_visit_id, menu.rows.size(), _view]
	if _ahead_done != here:
		var ahead := _ahead_choices()
		next = _pick(ahead, false, peak, refused)
		var samples := 0
		if next.is_empty():
			next = _pick_folder(ahead, peak, refused)
			samples = _samples(source)
		if not next.is_empty():
			_start(next, ahead, samples, endpoint, true)
			return
		if not refused.has("memory_limit"): _ahead_done = here
	_note_idle("memory_limit" if refused.has("memory_limit") else ("negative_cache" if refused.has("negative_cache") else "no_eligible_visible"))

## Why the next read of this cloud account has to wait, or nothing. Covers and small pictures keep apart.
func _cloud_wait(small: bool, endpoint: String, now: int) -> String:
	if now - (_cloud_small_last if small else _cloud_last_start) < (CLOUD_SMALL_INTERVAL_MS if small else CLOUD_START_INTERVAL_MS): return "network_spacing"
	if small and now < int(_pace(endpoint, "cloud").next): return "network_spacing"
	var starts: Array = (_cloud_small_starts if small else _cloud_starts).get(endpoint, [])
	return "network_limit" if starts.filter(func(time): return now - int(time) < 60000).size() >= (CLOUD_SMALL_PER_MINUTE if small else CLOUD_PER_MINUTE) else ""

func _pick(choices: Array, manual_only: bool, active_peak: int, refused: Dictionary) -> Dictionary:
	var next := {}
	var replaces := false
	for item in choices:
		if item.kind == "folder": continue
		var manual := _refresh_candidates.has(item.ticket)
		if (manual_only and not manual) or _reading(item): continue
		var eligibility := _eligibility(item)
		if eligibility != "eligible":
			refused[eligibility] = true
			continue
		if not budget.can_start(active_peak + _memory_peak(item)):
			refused["memory_limit"] = true
			continue
		# A file without a picture goes before one that only gets a better one.
		var again := _outdated(item)
		if next.is_empty() or manual or (replaces and not again):
			next = item
			replaces = again
		if manual: break
	return next

func _pick_folder(choices: Array, active_peak: int, refused: Dictionary) -> Dictionary:
	if menu.section == menu.Section.SMB or _room() < 2: return {}
	for item in choices:
		if item.kind != "folder" or _reading(item) or _eligibility(item) != "eligible": continue
		if budget.can_start(active_peak + _memory_peak(item)): return item
		refused["memory_limit"] = true
	return {}

func _samples(source: String) -> int:
	return mini(32 if source == "local" else 8, _room() - 1)

func _reading(item: Dictionary) -> bool:
	return _jobs.any(func(job): return job.item.ticket == item.ticket)

## What this visit may still check. Folder samples count from the moment they are allowed.
func _room() -> int:
	if limit == UNLIMITED: return 1 << 30
	var left := limit - used
	for job in _jobs: left -= job.sample_limit
	return left

## Readers this source may still start. DLNA's declared covers come from the same server and share them.
func free_lanes() -> int:
	var source := _source_name()
	if source.is_empty(): return 0
	var running := 0
	for job in _jobs: running += int(not job.cancelled)
	if source == "dlna": running += menu._folder_covers._active.size()
	var lanes: int = _pace(_endpoint(), source).lanes
	if Time.get_ticks_msec() - _host_full_at < HOST_FULL_MS: lanes = mini(lanes, _host_lanes)
	return lanes - running if _jobs.size() < LANES.local else 0

func _endpoint() -> String:
	match menu.section:
		menu.Section.SMB: return str([menu.section, menu._smb_server])
		menu.Section.DLNA: return str([menu.section, menu._dlna_server])
		menu.Section.CLOUD: return str([menu.section, menu._cloud_path().get_slice("/", 1)])
	return "local"

func _pace(endpoint: String, source: String) -> Dictionary:
	if not _pace_by_endpoint.has(endpoint):
		if _pace_by_endpoint.size() >= 32: _pace_by_endpoint.erase(_pace_by_endpoint.keys().front())
		_pace_by_endpoint[endpoint] = {"lanes": LANES[source], "quick": 0, "next": 0}
	return _pace_by_endpoint[endpoint]

func _retreat(endpoint: String, source: String, pause: int) -> void:
	var pace := _pace(endpoint, source)
	pace.lanes = 1
	pace.quick = 0
	if pause > 0: pace.next = maxi(int(pace.next), Time.get_ticks_msec() + pause)

func _frames_short() -> bool:
	return budget.reason == "frame_budget"

## A picture, or a clear answer that there is none. While the frames are short, the reader rests as long
## as it worked.
func _answered(endpoint: String, source: String, elapsed: int) -> void:
	var pace := _pace(endpoint, source)
	if _frames_short(): _retreat(endpoint, source, mini(elapsed, RETREAT_MS))
	elif elapsed >= SLOW_MS and source != "local": _retreat(endpoint, source, 0)
	elif elapsed < QUICK_MS and int(pace.lanes) < int(LANES[source]):
		pace.quick = int(pace.quick) + 1
		if pace.quick >= QUICK_RUN:
			pace.lanes = int(pace.lanes) + 1
			pace.quick = 0

## The declared covers of a DLNA server use the same pace.
func server_pause() -> bool:
	return Time.get_ticks_msec() < int(_pace(_endpoint(), "dlna").next)

func server_answered(ok: bool, elapsed: int) -> void:
	if ok: _answered(_endpoint(), "dlna", elapsed)
	else: _retreat(_endpoint(), "dlna", RETREAT_MS)

func _current_folder() -> String:
	if menu.section in [menu.Section.SMB, menu.Section.DLNA, menu.Section.CLOUD]: return menu._artwork_scope()
	if menu.section != menu.Section.LOCAL or menu._local_stack.is_empty(): return ""
	var path: String = menu._local_path()
	if path.is_empty() or path.begins_with("content://"): return ""
	for volume in menu._local_volumes:
		if volume.get("removable", false) or volume.get("managed_usb", false): continue
		var root := str(volume.get("id", "")).trim_suffix("/")
		if not root.is_empty() and (path == root or path.begins_with(root + "/")): return path
	return ""

func _blocked_reason() -> String:
	if not _source_enabled(): return "source_disabled"
	if not menu.visible or menu.compact: return "view_inactive"
	if not Cache.ready(): return "index_loading"
	if Cache.clearing(): return "cache_unavailable"
	if not References.ready(): return "index_loading"
	if menu._artwork_location().is_empty(): return "scope_unavailable"
	if (menu.has_pointer_capture() or absf(menu._fling) > 0.4 or menu.file_actions.editing
			or Time.get_ticks_msec() - menu._stick_ms < 120): return "interacting"
	var pending: Array = menu._pending.values()
	if menu.section == menu.Section.CLOUD:
		if menu._cloud_stack.is_empty() or menu._cloud_busy or pending.has("cloud") or menu.cloud_pagination.opened \
				or menu.account_panel.active() or not menu.cloud_accounts.mode.is_empty() or not menu.cloud_error.detail.is_empty():
			return "directory_loading"
		if menu.film_picker_mode or menu.scene_picker_mode: return "view_inactive"
	if pending.has("local") or pending.has("smb_browse") or pending.has("dlna_browse"): return "directory_loading"
	if not menu._covers.is_empty(): return "declared_cover_active"
	if not Methods.supports(menu.platform, "local_thumbnail_request"): return "bridge_unavailable"
	if may_run.is_valid() and not bool(may_run.call()): return "foreground_busy"
	return ""

static func _memory_peak(item: Dictionary) -> int:
	return VIDEO_MEMORY_PEAK if item.kind == "video" or (item.kind == "folder" and str(item.uri).begins_with("dlna://")) else MEMORY_PEAK

static func smb_sidecars(entries: Array) -> Dictionary:
	var result := {}
	for entry: Dictionary in entries:
		if entry.get("container", false) or entry.get("kind") != "image": continue
		if str(entry.title).get_extension().to_lower() not in ["jpg", "jpeg", "png", "webp"]: continue
		result[str(entry.title).to_lower()] = entry
	return result

static func smb_sidecar(images: Dictionary, title: String) -> Dictionary:
	var stem := title.get_basename().to_lower()
	for suffix in ["", "-poster", "-thumb"]:
		for extension in [".jpg", ".jpeg", ".png", ".webp"]:
			if images.has(stem + suffix + extension): return images[stem + suffix + extension]
	return {}

func _visible_choices() -> Array:
	var cover: Dictionary = menu.directory_artwork.cloud_cover(_visit) if menu.section == menu.Section.CLOUD else {}
	var first: int = menu._visible_line() * menu._cols()
	var choices := _choices(first, first + int(menu._lines() * menu._cols()))
	if not cover.is_empty() and (not covers_may_run.is_valid() or bool(covers_may_run.call())): choices.push_front(cover)
	return choices

func ahead_rows() -> Array:
	var last: int = (menu._visible_line() + menu._lines()) * menu._cols()
	return menu.rows.slice(last, last + menu._lines() * menu._cols())

func _ahead_choices() -> Array:
	var last: int = (menu._visible_line() + menu._lines()) * menu._cols()
	return _choices(last, last + int(menu._lines() * menu._cols()))

func _choices(first: int, last: int) -> Array:
	var result := []
	for index in range(first, mini(menu.rows.size(), last)):
		var row: Dictionary = menu.rows[index]
		if row.has("folder_thumb_scope"):
			var child := str(row.folder_thumb_scope)
			var uri := child
			if menu.section == menu.Section.DLNA:
				if menu._folder_covers.awaiting_cover(row) or int(row.get("child_count", -1)) == 0: continue
			elif menu.section == menu.Section.LOCAL and child.get_base_dir() == _visit:
				uri = "file://" + child.uri_encode().replace("%2F", "/")
			else: continue
			var item := {"kind": "folder", "uri": uri, "folder": child,
				"identity": Artwork.folder_identity(child), "version": str(int(row.get("modified", -1)))}
			item.ticket = str([item.uri, item.version])
			result.append(item)
		elif row.get("kind") in ["image", "video"] and not row.get("thumb_item", {}).is_empty():
			if menu.section == menu.Section.DLNA and menu._folder_covers.awaiting_cover(row): continue
			if menu.section == menu.Section.CLOUD and not row.get("thumb", false): continue
			var item: Dictionary = row.thumb_item.duplicate()
			if menu.section == menu.Section.CLOUD:
				item.thumb = true
				item.cloud_id = str(row.get("cloud_id", ""))
			item.kind = row.kind
			item.name = str(row.get("title", ""))
			item.size = int(row.get("size", -1))
			item.modified = int(row.get("modified", -1))
			item.resource = str(row.get("thumbnail_resource", ""))
			var sidecar: Dictionary = row.get("thumbnail_sidecar", {})
			item.sidecar = str(sidecar.get("uri", ""))
			item.sidecar_size = int(sidecar.get("size", -1))
			item.ticket = str([item.uri, item.version])
			result.append(item)
	return result

func _eligibility(item: Dictionary) -> String:
	if item.kind == "folder":
		var cover := References.cover(item.folder)
		if Cache.has_digest(str(cover.get("picture", "")), true): return "cached"
	elif Cache.has(item.uri):
		if not _outdated(item): return "cached"
		return "attempted" if _attempted.has(item.ticket) else "eligible"
	if _refresh_candidates.has(item.ticket): return "eligible"
	if _attempted.has(item.ticket): return "attempted"
	var prior := References.fingerprint(_visit, item.identity)
	var eligible: bool = (prior.get("version") != str(item.version).sha1_text()
		or (item.kind != "folder" and prior.get("failure_policy", 0) != FILE_FAILURE_POLICY)
		or int(prior.get("failed_until", 0)) <= int(Time.get_unix_time_from_system()))
	return "eligible" if eligible else "negative_cache"

## A film on a share whose picture is still its opening frame. Taken again once; a picture beside the file or
## one that playing left stays.
func _outdated(item: Dictionary) -> bool:
	return (item.kind == "video" and str(item.uri).begins_with("smb://") and str(item.get("sidecar", "")).is_empty()
		and Cache.outdated(item.uri))

## Explicit refresh can retry an unchanged visible miss once per visit.
## A hit stays cached and every new read still counts against the same quota.
func refreshed(scope: String) -> void:
	if not scope.is_empty() and scope == _current_folder():
		_refresh_scope = scope
		_ahead_done = []

func _start(item: Dictionary, page: Array, samples: int, endpoint: String, ahead := false) -> void:
	var names: Array[String] = []
	if item.kind != "folder" and menu.section == menu.Section.LOCAL:
		for other in page:
			if other.kind == item.kind: names.append(str(other.name))
	var request := {"uri": item.uri, "kind": item.kind, "visit": _visit_id,
		"sample_limit": samples, "names": names, "size": item.get("size", -1),
		"resource": item.get("resource", ""), "sidecar": item.get("sidecar", ""),
		"sidecar_size": item.get("sidecar_size", -1), "whole": Cache.whole}
	if item.has("cloud_id"):
		request.cloud_id = item.cloud_id
		request.modified = item.modified
	if item.has("thumb"): request.thumb = true
	var now := Time.get_ticks_msec()
	var id: int = menu.platform.local_thumbnail_request(JSON.stringify(request))
	if id <= 0:
		if _jobs.is_empty():
			_note_status("worker_busy")
			_backoff_for_visit().worker_until = now + 300
		else:
			_host_lanes = _jobs.size()
			_host_full_at = now
		return
	var job := Job.new()
	_serial += 1
	job.id = id
	job.serial = _serial
	job.host = menu.platform
	job.item = item
	job.visit = _visit_id
	job.scope = _visit
	job.source = _source_name()
	job.endpoint = endpoint
	job.cache_generation = Cache.generation
	job.sample_limit = samples
	job.started = now
	job.ahead = ahead
	if item.has("thumb"): job.patience = CLOUD_SMALL_PATIENCE
	_jobs.append(job)
	_attempted[item.ticket] = true
	if _refresh_candidates.erase(item.ticket):
		_refreshed[item.ticket] = true
		job.retry = "manual_refresh"
	used += 1
	if job.source == "cloud":
		var small := item.has("thumb")
		if small: _cloud_small_last = now
		else: _cloud_last_start = now
		var log := _cloud_small_starts if small else _cloud_starts
		var starts: Array = log.get(endpoint, []).filter(func(time): return now - int(time) < 60000)
		starts.append(now)
		log.erase(endpoint)
		log[endpoint] = starts
		if log.size() > 32: log.erase(log.keys().front())
	_note_status("active")

func _drain(now: int) -> void:
	var wrote := false
	for job in _jobs.duplicate():
		if job.writer >= 0:
			# One new picture a frame.
			if wrote or not WorkerThreadPool.is_task_completed(job.writer): continue
			var current := _current(job)
			if current and job.memory_only and not Cache.can_upload(): continue
			_finish_write(job, current)
			wrote = true
		elif not is_instance_valid(job.host):
			_record_finished(job, "bridge_lost")
			_jobs.erase(job)
		elif now >= job.poll_at: _poll(job, now)

func _current(job: Job) -> bool:
	return not job.cancelled and job.cache_generation == Cache.generation and _visit_id == job.visit

func _poll(job: Job, now: int) -> void:
	job.poll_at = now + 50
	var current := _current(job)
	if not current: _cancel(job, "stale_result")
	var parsed: Variant = JSON.parse_string(str(job.host.local_thumbnail_state(job.id)))
	if not parsed is Dictionary: return
	var state := str(parsed.get("state", "gone"))
	if state in ["queued", "reading", "cancelling"]:
		if state == "reading" and job.reading_at < 0: job.reading_at = now
		if now - job.started > job.patience and not job.cancelled:
			_temporary(job)
			_cancel(job, "ui_deadline")
		return
	if _visit_id == job.visit:
		used += clampi(int(parsed.get("sampled", 0)), 0, job.sample_limit)
	var data: PackedByteArray = job.host.local_thumbnail_take(job.id)
	job.id = -1
	if current and state in ["ready", "missing"]: _answered(job.endpoint, job.source, now - job.started)
	if current and state == "ready" and not data.is_empty() and _matches_result(job.item, parsed):
		_backoff_by_scope.erase(job.scope)
		# The file's size and rate, learned on the way to its picture, for the list rows.
		if job.item.kind != "folder" and parsed.get("facts") is Dictionary:
			var facts: Dictionary = parsed.facts.duplicate()
			facts.size = int(parsed.get("size", -1)); facts.modified = int(parsed.get("modified", -1))
			Cache.Facts.remember(str(parsed.uri), facts)
		if job.item.kind == "folder" and str(job.item.uri).begins_with("dlna://"):
			var child := Artwork.descriptor({"type": "dlna", "server_id": menu._dlna_server}, parsed.entry)
			parsed.uri = child.uri
			job.child = child
		var key := str(parsed.uri)
		job.result = parsed.duplicate()
		job.memory_only = not Privacy.cache_allowed(key)
		job.encoded_size = data.size()
		job.writer = WorkerThreadPool.add_task(_stage.bind(job, key, data))
		return
	if current and state == "missing" and _outdated(job.item): Cache.settle(job.item.uri)
	elif current and state == "missing":
		var item := job.item
		var expiry := int(Time.get_unix_time_from_system()) + (FOLDER_NEGATIVE_SECONDS if item.kind == "folder" else FILE_NEGATIVE_SECONDS)
		References.remember_fingerprint(job.scope, item.identity, item.uri, item.version, "", expiry, 0,
			FILE_FAILURE_POLICY if item.kind != "folder" else 0)
	elif current and state in ["temporary", "cancelled"]:
		_temporary(job)
	elif current and state == "busy":
		_forget_attempt(job)
		var pace := _pace(job.endpoint, job.source)
		pace.next = maxi(int(pace.next), now + RETREAT_MS)
	var outcome := state
	if not current: outcome = "discarded"
	elif state == "ready": outcome = "result_rejected"
	_record_finished(job, outcome, parsed)
	_jobs.erase(job)

## The icon speaks for the page in view, not for the next one.
func _show_reading(choices: Array, now: int) -> void:
	menu._set_thumbnail_reading(_jobs.any(func(job): return (not job.cancelled and job.writer < 0
		and job.reading_at >= 0 and now - job.reading_at >= INDICATOR_DELAY
		and choices.any(func(item): return item.ticket == job.item.ticket))))

func _matches_result(item: Dictionary, result: Dictionary) -> bool:
	var uri := str(result.get("uri", ""))
	if item.kind == "folder":
		if str(item.uri).begins_with("dlna://"):
			var entry: Dictionary = result.get("entry", {})
			return entry.get("kind") in ["image", "video"] and not str(entry.get("id", "")).is_empty() and str(entry.id) != str(item.uri).get_slice("/", 3).uri_decode()
		return uri.begins_with("file://") and MediaUri.decode_path(uri.trim_prefix("file://")).get_base_dir() == item.folder
	if uri.begins_with("content://media/external_primary/"): return uri == item.uri
	if uri.begins_with("smb://") or uri.begins_with("dlna://"): return uri == item.uri
	return (uri == item.uri and (item.get("size", -1) < 0 or int(result.get("size", -1)) == item.size)
		and (item.get("modified", -1) < 0 or int(result.get("modified", -1)) == item.modified))

func _stage(job: Job, key: String, bytes: PackedByteArray) -> void:
	if job.memory_only:
		var image := Image.new()
		if image.load_jpg_from_buffer(bytes) == OK: job.private_image = image
		return
	var path := Cache.stage_prefetch(key, bytes)
	_writer_lock.lock()
	var discard := _disposed
	if not discard: job.stage_path = path
	_writer_lock.unlock()
	if discard and not path.is_empty(): DirAccess.remove_absolute(path)

func _finish_write(job: Job, current: bool) -> void:
	WorkerThreadPool.wait_for_task_completion(job.writer)
	job.writer = -1
	var key := str(job.result.uri)
	var stored := false
	if current:
		if not job.stage_path.is_empty():
			stored = Cache.commit_prefetch(key, job.stage_path, job.encoded_size, job.cache_generation)
		elif job.private_image:
			stored = Cache.store_transient(key, job.private_image, true)
	elif not job.stage_path.is_empty():
		DirAccess.remove_absolute(job.stage_path)
	if stored:
		var item := job.item
		if item.kind == "folder":
			var child := job.child
			if child.is_empty():
				var path := MediaUri.decode_path(key.trim_prefix("file://"))
				child = Artwork.descriptor({"type": "local"}, {"uri": key, "id": path, "title": path.get_file(),
					"kind": "image", "size": int(job.result.size), "modified": int(job.result.modified)})
			menu.directory_artwork.remember(item.folder, child)
			if not job.stage_path.is_empty(): menu._update_thumbnail_buttons()
		else:
			References.remember_fingerprint(job.scope, item.identity, key, item.version, key, 0, 0, 0, int(item.get("smb_size", -1)))
			if item.kind == "image": menu.directory_artwork.remember(job.scope, item)
		if job.stage_path.is_empty(): menu._update_thumbnail_buttons()
		else: Cache.texture(key)
	_record_finished(job, "stored" if stored else ("cache_failed" if current else "discarded"), job.result)
	_jobs.erase(job)

func _source_name() -> String:
	match menu.section:
		menu.Section.LOCAL: return "local"
		menu.Section.SMB: return "smb"
		menu.Section.DLNA: return "dlna"
		menu.Section.CLOUD: return "cloud"
	return ""

static func _diagnostics_allowed() -> bool:
	return Privacy.mode == Privacy.ALL

## Why nothing more is started; with readers at work the source is simply active.
func _note_idle(status: String) -> void:
	if _jobs.is_empty(): _note_status(status)

func _note_status(status: String) -> void:
	if not _diagnostics_allowed() or not menu.visible: return
	var source := _source_name()
	if source.is_empty(): return
	var previous: Dictionary = _diagnostic_status.get(source, {})
	if previous.get("status") == status and int(previous.get("used", -1)) == used: return
	_diagnostic_status[source] = {"status": status, "used": used}
	if not budget.policy.is_empty(): _diagnostic_admission = budget.report()

func _record_finished(job: Job, outcome: String, report: Dictionary = {}) -> void:
	if not _diagnostics_allowed(): return
	var event := {"source": job.source, "kind": job.item.kind, "outcome": outcome,
		"elapsed_ms": Time.get_ticks_msec() - job.started, "sampled": int(report.get("sampled", 0)), "running": _jobs.size()}
	if job.ahead: event["ahead"] = true
	if not job.cancel_reason.is_empty(): event["cancel_reason"] = job.cancel_reason
	if not job.retry.is_empty(): event["retry"] = job.retry
	if outcome == "cache_failed":
		event["cache_phase"] = "stage" if job.stage_path.is_empty() else "commit"
	var totals: Dictionary = _diagnostic_totals.get_or_add(job.source, {})
	totals[outcome] = int(totals.get(outcome, 0)) + 1
	var diagnostic: Variant = report.get("diagnostic", {})
	if diagnostic is Dictionary:
		for key in ["stage", "reason", "transport", "container", "codec"]:
			var label := str(diagnostic.get(key, ""))
			if label.length() <= 48 and label.replace(",", "_").is_valid_identifier(): event[key] = label
		for key in ["worker_ms", "media_bytes", "http_status"]:
			if diagnostic.has(key): event[key] = maxi(0, int(diagnostic[key]))
	_remember_diagnostic(event)

func _remember_diagnostic(event: Dictionary) -> void:
	event["monotonic_ms"] = Time.get_ticks_msec()
	_diagnostic_recent.append(event)
	if _diagnostic_recent.size() > DIAGNOSTIC_MAX_RECENT: _diagnostic_recent.pop_front()

func record_declared_cover(kind: String, outcome: String, http_status: int, bytes: int, started: int) -> void:
	if not _diagnostics_allowed(): return
	_remember_diagnostic({"source": "dlna", "kind": kind, "stage": "xml_cover", "outcome": outcome,
		"http_status": http_status, "media_bytes": bytes, "elapsed_ms": Time.get_ticks_msec() - started})

static func declared_cover_failure(result: int) -> String:
	match result:
		HTTPRequest.RESULT_TIMEOUT: return "io_timeout"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: return "read_limit"
		HTTPRequest.RESULT_SUCCESS: return "http_error"
	return "request_failed"

func diagnostics_snapshot() -> Dictionary:
	if not _diagnostics_allowed(): return {}
	var snapshot := {"enabled": {"local": enabled, "smb": smb_enabled, "dlna": dlna_enabled, "cloud": cloud_enabled}, "limit": limit,
		"frame_protection": budget.protect_preview_frames,
		"status": _diagnostic_status.duplicate(true), "recent": _diagnostic_recent.duplicate(true),
		"totals": _diagnostic_totals.duplicate(true), "admission": _diagnostic_admission.duplicate()}
	if not _jobs.is_empty():
		snapshot.active = _jobs.map(func(job): return {"source": job.source, "kind": job.item.kind, "cancelled": job.cancelled,
			"phase": "cache_write" if job.writer >= 0 else "worker", "elapsed_ms": Time.get_ticks_msec() - job.started})
	return snapshot

func clear_diagnostics() -> void:
	_diagnostic_status.clear()
	_diagnostic_recent.clear()
	_diagnostic_totals.clear()
	_diagnostic_admission.clear()

func _backoff_for_visit() -> Dictionary:
	var state: Dictionary = _backoff_by_scope.get(_visit, {})
	_backoff_by_scope.erase(_visit)
	_backoff_by_scope[_visit] = state
	if _backoff_by_scope.size() > BACKOFF_SCOPES:
		_backoff_by_scope.erase(_backoff_by_scope.keys().front())
	return state

func _temporary(job: Job) -> void:
	if job.source != "local": _retreat(job.endpoint, job.source, RETREAT_MS)
	var state := _backoff_for_visit()
	# Two readers failing together tell of one interruption.
	if job.serial <= int(state.get("counted", 0)): return
	state.counted = _serial
	var now := Time.get_ticks_msec()
	var failures := 1 + (int(state.get("failures", 0)) if now < int(state.get("keep_until", 0)) else 0)
	state.failures = failures
	if failures >= 3:
		if now >= int(state.get("until", 0)): state.probe_used = false
		state.until = now + mini(30, 5 * (failures - 2)) * 60000
	state.keep_until = maxi(now, int(state.get("until", 0))) + 5 * 60000

func cancel(reason: String = "cancelled") -> void:
	menu._set_thumbnail_reading(false)
	for job in _jobs: _cancel(job, reason)

func _cancel(job: Job, reason: String) -> void:
	if job.cancelled: return
	job.cancelled = true
	job.cancel_reason = reason
	# The next page loads, a film opens: the drive's small picture is asked for again afterwards.
	if job.item.has("thumb") and reason in PASSING: _forget_attempt(job)
	if job.id > 0 and is_instance_valid(job.host): job.host.local_thumbnail_cancel(job.id)

func _forget_attempt(job: Job) -> void:
	if job.visit != _visit_id: return
	_attempted.erase(job.item.ticket)
	used = maxi(0, used - 1)

func attach() -> void:
	_writer_lock.lock()
	_disposed = false
	_writer_lock.unlock()

func close() -> void:
	cancel()
	budget.stop()
	_writer_lock.lock()
	_disposed = true
	var staged := _jobs.map(func(job): return job.stage_path)
	for job in _jobs: job.stage_path = ""
	_writer_lock.unlock()
	for path in staged:
		if not path.is_empty(): DirAccess.remove_absolute(path)
	for job in _jobs:
		if job.id > 0 and Methods.supports(job.host, "local_thumbnail_abandon"): job.host.local_thumbnail_abandon(job.id)

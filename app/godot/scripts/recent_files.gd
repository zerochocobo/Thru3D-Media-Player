extends "res://scripts/file_mode_memory.gd"

# Private recent-file catalog. Unlike per-file mode keys, reopening requires
# retaining the original URI. Permissions are checked again before each open.
const RECENT_LIMIT := 256
const KEEP_VIDEOS := 32
const HISTORY_BYTES := 8 * 1024 * 1024
const Location := preload("res://scripts/media_location.gd")
var suppressed := {}
var undo := {}
var legacy_pending := true
var skip_legacy_network := false
var legacy_ignored := {}
var pending_favorite_clear := ""
var _checkpoint_key := ""
var _open_order := 0

func _paged() -> bool: return false
func _max_bytes() -> int: return HISTORY_BYTES

func load_saved() -> void:
	super()
	var bank := _read_bank(_bank_path(active_bank)) if active_bank >= 0 else {}
	legacy_pending = bool(bank.get("legacy_pending", true))
	skip_legacy_network = bool(bank.get("skip_legacy_network", false))
	legacy_ignored = bank.get("legacy_ignored", {}).duplicate()
	pending_favorite_clear = bank.get("pending_favorite_clear", "")
	_checkpoint_key = ""
	_load_checkpoint()

func _payload(serial: int) -> Dictionary:
	var value := super(serial)
	value.legacy_pending = legacy_pending; value.legacy_ignored = legacy_ignored.keys()
	if skip_legacy_network: value.skip_legacy_network = true
	if not pending_favorite_clear.is_empty(): value.pending_favorite_clear = pending_favorite_clear
	return value

func _bank_path(bank: int) -> String:
	return directory.path_join("recent_files_%d.json" % bank)

static func valid_entry(entry: Variant, serial: int) -> bool:
	if not entry is Dictionary or not entry.get("uri") is String or key_for(entry.uri).is_empty():
		return false
	if not entry.get("title") is String or entry.title.length() > 256 or not entry.get("persisted") is bool:
		return false
	if entry.has("cover") and not valid_cover(entry.cover): return false
	if entry.get("kind") == "scene":
		var id: Variant = entry.get("model_id")
		if not id is String or id.length() != 32 or not id.is_valid_hex_number(false): return false
		if entry.uri.begins_with("model://") and entry.uri != "model://" + id: return false
	elif entry.uri.begins_with("model://"): return false
	if entry.has("reading") and (not entry.reading is Dictionary or entry.reading.get("mode") not in ["magazine","single","book"]): return false
	for name in ["position_ms", "duration_ms", "opened"]:
		var number: Variant = entry.get(name)
		if not (number is int or number is float) or not is_finite(float(number)) or floorf(float(number)) != float(number):
			return false
	return int(entry.position_ms) >= 0 and int(entry.position_ms) <= 2147483647 \
		and int(entry.duration_ms) >= -1 and int(entry.duration_ms) <= 2147483647 \
		and int(entry.opened) >= 1 and int(entry.opened) <= serial

func _read_bank(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > HISTORY_BYTES:
		return {}
	var envelope: Variant = _decode(file.get_as_text())
	if not envelope is Dictionary:
		return {}
	var version: Variant = envelope.get("schema_version")
	if (version is int or version is float) and is_finite(float(version)) and float(version) > VERSION:
		return {"unsupported_schema": true}
	if version != VERSION:
		return {}
	var serial: Variant = envelope.get("sequence")
	if not (serial is int or serial is float) or not is_finite(float(serial)) or floorf(float(serial)) != float(serial) \
		or float(serial) < 1 or float(serial) > 9007199254740990.0:
		return {}
	var encoded: Variant = envelope.get("payload_json")
	if not encoded is String or encoded.sha256_text() != envelope.get("payload_sha256"):
		return {}
	var payload: Variant = _decode(encoded)
	if not payload is Dictionary or payload.get("sequence") != serial or not payload.get("entries") is Dictionary \
		or payload.entries.size() > RECENT_LIMIT:
		return {}
	var result: Dictionary = {}
	for key in payload.entries:
		var entry: Variant = payload.entries[key]
		if not valid_entry(entry, int(serial)) or key != key_for(str(entry.uri)):
			continue
		var value: Dictionary = entry.duplicate(true)
		for name in ["position_ms", "duration_ms", "opened"]:
			value[name] = int(value[name])
		result[key] = value
	var ignored := {}
	var ignored_keys: Variant = payload.get("legacy_ignored", [])
	if not ignored_keys is Array or ignored_keys.size() > 2048 or not payload.get("legacy_pending", true) is bool: return {}
	for key in ignored_keys:
		if not key is String or key.length() != 64 or not key.is_valid_hex_number(false): return {}
		ignored[key] = true
	var pending: Variant = payload.get("pending_favorite_clear", "")
	if pending not in ["", "network", "all"]: return {}
	return {"sequence": int(serial), "entries": result, "pending_favorite_clear": pending, "legacy_pending": payload.get("legacy_pending", true),
		"skip_legacy_network": payload.get("skip_legacy_network", false), "legacy_ignored": ignored}

func lookup(uri: String) -> Dictionary:
	return entries.get(key_for(uri), {}).duplicate(true)

static func _newer(a: Dictionary, b: Dictionary) -> bool:
	var left := float(a.get("opened_at", 0))
	var right := float(b.get("opened_at", 0))
	if left != right: return left > right
	if a.opened != b.opened: return int(a.opened) > int(b.opened)
	# A burst of cached pictures can share both a clock tick and a pending bank.
	if a.get("order", 0) != b.get("order", 0): return int(a.get("order", 0)) > int(b.get("order", 0))
	return str(a.uri) < str(b.uri)

func list_recent() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for value in entries.values():
		result.append(value.duplicate(true))
	result.sort_custom(_newer)
	return result

## A single timeline. Unused video slots remain available to every kind of media.
func _trim(keep := "", check_bytes := false) -> void:
	var excess := entries.size() - RECENT_LIMIT
	var over := JSON.stringify(entries).to_utf8_buffer().size() - HISTORY_BYTES / 3 if check_bytes else 0
	if excess <= 0 and over <= 0: return
	var keys := entries.keys()
	keys.sort_custom(func(a, b): return _newer(entries[a], entries[b]))
	var videos := 0
	var candidates := []
	var reserved := []
	for key in keys:
		if entries[key].get("kind", "video") == "video" and videos < KEEP_VIDEOS:
			videos += 1
			if key != keep: reserved.append(key)
		elif key != keep: candidates.append(key)
	# Only extremely long identifiers can exhaust the byte budget before the count.
	candidates.reverse()
	reserved.reverse()
	candidates.append_array(reserved)
	var evicted := []
	for key in candidates:
		if excess <= 0 and over <= 0: break
		if over > 0: over -= JSON.stringify({key: entries[key]}).to_utf8_buffer().size() - 1
		if entries[key].get("kind", "video") == "video": evicted.append(entries[key])
		entries.erase(key)
		excess -= 1
	if not evicted.is_empty() and Privacy.vault: Privacy.vault.remember_video_progress(evicted)

func opened(uri: String, title: String, persisted: bool, kind: String = "video") -> bool:
	suppressed.erase(key_for(uri))
	if not Privacy.record_allowed(uri): return false
	var key := key_for(uri)
	if key.is_empty():
		return false
	var old := lookup(uri)
	if old.is_empty() and kind == "video": old = favorite_progress(uri)
	_open_order += 1
	entries[key] = {"uri": uri, "title": title.replace("\n", " ").replace("\r", " ").replace("\t", " ").left(256),
		"order": _open_order,
		"kind": kind if kind in ["image", "archive", "pdf", "book", "scene"] else "video",
		"persisted": persisted, "position_ms": int(old.get("position_ms", 0)),
		"duration_ms": int(old.get("duration_ms", -1)), "opened": sequence + 1, "opened_at": Time.get_unix_time_from_system()}
	if valid_cover(old.get("cover", "")): entries[key]["cover"] = old.cover
	if old.has("location"): entries[key].location = old.location.duplicate(true)
	if old.get("book_at") is String: entries[key].book_at = old.book_at
	if old.get("reading") is Dictionary: entries[key].reading = old.reading
	if old.get("book_seconds") is float or old.get("book_seconds") is int: entries[key].book_seconds = maxi(0, int(old.book_seconds))
	_trim(key)
	dirty = true
	return true

static func valid_cover(value: Variant) -> bool:
	return value is String and value.length() <= 2048 and (value.begins_with("http://") or value.begins_with("https://"))

## Only after the viewer has displayed the model. A shelf selection has just an id.
## Reuse the original source and its privacy policy, even though the copy is local.
func opened_model(row: Dictionary, id: String, model: Dictionary) -> String:
	if id.length() != 32 or not id.is_valid_hex_number(false): return ""
	var uri := str(row.get("uri", ""))
	var title := str(row.get("title", ""))
	if uri.is_absolute_path() and not uri.contains("://"):
		var path := uri.replace("\\", "/")
		uri = ("file://" if path.begins_with("/") else "file:///") + path.uri_encode().replace("%2F", "/").replace("%3A", ":")
	if uri.is_empty():
		for entry in list_recent():
			if entry.get("model_id") == id:
				uri = str(entry.uri)
				title = str(entry.title)
				break
		if uri.is_empty():
			if not model.get("kept", false): return ""
			uri = "model://" + id
	if uri.begins_with("model://"): title = str(model.title)
	if not opened(uri, title, false, "scene"): return ""
	# A file opened after its My items copy replaces that local-only shortcut.
	if not uri.begins_with("model://"): entries.erase(key_for("model://" + id))
	var saved: Dictionary = entries[key_for(uri)]
	saved.model_id = id
	saved.size = int(model.bytes)
	saved.model_format = str(model.file).get_extension().to_upper()
	if row.has("location"): set_location(uri, row.location)
	return uri

## Called only after a contained image/page has reached the display.
func opened_container(entry: Dictionary) -> bool:
	var uri := str(entry.get("uri", ""))
	var kind := str(entry.get("kind", ""))
	if kind not in ["archive", "pdf"] or not opened(uri, str(entry.get("title", "")), bool(entry.get("persisted", false)), kind): return false
	set_location(uri, entry.get("location", Location.infer(uri)))
	return true

func relocate(old_uri: String, new_uri: String, title: String = "") -> bool:
	if not super(old_uri, new_uri, title): return false
	var entry: Dictionary = entries[key_for(new_uri)]
	if entry.get("location", {}).get("type") == "archive":
		entry.location.source_uri = new_uri
		if not title.is_empty(): entry.location.source_title = title
		entry.location.parent = Location.infer(new_uri)
	return true

func set_cover(uri: String, cover: String) -> bool:
	if not Privacy.record_allowed(uri): return false
	var key := key_for(uri)
	if not entries.has(key) or not valid_cover(cover) or entries[key].get("cover", "") == cover: return false
	entries[key].cover = cover
	dirty = true
	return true

static func _resume_ms(position: int, duration: int, ended: bool = false) -> int:
	if ended or (duration >= 0 and position >= maxi(0, duration - 2000)): return 0
	return mini(position, 2147483647)

func progress(uri: String, position_ms: int, duration_ms: int, ended: bool = false) -> bool:
	if suppressed.has(key_for(uri)) or not Privacy.record_allowed(uri): return false
	var key := key_for(uri)
	if not entries.has(key) or position_ms < 0 or duration_ms < -1:
		return false
	var duration := mini(duration_ms, 2147483647)
	var position := _resume_ms(position_ms, duration, ended)
	var value: Dictionary = entries[key]
	if value.position_ms == position and value.duration_ms == duration:
		return true
	value.position_ms = position
	value.duration_ms = duration
	# opened_at orders the local history. A long playback may finish hours later.
	if uri.begins_with("medialib://"): value.progress_at = Time.get_unix_time_from_system()
	dirty = true
	return true

## The five-second heartbeat updates just the current position. Opening, closing,
## explicit saves and history edits still use the original two catalog banks.
func save_progress(uri: String, position: int, duration: int, ended: bool, force: bool) -> bool:
	var key := key_for(uri)
	# Closing a movie after removing it from Recent must not put it back on the timeline.
	# A privacy clear removes the favorite fallback too, so no subsequent frame can revive it.
	if force and suppressed.has(key) and Privacy.record_allowed(uri) and not favorite_progress(uri).is_empty():
		if position < 0 or duration < -1: return false
		duration = mini(duration, 2147483647)
		return Privacy.vault.remember_video_progress([{"uri": uri, "position_ms": _resume_ms(position, duration, ended), "duration_ms": duration}])
	var incremental := not force and not dirty and not read_only and sequence > 0 \
		and (_checkpoint_key.is_empty() or _checkpoint_key == key)
	if not progress(uri, position, duration, ended): return save()
	# After a restart the vault starts locked. Save at playback boundaries while we still
	# have access, never rewriting a protected collection on every five-second heartbeat.
	if force and Privacy.vault and Privacy.vault.protected:
		Privacy.vault.remember_video_progress([entries[key]])
	if incremental and dirty and _write_checkpoint(key):
		_checkpoint_key = key
		dirty = false
		last_error = OK
		return true
	if force and not _checkpoint_key.is_empty(): dirty = true
	return save()

func _checkpoint_path() -> String:
	return directory.path_join("recent_progress.json")

func _write_checkpoint(key: String) -> bool:
	var entry: Dictionary = entries[key]
	var fields := [sequence, key, entry.position_ms, entry.duration_ms]
	if entry.has("progress_at"): fields.append(entry.progress_at)
	var payload := JSON.stringify(fields)
	var path := _checkpoint_path()
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if not file: return false
	file.store_string(JSON.stringify({"payload": payload, "sha256": payload.sha256_text()}))
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok and _commit(path + ".tmp", path) == OK

func _load_checkpoint() -> void:
	if sequence == 0 or read_only: return
	var file := FileAccess.open(_checkpoint_path(), FileAccess.READ)
	if not file or file.get_length() > 1024: return
	var data: Variant = _decode(file.get_as_text())
	if not data is Dictionary or not data.get("payload") is String or data.payload.sha256_text() != data.get("sha256"): return
	var fields: Variant = _decode(data.payload)
	if not fields is Array or fields.size() not in [4, 5] or fields[0] != sequence or not entries.has(fields[1]): return
	var updated: Dictionary = entries[fields[1]].duplicate()
	updated.position_ms = fields[2]
	updated.duration_ms = fields[3]
	if not valid_entry(updated, sequence): return
	_checkpoint_key = fields[1]
	entries[_checkpoint_key].position_ms = int(fields[2])
	entries[_checkpoint_key].duration_ms = int(fields[3])
	if fields.size() == 5 and (fields[4] is int or fields[4] is float) and is_finite(fields[4]):
		entries[_checkpoint_key].progress_at = float(fields[4])

func _save_bank() -> bool:
	if not dirty: return true
	_trim("", true)
	if not super(): return false
	_checkpoint_key = ""
	for path in [_checkpoint_path(), _checkpoint_path() + ".tmp"]:
		if FileAccess.file_exists(path):
			last_error = DirAccess.remove_absolute(path)
			if last_error != OK:
				dirty = true
				return false
	return true

## Every entry, and with them the resume positions.
func clear_all() -> bool:
	undo.clear()
	for entry in list_recent(): suppressed[key_for(entry.uri)] = true
	legacy_pending = false; legacy_ignored.clear()
	entries.clear()
	dirty = true
	return true

func forget(uri: String) -> bool:
	var entry := lookup(uri)
	if entry.is_empty(): return false
	undo = {"entry": entry, "until": Time.get_ticks_msec() + 8000}
	suppressed[key_for(uri)] = true
	if legacy_pending and Privacy.vault != null and Privacy.vault.protected:
		legacy_ignored[key_for(uri)] = true
		if legacy_ignored.size() > 2048: legacy_pending = false; legacy_ignored.clear()
	if Privacy.vault != null and Privacy.vault.has_record(uri): Privacy.vault.private_remember(uri, "recent", {})
	if not entries.erase(key_for(uri)):
		return false
	dirty = true
	return true

## Store only logical positions, never a temporary page, session or access URL.
func set_reading(uri: String, mode: String, page := 0, pages := 0, spread := false, rtl := false, member := "", chapter := "", wrap := "", at := 0.0) -> void:
	var key := key_for(uri)
	if not entries.has(key) or not Privacy.record_allowed(uri): return
	var reading := {"mode":mode}
	if page > 0 and page <= pages:
		reading.merge({"page":page,"pages":pages,"last":mini(pages,page + int(spread))})
	if mode != "book": reading.rtl = rtl
	# Beside the mode, not a mode of its own: a player without these layouts still opens the book, page by page.
	if not wrap.is_empty(): reading.merge({"wrap":wrap,"at":snappedf(clampf(at,0.0,1.0),0.0001)})
	if not chapter.is_empty(): reading.chapter = chapter.left(128)
	if not member.is_empty() and member.length() <= 2048: reading.member = member
	if entries[key].get("reading",{}) != reading:
		entries[key].reading = reading; dirty = true

## Keep lookup() strictly about the timeline. Many callers use its presence to decide
## whether a file has a history entry, a document grant, a thumbnail or a saved location.
func favorite_progress(uri: String, store: RefCounted = Privacy.vault) -> Dictionary:
	if not store or pending_favorite_clear == "all" or (pending_favorite_clear == "network" and not Privacy.is_local(uri)): return {}
	return store.video_progress(uri)

func resume_position(uri: String) -> int:
	var value := lookup(uri)
	if value.is_empty(): value = favorite_progress(uri)
	if value.is_empty():
		return 0
	return _resume_ms(int(value.position_ms), int(value.duration_ms))

## Where reading stopped, as "chapter/block/character". It follows the history policy: it exists only
## on an entry that policy allowed.
func set_book_position(uri: String, at: String) -> void:
	var key := key_for(uri)
	if at.is_empty() or at.length() > 48 or not entries.has(key) or not Privacy.record_allowed(uri): return
	if entries[key].get("book_at", "") != at:
		entries[key].book_at = at; dirty = true

## Time spent reading this book, in whole seconds; kept with its history entry.
func set_book_seconds(uri: String, seconds: int) -> void:
	var key := key_for(uri)
	if seconds <= 0 or not entries.has(key) or not Privacy.record_allowed(uri): return
	if int(entries[key].get("book_seconds", 0)) != seconds:
		entries[key].book_seconds = seconds; dirty = true

func set_location(uri: String, location: Dictionary) -> void:
	var entry := lookup(uri)
	if entry.is_empty() or location.is_empty() or not Privacy.record_allowed(uri): return
	if entries.has(key_for(uri)):
		entries[key_for(uri)].location = Location.clean(location); dirty = true

func restore(batch: Array = []) -> bool:
	if undo.is_empty() or Time.get_ticks_msec() > int(undo.until): return false
	var records: Array = [undo.entry] if batch.is_empty() else batch
	for entry in records:
		var key := key_for(entry.uri)
		legacy_ignored.erase(key)
		entries[key] = entry.duplicate(true)
	dirty = true
	if not save(): return false
	for entry in records: suppressed.erase(key_for(entry.uri))
	undo.clear()
	return true

func can_undo() -> bool: return not undo.is_empty() and Time.get_ticks_msec() < int(undo.until)

## Older versions put recent entries inside the PIN vault. Move them once it is unlocked;
## save the independent banks first, and retain deletion markers across interrupted upgrades.
func import_legacy(vault: RefCounted) -> bool:
	if not vault or vault.locked: return true
	# A privacy-settings clear while locked cannot edit the encrypted store until unlock.
	if not pending_favorite_clear.is_empty():
		if not vault.clear_video_progress(pending_favorite_clear == "network"): return false
		pending_favorite_clear = ""
		dirty = true
		if not purge_keys([]): return false
	var cleanup: Array[String] = []
	var proposed := entries.duplicate(true)
	var remaining := false
	for favorite in vault.list_records():
		var old: Variant = favorite.get("private", {}).get("recent", {})
		if not old is Dictionary: remaining = true; continue
		if old.is_empty(): continue
		var uri := str(favorite.uri)
		var key := key_for(uri)
		if skip_legacy_network and not Privacy.is_local(uri): continue
		if not legacy_pending or legacy_ignored.has(key): cleanup.append(uri); continue
		if not Privacy.record_allowed(uri): remaining = true; continue
		var value: Dictionary = old.duplicate(true); value.opened = sequence + 1
		if old.get("uri") != uri or not valid_entry(value, sequence + 1): remaining = true; continue
		value.opened_at = float(value.get("opened_at", 0))
		if not is_finite(value.opened_at): value.opened_at = 0.0
		if not proposed.has(key): proposed[key] = value
		cleanup.append(uri)
	if cleanup.is_empty() and (remaining or not legacy_pending): return true
	entries = proposed
	_trim()
	legacy_pending = remaining
	if not remaining: legacy_ignored.clear()
	dirty = true
	if not save(): return false
	return vault.clear_recent_records(cleanup)

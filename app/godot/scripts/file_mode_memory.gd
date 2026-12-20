extends RefCounted

# Two checksummed generations keep the previous valid configuration available
# while the older bank is replaced. One writer, owned by the video controller.
const VERSION := 1
const Privacy := preload("res://scripts/media_privacy.gd")
const LIMIT := 128 # Per bank pair, not the total number of videos.
const MAX_BYTES := 262144
const CLEAN_PAGES := 6
const StereoView := preload("res://scripts/stereo_view.gd")
const ImmersiveAdjustments := preload("res://scripts/immersive_adjustments.gd")
const VideoAspect := preload("res://scripts/video_aspect.gd")
const PROFILES := ["320x320", "384x216", "512x288", "384x384", "512x512", "256x144", "256x256"]
var directory := "user://settings"
var entries: Dictionary = {} # This page only, including the original unpartitioned banks.
var _pages := {}
var _page_enabled := true
var _page_dirty := false
var _stored_bytes := 0
var sequence := 0
var active_bank := -1
var dirty: bool:
	get:
		if _page_dirty: return true
		for page in _pages.values():
			if page._page_dirty: return true
		return false
	set(value): _page_dirty = value
var read_only := false
var last_error := OK
var identity_aliases: Dictionary = {}
# Ignore an old encrypted preference after the user resets it, even if favorites
# were locked at the time. Only scopes and existing one-way file keys go here.
var _legacy_skip := {}

func _init(path: String = "user://settings", use_pages := true) -> void:
	directory = path
	_page_enabled = use_pages

static func key_for(uri: String) -> String:
	if uri.is_empty() or uri.length() > 8192:
		return ""
	# A kept model may have no public file (for example, a drawing saved to My items).
	if uri.begins_with("model://"):
		var id := uri.trim_prefix("model://")
		return uri.sha256_text() if id.length() == 32 and id.is_valid_hex_number(false) else ""
	# Network library URIs are stable (smb://<server id>/..., DLNA http media URLs); the
	# loopback SMB proxy URL is per run and never stored.
	var network := uri.begins_with("dlna://") or uri.begins_with("smb://") or uri.begins_with("cloud://") or uri.begins_with("medialib://") or ((uri.begins_with("http://") or uri.begins_with("https://")) 		and not uri.begins_with("http://127.0.0.1"))
	if not (uri.begins_with("content://") or uri.begins_with("file://") or uri.begins_with("usb://") or network):
		return ""
	# Android document identifiers and file paths can be case-sensitive.
	return uri.sha256_text()

static func flat_rotation(value: Dictionary) -> float:
	var angle: Variant = value.get("flat_rotation", 0.0)
	if not (angle is int or angle is float) or not is_finite(float(angle)) or absf(float(angle)) > 180.0: return 0.0
	return float(angle)

static func valid_mode(value: Variant) -> bool:
	if not value is Dictionary or not value.get("profile") in PROFILES:
		return false
	var geometry: Variant = value.get("geometry")
	if not (geometry is int or geometry is float) or not is_finite(float(geometry)) \
		or float(geometry) != floorf(float(geometry)) or int(geometry) not in [0, 1, 2, 3]:
		return false
	for name in ["stereo_sbs", "swap_eyes", "alpha_requested"]:
		if not value.get(name) is bool:
			return false
	for name in ["top_bottom", "stereo_half", "frame_sequential", "multiview", "depth_requested", "depth_manual", "packed_mask", "portrait_auto", "portrait_auto_explicit", "portrait_enhanced"]:
		if value.has(name) and not value[name] is bool:
			return false
	if value.has("portrait_strength"):
		var strength: Variant = value.portrait_strength
		if not (strength is float or strength is int) or not is_finite(float(strength)) or float(strength) < 0.0 or float(strength) > 1.0: return false
	return StereoView.valid(value) and ImmersiveAdjustments.valid(value) and VideoAspect.valid(value)

func _bank_path(bank: int) -> String:
	return directory.path_join("file_modes_%d.json" % bank)

func _value_field() -> String:
	return "mode"

func _valid_value(value: Variant) -> bool:
	return valid_mode(value)

func _normalize_value(value: Dictionary) -> Dictionary:
	var result := value.duplicate(true)
	result.geometry = int(result.geometry)
	if result.has("flat_rotation"): result.flat_rotation = flat_rotation(value)
	return result

func _recover_saved_value(value: Variant) -> Variant:
	if _valid_value(value): return _normalize_value(value)
	# Only display alignment, aspect and placement may be repaired. Preserve the projection/layout and all
	# other valid per-file choices; other stores derived from this class keep strict reads.
	if _value_field() != "mode" or not value is Dictionary: return null
	var repaired: Dictionary = value.duplicate(true)
	for field in ["viewing_eye", "stereo_horizontal", "stereo_vertical", "spatial_auto_disparity"] + ImmersiveAdjustments.KEYS + VideoAspect.FIELDS: repaired.erase(field)
	if not valid_mode(repaired): return null
	for field in ["viewing_eye", "stereo_horizontal", "stereo_vertical", "spatial_auto_disparity"]:
		if value.has(field):
			repaired[field] = value[field] if StereoView.valid({field: value[field]}) else (true if field == "spatial_auto_disparity" else 0)
	for field in ImmersiveAdjustments.KEYS:
		if value.has(field): repaired[field] = value[field] if ImmersiveAdjustments.valid({field: value[field]}) else 0.0
	for field in VideoAspect.FIELDS:
		if value.has(field): repaired[field] = value[field] if VideoAspect.valid({field: value[field]}) else ("original" if field == "video_aspect_preset" else 1.0)
	return _normalize_value(repaired)

static func _decode(text: String) -> Variant:
	var parser := JSON.new()
	return parser.data if parser.parse(text) == OK else null

func _read_bank(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > _max_bytes():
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
	if not (serial is int or serial is float) or not is_finite(float(serial)) \
		or float(serial) != floorf(float(serial)) or float(serial) < 1 or float(serial) > 9007199254740990.0:
		return {}
	var encoded: Variant = envelope.get("payload_json")
	if not encoded is String or encoded.sha256_text() != envelope.get("payload_sha256"):
		return {}
	var payload: Variant = _decode(encoded)
	if not payload is Dictionary or payload.get("sequence") != serial \
		or not payload.get("entries") is Dictionary or payload.entries.size() > _limit():
		return {}
	var result: Dictionary = {}
	for key in payload.entries:
		var entry: Variant = payload.entries[key]
		if not key is String or key.length() != 64 or not key.is_valid_hex_number(false) \
			or not entry is Dictionary:
			continue
		var recovered: Variant = _recover_saved_value(entry.get(_value_field()))
		if recovered == null: continue
		var updated: Variant = entry.get("updated")
		if not (updated is int or updated is float) or not is_finite(float(updated)) \
			or float(updated) != floorf(float(updated)) or float(updated) < 1 or float(updated) > float(serial):
			continue
		result[key] = {_value_field(): recovered, "updated": int(updated)}
		if entry.get("network") is bool: result[key].network = entry.network
	var skip: Variant = payload.get("legacy_skip", {})
	return {"sequence": int(serial), "entries": result, "legacy_skip": skip if skip is Dictionary else {}, "bytes": file.get_length()}

func load_saved() -> void:
	entries = {}
	_pages.clear()
	_stored_bytes = 0
	_legacy_skip = {}
	sequence = 0
	active_bank = -1
	dirty = false
	read_only = false
	for bank in 2:
		var value := _read_bank(_bank_path(bank))
		if value.get("unsupported_schema", false):
			read_only = true
			continue
		if not value.is_empty() and int(value.sequence) > sequence:
			sequence = int(value.sequence)
			entries = value.entries
			_legacy_skip = value.get("legacy_skip", {})
			active_bank = bank
			_stored_bytes = int(value.get("bytes", 0))

## Keep old files in place. Each full page branches on the next hex digit of
## the existing media key. Only the pages on that key's path need to be read.
## The different audio/subtitle timing stores share a field but not a filename.
func _paged() -> bool:
	return _page_enabled and _value_field() in ["mode", "video_picture", "tracks", "subtitle_layout", "timing",
		"subtitle_encoding", "whisper", "listening", "narration", "chroma_key"]

func _page_root() -> String:
	return directory.path_join("pages").path_join(_bank_path(0).get_file().trim_suffix("_0.json"))

func _trim_pages() -> void:
	if _pages.size() <= CLEAN_PAGES: return
	for prefix in _pages.keys():
		if _pages.size() <= CLEAN_PAGES: break
		if not _pages[prefix]._page_dirty: _pages.erase(prefix)

func _open_page(prefix: String) -> RefCounted:
	if _pages.has(prefix): return _pages[prefix]
	var page: RefCounted = get_script().new(_page_root().path_join(prefix))
	page.load_saved()
	_pages[prefix] = page
	return page

func _page_for(key: String, inserting := false) -> RefCounted:
	if key.is_empty() or not _paged() or entries.has(key): return self
	# Older installations can have 128 live entries plus reset markers. A marker
	# blocks legacy fallback, but it must not reserve a slot in a full page.
	var reset: RefCounted = self if _legacy_skip.has(key) else null
	var page: RefCounted = self
	var root := _page_root()
	for length in range(1, key.length() + 1):
		var prefix := key.left(length)
		# A deletion in the parent must not hide a key previously written below it.
		if not _pages.has(prefix) and not DirAccess.dir_exists_absolute(root.path_join(prefix)):
			if not inserting or (page.entries.size() + page._legacy_skip.size() < page._limit() and
					page._stored_bytes < page._max_bytes() * 0.75): break
		page = _open_page(prefix)
		if page.entries.has(key) or page.read_only: return page
		if page._legacy_skip.has(key): reset = page
	return reset if reset != null and not inserting else page

func lookup(uri: String) -> Dictionary:
	if not Privacy.settings_allowed(uri): return {}
	var key := entry_key(uri)
	var page := _page_for(key)
	var value: Dictionary = page.entries.get(key, {})
	if page != self and not page._page_dirty: _trim_pages()
	# An old encrypted setting is a read-only fallback. Unlocking never copies
	# the contents of the collection into the ordinary settings banks.
	if value.is_empty() and not key.is_empty() and not page._legacy_skip.has(key) and not _legacy_skip.has("all") \
			and Privacy.vault and Privacy.vault.protected and not Privacy.vault.locked \
			and (not _legacy_skip.has("network") or Privacy.is_local(uri)):
		return Privacy.vault.private_lookup(uri, directory.get_file() + "/" + _value_field())
	return value.get(_value_field(), {}).duplicate(true)

func remember(uri: String, mode: Dictionary) -> bool:
	if not Privacy.settings_allowed(uri): return false
	var key := entry_key(uri)
	if key.is_empty() or not _valid_value(mode):
		return false
	if lookup(uri) == mode:
		return true
	var page := _page_for(key, true)
	page._put_entry(key, {_value_field(): _normalize_value(mode), "updated": page.sequence + 1, "network": not Privacy.is_local(uri)})
	if _paged(): return true
	while entries.size() > _limit():
		var oldest := str(entries.keys()[0])
		for candidate in entries:
			if int(entries[candidate].updated) < int(entries[oldest].updated):
				oldest = candidate
		entries.erase(oldest)
	return true

func _put_entry(key: String, entry: Dictionary) -> void:
	# Reserve space for pending writes too, including JSON escaping of subtitle paths.
	if _paged():
		if entries.has(key): _stored_bytes -= JSON.stringify(JSON.stringify(entries[key])).to_utf8_buffer().size()
		else: _stored_bytes += key.length() + 8
		_stored_bytes += JSON.stringify(JSON.stringify(entry)).to_utf8_buffer().size()
	entries[key] = entry
	dirty = true

func entry_key(uri: String) -> String:
	return key_for(str(identity_aliases.get(uri, uri)))

func skip_legacy_settings(network_only: bool) -> void:
	if not network_only: _legacy_skip.clear()
	_legacy_skip["network" if network_only else "all"] = true

func skip_legacy_key(key: String) -> bool:
	if key.is_empty() or not Privacy.vault or not Privacy.vault.protected or _legacy_skip.has("all"): return false
	if _page_for(key)._legacy_skip.has(key): return false
	var page := _page_for(key, true)
	page._legacy_skip[key] = true
	page.dirty = true
	if not _paged() and _legacy_skip.size() > LIMIT: skip_legacy_settings(false)
	return true

func _max_bytes() -> int: return MAX_BYTES

func _limit() -> int: return LIMIT

func register_usb_identity(uri: String, identity: String) -> bool:
	if not uri.begins_with("usb://") or not identity.begins_with("usb://stable/") or identity.length() > 8192: return false
	var volume := identity.trim_prefix("usb://stable/").get_slice("/", 0)
	if volume.length() != 64 or not volume.is_valid_hex_number(false): return false
	if identity_aliases.get(uri, "") == identity: return false
	identity_aliases[uri] = identity
	return true

func _commit(staged: String, target: String) -> Error:
	return DirAccess.rename_absolute(staged, target)

## Rewrite both banks so deleted private data cannot return through recovery.
func _purge_here(keys: Array) -> bool:
	for key in keys: entries.erase(key)
	dirty = true
	if not _save_bank(): return false
	dirty = true
	return _save_bank()

func purge_keys(keys: Array) -> bool:
	if not _paged() or keys.is_empty(): return _purge_here(keys)
	var groups := {}
	for key in keys:
		var page := _page_for(key)
		if not groups.has(page): groups[page] = []
		groups[page].append(key)
	for page in groups:
		if not page._purge_here(groups[page]):
			last_error = page.last_error
			return false
	_trim_pages()
	return true

func _purge_scope_here(network_only: bool) -> bool:
	var keys := entries.keys()
	if network_only: keys = keys.filter(func(key): return entries[key].get("network", false))
	return _purge_here(keys)

func purge_scope(network_only: bool) -> bool:
	if not _purge_scope_here(network_only): return false
	if not _paged(): return true
	var prefixes := _pages.keys()
	var root := _page_root()
	if DirAccess.dir_exists_absolute(root):
		var folder := DirAccess.open(root)
		if not folder: return false
		for prefix in folder.get_directories():
			if prefix.length() <= 64 and prefix.is_valid_hex_number(false) and not _pages.has(prefix): prefixes.append(prefix)
	for prefix in prefixes:
		var page := _open_page(prefix)
		if not page._purge_scope_here(network_only):
			last_error = page.last_error
			return false
		_trim_pages()
	return true

func forget_key(key: String) -> bool:
	if skip_legacy_key(key): return purge_keys([key])
	var page := _page_for(key)
	if not page.entries.has(key):
		_trim_pages()
		return true
	if page.active_bank >= 0: return purge_keys([key])
	page.entries.erase(key)
	if page.entries.is_empty() and page._legacy_skip.is_empty():
		page.dirty = false
		page._stored_bytes = 0
	return true

func relocate_and_save(old_uri: String, new_uri: String) -> bool:
	# No setting for this file is normal. A destination write failure is not.
	var key := entry_key(old_uri)
	if key != entry_key(new_uri) and _page_for(key).entries.has(key):
		if not relocate(old_uri, new_uri): return false
	return save()

func relocate(old_uri: String, new_uri: String, title: String = "") -> bool:
	var old_key := entry_key(old_uri)
	var new_key := entry_key(new_uri)
	if old_key.is_empty() or new_key.is_empty() or old_key == new_key: return false
	var source := _page_for(old_key)
	if not source.entries.has(old_key) or read_only or source.read_only: return false
	var value: Dictionary = source.entries[old_key].duplicate(true)
	var target := _page_for(new_key, true)
	if target.read_only: return false
	if value.has("uri"): value.uri = new_uri
	if value.has("title") and not title.is_empty(): value.title = title.left(256)
	if source != target:
		value.updated = target.sequence + 1
		# Commit the destination before retiring the source, even on a full disk.
		var previous: Variant = target.entries.get(new_key)
		var pending: bool = target._page_dirty
		var before: int = target._stored_bytes
		target._put_entry(new_key, value)
		if not target._save_bank():
			last_error = target.last_error
			if previous == null: target.entries.erase(new_key)
			else: target.entries[new_key] = previous
			target.dirty = pending
			target._stored_bytes = before
			return false
	else:
		target.entries[new_key] = value
	source.entries.erase(old_key)
	source.dirty = true
	return true

func _payload(serial: int) -> Dictionary:
	var result := {"sequence": serial, "entries": entries}
	if not _legacy_skip.is_empty(): result.legacy_skip = _legacy_skip
	return result

func save() -> bool:
	if read_only and dirty:
		last_error = ERR_UNAVAILABLE
		return false
	if not _save_bank(): return false
	for page in _pages.values():
		if not page._save_bank():
			last_error = page.last_error
			return false
	_trim_pages()
	last_error = OK
	return true

func _save_bank() -> bool:
	if not _page_dirty:
		return true
	if read_only:
		last_error = ERR_UNAVAILABLE
		return false
	if sequence >= 9007199254740990:
		last_error = ERR_OUT_OF_MEMORY
		return false
	last_error = DirAccess.make_dir_recursive_absolute(directory)
	if last_error != OK:
		return false
	var next_bank := 0 if active_bank != 0 else 1
	var target := _bank_path(next_bank)
	var staged := target + ".tmp"
	var encoded := JSON.stringify(_payload(sequence + 1))
	var serialized := JSON.stringify({"schema_version": VERSION, "sequence": sequence + 1,
		"payload_json": encoded, "payload_sha256": encoded.sha256_text()})
	var byte_count := serialized.to_utf8_buffer().size()
	if byte_count > _max_bytes():
		last_error = ERR_OUT_OF_MEMORY
		return false
	var file := FileAccess.open(staged, FileAccess.WRITE)
	if not file:
		last_error = FileAccess.get_open_error()
		return false
	file.store_string(serialized)
	file.flush()
	last_error = file.get_error()
	file.close()
	if last_error != OK:
		return false
	if _read_bank(staged).get("sequence", 0) != sequence + 1:
		last_error = ERR_FILE_CORRUPT
		return false
	last_error = _commit(staged, target)
	if last_error != OK:
		return false
	sequence += 1
	active_bank = next_bank
	_stored_bytes = byte_count
	dirty = false
	return true

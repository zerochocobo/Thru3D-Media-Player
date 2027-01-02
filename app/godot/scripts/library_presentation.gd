extends RefCounted
## Local presentation only: never fetch metadata or change playback/history.
const I18n := preload("res://scripts/i18n.gd")
const Location := preload("res://scripts/media_location.gd")
const Providers := preload("res://scripts/provider_icons.gd")
const Facts := preload("res://scripts/media_facts.gd")

static func mode(value: Variant) -> String:
	return "list" if value == "list" else "grid"

static func key(row: Dictionary) -> String:
	if row.has("archive_key"): return str(row.archive_key)
	for field in ["scene", "container_node", "container", "search_result"]:
		if row.get(field) is Dictionary:
			var node: Dictionary = row[field]
			return str(node.get("uri", node.get("id", node.get("relative_path", node.get("search_token", "")))))
	return str(row.get("uri", row.get("id", "")))

static func anchor(rows: Array, scroll: float, columns: int) -> Dictionary:
	var index := mini(maxi(0, floori(scroll + 0.001) * columns), maxi(0, rows.size() - 1))
	return {"key": key(rows[index]) if not rows.is_empty() else "", "index": index, "fraction": scroll - floorf(scroll + 0.001)}

static func position(rows: Array, saved: Dictionary, columns: int) -> float:
	var index := int(saved.get("index", 0))
	var found := anchor_index(rows, saved)
	if found >= 0: index = found
	var offset := float(saved.get("line_offset", 0.0))
	if int(saved.get("columns", columns)) != columns:
		offset = float(int(saved.get("item_offset", 0)) / columns)
	return float(maxi(0, index) / columns) - offset + clampf(float(saved.get("fraction", 0.0)), 0.0, 0.99)

static func anchor_index(rows: Array, saved: Dictionary) -> int:
	var identity := str(saved.get("key", ""))
	if not identity.is_empty():
		for i in rows.size():
			var candidate := browse_key(rows[i]) if saved.get("browse", false) else key(rows[i])
			if (candidate.sha256_text() if saved.get("hashed", false) else candidate) == identity:
				return i
	return -1

static func browse_key(row: Dictionary) -> String:
	if row.has("archive_key"): return key(row)
	var node: Dictionary = row.get("container", row)
	var native_id := str(node.get("cloud_id", row.get("cloud_id", "")))
	if not native_id.is_empty(): return "cloud-id:" + native_id
	# DLNA object IDs survive changes to temporary HTTP resource URLs.
	if not str(node.get("id", "")).is_empty(): return "id:" + str(node.id)
	return key(row)

## Keep the opened folder at its previous screen row even if siblings were inserted.
static func folder_anchor(rows: Array, scroll: float, columns: int, row: Dictionary) -> Dictionary:
	var saved := anchor(rows, scroll, columns)
	var identity := key(row)
	for i in rows.size():
		if key(rows[i]) == identity:
			saved.item_offset = i - int(saved.index); saved.columns = columns
			saved.key = identity; saved.index = i
			saved.line_offset = float(i / columns) - floorf(scroll + 0.001)
			break
	return saved

static func time(ms: int) -> String:
	var seconds := maxi(0, ms / 1000)
	return "%d:%02d:%02d" % [seconds / 3600, seconds / 60 % 60, seconds % 60] if seconds >= 3600 else "%d:%02d" % [seconds / 60, seconds % 60]

static func size(bytes: int) -> String:
	if bytes <= 0: return ""
	if bytes >= 1073741824: return "%.1f GB" % (bytes / 1073741824.0)
	if bytes >= 1048576: return "%.1f MB" % (bytes / 1048576.0)
	return "%d KB" % maxi(1, ceili(bytes / 1024.0))

static func date(ms: int) -> String:
	if ms <= 0: return ""
	var local := ms / 1000 + int(Time.get_time_zone_from_system().bias) * 60
	return Time.get_datetime_string_from_unix_time(local).left(10)

static func source(uri: String) -> String:
	if uri.is_empty(): return ""
	if uri.begins_with("dlna://"): return "DLNA"
	if uri.begins_with("smb://"): return "SMB"
	if uri.begins_with("cloud://"): return I18n.t("Cloud drives")
	if uri.begins_with("medialib://"): return I18n.t("Media servers")
	if uri.begins_with("http://") or uri.begins_with("https://"): return "DLNA / HTTP"
	return I18n.t("Local files")

## Where a recent or favorite entry lives, as the glyph its library section uses.
static func source_icon(row: Dictionary) -> String:
	var location: Dictionary = row.get("location", {}) if row.get("location") is Dictionary else {}
	var uri := str(row.get("uri", ""))
	# An archive page or comic belongs to wherever its container file is stored.
	if location.get("type") == "archive":
		uri = str(location.get("source_uri", uri))
		location = location.parent if location.get("parent") is Dictionary else {}
	var kind := str(location.get("type", ""))
	if uri.begins_with("usb://"): return "usb"
	if uri.begins_with("smb://") or kind == "smb": return "server"
	if uri.begins_with("cloud://") or kind == "cloud": return Providers.key(str(row.get("source_provider", "")), "cloud")
	if uri.begins_with("medialib://") or kind == "server": return Providers.key(str(row.get("source_provider", "")), "media_library")
	if uri.begins_with("dlna://") or uri.begins_with("http://") or uri.begins_with("https://") or kind == "dlna": return "cast"
	if uri.begins_with("file://") or uri.begins_with("/") or uri.begins_with("content://") or kind == "local": return "device"
	return ""

## The mark a card or row wears: none for this device's own files, so a mark means "not here"
## (2026-12-04, a user found the device glyph on every local card made the others hard to pick out).
static func badge_icon(row: Dictionary) -> String:
	var icon := source_icon(row)
	return "" if icon == "device" else icon

## Resolution and frame rate the listing carries or that were learned earlier (media_facts.gd):
## played, opened in picture mode, or given a new library picture. Nothing is read for it.
static func known_facts(node: Dictionary, uri: String, photo: bool) -> Dictionary:
	var known := {}
	if int(node.get("width", 0)) > 0 and int(node.get("height", 0)) > 0:
		known = {"width": node.width, "height": node.height, "fps": float(node.get("fps", 0.0))}
	var learned := Facts.lookup(uri, int(node.get("size", -1)), int(node.get("modified", -1)))
	if known.is_empty(): known = learned.duplicate()
	elif float(known.fps) <= 0.0: known.fps = float(learned.get("fps", 0.0))
	known.kind = "image" if photo else "video"
	return known

static func local_record(catalog: RefCounted, uri: String) -> Dictionary:
	if not catalog or uri.is_empty(): return {}
	if catalog.has_method("lookup"): return catalog.lookup(uri)
	if catalog.has_method("list_recent"):
		for item in catalog.list_recent():
			if item.get("uri", "") == uri: return item
	return {}

static func progress_time_ms(record: Dictionary) -> int:
	return int(1000.0 * maxf(float(record.get("opened_at", 0)), float(record.get("progress_at", 0))))

## Only Emby, Jellyfin and Stash supply server_played_ms. Within one save interval prefer the headset, including
## an explicit zero after completion. A server item cannot identify which version was watched.
static func use_local_progress(node: Dictionary, local: Dictionary) -> bool:
	if local.is_empty(): return false
	if not node.has("server_played_ms") or node.get("position_unknown", false): return true
	if node.has("source_id") or node.get("uri", "") != local.get("uri", ""): return true
	var saved := progress_time_ms(local)
	return saved <= 0 or int(node.server_played_ms) <= saved + 5000

static func info(row: Dictionary, catalog: RefCounted = null, recent: bool = false) -> Dictionary:
	if row.has("model_id"):
		var format := str(row.get("model_format", ""))
		var details := PackedStringArray([I18n.t("3D model")])
		if not format.is_empty(): details.append(format)
		if int(row.get("size", 0)) > 0: details.append(size(int(row.size)))
		if row.has("source_label"): details.append(str(row.source_label))
		var caption := " · ".join(details)
		return {"subtitle": caption, "status": "", "ratio": -1.0, "badge": format, "card_detail": caption, "folder": false}
	if row.has("reading_card"):
		var reading: Dictionary = row.get("reading",{})
		var pages := int(reading.get("pages",0))
		var first := int(reading.get("page",0))
		var last := int(reading.get("last",first))
		var badge := str(row.get("uri","")).get_extension().to_upper()
		if badge == "PAGES": badge = "Komga"
		var ratio := -1.0
		if pages >= last and last >= first and first > 0:
			badge = ("%d–%d" % [first,last] if first < last else str(first)) + " / " + str(pages)
			ratio = float(last)/pages
		var caption := str(reading.get("chapter",badge))
		return {"subtitle":caption,"status":"","ratio":ratio,"badge":badge,"card_detail":caption,"folder":false}
	if row.has("archive_path"):
		var directory: bool = row.get("folder", false)
		var bytes_text := size(int(row.get("size", -1))) if not directory else ""
		var detail := str(row.get("detail", bytes_text))
		return {"subtitle": detail, "status": "", "ratio": -1.0, "badge": bytes_text, "card_detail": detail, "folder": directory}
	var node: Dictionary = row.get("scene", row.get("container_node", row.get("container", row.get("search_result", row))))
	var folder: bool = row.has("container") or row.has("container_node") or row.get("folder", false) or row.get("kind") == "folder"
	var photo: bool = row.get("kind", node.get("kind", "video")) == "image"
	var uri := str(node.get("uri", row.get("uri", "")))
	var bytes := size(int(node.get("size", row.get("size", -1)))) if not folder else ""
	var known := known_facts(node, uri, photo) if not folder else {}
	# Only creation-ordered pages supply this display field. Keep modified for file identity.
	var display_date := date(int(node.get("created", node.get("modified", row.get("modified", -1)))))
	var duration := int(node.get("duration_ms", row.get("duration_ms", -1)))
	var position_ms := int(node.get("position_ms", row.get("position_ms", 0)))
	var local := local_record(catalog, uri)
	if use_local_progress(node, local):
		position_ms = int(local.get("position_ms", 0))
		if int(local.get("duration_ms", -1)) > 0: duration = int(local.duration_ms)
		elif int(node.get("part_count", 1)) > 1: duration = -1
	var parts: Array[String] = []
	if row.has("search_result"):
		var path := str(node.get("relative_path", "")).get_base_dir().trim_prefix("/")
		if not path.is_empty(): parts.append(path)
		if not bytes.is_empty(): parts.append(bytes)
	elif recent:
		var account := str(row.get("source_label", ""))
		if not account.is_empty(): parts.append(account)
		if folder:
			var location := Location.clean(row.get("location", {}))
			var path := Location.folder_path(location)
			var first := path.get_slice(" / ", 0)
			if not first.is_empty() and (first == account or account.ends_with(" · " + first)):
				path = path.trim_prefix(first).trim_prefix(" / ")
			if not path.is_empty(): parts.append(path)
			elif parts.is_empty() and location.get("type") in ["cloud", "server"]:
				parts.append(I18n.t("Cloud drives" if location.type == "cloud" else "Media servers"))
		elif account.is_empty() and source_icon(row) != "device":
			var origin := source(uri)
			if not origin.is_empty(): parts.append(origin)
		if duration > 0 and not photo and not folder: parts.append(time(duration))
		if not folder:
			var facts := Facts.caption(known)
			if not facts.is_empty(): parts.append(facts)
	elif folder:
		var count := -1 if node.get("count_unsure", false) else int(node.get("child_count", -1))
		if bool(node.get("volume", false)) and bool(node.get("removable", false)):
			parts.append(I18n.t("App managed" if bool(node.get("managed_usb", false)) else "USB drive"))
			if bool(node.get("read_only", false)): parts.append(I18n.t("Read-only"))
		elif count >= 0: parts.append(I18n.t("%d items") % count)
		elif not display_date.is_empty(): parts.append(display_date)
	elif row.has("scene"):
		var year := int(node.get("year", 0))
		if year > 0: parts.append(str(year))
		if duration > 0: parts.append(time(duration))
		if not bytes.is_empty(): parts.append(bytes)
		if year <= 0 and int(node.get("height", 0)) > 0: parts.append("%dp" % int(node.height))
	else:
		# Size · length · 3840×2160 · 59.94 fps · date; a long row loses its end first.
		if not bytes.is_empty(): parts.append(bytes)
		if duration > 0 and not photo: parts.append(time(duration))
		var facts := Facts.caption(known)
		if not facts.is_empty(): parts.append(facts)
		if not display_date.is_empty(): parts.append(display_date)
	var status := ""
	var ratio := -1.0
	if not folder and not photo:
		if position_ms > 0:
			status = time(position_ms) + " / " + time(duration) if duration > 0 else I18n.t("Played to %s") % time(position_ms)
			if duration > 0: ratio = clampf(float(position_ms) / duration, 0.0, 1.0)
		elif local.is_empty() and node.get("watched", false): status = I18n.t("Watched")
	var badges: Array[String] = []
	# The JPG and HEIC of a shot have the same long stem. Keep their
	# formats visible in both views even when the end of the title is clipped.
	if photo and not folder:
		var name := str(node.get("title",row.get("title",uri.get_file())))
		if name.begins_with("Thru3D-"):
			var ext := name.get_extension().to_upper()
			if ext in ["JPG","HEIC"]:
				badges.append(ext)
				parts.push_front(ext)
	if not bytes.is_empty(): badges.append(bytes)
	if position_ms > 0 and not photo and not folder: badges.append(time(position_ms))
	elif badges.is_empty() and duration > 0 and not photo and not folder: badges.append(time(duration))
	# A card has room for "8K", not for 7680×3840; the list gives the numbers.
	var definition := Facts.definition(known) if not folder else ""
	if not definition.is_empty(): badges.push_front(definition)
	var card_parts := parts.duplicate()
	if row.has("scene") and not status.is_empty():
		card_parts.append(time(position_ms) if position_ms > 0 else status)
	return {"subtitle": " · ".join(parts), "status": status, "ratio": ratio, "badge": " · ".join(badges), "card_detail": " · ".join(card_parts), "folder": folder}

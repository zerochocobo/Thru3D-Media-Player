extends RefCounted
## History/cache and per-file settings have independent policies at the write boundary.
const ALL := "all"
const LOCAL := "local"
const NONE := "none"
static var mode := ALL
static var file_settings := ALL
static var vault: RefCounted
static var sources: Dictionary = {}

static func configure(value: String) -> void:
	mode = value if value in [ALL, LOCAL, NONE] else NONE

static func configure_file_settings(value: String) -> void:
	file_settings = value if value in [ALL, LOCAL, NONE] else NONE

static func restore(settings: ConfigFile) -> void:
	configure(str(settings.get_value("privacy", "history", ALL if settings.get_value("library", "history", true) else NONE)))
	# Legacy history choices never disable the newly independent settings memory.
	configure_file_settings(str(settings.get_value("privacy", "file_settings", ALL)))

static func is_local(uri: String) -> bool:
	if uri.begins_with("model://"): return true
	if uri.begins_with("archive-image://"): return is_local(uri.get_slice("/", 2).uri_decode())
	if sources.has(uri): return bool(sources[uri])
	if preload("res://scripts/media_uri.gd").filename(uri).to_lower().ends_with(".strm"): return false
	return uri.begins_with("file://") or uri.begins_with("usb://") or uri.begins_with("content://media/") or uri.begins_with("content://com.android.externalstorage.documents/")

## A film that must not be named outside the player: from 115's hidden folder, or kept in locked favourites.
static func discreet(uri: String, metadata: Dictionary = {}) -> bool:
	return uri.begins_with("cloud://hidden115-") or (vault != null and vault.get("protected") == true \
		and (metadata.get("from_favorites", false) or vault.has_record(uri)))

static func record_allowed(uri: String) -> bool:
	if uri.begins_with("cloud://hidden115-") or preload("res://scripts/pdf_pages.gd").container_page(uri): return false
	return mode == ALL or (mode == LOCAL and is_local(uri))

static func settings_allowed(uri: String) -> bool:
	if uri.begins_with("cloud://hidden115-") or preload("res://scripts/pdf_pages.gd").container_page(uri): return false
	return file_settings == ALL or (file_settings == LOCAL and is_local(uri))

static func persist_allowed(uri: String) -> bool:
	return settings_allowed(uri) and not uri.begins_with("externalvideo://")

static func cache_allowed(uri: String) -> bool:
	return record_allowed(uri) and not uri.begins_with("externalvideo://")

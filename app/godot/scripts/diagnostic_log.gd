class_name DiagnosticLog extends RefCounted

const EVENT_PATH := "user://diagnostics/events.jsonl"
## The previous generation; together the log stays within 2 * MAX_BYTES on the headset.
const ROTATED_PATH := "user://diagnostics/events.1.jsonl"
const MAX_BYTES := 4 * 1024 * 1024
## Tests redirect the log; the directory is created once per run.
static var path := EVENT_PATH
static var rotated_path := ROTATED_PATH
static var _dir_ready := ""
## Settings' upload and the failure panels' one-tap upload say the same about where a log goes.
const UPLOAD_TIP := "Sends this log to the developer. Media names, accounts and link parameters are masked, and it is deleted after 30 days. Quote the code when you report a problem."
const SUPPORT_EMAIL := "ffskyteam@gmail.com"
const SAVE_TIP := "Saved in the headset's Download/Thru3D/logs folder. Copy it with a USB cable to a computer, or send it from the headset's file manager."
## The Android crash ring; set once the plugin is known. Stage names, sizes and counts only.
static var trail_sink: Object = null

## Both the settings page and the playback failure panel use this result. Only YVR
## keeps a reason for the next saved log. The Android callback can contain arbitrary text.
static func upload_failure(error: String, yvr: bool, quick: bool) -> String:
	if not yvr:
		return "Too many uploads, try again later" if error in ["rate_limited", "quota"] else "Could not upload"
	var reason := error
	if error not in ["dns", "timeout", "tls", "connection", "too_large", "rate_limited", "quota", "format", "bad_reply"]:
		var status := error.right(3).to_int()
		reason = error if status >= 100 and status <= 599 and error == "http_%d" % status else "other"
	record("yvr_log_upload_failed", {"reason": reason, "quick": quick})
	match reason:
		"rate_limited", "quota", "http_429": return "Too many uploads, try again later"
		"dns": return "Cannot resolve the upload server"
		"timeout": return "Upload timed out"
		"tls": return "Secure upload connection failed"
		"connection": return "Cannot connect to the upload server"
		"too_large", "http_413": return "Log too large. Save it instead."
		"format", "http_415": return "Log format rejected"
		"bad_reply": return "Upload server response invalid"
		"other": return "Could not upload. Save the log instead."
	return "Upload server error"

## A step kept across a crash (see CrashTrail.kt). Cheap and safe from worker threads.
static func trail(stage: String, detail: String = "") -> void:
	if trail_sink: trail_sink.crash_trail(stage, detail)

static func record(event: String, details: Dictionary = {}) -> void:
	var privacy := preload("res://scripts/media_privacy.gd")
	if privacy.mode != privacy.ALL or (privacy.vault != null and privacy.vault.protected): return
	var entry := {
		"schema_version": 1,
		"event": event,
		"monotonic_us": Time.get_ticks_usec(),
		"unix_seconds": Time.get_unix_time_from_system(),
		"details": details,
	}
	var line := JSON.stringify(entry)
	print("[VP_EVENT] ", line)
	if _dir_ready != path:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		_dir_ready = path
	var file := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else null
	if file and file.get_length() >= MAX_BYTES:
		var size := file.get_length()
		file.close(); file = null
		_rotate(size)
	if not file: file = FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.seek_end()
		file.store_line(line)

## Keeps one previous generation. A file far over the cap (written before rotation existed) is
## dropped instead of kept, so an upgrade does not leave tens of MB behind.
static func _rotate(size: int) -> void:
	if FileAccess.file_exists(rotated_path): DirAccess.remove_absolute(rotated_path)
	if size > 2 * MAX_BYTES or DirAccess.rename_absolute(path, rotated_path) != OK:
		DirAccess.remove_absolute(path)

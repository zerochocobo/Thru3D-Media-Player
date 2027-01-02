extends RefCounted

const I18n := preload("res://scripts/i18n.gd")

## Present fixed messages; signed addresses and server responses stay out of the UI.
const MESSAGES := {
	"STRM_EMPTY": "STRM is empty. Add one media address.",
	"STRM_TOO_LARGE": "STRM is too large (maximum 64 KB).",
	"STRM_INVALID_TEXT": "STRM must be a UTF-8 or UTF-16 text file.",
	"STRM_MULTIPLE_TARGETS": "STRM must contain only one media address.",
	"STRM_INVALID_ADDRESS": "The media address in STRM is invalid.",
	"STRM_UNSUPPORTED_ADDRESS": "This STRM address or protocol is unsupported.",
	"STRM_WINDOWS_PATH": "Windows paths cannot be opened here. Use SMB or HTTP.",
	"STRM_RELATIVE_PATH_UNAVAILABLE": "This STRM source requires an absolute media address.",
	"STRM_SMB_CONNECTION_REQUIRED": "Add the STRM target's SMB server to the library first.",
	"STRM_RECURSIVE": "STRM links form a loop or exceed four levels.",
	"STRM_READ_FAILED": "Cannot read STRM. Check the file and connection.",
	"STRM_READ_TIMEOUT": "Reading STRM timed out. Check the connection.",
	"STRM_ACCESS_DENIED": "STRM access denied. Check authentication or link expiry.",
	"STRM_NOT_FOUND": "The STRM file was not found or its link expired.",
	"STRM_TARGET_UNAVAILABLE": "Cannot access the STRM target. Check the path and account.",
	"LOCAL_DOCUMENT_PROVIDER_FAILED": "The system file provider could not open this file. Try again.",
	"MPV_OPEN_TIMEOUT": "Opening media timed out. Check the link and connection.",
	"MPV_OUTPUT_TIMEOUT": "Video output timed out. Try opening the video again.",
	"MPV_BUFFER_TIMEOUT": "Media buffering timed out. Check the connection.",
	"MPV_READ_STALL": "The media server stopped sending data. Check the server and network.",
	"MPV_CLOUD_TIMEOUT": "The cloud drive did not respond in time. Try again later.",
	"MPV_READ_REFUSED": "Media access was denied.",
	"MPV_PLAYBACK_STUCK": "Playback is stuck here. Restart the app or skip ahead.",
	"MPV_AUDIO_UNAVAILABLE": "This audio track can't be played.",
	"MPV_RVM_FAILED": "AI passthrough failed. Turn it off to play the video."
}

## The drive's own number: the only thing that lets the user, or a log, look the refusal up (115, 990043).
const CLOUD_REFUSED := "The cloud drive refused to open this file (code %s). Try again later, or check the file in the drive's own app."
## The same with the drive's own sentence, in the drive's own language (990043 on four headsets, listed nowhere).
const CLOUD_REFUSED_SAYING := "The cloud drive refused to open this file: “%s” (code %s)."

const REASONS := {
	"access_denied": "Media access was denied.",
	"login_required": "Sign in to your cloud account again.",
	"not_found": "The media file was not found.",
	"storage_full": "The headset's storage is full. Free up some space and try again.",
	"storage_provider_failed": "The system file provider could not open this file. Try again.",
	"file_access_denied": "The headset refused access to this file. Open Local files and allow file access, then try again.",
	"usb_reopen": "This USB drive was reconnected. Open it again from Local files, then play again.",
	"usb_absent": "No USB drive was detected. Plug it in, open it from Local files, then play again.",
	"usb_denied": "This app is not allowed to read the USB drive yet. Allow it in the system prompt, then play again.",
	"volume_absent": "The USB drive or memory card with this file is not connected. Connect it, then play again.",
	"drive_read_error": "The drive that holds this file reported a read error. Check the drive, or copy the file to another one, then try again.",
	"cloud_same_name": "This folder has several files with the same name. Open the one you want from its folder, or rename it in the drive's own app.",
	"source_missing": "The media file or cloud account was not found.",
	"link_expired": "The media link has expired.",
	"file_changed": "The media file changed. Refresh the folder.",
	"location_expired": "Cloud folder location expired. Open it again from its cloud folder.",
	"disc_incomplete": "The DVD folder is incomplete. Play its VOB files instead.",
	"bluray_incomplete": "The Blu-ray folder is incomplete. Play the M2TS files in its STREAM folder instead.",
	"disc_image_incomplete": "The disc image is incomplete: its playback index is missing or blank. Download or upload it again.",
	"not_a_disc": "This .iso file is not a usable disc image. It may be damaged or another kind of file.",
	"network_timeout": "Reading media timed out.",
	"cloud_timeout": "The cloud drive did not respond in time. Try again later.",
	"connections_limited": "The cloud drive's download server has too many connections open. Wait a minute or two and open it again; playing or downloading from the same account on other devices also uses connections.",
	"download_limited": "The cloud drive is limiting downloads for now: its download traffic may be used up, or it got too many requests. Try again later.",
	"server_timeout": "The media server did not respond in time. Check the server and try again.",
	"tls_failed": "Cannot verify the media server's certificate. Check its HTTPS configuration.",
	"sender_local_address": "The video's segment addresses point to the sending device itself, which this headset cannot reach. Turn off the sender's proxy or cast a direct link.",
	"host_not_found": "The media server could not be found.",
	"connection_failed": "Could not connect to the media server.",
	"smb_full": "The SMB server accepts no more connections. Close the connections from other devices, or restart the server, then try again.",
	"smb_no_answer": "This computer does not answer. Check that it is on and awake, and that its address has not changed, then try again.",
	"smb_share_missing": "This shared folder is no longer on the computer. Share it again there, or open the file from where it is now.",
	"smb_file_denied": "This account is not allowed to open this file. Change the file's permissions on the computer, or sign in with another account.",
	"smb_other_network": "The headset and this computer are not on the same network. Connect both to the same router, then try again.",
	"dlna_server_missing": "This DLNA server was not found. Make sure it is turned on and on the same network as the headset, then try again.",
	"http_error": "The media server returned an error.",
	"server_busy": "The media server is busy or not ready yet. Try again later.",
	"server_rate_limited": "The media server says requests are coming too fast. Wait a minute, then try again.",
	"source_cut": "The media server closed the connection without sending the video. Try again later, or check the server.",
	"cloud_no_address": "The cloud drive did not give a download address for this file. Try again later.",
	"cloud_answer_unusable": "The cloud drive returned incomplete file information. Refresh the folder and try again.",
	"not_media": "The server returned non-media content.",
	"range_unsupported": "The server does not support the required byte-range requests.",
	"invalid_range": "The server returned an invalid byte range.",
	"invalid_response": "The media server returned an invalid response.",
	"redirect_failed": "The media link redirected too many times.",
	"stream_interrupted": "The media stream was interrupted.",
	"unknown_format": "Cannot recognize the media format. It may be unsupported or damaged.",
	"media_blank": "The beginning of this file is empty, so it was probably not fully downloaded or uploaded. Download or upload it again.",
	"archive_file": "This file is a compressed archive (such as ZIP, RAR or 7z), not a video. Extract it first, then play the video inside.",
	"insv_unsupported": "The player does not recognize the two-lens parameters in this Insta360 file. Please send a sample clip or a download link to ffskyteam@gmail.com so this camera can be supported. For now, export it as a 360 video in the Insta360 app.",
	"insv_one_lens": "This Insta360 camera saves each lens in its own file. Keep the _00_ and _10_ files in the same folder, with their original names.",
	"insv_decoder": "This headset could not decode both lenses of this Insta360 video at once. Play the .lrv file with the same date and time instead.",
	"osv_unsupported": "The player does not recognize the two-lens parameters in this DJI file. Please send a sample clip or a download link to ffskyteam@gmail.com so this camera can be supported. For now, export it as a 360 video in the DJI Mimo app.",
	"osv_decoder": "This headset could not decode both lenses of this DJI video at once. Export it as a 360 video in the DJI Mimo app instead.",
	"nothing_to_play": "No playable audio or video tracks were found.",
	"decoder_failed": "The video decoder could not be started.",
	"spatial_unsupported": "The player cannot tell the left and right eyes apart in this spatial video. Please send a short sample clip or a download link to ffskyteam@gmail.com so it can be supported.",
	"resolution_unsupported": "The video resolution exceeds what the player supports.",
	"decoder_capacity_exceeded": "The video exceeds this device's hardware decoding.",
	"video_profile_unsupported": "This video is HEVC Rext, a professional camera format (such as 4:2:2) that the headset's hardware decoder cannot play. Convert it to standard HEVC or H.264 (4:2:0).",
	"audio_output_failed": "Audio output could not be initialized.",
	"video_output_failed": "Video output could not be initialized.",
	"source_format_changed": "Video output could not be initialized.",
	"source_frame_lost": "Video output could not be initialized.",
	"output_timeout": "Video output timed out. Try opening the video again.",
	"media_damaged": "The file data is damaged or incomplete and cannot be decoded.",
	"media_incomplete": "The file is incomplete: its index is missing. Download or upload it again.",
	"ai_gpu_unavailable": "AI passthrough GPU initialization failed. Turn it off to play the video.",
	"ai_processing_failed": "AI passthrough failed. Turn it off to play the video."
}
## Waits that ran out: the source's own speed explains them better than the wait does, when it is known.
const SLOW_CODES := ["MPV_OPEN_TIMEOUT", "MPV_OUTPUT_TIMEOUT", "MPV_BUFFER_TIMEOUT"]
const STAGES := {"resolving": "Resolving media", "reading": "Reading media", "parsing": "Parsing media",
	"decoding": "Decoding video", "audio": "Decoding audio", "output": "Initializing output", "opening": "Opening media",
	"ai_initialization": "Initializing AI passthrough", "ai_processing": "Processing AI passthrough"}
const MPV_REASONS := {-14: "audio_output_failed", -15: "video_output_failed", -16: "nothing_to_play", -17: "unknown_format"}

## A one-tap log upload files the failure under the problem type the user would most likely pick
## (library_menu DIAGNOSTIC_CATEGORIES): reaching the media, AI passthrough, audio, or playback.
const FILES_NETWORK_REASONS := ["access_denied", "login_required", "not_found", "storage_full", "storage_provider_failed", "file_access_denied", "usb_reopen", "usb_absent", "usb_denied", "volume_absent", "drive_read_error", "smb_other_network", "smb_no_answer", "smb_share_missing", "smb_file_denied", "server_rate_limited", "cloud_same_name", "source_missing",
	"link_expired", "file_changed", "location_expired", "disc_incomplete", "bluray_incomplete", "disc_image_incomplete", "not_a_disc", "media_incomplete", "media_blank", "archive_file", "network_timeout", "cloud_timeout", "connections_limited", "tls_failed", "host_not_found", "connection_failed", "smb_full", "dlna_server_missing",
	"download_limited", "cloud_refused", "cloud_no_address", "cloud_answer_unusable", "http_error", "server_busy", "source_cut", "not_media", "range_unsupported", "invalid_range", "invalid_response", "redirect_failed", "stream_interrupted", "sender_local_address"]
const FILES_NETWORK_CODES := ["MPV_OPEN_TIMEOUT", "MPV_BUFFER_TIMEOUT", "MPV_READ_STALL", "MPV_READ_REFUSED", "MPV_CLOUD_TIMEOUT", "LOCAL_DOCUMENT_PROVIDER_FAILED", "LOCAL_DOCUMENT_NO_VOLUME",
	"PERMISSION_LOST", "LOCAL_DOCUMENT_PERMISSION_LOST", "MISSING", "LOCAL_DOCUMENT_MISSING", "TIMEOUT", "LOCAL_DOCUMENT_TIMEOUT", "UNREADABLE", "LOCAL_DOCUMENT_UNREADABLE"]

static func report_category(report: Dictionary, code: String = "") -> String:
	var reason := str(report.get("reason", ""))
	if code.is_empty(): code = str(report.get("code", ""))
	if reason in FILES_NETWORK_REASONS or code in FILES_NETWORK_CODES or code.begins_with("STRM_"): return "files_network"
	if reason.begins_with("ai_") or code == "MPV_RVM_FAILED": return "picture"
	if reason == "audio_output_failed" or code == "MPV_AUDIO_UNAVAILABLE": return "audio_subtitles"
	return "playback"

## The player's GPU slots: at most 8192 on a side and 8192x4320 pixels (mpv playback_failure.h).
const PLAYER_LIMIT := "8192×4320"

static func message(report: Dictionary) -> String:
	var code := str(report.get("code", ""))
	var reason := str(report.get("reason", ""))
	var video := _video_text(report)
	if reason == "resolution_unsupported" and not video.is_empty():
		return I18n.t("Video %s is larger than the player supports (up to %s).") % [video, PLAYER_LIMIT]
	# Data both decoders reject, in audio and video alike, is damaged or missing in the file itself.
	# Neither the reading nor the decoder limit is the cause (zero-filled 8K59.94 over 115).
	if reason in DAMAGE_REASONS and data_damaged(report): return REASONS.media_damaged
	var decoder_info = report.get("decoder", {})
	# A frame rate above the advertised peak alone does not stop playback: Quest 3 and PICO 4 Ultra
	# both advertise 8192×4320@48 and play 8K59.94 HEVC in hardware (MP09).
	var rate_only: bool = decoder_info is Dictionary and decoder_info.get("size_supported", false) == true 		and decoder_info.get("rate_supported", true) == false
	var over_limit: bool = decoder_info is Dictionary and decoder_info.get("exceeded", false) == true and not rate_only 		and reason in ["output_timeout", "video_output_failed"]
	if not over_limit and (reason in ["output_timeout", "network_timeout"] or reason.is_empty() and code in SLOW_CODES):
		var slow := _speed_text(report.get("speed", {}))
		if not slow.is_empty(): return slow
	# An output timeout with nothing buffered and little read means no video data reached the
	# decoder (8K59.94 over WebDAV, 0 s cached at about 1 KB/s).
	if reason == "output_timeout" and _starved(report.get("output_wait", {})): return REASONS.network_timeout
	if (reason == "decoder_capacity_exceeded" or over_limit) and not video.is_empty():
		var limit := _limit_text(report.get("decoder", {}))
		if limit.is_empty(): return I18n.t("This device has no hardware decoder for video %s.") % video
		return I18n.t("Video %s exceeds this device's hardware decoding (up to %s).") % [video, limit]
	if reason == "cloud_refused":
		var cloud = report.get("cloud", {})
		var refusal := str(cloud.get("provider_code", "")) if cloud is Dictionary else ""
		var saying := str(cloud.get("provider_message", "")) if cloud is Dictionary else ""
		if not refusal.is_empty() and not saying.is_empty(): return I18n.t(CLOUD_REFUSED_SAYING) % [saying, refusal]
		return REASONS.http_error if refusal.is_empty() else I18n.t(CLOUD_REFUSED) % refusal
	if REASONS.has(reason): return REASONS[reason]
	if MESSAGES.has(code): return MESSAGES[code]
	var mpv_code := int(report.get("mpv_code", 0))
	if MPV_REASONS.has(mpv_code): return REASONS[MPV_REASONS[mpv_code]]
	if report.has("reason") or report.has("mpv_code"):
		return "Media loading failed. No specific cause was reported."
	# Compatibility with older native reports. Generic loading failures never imply permissions.
	var detail := str(report.get("message", "")).to_lower()
	if "certificate" in detail or "tls" in detail or "ssl" in detail:
		return REASONS.tls_failed
	if "decoder" in detail and ("failed" in detail or "could not" in detail or "error" in detail):
		return REASONS.decoder_failed
	if "timed out" in detail or "timeout" in detail or "within 15 seconds" in detail:
		return "Opening media timed out. Check the link and connection."
	if "unrecognized file format" in detail or "unknown format" in detail: return REASONS.unknown_format
	if "no audio or video" in detail: return REASONS.nothing_to_play
	return "Media loading failed. No specific cause was reported."

## Failures that damaged file data can produce once a source is open.
const DAMAGE_REASONS := ["output_timeout", "source_frame_lost", "video_output_failed", "decoder_failed", "unknown"]
## A software decoder rejecting this many packets is reading bad data, not meeting a limit.
const DAMAGED_SOFTWARE_VIDEO_ERRORS := 10
## Below this read rate an empty cache means the data is not arriving (bytes per second).
const STARVED_READ_RATE := 1000000.0

## MPV decode-error counts show undecodable data: video and audio both failing, or a software
## video decoder failing repeatedly. A few hardware errors alone are a decoder event (a splice
## the decoder rejects), which the player reopens past.
static func data_damaged(report: Dictionary) -> bool:
	var counts = report.get("decode_errors", {})
	if not counts is Dictionary: return false
	var hardware := _count(counts, "video_hardware")
	var software := _count(counts, "video_software")
	var audio := _count(counts, "audio")
	return software >= DAMAGED_SOFTWARE_VIDEO_ERRORS or (hardware + software >= 3 and audio >= 3)

static func _count(counts: Dictionary, field: String) -> int:
	var value = counts.get(field, 0)
	return maxi(int(value), 0) if value is int or value is float else 0

static func _starved(wait_info) -> bool:
	if not wait_info is Dictionary: return false
	var seconds = wait_info.get("cache_seconds", -1.0)
	if not (seconds is int or seconds is float) or float(seconds) != 0.0: return false
	if wait_info.get("paused_for_cache", false) == true: return true
	var rate = wait_info.get("cache_bytes_per_second", null)
	return not (rate is int or rate is float) or float(rate) < STARVED_READ_RATE

static func clean(report: Dictionary) -> Dictionary:
	var result := {}
	for key in ["code", "reason", "stage", "detail", "message", "native_detail", "source_code", "exception_type", "backend"]:
		if report.has(key): result[key] = safe_detail(str(report[key]))
	for key in ["http_status", "mpv_code", "session_id", "logical_session_id", "generation"]:
		if report.has(key): result[key] = int(report[key])
	for key in ["video", "decoder", "media_server", "cloud", "read_wait", "output_wait", "decode_errors"]:
		var section = report.get(key)
		if not section is Dictionary: continue
		var kept := {}
		for field in section:
			var value = section[field]
			if key == "decode_errors":
				if field in ["video_hardware", "video_software", "audio"] and (value is int or value is float): kept[field] = int(value)
				continue
			if key == "output_wait":
				if field == "paused_for_cache" and value is bool: kept[field] = value
				elif field in ["cache_seconds", "cache_bytes_per_second"] and (value is int or value is float): kept[field] = value
				continue
			if value is bool or value is int or value is float: kept[str(field)] = value
			elif value is String: kept[str(field)] = safe_detail(value).left(80 if field in ["provider_message", "answer_words"] else 64)
		if key != "read_wait" or not kept.is_empty(): result[key] = kept
	return result

## A stalled-source record from the bridge (mpv_source_diagnostic): numbers, flags, short labels, the
## startup marks and native close wait one level down, and MPV module names. Nothing else is logged.
static func clean_source_diagnostic(report: Dictionary, session_id: int) -> Dictionary:
	var result := {"session_id": session_id}
	for key in report:
		var value = report[key]
		if value is Dictionary:
			var kept := {}
			for field in value:
				var inner = value[field]
				if inner is Array and str(field) in ["recent_modules", "core_recent_modules"]:
					kept[field] = inner.slice(0, 8).filter(func(m): return m is String).map(func(m): return safe_detail(m).left(24))
				elif _scalar(inner) != null: kept[str(field)] = _scalar(inner)
			result[str(key)] = kept
		elif _scalar(value) != null: result[str(key)] = _scalar(value)
	return result

static func _scalar(value) -> Variant:
	if value is bool or value is int or value is float: return value
	if value is String: return safe_detail(value).left(64)
	return null

## "AV1 7680×7680 59.94fps": the numbers a user can read back to us from a screenshot.
static func _video_text(report: Dictionary) -> String:
	var video = report.get("video", {})
	if not video is Dictionary or int(video.get("width", 0)) <= 0 or int(video.get("height", 0)) <= 0: return ""
	var text := "%s %d×%d" % [str(video.get("codec", "")).to_upper(), int(video.width), int(video.height)]
	var fps := float(video.get("fps", 0.0))
	if fps > 0.0: text += " " + ("%.2f" % fps).trim_suffix("0").trim_suffix("0").trim_suffix(".") + "fps"
	return text.strip_edges()

## A source far slower than the file plays (network_stats.gd shortfall): both speeds, so the viewer can
## tell it from a broken file. "" when it was fast enough or not measured.
static func _speed_text(speed) -> String:
	if not speed is Dictionary or float(speed.get("read", 0)) <= 0 or float(speed.get("need", 0)) <= 0: return ""
	var text := "The cloud drive is sending only about %s; this video needs about %s." if str(speed.get("kind", "")) == "cloud" \
		else "Data is arriving at only about %s; this video needs about %s."
	return I18n.t(text) % [_bytes_text(float(speed.read)), _bytes_text(float(speed.need))]

static func _bytes_text(per_second: float) -> String:
	return "%.1f MB/s" % (per_second / 1000000.0) if per_second >= 1000000.0 else "%d KB/s" % maxi(roundi(per_second / 1000.0), 1)

static func _limit_text(decoder) -> String:
	if not decoder is Dictionary or not bool(decoder.get("hardware", false)): return ""
	if int(decoder.get("peak_width", 0)) > 0:
		return "%d×%d %dfps" % [int(decoder.peak_width), int(decoder.peak_height), int(decoder.get("peak_fps", 0))]
	if int(decoder.get("max_width", 0)) > 0: return "%d×%d" % [int(decoder.max_width), int(decoder.max_height)]
	return ""

## A second redaction boundary also protects reports from older plugin versions.
static func safe_detail(value: String) -> String:
	var text := value
	var patterns := ["(?i)[a-z][a-z0-9+.-]*://[^\\s<>\"']+",
		"(?im)(?:cookie|set-cookie|authorization)\\s*[:=][^\\r\\n]*",
		"(?i)(?:access_token|refresh_token|token|password|passwd|secret|signature|sign|UID|CID|SEID|KID)[\\\"']*\\s*[:=]\\s*(?:\\\"[^\\\"]*\\\"|'[^']*'|[^\\s,;}&]+)"]
	for pattern in patterns:
		var regex := RegEx.new()
		regex.compile(pattern)
		text = regex.sub(text, "[redacted]", true)
	text = text.replace("\r", " ").replace("\n", " ").replace("\t", " ")
	if text.to_lower().contains("<html") or text.to_lower().contains("<!doctype") or text.strip_edges().begins_with("{"):
		return I18n.t("Server response omitted")
	return text.strip_edges().left(240)

static func details(report: Dictionary) -> String:
	var lines := PackedStringArray()
	var stage := str(report.get("stage", "opening"))
	lines.append(I18n.t("Stage: %s") % I18n.t(STAGES.get(stage, "Opening media")))
	var codes := PackedStringArray()
	var http := int(report.get("http_status", 0))
	if http >= 100 and http <= 599: codes.append("HTTP %d" % http)
	var mpv := int(report.get("mpv_code", 0))
	if mpv != 0: codes.append("MPV %d" % mpv)
	if not codes.is_empty(): lines.append(" · ".join(codes))
	for key in ["code", "source_code", "exception_type"]:
		var value := safe_detail(str(report.get(key, "")))
		if not value.is_empty(): lines.append(value.left(80))
	var cause := safe_detail(str(report.get("detail", report.get("message", ""))))
	if not cause.is_empty(): lines.append(cause)
	var native := safe_detail(str(report.get("native_detail", "")))
	if not native.is_empty() and native != cause: lines.append(native.left(160))
	var video := _video_text(report)
	if not video.is_empty(): lines.append(I18n.t("Video: %s") % video)
	var decoder = report.get("decoder", {})
	if decoder is Dictionary and not decoder.is_empty():
		var name := str(decoder.get("decoder", "")) if bool(decoder.get("hardware", false)) else I18n.t("No hardware decoder")
		var parts := PackedStringArray()
		for part in [name, str(decoder.get("mime", "")), str(decoder.get("device", ""))]:
			if not part.is_empty(): parts.append(part)
		lines.append(I18n.t("Decoder: %s") % " · ".join(parts))
		var limits := PackedStringArray()
		if int(decoder.get("max_width", 0)) > 0: limits.append("%d×%d" % [int(decoder.max_width), int(decoder.max_height)])
		if int(decoder.get("peak_width", 0)) > 0: limits.append("%d×%d@%d" % [int(decoder.peak_width), int(decoder.peak_height), int(decoder.get("peak_fps", 0))])
		if int(decoder.get("max_height_at_width", 0)) > 0 and report.get("video") is Dictionary:
			limits.append("%d×%d" % [int(report.video.get("width", 0)), int(decoder.max_height_at_width)])
		if not limits.is_empty(): lines.append(I18n.t("Hardware limit: %s") % " · ".join(limits))
	if str(report.get("reason", "")) == "resolution_unsupported": lines.append(I18n.t("Player limit: %s") % (PLAYER_LIMIT + " px"))
	if lines.size() == 1: lines.append(I18n.t("No additional error details were provided."))
	return "\n".join(lines)

extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Errors := preload("res://scripts/playback_errors.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var closed: Array[int] = []
	func close_mpv_video(id: int) -> void: closed.append(id)
	func mpv_supported() -> bool: return false

## A plugin that reports what the source is doing, as get_mpv_loading_status does.
class ReadingHost extends Host:
	var status := {}
	func get_mpv_loading_status(_id: int) -> String: return JSON.stringify(status)

class InactiveBrowser extends RefCounted:
	func active() -> bool: return false

class ExternalLibrary extends Node3D:
	var web_browser := InactiveBrowser.new()
	var status := ""
	func refresh() -> void: pass

class ExternalHost extends "res://scripts/main.gd":
	func _close_current_media(_restore_browser: bool = true) -> void:
		_external_video_uri = ""
		video.media.error = ""
		video.media.error_report = {}

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	I18n.use("zh")
	var main := Main.new()
	var video := Video.new()
	root.add_child(video); video.set_process(false)
	var external := ExternalHost.new()
	var library := ExternalLibrary.new()
	external.recent_menu = library
	external.video = video
	video.local_uri = "externalvideo://fixture/video"
	external._external_video_uri = video.local_uri
	video.media.error_report = {"reason": "tls_failed"}
	video.media.error = Errors.message(video.media.error_report)
	external._on_video_playback_failed()
	check(library.status == I18n.t(Errors.REASONS.tls_failed), "External failure preserves the certificate diagnosis after closing the video")
	video.local_uri = ""
	library.free(); external.free()
	main.video = video
	var host := Host.new()
	video.platform = host
	var menu := Menu.new()
	menu.state_provider = func(): return {"error": I18n.t(video.picker_error if not video.picker_error.is_empty() else video.media.error), "title": "电影.SBS.strm", "error_report": video.media.error_report}
	root.add_child(menu); menu.set_process(false)
	main.video_menu = menu; main.player_menu = menu
	video.playback_failed.connect(main._on_video_playback_failed)
	for code in Errors.MESSAGES:
		menu.dismiss()
		video.media.begin(7); video._waiting_first = true
		video._opening_deadline_ms = 1000
		video._on_error(6, JSON.stringify({"code": code}))
		check(not menu.visible and video.media.error.is_empty(), "Stale error must not disturb the current source")
		video._on_error(7, JSON.stringify({"code": code, "message": "https://nas/?secret=private"}))
		check(menu.visible and menu._failure_open and menu.section == 0, "Failure automatically opens its own dialog: " + code)
		check(not menu._buttons.any(func(button): return button.target == 12), "Failure dialog does not require an Info tab")
		check(menu._info.text.contains(I18n.t(Errors.MESSAGES[code])), "Specific translated reason is visible: " + code)
		check(not menu._info.text.contains("private") and not menu._info.text.contains(code), "No tokens or diagnostic codes on the panel")
		check(not video._waiting_first and video._opening_deadline_ms == 0, "Failure ends the opening wait")
		check(menu._info.autowrap_mode != TextServer.AUTOWRAP_OFF, "Error text is wrapped without title truncation")
		video._on_state(7, JSON.stringify({"state": "ready"}))
		check(video.media.state == "failed", "Late native ready event cannot resurrect a failed source")
	video.media.begin(8); video._waiting_first = true; video._opening_deadline_ms = 100
	menu.dismiss()
	video._check_open_timeout(99)
	check(not menu.visible and host.closed.is_empty(), "Slow opening remains pending before its deadline")
	video._check_open_timeout(100)
	check(menu.visible and video.media.state == "failed" and host.closed == [8], "Timeout visibly fails and closes the native session")
	video._check_open_timeout(200)
	check(host.closed == [8], "Timeout closes the session only once")
	video.media.begin(9); video._waiting_first = false; video._opening_deadline_ms = 100
	video._check_open_timeout(200)
	check(video.media.error.is_empty() and host.closed == [8], "Presented first frame cancels the opening timer")
	# The headset slept halfway through a wait: the time away is not time waited.
	video._timeout_tick_ms = 0; video._opening_deadline_ms = 0; video._output_deadline_ms = 30000; video._buffering_deadline_ms = 0
	video._skip_suspension(1000); video._skip_suspension(1016); video._skip_suspension(2900)
	check(video._output_deadline_ms == 30000, "Ordinary and slow frames leave the first-frame wait alone")
	video._skip_suspension(61900)
	check(video._output_deadline_ms == 89000 and video._opening_deadline_ms == 0 and video._buffering_deadline_ms == 0,
		"A wait the headset slept through resumes where it stood, and no idle wait is started")
	video._opening_deadline_ms = 70000; video._buffering_deadline_ms = 80000; video._skip_suspension(66900)
	check(video._opening_deadline_ms == 75000 and video._buffering_deadline_ms == 85000 and video._output_deadline_ms == 94000,
		"Opening and buffering waits skip the sleep too")
	video._opening_deadline_ms = 0; video._output_deadline_ms = 0; video._buffering_deadline_ms = 0
	for language in I18n.translated_ids():
		I18n.use(language)
		for message in Errors.MESSAGES.values(): check(I18n.t(message) != message, "Localized failure: " + language)
	for report in [{"message": "MPV playback: loading failed"}, {"message": "MPV playback: unrecognized file format"}, {"message": "timeout"}, {}]:
		check(not Errors.message(report).is_empty(), "Unplayable media always has a useful explanation")
	for report in [{"code": "MPV_LOCAL_SOURCE_FAILED"}, {"message": "MPV playback: loading failed", "mpv_code": -13},
		{"message": "Failed loading https://nas/403_permission_video.mkv"}, {}]:
		check(Errors.message(report) == "Media loading failed. No specific cause was reported.", "Unknown failures do not invent a permission problem")
	for reason in Errors.REASONS:
		check(Errors.message({"reason": reason}) == Errors.REASONS[reason], "Structured reason has an exact message: " + reason)
	check(Errors.message({"code": "MPV_RVM_FAILED", "reason": "unknown"}) == Errors.REASONS.ai_processing_failed,
		"Older RVM reports name AI passthrough instead of blaming the media")
	I18n.use("zh")
	var ai_report := {"code": "MPV_RVM_FAILED", "reason": "ai_gpu_unavailable", "stage": "ai_initialization",
		"detail": "MNN OpenCL backend unavailable; refusing CPU execution; platform_or_driver (-1001)"}
	check(Errors.message(ai_report) == Errors.REASONS.ai_gpu_unavailable, "GPU startup failure gives an actionable effect message")
	check(Errors.details(ai_report).contains("初始化 AI 透视") and Errors.details(ai_report).contains("platform_or_driver (-1001)"),
		"AI details localize the actual stage and preserve the driver status")
	for mpv_code in Errors.MPV_REASONS:
		check(Errors.message({"mpv_code": mpv_code}) == Errors.REASONS[Errors.MPV_REASONS[mpv_code]], "Numeric native errors survive without text heuristics")
	for language in I18n.translated_ids():
		I18n.use(language)
		for text in Errors.REASONS.values(): check(I18n.t(text) != text, "Localized structured error: " + language)
	I18n.use("zh")
	video.media.begin(20)
	video.media.logical_session_id = 200; video.media.generation = 2
	video._on_error(20, JSON.stringify({"session_id": 20, "logical_session_id": 200, "generation": 1, "reason": "access_denied"}))
	check(video.media.error.is_empty() and video.media.error_report.is_empty(), "A late generation cannot fail the current video")
	var original := {"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "access_denied", "stage": "reading", "http_status": 403, "mpv_code": -13,
		"detail": "Upstream HTTP 403", "native_detail": "MPV playback: loading failed"}
	video._on_error(20, JSON.stringify(original))
	check(video.media.error_report == Errors.clean(original), "Failure keeps all structured fields after native cleanup")
	check(not menu._error_details_open, "A new failure starts with its short reason")
	check(not menu._info.text.contains("403") and not menu._info.text.contains("MPV_"), "Technical information stays out of the short reason")
	menu._activate(Menu.ERROR_DETAILS)
	check(menu._error_details_open, "Ray button expands the details")
	var expanded_detail := Errors.details(video.media.error_report)
	check(expanded_detail.contains("HTTP 403") and expanded_detail.contains("MPV -13") and expanded_detail.contains("Upstream HTTP 403"), "Expanded details retain upstream and native evidence")
	check(not menu.allows_playback_sticks(), "Error details do not enable playback stick shortcuts")
	check(menu.navigate_back() and not menu._error_details_open and menu._failure_open, "Back first collapses the details")
	menu._activate(Menu.ERROR_DETAILS); menu._activate(Menu.ERROR_DETAILS)
	check(not menu._error_details_open, "Ray button also collapses details")
	menu._activate(Menu.ERROR_DETAILS); menu.dismiss()
	check(not menu._error_details_open, "Dismissing the panel collapses details")
	menu.show_playback_error(); menu._activate(Menu.ERROR_DETAILS)
	menu._activate(Menu.SETTINGS_CLOSE)
	check(not menu._failure_open, "Close dismisses the independent error dialog")
	check(menu._buttons.any(func(button): return button.target == Menu.ERROR_OPEN), "The playback bar offers a direct error entry")
	var error_entry := menu.ray_hit(menu.to_global(Vector3(0, 0.1, 1)), -menu.global_transform.basis.z)
	check(int(error_entry.get("target", -1)) == Menu.ERROR_OPEN, "The failure entry is reachable by the controller ray")
	if not error_entry.is_empty(): menu._activate_hit(error_entry)
	check(menu._failure_open and not menu._error_details_open, "The playback bar reopens the error without visiting Info")
	video.media.begin(21)
	menu.refresh()
	check(video.media.error_report.is_empty(), "Opening another source clears old diagnostics")
	check(not menu._failure_open, "Starting another source closes the previous failure dialog")
	video._on_error(20, JSON.stringify(original))
	check(video.media.error_report.is_empty(), "A late previous-source failure cannot replace current diagnostics")
	# the server said 503 once and is being asked again; then it said it twice.
	video._waiting_first = true; video._loading_status = {"remote": true, "phase": "connecting"}; video._loading_started_ms = Time.get_ticks_msec()
	video._opening_deadline_ms = 60000; video._loading_poll_ms = 0; video._poll_loading(31000)
	check(video._opening_deadline_ms == 60000, "An ordinary wait keeps its minute")
	video.media.playback = {"server_busy": true}; video._poll_loading(32000)
	check(video._opening_deadline_ms == 32000 + video.OPEN_TIMEOUT_MS, "The second request to a busy server gets its own minute")
	I18n.use("zh"); check(video.loading_caption().begins_with("服务器正忙，正在重试…"), "The retry is named while it waits: " + video.loading_caption())
	video.media.playback = {}; video._poll_loading(33000); video.media.playback = {"server_busy": true}; video._poll_loading(34000)
	check(video._opening_deadline_ms == 32000 + video.OPEN_TIMEOUT_MS, "The extra minute is given once")
	video._opening_deadline_ms = 0; video._waiting_first = false; video._loading_status = {}; video.media.playback = {}
	for language in I18n.ids():
		I18n.use(language)
		check(Errors.message({"reason": "server_busy"}) == Errors.REASONS.server_busy and (language == "en") == (I18n.t(Errors.REASONS.server_busy) == Errors.REASONS.server_busy), "The busy server text is translated: " + language)
	I18n.use("zh")
	var unavailable := {"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "server_busy", "stage": "opening",
		"http_status": 503, "mpv_code": -13, "detail": "MPV playback: loading failed",
		"native_detail": "MPV playback: loading failed"}
	video._on_error(21, JSON.stringify(unavailable))
	check(menu._info.text.contains(I18n.t(Errors.REASONS.server_busy)), "An HTTP 503 says the media server is busy")
	check(Errors.report_category(video.media.error_report) == "files_network", "A busy server files its log with the network failures")
	check(Errors.details(video.media.error_report).contains("HTTP 503"), "The failed open retains HTTP 503 in its details")
	for text in ["https://user:pass@nas/video?token=secret", "smb://user:pass@nas/folder/file", "Cookie: secret", "Authorization: Bearer secret", "password=secret", "{\"token\":\"secret\"}"]:
		check(not Errors.details({"message": text}).contains("secret"), "Details redact credentials: " + text.get_slice(":", 0))
	check(not Errors.clean({"message": "https://nas/?token=private"}).message.contains("private"), "Saved and logged reports use the same redaction boundary")
	menu.dismiss(); video.media.begin(10); I18n.use("zh")
	video._access_request = 42
	video._access_pending = {"uri": "content://documents/movie.strm", "title": "movie.strm"}
	video._on_local_access(42, JSON.stringify({"uri": "content://documents/movie.strm", "state": "error", "error": "LOCAL_DOCUMENT_MISSING"}))
	check(menu.visible and menu._failure_open and video.picker_error == "LOCAL_DOCUMENT_MISSING", "A missing document grant is also reported visibly")
	var usb_doc := "content://com.android.externalstorage.documents/tree/1234-ABCD%3A/document/1234-ABCD%3Amovie.mp4"
	check(Main.usb_takeover_offer(true, usb_doc, "LOCAL_DOCUMENT_PROVIDER_FAILED", "", {}) 		and Main.usb_takeover_offer(true, usb_doc, "", "", {"reason": "storage_provider_failed"}), "PICO provider failures on system storage offer the USB takeover")
	check(not Main.usb_takeover_offer(false, usb_doc, "LOCAL_DOCUMENT_PROVIDER_FAILED", "", {}) 		and not Main.usb_takeover_offer(true, "content://media/external/video/1", "LOCAL_DOCUMENT_PROVIDER_FAILED", "", {}) 		and not Main.usb_takeover_offer(true, usb_doc, "LOCAL_DOCUMENT_MISSING", "", {"reason": "not_found"}), "Other devices, sources and failures keep the plain error")
	var offer_state: Callable = menu.state_provider
	var requested: Array[String] = []
	menu.action_requested.connect(func(operation): requested.append(operation))
	menu.state_provider = func(): return offer_state.call().merged({"usb_takeover_offer": true}, true)
	menu.show_playback_error()
	var takeover: Array = menu._buttons.filter(func(button): return button.target == Menu.USB_TAKEOVER)
	var details: Array = menu._buttons.filter(func(button): return button.target == Menu.ERROR_DETAILS)
	check(takeover.size() == 1 and details.size() == 1 and takeover[0].node.position.y > details[0].node.position.y + 0.06, "The takeover sits above error details without overlap")
	if takeover.size() == 1:
		var hit := menu.ray_hit(takeover[0].node.global_position + menu.global_transform.basis.z, -menu.global_transform.basis.z)
		if not hit.is_empty(): menu._activate_hit(hit)
	check(requested == ["usb_takeover"] and not menu._failure_open, "One ray press requests the takeover and closes the failure dialog")
	menu.state_provider = offer_state; menu.show_playback_error()
	check(not menu._buttons.any(func(button): return button.target == Menu.USB_TAKEOVER), "Without the offer the failure dialog shows no takeover")
	menu.dismiss()
	menu.state_provider = func(): return offer_state.call().merged({"usb_takeover_offer": true, "error": "x", "has_video": true}, true)
	menu.refresh()
	var bar_open: Array = menu._buttons.filter(func(button): return button.target == Menu.ERROR_OPEN)
	var bar_takeover: Array = menu._buttons.filter(func(button): return button.target == Menu.USB_TAKEOVER)
	check(bar_open.size() == 1 and bar_takeover.size() == 1 and bar_takeover[0].node.position.x > bar_open[0].node.position.x, "The takeover sits beside the failure entry in the control bar")
	requested.clear()
	menu._activate(Menu.USB_TAKEOVER)
	check(requested == ["usb_takeover"], "The control bar takeover works without opening the failure dialog")
	menu.state_provider = offer_state; menu.dismiss()
	var stale_report := {"code": "MPV_LOCAL_SOURCE_FAILED", "detail": Main.USB_RECONNECT, "message": Main.USB_RECONNECT}
	check(Main.usb_reconnect_offer("usb://old/0-2048-0123456789abcdef/a.mkv", "", stale_report), "An old USB session that cannot be reopened offers Local files")
	check(not Main.usb_reconnect_offer("usb://old/0-2048/a.mkv", "", {"detail": "USB storage unavailable"}) 		and not Main.usb_reconnect_offer("file:///sdcard/a.mkv", "", stale_report) 		and not Main.usb_reconnect_offer("usb://old/0-2048/a.mkv", "MISSING", stale_report), "Other USB failures and sources keep their own error")
	check(I18n.t(Main.USB_RECONNECT_ERROR) != Main.USB_RECONNECT_ERROR or I18n.language == "en", "The reconnect guidance is translated")
	requested.clear()
	menu.state_provider = func(): return offer_state.call().merged({"usb_reconnect_offer": true, "error": "x", "has_video": true}, true)
	menu.refresh()
	var bar_reconnect: Array = menu._buttons.filter(func(button): return button.target == Menu.USB_TAKEOVER)
	check(bar_reconnect.size() == 1 and bar_reconnect[0].node.get_child(0).text.contains(I18n.t("Local files")), "The control bar offers Local files beside the failure entry")
	menu._activate(Menu.USB_TAKEOVER)
	check(requested == ["usb_reconnect"], "Local files reopens the drive list instead of a takeover")
	requested.clear()
	menu.show_playback_error()
	var panel_reconnect: Array = menu._buttons.filter(func(button): return button.target == Menu.USB_TAKEOVER)
	check(panel_reconnect.size() == 1, "The failure dialog offers the same Local files step")
	menu._activate(Menu.USB_TAKEOVER)
	check(requested == ["usb_reconnect"] and not menu._failure_open, "The dialog step closes the dialog")
	menu.state_provider = offer_state; menu.dismiss()
	menu.dismiss()
	# The failure's log in one tap: the button follows its upload; the owner sends each failure once.
	var upload := {}
	menu.state_provider = func(): return offer_state.call().merged({"diagnostic_upload": upload}, true)
	requested.clear()
	menu.show_playback_error()
	var log_button := func() -> Dictionary:
		var found: Array = menu._buttons.filter(func(button): return button.target == Menu.FAILURE_LOG)
		return found[0] if found.size() == 1 else {}
	var caption := func(button: Dictionary) -> String:
		for child in button.node.get_children(): if child is Label3D: return child.text
		return ""
	details = menu._buttons.filter(func(button): return button.target == Menu.ERROR_DETAILS)
	check(not log_button.call().is_empty() and log_button.call().enabled and log_button.call().node.position.y > details[0].node.position.y + 0.06
		and caption.call(log_button.call()) == I18n.t("Send log") and menu._tips.has(Menu.FAILURE_LOG), "A failure offers its log above the details")
	menu._activate(Menu.FAILURE_LOG)
	check(requested == ["diagnostic_upload"] and menu._failure_open, "One press asks the owner to upload this failure's log")
	upload["busy"] = "upload"; menu.refresh_values()
	requested.clear(); menu._activate(Menu.FAILURE_LOG)
	check(not log_button.call().enabled and caption.call(log_button.call()) == I18n.t("Uploading…") and requested.is_empty(), "No second upload while one is under way")
	upload.erase("busy"); upload["code"] = "7F2K9QXM"; menu.refresh_values(); menu._activate(Menu.FAILURE_LOG)
	check(caption.call(log_button.call()) == I18n.t("Uploaded · code %s") % "7F2K9QXM" and requested.is_empty()
		and str(menu._tips.get(Menu.FAILURE_LOG, "")).contains("ffskyteam@gmail.com"), "A sent log shows the code and where to quote it")
	upload.erase("code"); upload["error"] = I18n.t("Could not upload"); menu.refresh_values(); menu._activate(Menu.FAILURE_LOG)
	check(caption.call(log_button.call()).contains(I18n.t("Save log")) and requested == ["diagnostic_save"], "A failed upload offers saving the log instead")
	menu.state_provider = offer_state; menu.dismiss()
	# The owner files the report under the failure and answers each requester in order.
	check(Errors.report_category({"reason": "link_expired"}) == "files_network" and Errors.report_category({"code": "STRM_READ_TIMEOUT"}) == "files_network"
		and Errors.report_category({}, "LOCAL_DOCUMENT_MISSING") == "files_network" and Errors.report_category({"reason": "ai_gpu_unavailable"}) == "picture"
		and Errors.report_category({"reason": "audio_output_failed"}) == "audio_subtitles" and Errors.report_category({"reason": "decoder_failed"}) == "playback"
		and Errors.report_category({"code": "MPV_PLAYBACK_STUCK"}) == "playback", "The problem type follows the failure")
	# a cast HLS playlist whose segments point at the sender's own loopback.
	var sender_local := Errors.clean({"backend": "Android_libmpv", "code": "MPV_FRAME_PIPELINE_FAILED", "mpv_code": -13,
		"reason": "sender_local_address", "stage": "reading", "http_status": 0})
	check(Errors.message(sender_local) == Errors.REASONS.sender_local_address, "A sender-loopback playlist names the sender: " + Errors.message(sender_local))
	check(Errors.report_category(sender_local) == "files_network", "A sender-loopback playlist files under reaching the media")
	var no_audio := {"code": "MPV_AUDIO_UNAVAILABLE", "stage": "audio"}
	check(Errors.report_category(no_audio) == "audio_subtitles" and Errors.message(no_audio) == "This audio track can't be played.", "Required audio failure stays separate from device output failure")
	for locale in I18n.translated_ids():
		check(_translated(locale, Errors.REASONS.sender_local_address), "The sender-loopback message is translated: " + locale)
		check(_translated(locale, Errors.STAGES.audio) and _translated(locale, "Audio track unavailable. Switched tracks."), "Audio stage and recovery are translated: " + locale)
	check(Main.source_scheme("smb://user:pass@nas/a.mkv") == "smb" and Main.source_scheme("/storage/emulated/0/a.mkv") == "file"
		and Main.source_scheme("HTTPS://x/y") == "https" and Main.source_scheme("") == "" and Main.source_scheme("a b://x") == "other", "Only the source's scheme is reported")
	video.local_uri = "content://com.android.providers/document/1"
	var filed := main._failure_report()
	check(filed.category == "files_network" and filed.trigger == "failure_panel" and filed.source == "content" and filed.error == "LOCAL_DOCUMENT_MISSING"
		and not str(filed).contains("com.android"), "A picker failure is filed under files without its address")
	main.quick_upload = {"identity": "video:1:x", "busy": "upload"}
	main._diagnostic_origins.assign(["quick", "settings"])
	main.diagnostic_state = {"busy": "save"}
	main._on_diagnostic_log(JSON.stringify({"action": "upload", "ok": true, "code": "AB12CD34"}))
	main._on_diagnostic_log(JSON.stringify({"action": "save", "ok": true, "path": "Download/Thru3D/logs/a.txt"}))
	check(main.quick_upload.get("code") == "AB12CD34" and not main.quick_upload.has("busy") and not main.diagnostic_state.has("code")
		and main.diagnostic_state.get("path") == "Download/Thru3D/logs/a.txt", "Each log result reaches whoever asked for it")
	main.quick_upload = {"identity": "video:1:x", "busy": "upload"}; main._diagnostic_origins.assign(["quick"])
	main._on_diagnostic_log(JSON.stringify({"action": "upload", "ok": false, "error": "rate_limited"}))
	check(main.quick_upload.get("error") == I18n.t("Too many uploads, try again later"), "A refused one-tap upload says why")
	video.picker_error = ""
	# Ordinary files share visible failures, output and rebuffer deadlines with STRM.
	video.local_uri = "smb://saved/ordinary.mkv"
	for detail in ["TLS certificate verification failed", "Video decoder could not be started", "MPV playback: loading failed"]:
		video.media.begin(11); menu.dismiss()
		video._on_error(11, JSON.stringify({"code": "MPV_FRAME_PIPELINE_FAILED", "message": detail}))
		check(menu.visible and not video.media.error.is_empty(), "Ordinary video failure is visible: " + detail)
	# A splice that changes the picture size mid-file reopens past it; the same spot a third time is a real failure.
	video.local_uri = "smb://saved/spliced.ts"
	var splice := JSON.stringify({"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "source_format_changed"})
	video.media.begin(30); video.media.frame_counter = 5; video.control.observed_position_ms = 28780; menu.dismiss()
	video._on_error(30, splice)
	check(video._recover and video._recover_ms == 29780 and not menu.visible, "A mid-file size change reopens one second later")
	video._recover = false; video.media.begin(31); video.media.frame_counter = 5; video.control.observed_position_ms = 28780
	video._on_error(31, splice)
	check(video._recover and video._recover_ms == 32780 and not menu.visible, "The same splice again reopens further on")
	video._recover = false; video.media.begin(32); video.media.frame_counter = 5; video.control.observed_position_ms = 28780
	video._on_error(32, splice)
	check(not video._recover and menu.visible and not video.media.error.is_empty(), "A splice that keeps failing is shown")
	video.media.begin(33); video.media.frame_counter = 5; video.control.observed_position_ms = 300000; menu.dismiss()
	video._on_error(33, splice)
	check(video._recover and video._recover_ms == 301000, "A later splice in the same file starts over")
	video._recover = false; video.local_uri = "smb://saved/odd.ts"; video.media.begin(34); menu.dismiss()
	video._on_error(34, splice)
	check(not video._recover and menu.visible, "A format the first frame already lacks is not retried")
	video.local_uri = "smb://saved/restart.ts"; video.media.begin(35); video.media.frame_counter = 5; video.control.observed_position_ms = 28780; menu.dismiss()
	video._on_error(35, JSON.stringify({"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "source_frame_lost"}))
	check(video._recover and video._recover_ms == 29780 and not menu.visible, "A decoder restart that loses queued frames reopens too")
	# a jump past a size change fails before the seek lands; reopen at the seek target, not the clock before it.
	video._recover = false; video.local_uri = "smb://saved/jump.mp4"; video.media.begin(36); video.media.frame_counter = 5
	video.control.observed_position_ms = 3000; video.control.seek_absolute(258244); video.control.take_pending(); menu.dismiss()
	video._on_error(36, splice)
	check(video._recover and video._recover_ms == 258244 and video.control.in_flight == 0 and not menu.visible, "A size change during a seek reopens at the seek target")
	video._recover = false; video.media.begin(37); video.media.frame_counter = 5; video.control.observed_position_ms = 258300
	video._on_error(37, splice)
	check(video._recover and video._recover_ms == 262300, "The seek target failing again steps further on")
	# with 2D to 3D on, a jump is a new session; it met the other size before showing a frame of its own.
	video._recover = false; video._format_recovery = ["", 0, 0]; video.local_uri = "smb://saved/depth-jump.mp4"; video.media.begin(39)
	video.control.observed_position_ms = 65023; video.control.seek_absolute(169373); video.control.take_pending(); menu.dismiss()
	video._on_error(39, splice)
	check(video._recover and video._recover_ms == 169373 and not menu.visible, "A size change met by a jump's new session reopens at the target")
	video.local_uri = "smb://saved/jump.mp4"
	video._recover = false; video.media.begin(38); video.media.frame_counter = 5; video.control.observed_position_ms = 3000
	video.control.seek_absolute(996616); menu.dismiss()
	video._on_error(38, JSON.stringify({"code": "MPV_GL_CONTEXT_RECREATED"}))
	check(video._recover and video._recover_ms == 996616, "A context loss before a queued seek runs reopens at its target")
	video._recover = false; video._format_recovery = ["", 0, 0]; video.local_uri = "smb://saved/ordinary.mkv"
	video.media.begin(12); video._waiting_first = true; video._output_deadline_ms = 500
	# the timeout record says whether the bytes the picture needed were arriving.
	video._loading_started_ms = 100; video._loading_progress_ms = 0
	video._loading_status = {"phase": "reading", "bytes": 5000, "read": {"origin_body_retries": 1, "origin_idle_ms": 20000}}
	video.media.playback = {"details": {"cache_duration": "0.000000", "cache_speed": "0", "codec": "h264", "snapshot_sequence": 7}}
	var reading: Dictionary = video._wait_timeout_reading(30600)
	check(reading.waited_ms == 30500 and reading.progress_ago_ms == -1 and reading.bytes == 5000 and reading.cache_seconds == 0.0
		and reading.cache_bytes_per_second == 0.0 and reading.codec_known and reading.read.origin_body_retries == 1, "A first-frame timeout records its read state")
	video._loading_status = {}; video.media.playback = {}
	video._check_playback_timeout(499)
	check(video.media.error.is_empty(), "Output can still arrive before its deadline")
	video._check_playback_timeout(500)
	check(video.media.state == "failed" and host.closed.back() == 12, "Missing output fails visibly and closes the session")
	# the file was on screen, then a run of flat/stereo switches left a session that never bound a frame.
	video._recover = false; video.local_uri = "dlna://server/switched.mkv"; video._shown_uri = video.local_uri
	video.media.begin(40); video._waiting_first = true; video._output_deadline_ms = 30500; video.control.observed_position_ms = 615000; menu.dismiss()
	video._check_playback_timeout(12499)
	check(not video._recover and video.media.error.is_empty(), "The switch has twelve seconds to show its picture")
	video.media.playback = {"details": {"cache_duration": "0.2"}}; video._check_playback_timeout(12500)
	check(not video._recover and video.media.error.is_empty(), "A remote read still starving keeps the full wait")
	video.media.playback = {"details": {"cache_duration": "9.5"}}; video._loading_status = {"alpha_model_preparing": true}; video._check_playback_timeout(12500)
	check(not video._recover and video.media.error.is_empty(), "A model still being prepared is not a stuck picture")
	video._loading_status = {}; video._check_playback_timeout(12500)
	check(video._recover and video._recover_ms == 615000 and host.closed.back() == 40 and not menu.visible, "A shown file whose switch never produced a picture reopens once where it was")
	# The reopen is an open: twelve seconds once its data is there, the full minute while the source is still silent.
	check(video._output_rescue_wait, "The reopen is remembered as the one retry")
	video._recover = false; video.media.begin(42); video._waiting_first = true; video._opening_deadline_ms = 60500; video._output_deadline_ms = 0
	video.media.playback = {}; video._check_open_timeout(12500)
	check(video.media.error.is_empty(), "A reopen whose source has not answered keeps the opening wait")
	video.media.playback = {"details": {"cache_duration": "6.0"}}; video._check_open_timeout(12499)
	check(video.media.error.is_empty(), "The reopen has twelve seconds too")
	video._check_open_timeout(12500)
	check(not video._recover and video.media.state == "failed" and str(video.media.error_report.get("code", "")) == "MPV_OPEN_TIMEOUT" and not video._output_rescue_wait, "The reopen showing nothing either is reported after twelve seconds")
	video.media.begin(43); video._waiting_first = true; video._opening_deadline_ms = 60500; video._check_open_timeout(30000)
	check(video.media.error.is_empty(), "An ordinary open keeps its minute")
	video._opening_deadline_ms = 0
	video._recover = false; video.media.begin(41); video._waiting_first = true; video._output_deadline_ms = 30500; video.control.observed_position_ms = 615000
	video.media.playback = {}; video._check_playback_timeout(30499)
	check(not video._recover and video.media.error.is_empty(), "After the reopen the error waits the full thirty seconds")
	video._check_playback_timeout(30500)
	check(not video._recover and video.media.state == "failed" and str(video.media.error_report.get("code", "")) == "MPV_OUTPUT_TIMEOUT", "The reopen waiting out too is reported")
	video.local_uri = "smb://saved/ordinary.mkv"
	video.media.begin(13); video.media.frame_counter = 1; video._waiting_first = false
	video.media.playback = {"details": {"paused_for_cache": "yes"}}
	video.requested_play = false; video._check_playback_timeout(1000); video._check_playback_timeout(99000)
	check(video.media.error.is_empty() and video._buffering_deadline_ms == 0, "User pause never becomes a buffering error")
	video.requested_play = true; video._check_playback_timeout(1000); video._check_playback_timeout(31000)
	check(video.media.state == "failed" and host.closed.back() == 13, "Stalled buffering has a visible network error")
	# a drive sending far less than the film needs. The clock stands still with nothing
	# buffered and MPV not saying it buffers: that is a wait for data, not a stuck player.
	video.local_uri = "cloud://saved/slow.mkv"; video.media.begin(14); video.media.state = "playing"; video.media.frame_counter = 9; video._waiting_first = false
	var slow := {"details": {"paused": "no", "paused_for_cache": "no", "eof_reached": "no", "position_seconds": "9.677", "cache_duration": "0.0", "cache_speed": "70000"}}
	video.media.playback = slow; video.requested_play = true; video._recover = false
	for at in [100000, 104000, 108000, 112000, 129999]: video._check_playback_timeout(at)
	check(not video._recover and video.media.error.is_empty() and video.media.state == "playing", "A starving read at a standstill is neither reopened nor called stuck")
	for at in [130000, 134000]: video._check_playback_timeout(at)
	check(video.media.state == "failed" and str(video.media.error_report.get("code", "")) == "MPV_BUFFER_TIMEOUT" and host.closed.back() == 14,
		"Data that never comes is reported as a buffering timeout: " + str(video.media.error_report))
	check(not video.media.error_report.has("read_wait") or not video.media.error_report.read_wait.has("origin_status"), "Nothing is made up when the plugin says nothing")
	# 115 sent nothing for 30 s after a jump and the report held the code alone. It now says what
	# the source last answered and which failure the proxy still holds, asked for afresh at that moment.
	var reader := ReadingHost.new(); video.platform = reader
	reader.status = {"phase": "reading", "read": {"origin_status": 0, "origin_failures": 2, "origin_waiting": 1, "origin_idle_ms": 30120, "origin_timeout_retries": 1,
			"proxy_failed_in_row": 1, "origin_offset": 123456789},
		"failure": {"reason": "network_timeout", "http_status": 0, "exception_type": "SocketTimeoutException", "detail": "https://cdn.example/secret",
			"cloud": {"provider": "115_open", "step": "proxy", "error": "timeout", "attempts": 2}}}
	for way in ["buffering", "standstill"]:
		video._loading_status = {"read": {"origin_status": 206}}; video.local_uri = "cloud://saved/slow.mkv"; video.media.error_report = {}
		video.media.begin(20); video.media.state = "playing"; video.media.frame_counter = 9; video._waiting_first = false
		video.media.playback = {"details": {"paused_for_cache": "yes"}} if way == "buffering" else slow
		video._stall_watch.forget(); video._buffering_deadline_ms = 0
		for at in [100000, 104000, 130000, 134000, 138000]:
			if video.media.state == "playing": video._check_playback_timeout(at)
		var wait_report: Dictionary = video.media.error_report.get("read_wait", {})
		check(str(video.media.error_report.get("code", "")) == "MPV_BUFFER_TIMEOUT" and wait_report.get("origin_status", -1) == 0 and wait_report.get("origin_idle_ms", 0) == 30120
			and wait_report.get("origin_failures", 0) == 2 and wait_report.get("failure_reason", "") == "network_timeout" and wait_report.get("cloud_provider", "") == "115_open"
			and wait_report.get("cloud_error", "") == "timeout", way + ": the report says what the source was doing: " + str(video.media.error_report))
		check(not str(video.media.error_report).contains("secret") and not wait_report.has("origin_offset"), way + ": no address or position goes into it")
		check(Errors.message(video.media.error_report) == Errors.MESSAGES.MPV_BUFFER_TIMEOUT, way + ": the message is unchanged")
	video.platform = host; video._loading_status = {}
	video.media.begin(15); video.media.state = "playing"; video.media.frame_counter = 9
	video.media.playback = {"details": {"paused": "no", "paused_for_cache": "no", "eof_reached": "no", "position_seconds": "9.677", "cache_duration": "6.0"}}
	for at in [200000, 204000]: video._check_playback_timeout(at)
	check(video._stall_watch.recovered_at > 9.0 and video._starved_stall[0] == 0, "A standstill with data buffered still takes the reopen")
	video._stall_watch.forget()
	# a jump past the cache on a media server; no byte for 30 s, nothing buffered at the target.
	var stall_details := {"details": {"cache_duration": "0.000000", "cache_speed": "0"}}
	video._recover = false; video._loading_status = {}; video.local_uri = "medialib://server/vr180.mp4"
	video.media.begin(14); video.media.frame_counter = 5; video._waiting_first = true; video._output_deadline_ms = 500
	video.control.observed_position_ms = 164130; video.control.seek_absolute(296904); video.control.take_pending()
	video.media.playback = stall_details; menu.dismiss()
	video._check_playback_timeout(500)
	check(video._recover and video._recover_ms == 296904 and host.closed.back() == 14 and not menu.visible,
		"A jump the server never answers reopens once at its target on a fresh connection")
	video._recover = false; video.media.begin(15); video._waiting_first = true; video._output_deadline_ms = 500
	video.media.playback = stall_details
	video._check_playback_timeout(500)
	check(not video._recover and menu.visible and str(video.media.error_report.get("code", "")) == "MPV_READ_STALL"
		and str(video.media.error_report.get("stage", "")) == "reading", "The reopen starving too names the server, not the output")
	check(video.media.error == Errors.MESSAGES.MPV_READ_STALL and I18n.t(video.media.error) == "媒体服务器停止发送数据，请检查服务器和网络。",
		"The stalled read has its own message: " + I18n.t(video.media.error))
	check(Errors.report_category(video.media.error_report, "MPV_READ_STALL") == Errors.report_category({}, "MPV_BUFFER_TIMEOUT"),
		"A stalled read files its log with the other network failures")
	video.media.begin(16); video.media.frame_counter = 5; video._waiting_first = true; video._output_deadline_ms = 500
	video.control.seek_absolute(296904); video.control.take_pending(); video.media.playback = stall_details; menu.dismiss()
	video._check_playback_timeout(500)
	check(not video._recover and menu.visible, "The same target starving again is reported without another reopen")
	video.media.begin(17); video.media.frame_counter = 5; video._waiting_first = true; video._output_deadline_ms = 500
	video.control.seek_absolute(600000); video.control.take_pending(); video.media.playback = stall_details; menu.dismiss()
	video._check_playback_timeout(500)
	check(video._recover and video._recover_ms == 600000, "A later jump elsewhere gets its own reopen")
	# 106 s buffered at the target and still no picture is the output's fault.
	video._recover = false; video.media.begin(18); video.media.frame_counter = 5; video._waiting_first = true; video._output_deadline_ms = 500
	video.control.seek_absolute(700000); video.control.take_pending(); menu.dismiss()
	video.media.playback = {"details": {"cache_duration": "106.406300", "cache_speed": "0"}}
	video._check_playback_timeout(500)
	check(not video._recover and str(video.media.error_report.get("code", "")) == "MPV_OUTPUT_TIMEOUT", "Buffered data without a picture stays an output timeout")
	# 38 s in which the cloud drive never gave an address; nothing about the picture was tried.
	var saved_uri: String = video.local_uri
	video.local_uri = "cloud://1/film.mp4"; video._loading_status = {"remote": true, "phase": "connecting"}
	video.media.begin(40); video._waiting_first = true; video._output_deadline_ms = 500; video.media.playback = {}; menu.dismiss()
	video._check_playback_timeout(500)
	check(not video._recover and str(video.media.error_report.get("code", "")) == "MPV_CLOUD_TIMEOUT"
		and str(video.media.error_report.get("stage", "")) == "resolving", "A drive that never answered is not an output timeout: " + str(video.media.error_report))
	check(I18n.t(video.media.error) == "网盘没有及时回应，请稍后重试。" and Errors.report_category(video.media.error_report, "MPV_CLOUD_TIMEOUT") == "files_network",
		"It says so and files with the network failures: " + I18n.t(video.media.error))
	video._loading_status = {"remote": true, "phase": "reading"}
	video.media.begin(41); video._waiting_first = true; video._output_deadline_ms = 500; video.media.playback = {}; menu.dismiss()
	video._check_playback_timeout(500)
	check(str(video.media.error_report.get("code", "")) != "MPV_CLOUD_TIMEOUT", "Once the drive answered, a missing picture keeps its own report")
	video.local_uri = saved_uri; video._loading_status = {}; video._recover = false
	video.local_uri = "file:///sdcard/Movies/local.mp4"; video.media.begin(19); video._waiting_first = true; video._output_deadline_ms = 500
	video.control.seek_absolute(5000); video.control.take_pending(); video.media.playback = stall_details; menu.dismiss()
	video._check_playback_timeout(500)
	check(not video._recover and str(video.media.error_report.get("code", "")) == "MPV_OUTPUT_TIMEOUT", "A local file never blames a server")
	video.local_uri = "medialib://server/vr180.mp4"; video.media.begin(20); video._waiting_first = true; video._output_deadline_ms = 500
	video.control.seek_absolute(800000); video.control.take_pending(); video.media.playback = {}; menu.dismiss()
	video._check_playback_timeout(500)
	check(not video._recover and str(video.media.error_report.get("code", "")) == "MPV_OUTPUT_TIMEOUT", "An unknown cache is not called a stalled read")
	video._recover = false; video.media.playback = {}; video.control.reject(); video.local_uri = "smb://saved/ordinary.mkv"
	I18n.use("zh")
	video.picker_error = "LOCAL_DOCUMENT_PROVIDER_FAILED"
	check(main._menu_error() == "系统文件服务打开失败，请重试。", "Provider preflight failure stays distinct from missing or revoked access")
	# the native code carries a prefix the menu did not know; the panel showed the code itself.
	video.picker_error = "LOCAL_DOCUMENT_UNREADABLE"
	check(main._menu_error() == "无法读取该视频，请选择其他文件。", "An unreadable document is said in words: " + main._menu_error())
	check(Errors.report_category({}, "LOCAL_DOCUMENT_UNREADABLE") == "files_network", "and its log files with the other file failures")
	# the drive or card is not plugged in, which no other file helps with.
	video.picker_error = "LOCAL_DOCUMENT_NO_VOLUME"
	check(main._menu_error() == "存放这个文件的 U 盘或存储卡没有插着。插好后再播放。", "An absent drive is said in words: " + main._menu_error())
	check(Errors.report_category({}, "LOCAL_DOCUMENT_NO_VOLUME") == "files_network", "and its log files with the other file failures")
	# the size and the frame rate, not only "too large".
	var too_large := Errors.message(Errors.clean({"reason": "resolution_unsupported", "stage": "decoding", "video": {"codec": "hevc", "width": 8640, "height": 4320, "fps": 90.0}}))
	check("8640×4320 90fps" in too_large and "8192×4320" in too_large, "An oversized film names its size and rate: " + too_large)
	video.picker_error = "LOCAL_DOCUMENT_PROVIDER_FAILED"
	check(Errors.message({"reason":"storage_provider_failed"}) != Errors.REASONS.not_found, "Provider RPC failures do not claim the file was removed")
	# Decoder limits reach the user as numbers, through the same clean() boundary as the bridge report.
	var decoder := {"hardware": true, "decoder": "c2.qti.av1.decoder", "mime": "video/av01", "device": "Quest 3",
		"max_width": 8192, "max_height": 8192, "peak_width": 8192, "peak_height": 4320, "peak_fps": 48, "max_height_at_width": 4608, "exceeded": true,
		"note": "https://secret.example/x?token=1"}
	var oversized := Errors.clean({"reason": "resolution_unsupported", "stage": "decoding",
		"video": {"codec": "av1", "width": 7680, "height": 7680, "fps": 59.94}, "decoder": decoder})
	check(Errors.message(oversized) == "视频 AV1 7680×7680 59.94fps 超出播放器支持范围（最高 8192×4320）。", "Player limit names both sizes: " + Errors.message(oversized))
	var lines := Errors.details(oversized)
	check("视频：AV1 7680×7680 59.94fps" in lines and "解码器：c2.qti.av1.decoder · video/av01 · Quest 3" in lines, "Details name the video and decoder: " + lines)
	check("硬解上限：8192×8192 · 8192×4320@48 · 7680×4608" in lines and "播放器上限：8192×4320 px" in lines, "Details name both limits: " + lines)
	check(not "secret" in str(oversized), "Decoder strings pass the redaction boundary")
	oversized.reason = "decoder_capacity_exceeded"
	check(Errors.message(oversized) == "视频 AV1 7680×7680 59.94fps 超出本机硬件解码能力（最高 8192×4320 48fps）。", "Hardware limit names the device's peak: " + Errors.message(oversized))
	oversized.decoder = {"hardware": false, "mime": "video/av01", "device": "Quest 2", "exceeded": true}
	check(Errors.message(oversized) == "本机没有可解码视频 AV1 7680×7680 59.94fps 的硬件解码器。", "Missing hardware decoder is named")
	check("解码器：无硬件解码器 · video/av01 · Quest 2" in Errors.details(oversized), "Details say no hardware decoder")
	check(Errors.message({"reason": "resolution_unsupported"}) == Errors.REASONS.resolution_unsupported,"Without parameters the fixed reason remains")
	# HEVC Rext camera footage is named, not reported as a retryable output timeout.
	var rext := Errors.clean({"reason": "video_profile_unsupported", "stage": "decoding",
		"video": {"codec": "hevc", "width": 3840, "height": 2160, "fps": 59.58, "profile": "Rext"}})
	check(rext.video.profile == "Rext", "The profile name reaches the report")
	check(Errors.message(rext) == Errors.REASONS.video_profile_unsupported, "HEVC Rext names the format: " + Errors.message(rext))
	check(I18n.t(Errors.message(rext)).begins_with("这是 HEVC Rext 专业相机格式"), "The format message is translated: " + I18n.t(Errors.message(rext)))
	check(Errors.report_category(rext) == "playback", "HEVC Rext files under playback")
	# the drive's lookup ran out of time; the panel names it instead of "no specific cause".
	var drive_late := Errors.clean({"reason": "cloud_timeout", "stage": "resolving", "code": "MPV_LOCAL_SOURCE_FAILED"})
	check(Errors.message(drive_late) == Errors.MESSAGES.MPV_CLOUD_TIMEOUT, "A cloud timeout uses the cloud message: " + Errors.message(drive_late))
	check(Errors.report_category(drive_late) == "files_network", "A cloud timeout files under files and network")
	# 115's connection limit is named, not "access denied", and its numbers reach the report.
	var busy := Errors.clean({"reason": "connections_limited", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED",
		"source_code": "cdn_connections_limited", "http_status": 403,
		"cloud": {"provider": "115_open", "provider_connections": "3-2", "other_reads": 0, "since_read_ms": 4200}})
	check(Errors.message(busy) == Errors.REASONS.connections_limited, "The connection limit names itself: " + Errors.message(busy))
	# 115 refused the film's address with a number of its own.
	var drive_refusal := Errors.clean({"reason": "cloud_refused", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED", "http_status": 502,
		"cloud": {"provider": "115_open", "step": "link", "error": "provider", "provider_code": "990043"}})
	check(Errors.message(drive_refusal).contains("990043") and Errors.message(drive_refusal) == I18n.t(Errors.CLOUD_REFUSED) % "990043", "A refusing drive is named with its code: " + Errors.message(drive_refusal))
	check(Errors.report_category(drive_refusal) == "files_network", "and filed under reaching the media")
	# The number alone told neither the user nor us anything; 115's own sentence goes with it.
	var spoken := Errors.clean({"reason": "cloud_refused", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED", "http_status": 502,
		"cloud": {"provider": "115_open", "step": "link", "error": "provider", "provider_code": "990043", "provider_message": "字".repeat(80)}})
	check(Errors.message(spoken) == I18n.t(Errors.CLOUD_REFUSED_SAYING) % ["字".repeat(80), "990043"], "The drive's own sentence is shown whole: " + Errors.message(spoken))
	spoken.cloud.provider_message = "100% 已满"
	check(Errors.message(spoken).contains("100% 已满") and Errors.message(spoken).contains("990043"), "A percent sign in it does no harm")
	# A DLNA server that announced the film and closed without a byte was called an unknown format.
	var cut := {"reason": "source_cut", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED", "mpv_code": -17}
	check(Errors.message(cut) == Errors.REASONS.source_cut and Errors.report_category(cut) == "files_network", "A server that sends nothing is named: " + Errors.message(cut))
	# An .iso that holds no disc.
	var no_disc := {"reason": "not_a_disc", "stage": "parsing", "code": "MPV_LOCAL_SOURCE_FAILED"}
	check(Errors.message(no_disc) == Errors.REASONS.not_a_disc and Errors.report_category(no_disc) == "files_network", "An .iso that is no disc image is named: " + Errors.message(no_disc))
	drive_refusal.cloud.erase("provider_code")
	check(Errors.message(drive_refusal) == Errors.REASONS.http_error, "Without a number it stays the general message")
	check(I18n.t(Errors.message({"reason": "insv_unsupported"})).contains("ffskyteam@gmail.com"), "An unknown two-lens file says where a sample can be sent")
	check(I18n.t(Errors.message({"reason": "spatial_unsupported"})).contains("ffskyteam@gmail.com") and Errors.report_category({"reason": "spatial_unsupported"}) == "playback", "A spatial video without marked eyes asks for a sample")
	var no_address := Errors.clean({"reason": "cloud_no_address", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED", "http_status": 502,
		"cloud": {"provider": "115_open", "step": "link", "error": "no_url", "link_shape": "entries=1 own=yes url=empty size=same name=yes"}})
	check(I18n.t(Errors.message(no_address)).begins_with("网盘没有给出") and Errors.report_category(no_address) == "files_network", "a drive that gave no address is named: " + I18n.t(Errors.message(no_address)))
	check(no_address.cloud.link_shape == "entries=1 own=yes url=empty size=same name=yes", "What its answer looked like reaches the report: " + str(no_address.cloud))
	check(I18n.t(Errors.message(busy)).begins_with("网盘下载服务器的同时连接数已满"), "The connection limit is translated: " + I18n.t(Errors.message(busy)))
	check(Errors.report_category(busy) == "files_network", "The connection limit files under files and network")
	check(busy.cloud.provider_connections == "3-2" and busy.cloud.other_reads == 0 and busy.cloud.since_read_ms == 4200,
		"The connection numbers reach the report")
	# a drive that limits downloads says so instead of "the media server returned an error".
	var limited := Errors.clean({"reason": "download_limited", "stage": "reading", "code": "MPV_FRAME_PIPELINE_FAILED", "http_status": 509})
	check(Errors.message(limited) == Errors.REASONS.download_limited, "A download limit names itself: " + Errors.message(limited))
	check(I18n.t(Errors.message(limited)).begins_with("网盘暂时限制了下载"), "The download limit is translated: " + I18n.t(Errors.message(limited)))
	check(Errors.report_category(limited) == "files_network", "A download limit files under files and network")
	# an address the player cannot open is not "still closing", and its record holds no address.
	var refusal = load("res://scripts/open_refusal.gd")
	for uri in ["cloud://a/b.mp4", "file:///x.mp4", "content://x", "http://127.0.0.1/a", "medialib://s/1", "webvideo://capture/abc"]:
		check(refusal.address_problem(uri).is_empty() and refusal.message(uri) == refusal.CLOSING, "A known address is only busy: " + uri)
	for pair in [["", "empty"], ["/storage/a.mp4", "absolute_path"], ["Film 2024", "no_scheme"], ["Film: part 2.mkv", "no_scheme"],
			["ftp://host/a", "unknown_scheme"], ["webvideo://other", "webvideo"]]:
		check(refusal.address_problem(pair[0]) == pair[1], "Address problem %s: %s" % [pair[1], refusal.address_problem(pair[0])])
		check(refusal.message(pair[0]) == refusal.UNKNOWN_ADDRESS, "A refused address names the address")
	check(I18n.t(refusal.UNKNOWN_ADDRESS) == "无法打开媒体，请检查地址和访问权限。", "The address message is translated")
	var refused_record: Dictionary = refusal.record("Private Film", {"cast": false})
	check(not "Private" in str(refused_record) and refused_record.length == 12 and refused_record.spaces, "The record keeps no address text")
	# a picture's record says how large it is and how large it was shown; bridge junk is dropped.
	var photo = load("res://scripts/photo_display.gd")
	var sized: Dictionary = photo.source_size_record({"width": 7680.0, "height": 3840.0, "decoded_width": 5656.0,
		"decoded_height": 2828.0, "sample": 1.358, "budget_mp": 16.0, "path": "/private/a.jpg"})
	check(sized["size"] == [7680, 3840] and sized["decoded"] == [5656, 2828] and is_equal_approx(sized["sample"], 1.358)
		and is_equal_approx(sized["budget_mp"], 16.0) and sized.keys().size() == 4, "Picture sizes are recorded: " + str(sized))
	check(photo.source_size_record({"width": "7680", "height": -1, "sample": "x", "budget_mp": INF}).is_empty(), "Malformed sizes are left out")
	var timed_out := Errors.clean({"reason": "output_timeout", "stage": "output", "output_wait": {"cache_bytes_per_second": 0, "paused_for_cache": false, "path": "/private"}})
	check(timed_out.output_wait.cache_bytes_per_second == 0 and timed_out.output_wait.paused_for_cache == false, "An output timeout retains the last cache observation")
	check(not timed_out.output_wait.has("path"), "Only known cache measurements enter the timeout report")
	check(Errors.message(timed_out) == Errors.REASONS.output_timeout, "Output timeout shows the observed error")
	# An 8K59.94 HEVC start past the advertised 48 fps keeps output_timeout. The rate alone is not the
	# cause: Quest 3 and PICO 4 Ultra advertise 48 fps and play 8K59.94 in hardware.
	var rate_only := Errors.clean({"reason": "output_timeout", "stage": "output", "video": {"codec": "hevc", "width": 8192, "height": 4096, "fps": 59.94},
		"decoder": {"hardware": true, "decoder": "c2.qti.hevc.decoder", "mime": "video/hevc", "peak_width": 8192, "peak_height": 4320, "peak_fps": 48,
		"size_supported": true, "rate_supported": false, "exceeded": true}})
	check(rate_only.reason == "output_timeout", "The report keeps the observed output error")
	check(Errors.message(rate_only) == Errors.REASONS.output_timeout, "A rate past the advertised peak does not blame the decoder: " + Errors.message(rate_only))
	# the same start with nothing buffered and almost nothing read never fed the decoder.
	var starved := rate_only.duplicate(true)
	starved.output_wait = {"cache_seconds": 0.0, "cache_bytes_per_second": 1105.0, "paused_for_cache": false}
	starved = Errors.clean(starved)
	check(Errors.message(starved) == Errors.REASONS.network_timeout, "An empty cache that reads slowly blames reading: " + Errors.message(starved))
	var waiting := rate_only.duplicate(true)
	waiting.output_wait = {"cache_seconds": 0.0, "cache_bytes_per_second": 30000000.0, "paused_for_cache": true}
	check(Errors.message(Errors.clean(waiting)) == Errors.REASONS.network_timeout, "Pausing for the cache blames reading")
	# a drive at a fourteenth of the film's rate is named with both speeds, whatever ran out first.
	I18n.use("en")
	var crawl := starved.duplicate(true)
	crawl["speed"] = {"kind": "cloud", "read": 140825, "need": 2028250}
	check(Errors.message(crawl) == "The cloud drive is sending only about 141 KB/s; this video needs about 2.0 MB/s.", "A slow drive is named: " + Errors.message(crawl))
	var crawl_wait := {"code": "MPV_BUFFER_TIMEOUT", "stage": "reading", "speed": {"kind": "smb", "read": 98647, "need": 1352530}}
	check(Errors.message(crawl_wait) == "Data is arriving at only about 99 KB/s; this video needs about 1.4 MB/s.", "Other sources too: " + Errors.message(crawl_wait))
	crawl_wait.code = "MPV_READ_STALL"
	check(Errors.message(crawl_wait) == Errors.MESSAGES.MPV_READ_STALL, "A server that went silent keeps its own message")
	var oversize := crawl.duplicate(true)
	oversize.decoder = {"hardware": true, "max_width": 4096, "max_height": 2176, "size_supported": false, "exceeded": true}
	check(not Errors.message(oversize).contains("needs about"), "A size the decoder refuses is not blamed on the drive: " + Errors.message(oversize))
	# 16 MB/s arriving with nothing usable is not a slow read.
	var fast_read := rate_only.duplicate(true)
	fast_read.output_wait = {"cache_seconds": 0.0, "cache_bytes_per_second": 15795057.0, "paused_for_cache": false}
	check(Errors.message(Errors.clean(fast_read)) == Errors.REASONS.output_timeout, "A fast read is not a reading timeout: " + Errors.message(Errors.clean(fast_read)))
	# Both decoders rejecting the data, audio included, names damaged file data.
	fast_read.decode_errors = {"video_hardware": 0, "video_software": 41, "audio": 12, "note": "secret"}
	var damaged := Errors.clean(fast_read)
	check(damaged.decode_errors == {"video_hardware": 0, "video_software": 41, "audio": 12}, "Only the three counts are kept: " + str(damaged.decode_errors))
	check(damaged.reason == "output_timeout", "The report keeps the observed reason")
	check(Errors.message(damaged) == Errors.REASONS.media_damaged, "Undecodable data is named: " + Errors.message(damaged))
	# A 115 answer the core could not use and an empty file of the right size.
	# A 7z called .mp4 and a missing USB drive.
	for reason in ["cloud_answer_unusable", "media_blank", "archive_file", "usb_absent", "smb_full", "dlna_server_missing",
			"usb_denied", "volume_absent", "drive_read_error", "smb_other_network", "cloud_same_name",
			"smb_no_answer", "smb_share_missing", "smb_file_denied", "server_rate_limited"]:
		var named := Errors.clean({"code": "MPV_LOCAL_SOURCE_FAILED", "reason": reason, "stage": "parsing", "mpv_code": -17})
		check(Errors.message(named) == Errors.REASONS[reason] and Errors.report_category(named) == "files_network", "Its own message: " + reason)
		for locale in I18n.translated_ids(): check(I18n.translations[locale].has(Errors.REASONS[reason]), "Translated: %s %s" % [reason, locale])
	var incomplete := Errors.clean({"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "media_incomplete", "stage": "parsing", "mpv_code": -17})
	check(Errors.message(incomplete) == Errors.REASONS.media_incomplete, "An MP4 without its index is named incomplete: " + Errors.message(incomplete))
	check(Errors.report_category(incomplete) == Errors.report_category({"reason": "disc_incomplete"}), "An incomplete file is filed with reaching the media")
	for locale in I18n.translated_ids():
		check(I18n.translations[locale].has(Errors.REASONS.media_incomplete), "The incomplete-file message is translated: " + locale)
	# a full disk is named, not reported as a missing file.
	var full := Errors.clean({"code": "MPV_LOCAL_SOURCE_FAILED", "reason": "storage_full", "stage": "resolving"})
	check(Errors.message(full) == Errors.REASONS.storage_full, "A full disk is named: " + Errors.message(full))
	check(Errors.report_category(full) == "files_network", "A full disk files under reaching the media")
	for locale in I18n.translated_ids():
		check(I18n.translations[locale].has(Errors.REASONS.storage_full), "The full-disk message is translated: " + locale)
	# the system refusing a local file is named, with the way to allow it.
	var refused := Errors.clean({"code": "MPV_FRAME_PIPELINE_FAILED", "reason": "file_access_denied", "stage": "opening", "mpv_code": -13})
	check(Errors.message(refused) == Errors.REASONS.file_access_denied and Errors.report_category(refused) == "files_network", "A refused local file is named: " + Errors.message(refused))
	for locale in I18n.translated_ids():
		check(I18n.translations[locale].has(Errors.REASONS.file_access_denied), "The refused-file message is translated: " + locale)
	# An old USB address with no readable drive behind it says where to open the drive.
	var usb := Errors.clean({"code": "MPV_LOCAL_SOURCE_FAILED", "reason": "usb_reopen", "stage": "resolving"})
	check(Errors.message(usb) == Errors.REASONS.usb_reopen and Errors.report_category(usb) == "files_network", "A USB drive to reopen is named: " + Errors.message(usb))
	for locale in I18n.translated_ids():
		check(I18n.translations[locale].has(Errors.REASONS.usb_reopen), "The USB message is translated: " + locale)
	check(Errors.message({"reason": "source_frame_lost", "decode_errors": {"video_hardware": 3, "audio": 4}}) == Errors.REASONS.media_damaged,
		"Hardware errors with audio errors name damaged data")
	check(Errors.message({"reason": "source_frame_lost", "decode_errors": {"video_hardware": 3, "audio": 0}}) == Errors.REASONS.source_frame_lost,
		"Hardware errors alone stay a decoder event (a rejected splice)")
	check(Errors.message({"reason": "output_timeout", "decode_errors": {"video_software": 9}}) == Errors.REASONS.output_timeout,
		"A few software errors are not enough")
	check(Errors.message({"reason": "not_found", "decode_errors": {"video_software": 50, "audio": 50}}) == Errors.REASONS.not_found,
		"Counts never replace a fast_read or access failure")
	check(Errors.message({"reason": "output_timeout", "decode_errors": {"video_software": "50", "audio": -9}}) == Errors.REASONS.output_timeout,
		"Malformed counts are ignored")
	var buffered := rate_only.duplicate(true)
	buffered.output_wait = {"cache_seconds": 2.5, "cache_bytes_per_second": 30000000.0, "paused_for_cache": false}
	check(Errors.message(Errors.clean(buffered)) == Errors.REASONS.output_timeout, "Buffered data keeps the output error")
	rate_only.reason = "video_output_failed"
	check(Errors.message(rate_only) == Errors.REASONS.video_output_failed, "A rate past the peak keeps the output failure")
	# A size past the advertised limit still names it.
	rate_only.decoder.size_supported = false
	check("48fps" in Errors.message(rate_only), "A size past the limit names it: " + Errors.message(rate_only))
	rate_only.decoder.exceeded = false
	check(Errors.message(rate_only) == Errors.REASONS.video_output_failed, "Within the limit the output error stays")
	# The media-library 404 context must survive the clean() that guards logged and saved reports.
	var server_404 := {"reason": "not_found", "stage": "resolving", "http_status": 404, "media_server": {"provider": "emby",
		"request": "server_original_range", "redirect": "same_host", "has_base_path": true, "explicit_version": false,
		"note": "https://nas.example/emby?api_key=secret", "nested": {"path": "/private"}}}
	var kept: Dictionary = Errors.clean(server_404).get("media_server", {})
	check(kept.get("provider") == "emby" and kept.get("request") == "server_original_range" and kept.get("redirect") == "same_host"
		and kept.get("has_base_path") == true and kept.get("explicit_version") == false, "Media server request context is kept: " + str(kept))
	check(not "secret" in str(kept) and not kept.has("nested"), "Media server context passes the redaction boundary")
	check(Errors.message(Errors.clean(server_404)) == Errors.message({"reason": "not_found", "stage": "resolving", "http_status": 404}),
		"Request context does not change the user message")
	# A cloud read failure keeps where the loopback read failed, its timing and earlier successes.
	var cloud_500 := {"reason": "http_error", "stage": "reading", "http_status": 500, "cloud": {"provider": "quark",
		"step": "link", "error": "dns", "elapsed_ms": 5, "attempts": 1, "from_start": true, "sources_ok": 1, "since_ok_s": 13,
		"note": "https://cdn.example/file?token=secret", "nested": {"path": "/private"}}}
	var cloud: Dictionary = Errors.clean(cloud_500).get("cloud", {})
	check(cloud.get("provider") == "quark" and cloud.get("step") == "link" and cloud.get("error") == "dns" and cloud.get("elapsed_ms") == 5
		and cloud.get("attempts") == 1 and cloud.get("from_start") == true and cloud.get("sources_ok") == 1 and cloud.get("since_ok_s") == 13,
		"Cloud read context is kept: " + str(cloud))
	check(not "secret" in str(cloud) and not cloud.has("nested"), "Cloud read context passes the redaction boundary")
	# A stalled source reaches the exported log with labels, marks, the native wait and module names only.
	var stalled := {"kind": "close_stuck", "scheme": "smb", "stage": "core_terminate", "closing_ms": 51000, "first_frame": false,
		"detail": "smb://nas/share?token=secret", "nested": [1, 2],
		"startup": {"worker_started_ms": 1, "native_created_ms": 812, "note": {"deep": true}},
		"native": {"stage": "core_terminate", "decoder": "hardware", "last_log_ms": 50500,
			"recent_modules": ["vd", "ao/aaudio", 5, "ffmpeg/demuxer-with-a-very-long-module-name"],
			"control_call": "snapshot", "control_call_ms": 17000, "core_recent_modules": ["af", "ao/aaudio", "smb://nas/x"],
			"core_last_log_ms": 16900, "core_decoder": "unknown"}}
	var cleaned := Errors.clean_source_diagnostic(stalled, 4)
	check(cleaned.session_id == 4 and cleaned.kind == "close_stuck" and cleaned.closing_ms == 51000 and cleaned.first_frame == false,
		"Stalled-source labels and numbers are kept: " + str(cleaned))
	check(cleaned.startup == {"worker_started_ms": 1, "native_created_ms": 812}, "Startup marks are kept one level down: " + str(cleaned.startup))
	check(cleaned.native.recent_modules == ["vd", "ao/aaudio", "ffmpeg/demuxer-with-a-ve"] and cleaned.native.last_log_ms == 50500,
		"MPV modules are short names only: " + str(cleaned.native))
	check(cleaned.native.control_call == "snapshot" and cleaned.native.control_call_ms == 17000 and cleaned.native.core_last_log_ms == 16900
		and cleaned.native.core_recent_modules.slice(0, 2) == ["af", "ao/aaudio"], "The blocking call and the core's own trail are kept: " + str(cleaned.native))
	check(not cleaned.has("nested") and not "secret" in str(cleaned), "Stalled-source records pass the redaction boundary")
	var Log := preload("res://scripts/diagnostic_log.gd")
	var Privacy := preload("res://scripts/media_privacy.gd")
	var saved_log := [Log.path, Log.rotated_path, Privacy.mode, Privacy.vault]
	var log_dir := OS.get_user_data_dir().path_join("tests/playback_errors_source_diagnostic")
	DirAccess.make_dir_recursive_absolute(log_dir)
	Log.path = log_dir.path_join("events.jsonl"); Log.rotated_path = log_dir.path_join("events.1.jsonl")
	if FileAccess.file_exists(Log.path): DirAccess.remove_absolute(Log.path)
	Privacy.mode = Privacy.ALL; Privacy.vault = null
	video.media.begin(9) # Another session is current: a replaced source still reports.
	video._on_source_diagnostic(4, JSON.stringify(stalled))
	var logged: Variant = JSON.parse_string(FileAccess.get_file_as_string(Log.path).strip_edges().get_slice("\n", 0))
	check(logged is Dictionary and logged.event == "mpv_source_diagnostic" and logged.details.session_id == 4
		and logged.details.native.stage == "core_terminate" and not "secret" in str(logged), "Stalled source is written to the exported log: " + str(logged))
	var before := FileAccess.get_file_as_string(Log.path)
	main._diagnostic_origins.assign(["settings"])
	main._on_diagnostic_log(JSON.stringify({"action": "upload", "ok": false, "error": "dns"}))
	check(main.diagnostic_state.upload_error == I18n.t("Could not upload") and FileAccess.get_file_as_string(Log.path) == before,
		"Other headsets keep the generic message and the original log")
	main._yvr_openxr = true
	main._diagnostic_origins.assign(["settings", "quick"])
	main._on_diagnostic_log(JSON.stringify({"action": "upload", "ok": false, "error": "dns"}))
	main._on_diagnostic_log(JSON.stringify({"action": "upload", "ok": false, "error": "http_413"}))
	check(main.diagnostic_state.upload_error == I18n.t("Cannot resolve the upload server")
		and main.quick_upload.error == I18n.t("Log too large. Save it instead."), "Both YVR upload entry points explain the failure")
	Log.upload_failure("http_500 secret", true, false)
	var errors := FileAccess.get_file_as_string(Log.path).trim_prefix(before)
	check(errors.count("yvr_log_upload_failed") == 3 and errors.contains("dns") and errors.contains("http_413")
		and errors.contains("other") and not errors.contains("secret"), "Only bounded YVR upload failure categories reach the log")
	for locale in I18n.translated_ids():
		for message in ["Cannot resolve the upload server", "Upload timed out", "Secure upload connection failed",
				"Cannot connect to the upload server", "Log too large. Save it instead.", "Log format rejected",
				"Upload server response invalid", "Could not upload. Save the log instead.", "Upload server error"]:
			check(_translated(locale, message), "YVR upload failure translated: " + locale + " " + message)
	Log.path = saved_log[0]; Log.rotated_path = saved_log[1]; Privacy.mode = saved_log[2]; Privacy.vault = saved_log[3]
	main.free(); menu.free(); video.free()
	if failures.is_empty(): print("Playback error checks passed: ", checks); quit(0)
	else:
		for failure in failures: push_error(failure)
		quit(1)

func _translated(locale: String, text: String) -> bool:
	return not str(preload("res://scripts/i18n.gd").texts(locale).get(text, "")).is_empty()

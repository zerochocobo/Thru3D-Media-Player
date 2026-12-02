extends SceneTree
## Media-server sign-in attempts reach the diagnostic log once each, including a form closed mid-attempt.
const Menu := preload("res://scripts/library_menu.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const I18n := preload("res://scripts/i18n.gd")
const LOG_PATH := "user://tests/media_server_connect_events.jsonl"
const ROTATED := "user://tests/media_server_connect_events.1.jsonl"
var checks := 0
var failures: Array[String] = []

class Platform extends "res://tests/account_platform_fixture.gd":
	func account_list(_kind: String) -> String: return "[]"

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func events(name: String) -> Array:
	var result := []
	if not FileAccess.file_exists(LOG_PATH): return result
	for line in FileAccess.get_file_as_string(LOG_PATH).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.get("event", "") == name: result.append(entry.details)
	return result

func attempt(serial: int, outcome: String, extra: Dictionary = {}) -> Dictionary:
	return {"serial": serial, "provider": "emby", "outcome": outcome, "step": "info", "elapsed_ms": 1200, "same_login": false,
		"address": {"input_scheme": "https", "https": true, "port_explicit": false, "port": 443, "path_prefix": false,
			"host": "zspace_remote", "fixups": []}}.merged(extra, true)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	Log.path = LOG_PATH; Log.rotated_path = ROTATED
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOG_PATH.get_base_dir()))
	if FileAccess.file_exists(LOG_PATH): DirAccess.remove_absolute(ProjectSettings.globalize_path(LOG_PATH))
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.visible = true
	var panel: RefCounted = menu.account_panel
	panel.open("server")
	panel.choose({"account_provider": "emby"})
	check(panel.view == "form" and panel.provider == "emby" and panel.session > 0, "Emby form opens")
	var id: int = panel.session
	var session: Dictionary = platform.account_sessions[id]

	session.busy = true; session.connect = attempt(1, "running"); session.revision += 1
	panel.poll()
	check(events("media_server_connect").is_empty(), "A running attempt is not logged yet")

	session.busy = false; session.error = "Media address differs from server"; session.error_code = "SERVER-INFO REDIRECT HTTP 302"
	session.connect = attempt(1, "failed", {"error": "Media address differs from server", "http_status": 302,
		"redirect": "other_host", "redirect_host": "zspace_site", "step_ms": 300})
	session.revision += 1
	panel.poll(); panel.poll()
	var logged := events("media_server_connect")
	check(logged.size() == 1, "A finished attempt is logged exactly once")
	if logged.size() == 1:
		check(logged[0].outcome == "failed" and logged[0].step == "info" and int(logged[0].http_status) == 302, "Step, outcome and status are kept")
		check(logged[0].redirect_host == "zspace_site" and logged[0].address.host == "zspace_remote", "The redirect and address are logged by kind")

	I18n.language = "zh"
	menu.refresh()
	var texts := []
	for node in menu.find_children("*", "Label3D", true, false): texts.append((node as Label3D).text)
	check(texts.any(func(t): return str(t).begins_with(I18n.t("Media address differs from server")) and str(t).contains("SERVER-INFO REDIRECT HTTP 302")),
		"The form shows the translated message with its code")
	check(I18n.t("Media address differs from server") != "Media address differs from server", "The message has a Chinese translation")
	I18n.language = "en"

	session.busy = true; session.error = ""; session.erase("error_code"); session.connect = attempt(2, "running", {"step": "auth"})
	session.revision += 1
	panel.poll()
	panel.close()
	logged = events("media_server_connect")
	check(logged.size() == 2 and logged.back().outcome == "closed_while_connecting" and logged.back().step == "auth",
		"Closing the form mid-attempt logs where it stopped")
	var closed := events("account_session_closed")
	check(closed.size() == 1 and closed[0].busy == true and closed[0].provider == "emby", "The close event says the form was busy")

	for entry in logged: check(not JSON.stringify(entry).contains("zconnect.cn"), "No address is logged")
	menu.queue_free(); platform.free()
	print("media_server_connect_log checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: printerr("FAIL: " + failure)
	quit(1 if failures.size() > 0 else 0)

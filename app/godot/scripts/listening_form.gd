extends "res://scripts/translation_form.gd"
## Speech language > My computer: where the computer is that recognizes speech. The fields, the keyboard and
## "Test and save" are those of a translation service; the test is sent by the player's own client, so what
## passes here works in a film. docs/design/LOCAL_LISTENING_API_CN.md says what the computer has to answer.
const PAGE := "computer"
## Asked in turn when no port is given: whisper.cpp's own, then Thru3D Media Server's.
const SERVER_PORTS := [8080, 8200]
const REASONS := {"timeout": "No answer yet. The first time can take minutes while the computer prepares: try again", "network": "No connection", "refused": "Key rejected", "busy": "Busy. Try again shortly", "server": "Service error",
	"wrong": "Unexpected reply. The address must end in /v1/audio/transcriptions on the computer", "untimed": "The reply has no times for its lines",
	"silent": "It answered, but heard nothing in the test sentence", "address": "Invalid address"}
const PACKAGE := "https://github.com/ggml-org/whisper.cpp/releases"
const MODEL_FILE := "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"
const COMMAND := "whisper-server.exe -m ggml-large-v3-turbo-q5_0.bin --host 0.0.0.0 --port 8080 --inference-path /v1/audio/transcriptions"
## Slower than this for a sentence of four seconds, and lines come late.
const SLOW_MS := 4000
const POLL_MS := 200

var known := {}
var _asked := {}
var _test := 0
var _left := []
var _before := ""
var _next_look := 0

static func supported(platform: Object) -> bool:
	return Methods.supports(platform, "listening_service_test")

static func state(platform: Object) -> Dictionary:
	if not supported(platform): return {}
	var value: Variant = JSON.parse_string(str(platform.listening_service_state()))
	return value if value is Dictionary else {}

func _page() -> String:
	var settings: RefCounted = _owner.get_ref()
	return "form" if settings != null and settings.opened and settings.page == PAGE else ""

func open_service() -> void:
	provider = "custom"; known = state(menu.platform)
	if draft.is_empty():
		var parts := Protocol.split_base(str(known.get("base", "")), provider)
		var at_home: bool = str(parts.host).is_empty()
		draft = {"https": false if at_home else parts.https, "host": _host_text(parts), "port": str(parts.port), "path": str(parts.path), "scheme_set": not at_home,
			"model": str(known.get("model", "")), "key": ""}
	status = ""; revealed = false; shift = false; symbols = false; busy = ""; field = "host"
	_begin_input()

## Everything but this address's /v1 is shown in the host field.
func _default_path() -> String: return "/v1"

func _default_port(parts: Dictionary) -> int: return 443 if parts.get("https", false) else int(SERVER_PORTS[0])

func _lists_models() -> bool: return false

func _hint(key: String) -> String:
	if key == "host": return I18n.t("IP of the computer, e.g. 192.168.1.5")
	if key == "key" and not _saved_key().is_empty(): return _saved_key() + " · " + I18n.t("Saved")
	return I18n.t("Optional")

func _phone_label() -> String: return I18n.t("Steps and typing on the computer")

func _phone_title() -> String: return I18n.t("My computer")

func _steps() -> Array:
	return [{"text": I18n.t("Download the newest package named whisper-bin-win-cuda or whisper-bin-x64, and unpack it"), "copy": PACKAGE},
		{"text": I18n.t("Download the model into the same folder as whisper-server.exe"), "copy": MODEL_FILE},
		{"text": I18n.t("Open a command window in that folder, run this, and allow it through the firewall"), "copy": COMMAND},
		{"text": I18n.t("Enter this computer's IP below. Leave the window open while watching")}]

func _idle_line() -> String:
	return "" if known.get("saved", false) else I18n.t("Nothing set up yet? Open the steps on the computer with the button below")

## Only its end; the key itself never comes back from the headset's storage.
func _saved_key() -> String:
	return str(known.get("key", "")) if known.get("saved", false) and _base() == str(known.get("base", "")) else ""

func _base() -> String: return _at(0)

func _at(port: int) -> String:
	var parts := Protocol.split_base(super._base(), provider)
	if str(parts.host).is_empty(): return ""
	if str(parts.port).is_empty() and not parts.https: parts.port = str(port if port > 0 else int(SERVER_PORTS[0]))
	return Protocol.join_base(parts)

# --- Test and save ----------------------------------------------------------------------

func _send(_kind: String, _key: String) -> void:
	_before = ""
	_left = SERVER_PORTS.duplicate() if str(draft.port).is_empty() and not draft.https else [0]
	_ask()

func _ask() -> void:
	_asked = {"base": _at(int(_left.pop_front())), "model": str(draft.model), "key": Protocol.clean_key(str(draft.key))}
	_test = int(menu.platform.listening_service_test(JSON.stringify(_asked)))
	busy = "test" if _test > 0 else ""
	_next_look = 0
	if _test <= 0: _say("Service error")

func _cancel() -> void:
	super()
	if _test > 0 and supported(menu.platform): menu.platform.listening_service_test_stop()
	_test = 0; _left = []

func tick() -> void:
	super()
	if busy.is_empty() or _test <= 0 or Time.get_ticks_msec() < _next_look: return
	_next_look = Time.get_ticks_msec() + POLL_MS
	var answer: Variant = JSON.parse_string(str(menu.platform.listening_service_test_result(_test)))
	if answer is Dictionary and not str(answer.get("result", "")).is_empty(): _answered(answer)

func _answered(answer: Dictionary) -> void:
	var result_code := str(answer.result)
	# Nobody there, or something else that took the port: the other usual port may be the one.
	if result_code in ["offline", "wrong"] and not _left.is_empty():
		_before = result_code; _ask(); return
	if result_code == "offline" and _before == "wrong": result_code = _before # Something did answer.
	busy = ""; _test = 0
	if result_code == "heard": _keep(int(answer.get("ms", 0)))
	elif result_code == "offline": _say("localhost is this headset. Enter the computer's IP" if Protocol.loopback(str(_asked.base)) else "No answer. Check the IP and port; the server must accept connections from the network")
	else:
		_say(REASONS.get(result_code, "Service error"))
		if result_code == "refused": field = "key"
	if _page() == "form": _begin_input()
	if not _page().is_empty() and is_instance_valid(menu): menu.refresh()

func _keep(took: int) -> void:
	if not menu.platform.listening_service_save(JSON.stringify(_asked)):
		_say("Could not save the key"); return
	draft = {}; known = state(menu.platform)
	var settings: RefCounted = _owner.get_ref()
	if settings != null and settings.opened and settings.page == PAGE:
		settings.page = "source"
		settings.notice = I18n.t("My computer") + " · " + I18n.t("Working") + " · %.1f s" % (took / 1000.0) + (" · " + I18n.t("slow: lines may come late") if took > SLOW_MS else "")
	menu.setting_changed.emit("listening_model", "use_remote")
	menu.refresh()

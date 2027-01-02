extends "res://tests/test_live_interpretation.gd"
## Speech recognized on the viewer's own computer: its card beside the headset's versions, the form with its
## address, and what the player is told. Run once as it is and once with `modern`.
const Library := preload("res://scripts/modern_ui/library.gd")
const Form := preload("res://scripts/listening_form.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const Tool := preload("res://scripts/subtitle_tool_page.gd")
const Model := preload("res://scripts/listening_model.gd")

class StandIn extends Model:
	func installed() -> bool: return true

## The library's platform: what it was asked to try and keep, and what the computer said.
class Home extends "res://tests/account_platform_fixture.gd":
	var kept := {}
	var asked := []
	var answers := {}
	var form := {}
	var typed := {"state": "waiting"}
	var stops := 0
	func listening_service_state() -> String:
		if kept.is_empty(): return JSON.stringify({"saved": false})
		return JSON.stringify({"saved": true, "id": "ab" + str(hash(kept.base + kept.model)), "base": kept.base, "model": kept.model, "key": "" if kept.key.is_empty() else "••••" + str(kept.key).right(4), "problem": ""})
	func listening_service_save(json: String) -> bool:
		if json.is_empty(): kept = {}; return true
		var next: Dictionary = JSON.parse_string(json)
		if next.key.is_empty() and not kept.is_empty() and kept.base == next.base: next.key = kept.key
		kept = next; return true
	func listening_service_test(json: String) -> int: asked.append(JSON.parse_string(json)); return asked.size()
	func listening_service_test_result(id: int) -> String:
		return JSON.stringify({"id": id, "ms": 400}.merged({"result": answers.get(asked[id - 1].base, "")}))
	func listening_service_test_stop() -> void: stops += 1
	func phone_form_start(json: String) -> String:
		form = JSON.parse_string(json); return JSON.stringify({"url": "http://192.168.1.9:8791/ab2c", "address": "192.168.1.9:8791/ab2c", "minutes": 20})
	func phone_form_poll() -> String: return JSON.stringify(typed)
	func phone_form_stop() -> void: pass
	func subtitle_tasks_request(_json: String) -> bool: return true

## The player's platform knows the same computer.
class Player2 extends Platform:
	var home: Home
	func listening_service_state() -> String: return home.listening_service_state()
	func listening_service_save(json: String) -> bool: return home.listening_service_save(json)
	func listening_service_test(json: String) -> int: return home.listening_service_test(json)

class Film extends Video:
	var listening: RefCounted
	var local_uri := "file:///example.mp4"
	var display_name := "Example"

func card(item: RefCounted) -> Dictionary:
	for row: Dictionary in item.speech_state().versions:
		if row.id == Listening.REMOTE: return row
	return {}

func written(node: Node, text: String) -> bool:
	if node is Label3D and node.is_visible_in_tree() and text in node.text: return true
	for child in node.get_children():
		if written(child, text): return true
	return false

func run() -> void:
	Listening.I18n.use("en")
	var home := Home.new()
	var video := Film.new()
	video.platform = Player2.new(); video.platform.home = home
	root.add_child(video)
	var item := Listening.new(video); video.listening = item
	item.memory = Memory.new("user://listening-computer-test")
	Privacy.configure_file_settings("all")
	var model := StandIn.new("user://test_unused"); video.add_child(model)
	item.model = model; item._refresh_installation(); item._refresh_computer()
	var settings := ConfigFile.new()
	settings.set_value(Listening.SECTION, "language", "ja")
	item.load_settings(settings)
	item.reset_source("file:///example.mp4")

	# Nothing set up: one more card that asks for the address, and nothing else changes.
	check(item.speech_state().versions.map(func(row): return row.id) == ["sensevoice", "tinyasr", "remote"] and card(item).state == "missing" and card(item).caption == "Set up", "The computer stands beside the headset's versions")
	check(item.backend() == "sensevoice" and not item.set_option("listening_model", "remote"), "It cannot be chosen before it has an address")
	check(item.opens_computer("remote") and not item.opens_computer("tinyasr") and not item.opens_computer("edit_tinyasr"), "Its card opens the form")
	item.set_option("listening_source", "ko")
	check(item._versions.is_empty() and item.source == "ko", "Another language is looked at on its own")
	item.set_option("listening_source", "ja")

	# The form in the toolbox.
	var menu := Library.new()
	if "modern" in OS.get_cmdline_user_args(): menu.ui_prefs.layout = "modern"
	menu.settings_provider = func(): return {"subtitle_defaults": item.model_state().merged({"listening_source": item.source})}
	menu.setting_changed.connect(func(key, value): if key.begins_with("listening_"): item.set_option(key, value))
	root.add_child(menu); menu.attach_platform(home); menu.toggle()
	if "modern" in OS.get_cmdline_user_args(): check(menu._modern_finish(), "The modern menu is the one tested")
	menu._activate(Library.NAV_BASE + Library.Section.TOOLBOX)
	var pages: RefCounted = menu.translation_settings
	pages.open_computer()
	var form: RefCounted = pages.computer
	check(pages.title() == "My computer" and written(menu, "192.168.1.5") and written(menu, "8080"), "The form shows what an address looks like")
	check(written(menu, "Nothing set up yet?") and menu._buttons.any(func(row): return row.target == Form.SUBMIT), "It says where the steps are")
	check(not menu._buttons.any(func(row): return row.target == Form.LIST), "No list of models is offered")
	form.submit()
	check(form.status == "Enter the domain or IP first" and home.asked.is_empty(), "An empty address is not tried")
	form.draft.host = "192.168.1.9"
	home.answers = {"http://192.168.1.9:8080/v1": "offline", "http://192.168.1.9:8200/v1": "offline"}
	form.submit()
	check(home.asked.size() == 1 and home.asked[0].base == "http://192.168.1.9:8080/v1" and form.busy == "test", "A bare IP gets whisper.cpp's port and the path")
	form._next_look = 0; form.tick(); form._next_look = 0; form.tick()
	check(home.asked.size() == 2 and home.asked[1].base == "http://192.168.1.9:8200/v1", "Then Thru3D Media Server's port is tried")
	check(form.busy.is_empty() and form.status.begins_with("No answer. Check the IP") and home.kept.is_empty() and form.draft.host == "192.168.1.9", "Nobody there: nothing is saved and the address stays")
	home.answers["http://192.168.1.9:8080/v1"] = "wrong"
	form.submit(); form._next_look = 0; form.tick(); form._next_look = 0; form.tick()
	check("/v1/audio/transcriptions" in form.status, "A server on the usual port with another path is explained")
	home.answers["http://192.168.1.9:8080/v1"] = "timeout"
	form.submit(); form._next_look = 0; form.tick()
	check(home.asked.size() == 5 and "first time" in form.status, "A computer still preparing is asked again later, not on another port")
	for code in ["refused", "busy", "server", "untimed", "silent", "address", "network"]:
		home.answers["http://192.168.1.9:8080/v1"] = code
		form.submit(); form._next_look = 0; form.tick()
		check(not form.status.is_empty() and home.kept.is_empty() and form.busy.is_empty(), code + " is explained and saves nothing")
	form.draft.host = "localhost"; form.submit()
	home.answers = {"http://localhost:8080/v1": "offline", "http://localhost:8200/v1": "offline"}
	form._next_look = 0; form.tick(); form._next_look = 0; form.tick()
	check(form.status.begins_with("localhost is this headset"), "localhost is explained")
	form.submit(); var stops := home.stops
	menu.refresh(); pages.back()
	check(home.stops == stops + 1 and pages.page == "source", "Leaving ends the test and goes back to the languages")

	# The same from a page on the computer, which also carries the steps.
	pages.open_computer()
	check(form.draft.host == "localhost" and form.busy.is_empty(), "What was typed is still there")
	form._toggle_phone(); menu.refresh()
	check(home.form.steps.size() == 4 and "whisper-server.exe" in home.form.steps[2].copy and "--inference-path /v1/audio/transcriptions" in home.form.steps[2].copy and "0.0.0.0" in home.form.steps[2].copy, "The page has the steps and the command")
	check(home.form.title == "Thru3D · My computer" and written(menu, "192.168.1.9:8791/ab2c"), "The headset shows where the page is")
	home.answers = {"http://192.168.1.7:8080/v1": "heard"}
	home.typed = {"state": "received", "values": {"base_url": "192.168.1.7", "model": "", "api_key": "secret-key-1234"}}
	form._next_poll = 0; form.tick(); form._next_look = 0; form.tick()
	check(home.kept.get("base", "") == "http://192.168.1.7:8080/v1" and home.kept.key == "secret-key-1234", "What was typed there is tested and kept")
	check(pages.page == "source" and "Working" in pages.notice and written(menu, "Working"), "Back at the languages, with the result")
	check(item.backend() == "remote" and item.source == "ja" and card(item).state == "current" and "192.168.1.7:8080" in card(item).caption, "The language that was looked at uses it")
	check(not JSON.stringify(menu.rows).contains("secret") and not written(menu, "secret"), "The key is never shown")
	pages.open_computer()
	check(form.draft.host == "192.168.1.7" and form.draft.port in ["", "8080"] and written(menu, "••••1234"), "The form opens as it was saved, with the end of the key")
	form.submit()
	check(home.asked.back() == {"base": "http://192.168.1.7:8080/v1", "model": "", "key": ""}, "The masked key is never sent as a key")
	form._next_look = 0; form.tick()
	check(home.kept.key == "secret-key-1234", "An empty key keeps the one saved")
	pages.leave()
	check(form.draft.is_empty(), "Nothing typed outlives the tool")

	# In the player.
	item.enabled = true; item._poll_at = 0
	video.platform.report = {"epoch": 1, "backend": "remote", "language": "ja", "buffered": true, "state": "ready", "cues": [], "remote": {"problem": "", "stand": true, "sent": 3, "answered": 3, "median_ms": 400}}
	item.tick()
	var sent: Dictionary = video.platform.configurations.back()
	check(sent.backend == "remote" and sent.service == item.computer.id and sent.stand == "sensevoice" and not JSON.stringify(sent).contains("192.168"), "The player is told which computer by its id, and who stands in")
	check(item.status_caption(0.0) != "" or item._computer_until == 0, "Nothing is said while it answers")
	video.platform.report.remote.problem = "offline"; item._poll_at = 0; item.tick()
	check(item.status_caption(0.0) == "My computer · No answer · recognizing on the headset", "The viewer hears once that it does not answer")
	check(card(item).caption == "No answer" and card(item).state == "current", "Its card says so too")
	item._computer_until = 0; item._poll_at = 0; item.tick()
	check(not item.status_caption(0.0).begins_with("My computer"), "And only once a film")
	var digest := Listening.listening_digest(item.report)
	check(digest.remote.problem == "offline" and digest.remote.sent == 3 and not JSON.stringify(digest).contains("192."), "The log keeps counts, not where it is")
	item.enabled = false; item.tick()

	# Whole films stay on the headset.
	check(item.film_backend() == "sensevoice" and item.model_state().listening_film_model == "sensevoice", "A whole film is done by the headset's own version")
	var state: Dictionary = item.model_state().merged({"listening_source": "ja"})
	check(Tool.film_label(state) == "Japanese · High accuracy" and Listening.speech_label(state) == "Japanese · My computer" and not Tool.lacks_model(state), "The tool names the version of films")
	item.packs = preload("res://scripts/listening_packs.gd").new("user://no_such_packs"); video.add_child(item.packs); item._refresh_packs()
	check(item.version_of("de") == "remote" and item.ready("de", "remote") and item.film_backend() == "sensevoice", "A language without a download can use the computer at once")
	item.set_option("listening_source", "de")
	check(item.source == "de" and item.backend() == "remote" and Tool.lacks_model(item.model_state().merged({"listening_source": "de"})), "Whole films in it still ask for the download")
	item.enabled = true; item._poll_at = 0; item.tick()
	check(video.platform.configurations.back().stand == "", "Without a model here nobody stands in")
	item.enabled = false
	item.set_option("listening_source", "ja")

	# A cast keeps its own recognizer; the choice comes back with the settings.
	video.cast_token = 5; item.reset_source("http://phone/video.mp4")
	check(item.backend() == "tinyasr" and card(item).is_empty() and not item.opens_computer("remote"), "Casts are not sent to the computer")
	video.cast_token = 0; item.reset_source("file:///example.mp4")
	item.save(settings, false)
	var later := Listening.new(video); later.model = model; later._refresh_installation(); later._refresh_computer(); later.load_settings(settings)
	check(later.backend() == "remote", "The choice is kept")

	# Forgetting it: another version first, then the bin asks once.
	check(not card(item).removable, "It is not removed while in use")
	item.set_option("listening_model", "sensevoice"); home.kept = {"base": "http://192.168.1.7:8080/v1", "model": "", "key": ""}; item._refresh_computer()
	check(card(item).removable and card(item).state == "ready" and item.set_option("listening_model", "remove_remote") and card(item).caption == "Forget this computer?" and not home.kept.is_empty(), "Removing asks first")
	check(item.set_option("listening_model", "erase") and home.kept.is_empty() and card(item).state == "missing", "Then it is forgotten")
	later._refresh_computer()
	check(later.backend() == "sensevoice", "Whoever used it gets the headset's version back")
	# The PC player has no such functions.
	video.platform = Platform.new()
	check(card(item).is_empty() and not item.opens_computer("remote"), "Where the player cannot ask a computer there is no card")
	for failure in failures: print("FAILED: ", failure)
	print("Listening computer: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)

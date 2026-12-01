extends SceneTree
const Chinese := preload("res://scripts/chinese_input.gd")
const I18n := preload("res://scripts/i18n.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
var checks := 0
var failures: Array[String] = []
func _initialize() -> void: call_deferred("run")
## Other page commands (Beta visibility) can follow it, so find the latest keyboard mode.
func keyboard_mode(platform: Object) -> Dictionary:
	var modes: Array = platform.browser_commands.filter(func(command): return command.get("action", "") == "keyboard_mode")
	return modes.back() if not modes.is_empty() else {}

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
func run() -> void:
	# Export features are injected here; no device or Android IME is required.
	for profile in [[true, true, false, "quest"], [true, false, true, "pico"], [true, false, false, "openxr"], [false, false, false, "desktop"]]:
		Chinese.android = profile[0]; Chinese.quest = profile[1]; Chinese.pico = profile[2]
		var settings_menu := Menu.new(); root.add_child(settings_menu); settings_menu.set_process(false)
		settings_menu.section = Menu.Section.SETTINGS; settings_menu.tab = Menu.GENERAL_TAB
		var openxr: bool = profile[3] == "openxr"
		var input_keys := ["web_keyboard", "quest_chinese_keyboard", "openxr_chinese_keyboard"]
		for language in ["zh", "zh_Hant", "en", "ja", "auto"]:
			for selected in [false, true]:
				I18n.use(language); Chinese.configure(selected)
				var quest_input: bool = profile[1] and selected and I18n.language == "zh"
				check(Chinese.enabled() == (quest_input or (openxr and selected)), "App input policy: %s/%s/%s" % [profile[3], language, selected])
				check(Chinese.browser_enabled() == (quest_input or openxr), "Browser input policy: %s/%s/%s" % [profile[3], language, selected])
				Chinese.configure_browser("system")
				check(Chinese.browser_enabled() == quest_input, "System web choice is independent of the OpenXR app preference")
				Chinese.configure_browser("invalid")
				check(Chinese.browser_keyboard == "builtin", "Unknown setting safely defaults to built-in")
			settings_menu.refresh()
			var label := "%s/%s" % [profile[3], language]
			var quest_supported: bool = profile[1] and I18n.language == "zh"
			var is_supported := quest_supported or openxr
			var input_group: Array = settings_menu.rows.filter(func(row): return row.get("general_settings_group") == "input")
			check(input_group.size() == int(is_supported), "Whole keyboard group follows the available options: " + label)
			check(not settings_menu.rows.any(func(row): return row.get("key") in input_keys)
				and not settings_menu._general_settings_expanded.has("input"), "Hidden or collapsed keyboard group leaves no controls or open state: " + label)
			if input_group.is_empty(): continue
			settings_menu._choose(input_group[0])
			var options := settings_menu.rows.filter(func(row): return row.get("key") in input_keys)
			var expected := ["web_keyboard", "openxr_chinese_keyboard"] if openxr else ["quest_chinese_keyboard"]
			check(options.map(func(row): return row.key) == expected, "Expanded group offers the supported keyboard options: " + label)
			# Keep a Quest group open across the first language switch to catch stale expansion when it disappears.
			if not (quest_supported and language == "zh"): settings_menu.navigate_back()
		settings_menu.queue_free()
		await process_frame
	await check_saved_choice()
	check_vr700_runtime()
	await exercise_browser(true, "zh", true)
	await exercise_browser(false, "zh", false)
	await exercise_browser(false, "en", false)
	await exercise_browser(false, "ja", true)
	if is_instance_valid(Chinese.popup): Chinese.popup.queue_free()
	await process_frame
	print("Chinese browser input checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func exercise_browser(quest: bool, language: String, selected: bool) -> void:
	Chinese.android = true; Chinese.quest = quest; Chinese.pico = false
	Chinese.configure_browser("builtin")
	I18n.use(language); Chinese.configure(selected)
	var latin := I18n.language != "zh"
	var platform := Fixture.Platform.new()
	platform.browser.merge({"tab_id": 10, "navigation": 3, "focused_window": 1, "editing": true, "custom_keyboard": true, "keyboard_epoch": 1}, true)
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.open("https://example.test/input"); browser.next_poll = 0; browser.tick()
	await process_frame
	check(platform.browser_commands.any(func(item): return item.action == "keyboard_mode" and item.enabled), "Enable mode reaches existing native command interface")
	check(Chinese.active() and Chinese.popup.owner_id == "browser", "Focused webpage opens one app keyboard")
	check(Chinese.popup.english == latin and browser.keyboard_visible(1), "Initial layout and visible control match the actual popup")
	Chinese.popup._activate(Chinese.Keyboard.KEY)
	check(JSON.parse_string(platform.inputs.back()[1]).text == "1", "Phone number digit reaches the native editor")
	var old_action: Callable = Chinese.popup.dispatch
	Chinese.popup._send("text", "中文🙂")
	var request: Dictionary = JSON.parse_string(platform.inputs.back()[1])
	check(platform.inputs.back()[0] == "custom" and request.text == "中文🙂" and request.tab == 10 and request.window == 1 and request.navigation == 3 and request.epoch == 1, "Commit carries text and original complete editor identity")
	check(not Chinese.popup.preview.is_valid(), "Web input values and passwords are never mirrored into popup")
	platform.browser.keyboard_epoch = 2; platform.browser.keyboard_latin = true
	browser.next_poll = 0; browser.tick()
	check(Chinese.popup.english and Chinese.popup.ime.composing.is_empty(), "New password/URL field resets preedit and starts Latin")
	var count: int = platform.inputs.size()
	check(not old_action.call("text", "过期") and platform.inputs.size() == count, "Old same-page callback cannot send into replacement field")
	Chinese.popup._activate(9)
	check(not Chinese.active() and JSON.parse_string(platform.inputs.back()[1]).command == "close", "Closing popup notifies native editor")
	browser.next_poll = 0; browser.tick()
	check(not Chinese.active(), "Stale polled snapshot cannot reopen a manually closed keyboard")
	platform.browser.keyboard_epoch = 3; platform.browser.keyboard_latin = false
	browser.next_poll = 0; browser.tick()
	check(Chinese.active() and Chinese.popup.english == latin, "A new focus lease reopens the appropriate layout")
	old_action = Chinese.popup.dispatch
	platform.browser.custom_keyboard = false; platform.browser.editing = false; platform.browser.keyboard_epoch = 0
	browser.next_poll = 0; browser.tick()
	check(not Chinese.active() and not old_action.call("text", "旧页"), "Blur/navigation invalidates popup and its callbacks")
	platform.browser.custom_keyboard = true; platform.browser.editing = true; platform.browser.keyboard_epoch = 4
	browser.next_poll = 0; browser.tick()
	old_action = Chinese.popup.dispatch
	browser.action(browser.BASE + 3); await process_frame
	check(menu.system_text_input.active("web_browser") and not menu.system_text_input.custom and menu.system_text_input.editor.virtual_keyboard_enabled and not Chinese.active(), "Browser address bar opens only the original system keyboard")
	count = platform.inputs.size()
	check(not old_action.call("text", "过期") and platform.inputs.size() == count, "Address editing immediately revokes webpage input callbacks")
	platform.browser.keyboard_epoch = 5; browser.next_poll = 0; browser.tick()
	check(not Chinese.active(), "Delayed webpage focus cannot cover the browser address editor")
	menu.system_text_input.cancel("web_browser"); browser.next_poll = 0; browser.tick()
	check(not Chinese.active(), "Ending address editing does not reopen stale webpage focus")
	platform.browser.keyboard_epoch = 6; browser.next_poll = 0; browser.tick()
	check(Chinese.active() and Chinese.popup.owner_id == "browser", "New webpage field still opens the Chinese keyboard")
	I18n.use("en"); Chinese.configure(Chinese.selected); browser.tick()
	if quest:
		check(not Chinese.active() and not keyboard_mode(platform).get("enabled", true), "Quest leaving Simplified Chinese restores native system mode")
	else:
		check(Chinese.active() and keyboard_mode(platform).get("enabled", false), "Generic OpenXR retains its visible fallback after language/configuration changes")
		Chinese.configure(false); browser.tick()
		check(Chinese.active(), "Turning Chinese preference off does not strand the browser focus lease")
		old_action = Chinese.popup.dispatch
		Chinese.configure_browser("system"); browser.tick()
		check(not Chinese.active() and not keyboard_mode(platform).get("enabled", true), "System choice closes the popup and disables native custom input")
		count = platform.inputs.size()
		check(not old_action.call("text", "stale") and platform.inputs.size() == count, "Switching backend rejects the old editing callback")
		platform.browser.custom_keyboard = false; platform.browser.keyboard_epoch = 0; platform.browser.keyboard_visible = true
		browser.next_poll = 0; browser.tick()
		check(browser.keyboard_visible(1) and not Chinese.active(), "System mode follows native visibility without opening an app popup")
		Chinese.configure_browser("builtin"); browser.tick()
		check(keyboard_mode(platform).get("enabled", false) and not Chinese.active(), "Returning to built-in requests native custom mode before opening a popup")
		platform.browser.custom_keyboard = true; platform.browser.keyboard_epoch = 7
		browser.next_poll = 0; browser.tick()
		check(Chinese.active(), "Fresh native focus after returning to built-in opens the keyboard")
		browser.toggle_keyboard(1)
		check(not Chinese.active() and not browser.keyboard_visible(1) and platform.inputs.back()[0] == "close", "Generic OpenXR keyboard toggle closes the real popup")
	Chinese.configure(false); browser.close(); menu.queue_free()
	await process_frame
	platform.free()

func check_saved_choice() -> void:
	Chinese.android = true; Chinese.quest = false; Chinese.pico = false
	var main := preload("res://scripts/main.gd").new()
	var directory := ProjectSettings.globalize_path("res://../../build/output/qiyu-keyboard-choice-20261108")
	DirAccess.make_dir_recursive_absolute(directory)
	main.settings_path = directory.path_join("settings-%s.cfg" % Time.get_ticks_usec())
	var menu := Menu.new(); root.add_child(menu)
	menu.setting_changed.connect(main._on_setting_changed)
	for value in ["system", "builtin"]:
		menu._on_choice_changed("web_keyboard", value)
		var saved := ConfigFile.new()
		check(saved.load(main.settings_path) == OK and saved.get_value("ui", "web_keyboard", "missing") == value, "UI choice persists: " + value)
		Chinese.configure_browser("builtin" if value == "system" else "system")
		Chinese.configure_browser(str(saved.get_value("ui", "web_keyboard", "builtin")))
		check(Chinese.browser_enabled() == (value == "builtin"), "Saved selection restores the browser backend: " + value)
	menu._on_choice_changed("web_keyboard", "system")
	for enabled in [true, false]:
		menu._on_choice_changed("openxr_chinese_keyboard", enabled)
		var saved := ConfigFile.new()
		check(saved.load(main.settings_path) == OK and saved.get_value("ui", "openxr_chinese_keyboard") == enabled, "OpenXR app setting persists independently")
		check(Chinese.enabled() == enabled and not Chinese.browser_enabled() and saved.get_value("ui", "web_keyboard") == "system", "App toggle preserves the chosen system web keyboard")
		check(not saved.has_section_key("ui", "quest_chinese_keyboard"), "OpenXR does not write the Quest app preference")
	menu.queue_free(); main.free()
	await process_frame

## The QIYU Dream Pro (iQIYI-A7-P) and the iQIYI-A7-B run Monado "Lenovo VR700", not QIYIVR, and show no system IME in VR.
func check_vr700_runtime() -> void:
	const SystemTextInput := preload("res://scripts/system_text_input.gd")
	const Qiyu := preload("res://scripts/qiyu_controller.gd")
	check(Qiyu.vr700_runtime("Monado: Lenovo VR700"), "The VR700 runtime hides the system IME")
	for name in ["Monado: QIYIVR", "Oculus Quest3", "PICO 4 Ultra", ""]:
		check(not Qiyu.vr700_runtime(name), "Other runtimes keep the system IME: " + name)
	Chinese.android = true; Chinese.quest = false; Chinese.pico = false
	Chinese.configure(false); Chinese.configure_browser("system")
	check(not SystemTextInput.uses_custom("web_browser") and Chinese.browser_choice_available(), "Generic OpenXR keeps the system address keyboard and the web choice")
	Qiyu.vr700 = true
	check(SystemTextInput.system_keyboard_hidden() and SystemTextInput.uses_custom("web_browser") and SystemTextInput.uses_custom("smb_host"), "VR700 edits the address and other fields with the in-app keyboard")
	check(not Chinese.browser_choice_available() and Chinese.browser_enabled(), "VR700 web pages use the in-app keyboard even after a saved system choice")
	Qiyu.vr700 = false; Chinese.configure_browser("builtin")

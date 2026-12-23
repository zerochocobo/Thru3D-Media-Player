extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Network := preload("res://scripts/network_settings.gd")

class Host extends RefCounted:
	var network := {"transport": "wifi", "rx_mbps": 1200, "band": "5", "rssi_dbm": -47}
	var config := {"browser_mode": "default", "browser_host": "", "browser_port": 7890,
		"playback_mode": "default", "playback_host": "", "playback_port": 7890,
		"bypass_lan": true, "bypass_hosts": "", "restart_required": false, "error": ""}
	var requests: Array = []
	var replies := {}
	var writes := 0
	var save_error := ""
	var opened := ""
	func has_java_method(method: String) -> bool: return has_method(method)
	func network_link() -> String: return JSON.stringify(network)
	func web_browser_navigate(url: String) -> void: opened = url
	func web_browser_action(_action: String) -> void: pass
	func network_proxy_settings() -> String: return JSON.stringify(config)
	func network_proxy_save(payload: String) -> String:
		var data: Dictionary = JSON.parse_string(payload)
		if not save_error.is_empty(): return JSON.stringify({"error": save_error})
		for key in ["browser_port", "playback_port"]:
			if int(data[key]) < 1 or int(data[key]) > 65535: return JSON.stringify({"error": "port"})
			data[key] = int(data[key])
		writes += 1
		config.merge(data, true)
		config.restart_required = true
		return network_proxy_settings()
	func network_proxy_test(payload: String) -> int:
		requests.append(JSON.parse_string(payload))
		return requests.size()
	func network_proxy_test_result(id: int) -> String:
		return JSON.stringify(replies.get(id, {"state": "pending"}))

var checks := 0
var failures: Array[String] = []
var menu: Node3D
var host := Host.new()

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text)

func row(key: String, value: Variant = true) -> Dictionary:
	for item in menu.rows:
		if item.get(key) == value: return item
	return {}

func visible_row(item: Dictionary) -> bool:
	var index: int = menu.rows.find(item)
	return index >= menu._visible_line() and index < menu._visible_line() + menu._lines()

func restart_title() -> String:
	for button in menu._buttons:
		if button.target != Menu.RESTART_APP: continue
		for child in button.node.get_children():
			if child is Label3D: return child.text
	return ""

func pick(name: String, value: Variant) -> void:
	for target in menu.choices.targets:
		var field: Dictionary = menu.choices.targets[target]
		if field.get("key") == "proxy_" + name and field.get("value") == value:
			menu._activate(target)
			return
	check(false, "Missing choice " + name)

func edit(field: String, value: String) -> void:
	menu._choose(row("proxy_field", field))
	check(menu.system_text_input.active("proxy_" + field), "Text editor opened for " + field)
	menu.system_text_input.set_text("proxy_" + field, value)
	menu.system_text_input._submitted(value)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	I18n.use("en")
	menu = Menu.new()
	menu.platform = host
	root.add_child(menu)
	menu.visible = true; menu.set_process(false)
	menu._activate(Menu.NAV_BASE + Menu.Section.SETTINGS)
	check(Menu.SETTING_ORDER.map(func(tab): return Menu.SETTING_TABS[tab]) == ["General", "Display", "Video", "Controls", "Network", "About"], "Network before About")
	check(menu.rows.back().get("settings_page") == "report" and row("speed_test").is_empty(), "General still ends with Report a problem")
	var network_tab: Dictionary = menu._buttons.filter(func(button): return button.target == Menu.TAB_BASE + Menu.NETWORK_TAB)[0]
	var point: Vector3 = network_tab.node.to_global(Vector3(0, 0, 1))
	menu.press_pointer("right_hand", point, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", point, -menu.global_basis.z, true)
	check(menu.tab == Menu.NETWORK_TAB and not row("speed_test").is_empty(), "A ray opens Network with the speed test")
	check(row("network_link").title == "Wi-Fi" and row("network_link").detail == "5 GHz · receive 1200 Mbps · -47 dBm", "Live Wi-Fi information")
	host.network = {"transport": "ethernet"}
	menu.network_settings._next_link = 0
	menu.network_settings.tick()
	check(row("network_link").detail == "Wired", "Network changes refresh the page")
	check(menu.rows.all(func(item): return not str(item.get("proxy_field", "")).ends_with("_host") and not str(item.get("proxy_field", "")).ends_with("_port")) and row("key", "proxy_browser_mode").value == "default" and row("key", "proxy_playback_mode").value == "default", "Defaults hide both manual editors")
	check(restart_title() == "Restart", "No restart notice until settings change")
	pick("browser_mode", "manual")
	check(row("proxy_field", "browser_port").detail == "7890" and not row("proxy_test", "browser").enabled and host.writes == 0, "Manual selection waits for an address")
	pick("playback_mode", "browser")
	check(host.config.playback_mode == "browser" and host.config.browser_mode == "default", "Incomplete drafts cannot enter the saved preferences")
	edit("browser_host", "１９２。１６８．１．２０")
	check(host.config.browser_host == "192.168.1.20" and host.config.browser_mode == "manual" and restart_title() == "Restart to apply", "Address normalized and saved with restart hint")
	check(menu.rows.find(row("restart_notice")) == menu.rows.find(row("key", "proxy_browser_mode")) - 1 and row("restart_notice").title == Network.RESTART_NOTICE, "A notice sits above the changed proxy")
	menu._activate(Menu.TAB_BASE + Menu.DISPLAY_TAB)
	check(restart_title() == "Restart to apply", "Other settings tabs keep the restart button lit")
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	menu._activate(Menu.NAV_BASE + Menu.Section.SETTINGS)
	menu._activate(Menu.TAB_BASE + Menu.NETWORK_TAB)
	check(not row("restart_notice").is_empty() and restart_title() == "Restart to apply", "Leaving Settings and returning keeps the notice")
	menu._choose(row("proxy_field", "browser_port"))
	menu.system_text_input.set_text("proxy_browser_port", "7891")
	menu._activate_hit({"target": Menu.RESTART_APP, "hand": "right_hand"})
	check(host.config.browser_port == 7891 and not menu.system_text_input.active(), "Tapping restart saves a pending keyboard edit first")
	check(restart_title() == "Restart?", "Pending changes preserve restart confirmation")
	menu.app_actions.release("right_hand")
	menu.app_actions.activate(menu.app_actions.LEGACY_CANCEL, "right_hand")
	check(restart_title() == "Restart to apply", "Canceling restart restores the notice")
	edit("browser_port", "123456")
	check(host.config.browser_port == 7891 and row("key", "proxy_browser_mode").hint == "Invalid port" and row("proxy_field", "browser_port").detail == "123456", "An invalid port stays editable without changing the saved port")
	edit("browser_port", "8080")
	menu._choose(row("proxy_test", "browser"))
	check(host.requests == [{"host": "192.168.1.20", "port": "8080"}] and not row("proxy_test", "browser").enabled, "Test uses the edited endpoint without duplicated requests")
	menu.network_settings.tick()
	check(row("proxy_test", "browser").detail == "Testing…", "Pending test")
	host.replies[1] = {"state": "ok"}
	menu.network_settings._next_poll = 0; menu.network_settings.tick()
	check(row("proxy_test", "browser").detail == "Connected", "Success delivered to the right route")
	pick("playback_mode", "manual")
	check(visible_row(row("key", "proxy_playback_mode")) and visible_row(row("proxy_test", "playback")), "Second manual route scrolls into view")
	edit("playback_host", "[::1]")
	menu._choose(row("proxy_test", "playback"))
	check(not row("proxy_test", "browser").enabled and not row("proxy_test", "playback").enabled, "Both test buttons are unavailable during a request")
	host.replies[2] = {"state": "error", "error": "auth"}
	menu.network_settings._next_poll = 0; menu.network_settings.tick()
	check(row("proxy_test", "playback").detail == "Proxy requires a login" and row("proxy_test", "browser").detail == "Connected", "Independent playback test and browser state")
	menu._choose(row("proxy_test", "playback"))
	edit("playback_port", "3128")
	host.replies[3] = {"state": "ok"}
	menu.network_settings._next_poll = 0; menu.network_settings.tick()
	check(row("proxy_test", "playback").detail.is_empty() and host.config.playback_port == 3128, "Late test result discarded after an edit")
	menu._set_scroll(menu._max_scroll())
	check(row("key", "proxy_bypass_lan").value and row("proxy_field", "bypass_hosts").has("tip"), "Advanced direct addresses and local bypass")
	check(visible_row(row("proxy_field", "bypass_hosts")) and row("proxy_field", "bypass_hosts").detail == "—", "Empty bypass list visibly has no rules")
	host.save_error = "save"
	pick("bypass_lan", false)
	check(row("key", "proxy_bypass_lan").value and row("key", "proxy_bypass_lan").hint == Network.ERRORS.save, "Failed LAN switch shows the saved choice")
	host.save_error = ""
	pick("bypass_lan", false)
	host.save_error = "bypass"
	edit("bypass_hosts", "bad/url")
	check(row("proxy_field", "bypass_hosts").title.contains("Invalid bypass list") and host.config.bypass_hosts.is_empty(), "Invalid rule shown without saving")
	host.save_error = ""
	edit("bypass_hosts", "example.org， 192.168.1.11")
	check(not host.config.bypass_lan and host.config.bypass_hosts == "example.org, 192.168.1.11", "Direct domain and address list")
	menu._choose(row("proxy_field", "browser_host"))
	menu.system_text_input.set_text("proxy_browser_host", "localhost")
	menu._activate(Menu.TAB_BASE + Menu.GENERAL_TAB)
	check(not menu.system_text_input.active() and host.config.browser_host == "localhost", "Switching tabs commits the input and closes the keyboard")
	menu._activate(Menu.TAB_BASE + Menu.NETWORK_TAB)
	check(row("proxy_field", "browser_host").detail == "localhost" and row("proxy_field", "playback_host").detail == "[::1]", "Reopen shows both saved routes")
	host.save_error = "save"
	pick("browser_mode", "default")
	check(row("key", "proxy_browser_mode").value == "manual" and row("key", "proxy_browser_mode").hint == Network.ERRORS.save, "A failed switch to default keeps the saved manual choice visible")
	host.save_error = ""
	pick("browser_mode", "default"); pick("playback_mode", "default")
	check(menu.rows.all(func(item): return not str(item.get("proxy_field", "")).ends_with("_host") and not str(item.get("proxy_field", "")).ends_with("_port")) and host.config.playback_mode == "default" and host.config.browser_mode == "default", "Both proxies can be disabled")
	for lang in ["zh", "zh_Hant", "ja"]:
		I18n.use(lang)
		menu.refresh()
		check(restart_title() == I18n.t("Restart to apply") and restart_title() != "Restart to apply", lang + " localized restart notice")
		for key in [Network.BROWSER_INFO, Network.PLAYBACK_INFO, Network.TEST_INFO, Network.BYPASS_INFO, Network.LAN_INFO, Network.HOST_INFO,
			"Network status", "Browser proxy", "Playback proxy", "Advanced settings", "Same as browser", "HTTP proxy address", "Test connection", "Bypass LAN", "Bypass list", Network.RESTART_NOTICE] + Network.ERRORS.values():
			check(I18n.t(key) != key, lang + " " + key)
	I18n.use("zh")
	menu._choose(row("speed_test"))
	check(menu.section == Menu.Section.WEB and host.opened == "https://www.speedtest.cn/", "Speed test opens the existing browser route")
	menu.dismiss()
	menu.queue_free()
	await process_frame
	print("Network settings: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if not failures.is_empty() else 0)

extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Accounts := preload("res://scripts/account_panel.gd")
const Platform := preload("res://tests/test_cloud_accounts.gd").Platform
var checks := 0
var failures: Array[String] = []
class JavaMethods extends Object:
	func has_java_method(method: String) -> bool:
		return method in ["account_open", "license_text"]
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func button(menu: Node, target: int) -> Dictionary:
	return menu._buttons.filter(func(b): return b.target == target)[0]
func check_case(menu: Node, upper: bool, context: String) -> void:
	check(button(menu, Accounts.KEY + 10).node.get_child(0).text == ("Q" if upper else "q"), context + ": keycap matches the next character")
	check((button(menu, Accounts.BASE + 1).base_color == menu.ACCENT) == upper, context + ": Shift visibly reflects its state")
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.visible = true
	menu.section = Menu.Section.CLOUD
	var panel: RefCounted = menu.account_panel
	var java := JavaMethods.new()
	menu.platform = java
	check(not java.has_method("account_open") and panel.supported(), "JNI account methods are supported through the Java method registry")
	check(Menu.PlatformMethods.supports(java, "license_text"), "JNI license method is detected through the Java method registry")
	menu.platform = null
	check(not panel.supported(), "missing account plugin remains unavailable")
	menu.platform = platform
	java.free()
	menu._activate(Menu.CLOUD_ACCOUNTS)
	check(panel.view == "choose" and not menu._grid(), "cloud plus opens provider list in the VR menu")
	check(menu.rows.map(func(row): return row.get("account_provider", "")) == [
		"115_open", "baidu", "aliyun_open", "quark_open", "123_open", "onedrive",
		"thunder", "guangya", "pikpak", "webdav",
	], "Only available providers appear in Add cloud, with WebDAV last")
	check(menu.rows[0].title == "115" and is_zero_approx(menu.scroll) and not menu.rows.any(func(row): return row.has("account_dav")), "Cloud grid starts with 115 and contains no server setup action")
	check(range(menu.rows.size()).all(func(i): return menu._buttons.any(func(b): return b.target == Menu.ROW_BASE + i and b.node.is_visible_in_tree())), "Every cloud provider is visible on one page as an icon card")
	check(menu._tips.get(Menu.ROW_BASE + 6, "") == menu.I18n.t("Beta. Unofficial integration; may be unstable."), "Visible Thunder entry retains its beta tooltip")
	check(menu._tips.get(Menu.ROW_BASE + 8, "") == menu.I18n.t("Beta. Free accounts can play about 5 GB per day in other apps."), "PikPak entry explains its beta daily quota")
	var original_locale: String = menu.I18n.choice
	for locale in ["zh", "zh_Hant", "en", "ja"]:
		menu.I18n.use(locale); menu.refresh()
		for provider in ["bitqiu", "mobile139"]:
			check(not menu.rows.any(func(row): return row.get("account_provider") == provider) and not menu.text_snapshot().contains(panel.provider_name(provider)), provider + " is hidden in " + locale)
		var quark := Menu.ROW_BASE + Accounts.CLOUD_PROVIDERS.find("quark_open")
		var notice: String = menu.I18n.t(Accounts.QUARK_SPEED_NOTICE)
		check(notice.contains("SVIP") and (locale == "en" or notice != Accounts.QUARK_SPEED_NOTICE), "Quark speed notice is localized in " + locale)
		check(menu._tips.get(quark, "") == notice, "Quark explains its download speed policy before selection in " + locale)
		menu._activate(quark)
		for editing in [false, true]:
			if editing: panel.start("cloud", "quark_open", "existing-quark")
			panel.system_keyboard = editing; menu.refresh()
			var notes := menu._labels.filter(func(label): return label.text == notice)
			check(notes.size() == 1, "Quark shows its notice while adding or reconnecting in " + locale)
			if not notes.is_empty():
				var note: Label3D = notes.front()
				var size := note.font.get_multiline_string_size(notice, HORIZONTAL_ALIGNMENT_CENTER,
					note.width, note.font_size, -1, TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE) * note.pixel_size
				check(size.x < 1.20 and note.position.y + size.y * 0.5 < button(menu, Accounts.FIELD).rect.position.y
					and note.position.y - size.y * 0.5 > button(menu, Accounts.BASE + 7).rect.end.y,
					"Quark notice fits between name and authorization in " + locale)
		panel.open("cloud")
	menu.I18n.use(original_locale); menu.refresh()
	for provider in ["bitqiu", "mobile139"]:
		panel.open("cloud", true)
		panel.items = [{"id": "saved", "name": "Movies", "provider": provider}]
		menu.refresh()
		check(menu.rows[0].icon == "provider_" + provider, provider + " keeps its saved account icon")
		menu._activate(Menu.ROW_BASE)
		check(platform.account_calls.back() == ["open", "cloud", provider, "saved", {}], provider + " can still manage a saved account")
		check(panel.view == "form" and panel.fields == ["name"] and not menu._buttons.any(func(b): return b.target == Accounts.BASE + 6), provider + " asks only for a display name")
		check(menu.text_snapshot().contains(menu.I18n.t("Sign in on website")), provider + " shows the website sign-in button")
		menu._activate(Accounts.BASE + 7)
		check(platform.account_calls.back() == [panel.session, "web", {}], provider + " opens the in-app website")
		var snapshot: Dictionary = platform.account_sessions[panel.session]
		snapshot.state = "web"; snapshot.web = {"width": 1200, "height": 720}; snapshot.revision += 1; panel.poll()
		check(panel.view == "web" and menu.text_snapshot().contains(menu.I18n.t("Finish sign-in")), provider + " has a finish button in the web panel")
		menu._activate(Accounts.BASE + 21)
		check(platform.web_calls.back().slice(0, 2) == [panel.session, "finish"], provider + " submits the website session to Android")
		var before: int = platform.requests.size()
		snapshot.state = "done"; snapshot.revision += 1; panel.poll()
		check(not panel.active() and platform.requests.size() == before + 1 and platform.requests.back().path == "", provider + " returns to the refreshed drive list")
		platform.answer([])
		menu._activate(Menu.CLOUD_ACCOUNTS)
	menu._activate(Menu.ROW_BASE + menu.rows.size() - 1)
	check(panel.view == "form" and panel.provider == "webdav", "Pressing the last provider card (WebDAV) opens its form")
	panel.close(); menu._activate(Menu.CLOUD_ACCOUNTS)
	panel.choose(menu.rows.filter(func(row): return row.get("account_provider", "") == "webdav")[0])
	check(panel.view == "form" and panel.provider == "webdav" and panel.fields == ["name", "base", "username", "password"] and panel.field == "base", "WebDAV is a remote connection form inside the cloud library")
	check(menu._buttons.any(func(b): return b.target == Accounts.BASE + 6) and not menu._buttons.any(func(b): return b.target in [Accounts.BASE + 7, Accounts.BASE + 14]), "WebDAV uses test/save without web login or a local service toggle")
	panel.field = "username"
	panel.action(Accounts.BASE + 1); check_case(menu, true, "Form Shift")
	panel.action(Accounts.KEY + 10)
	check(panel.data.fields.username == "Q" and not panel.shift, "Form Shift produces one uppercase character")
	check_case(menu, false, "Form after uppercase")
	panel.action(Accounts.KEY + 10)
	check(panel.data.fields.username == "Qq", "Next form character agrees with the lowercase keycap")
	panel.action(Accounts.BASE + 1)
	panel.data.busy = true; panel.action(Accounts.KEY + 10)
	check(panel.shift and panel.data.fields.username == "Qq", "Ignored busy input does not consume Shift")
	panel.data.busy = false; panel.action(Accounts.BASE + 1)
	panel.action(Accounts.BASE + 2)
	check(button(menu, Accounts.BASE + 2).base_color == menu.ACCENT, "Symbols mode is visibly selected")
	panel.action(Accounts.BASE + 2)
	panel.field = "password"; panel.input("append", "private-dav-secret")
	check(not JSON.stringify(panel.data).contains("private-dav-secret"), "WebDAV password remains masked in the snapshot")
	panel.action(Accounts.BASE + 6)
	check(platform.account_calls.back()[1] == "save_webdav", "WebDAV submits remote connection settings")
	var remote_button: Dictionary = menu._buttons.filter(func(b): return b.target == Accounts.BASE + 6)[0]
	var remote_key: Dictionary = menu._buttons.filter(func(b): return b.target == Accounts.KEY)[0]
	check(remote_button.rect.end.y < menu._buttons.filter(func(b): return b.target == Accounts.BASE + 1)[0].rect.position.y, "WebDAV save button does not overlap the keyboard modifiers")
	check(menu._buttons.filter(func(b): return b.target >= Accounts.FIELD and b.target < Accounts.FIELD + 4).all(func(b): return b.rect.position.y > remote_key.rect.end.y), "four WebDAV fields stay above the keyboard")
	panel.open("cloud")
	panel.start("cloud", "115", "first") # Existing legacy accounts retain their management form.
	panel.action(Accounts.BASE + 1); panel.action(Accounts.BASE + 2)
	menu.system_text_input.begin("previous_search", "draft", 128, Callable(), Callable())
	panel.start("cloud", "115", "first")
	await process_frame
	check(not menu.system_text_input.active() and not menu.system_text_input.editor.has_focus(), "Opening a ray form cancels pending system keyboard focus")
	check(not panel.shift and not panel.symbols, "New account session starts in lowercase letters")
	check(panel.view == "form" and panel.provider == "115" and panel.session > 0, "115 uses backend authentication session")
	var web_login: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.BASE + 7)[0]
	var first_key: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.KEY)[0]
	check(web_login.rect.position.y > first_key.rect.end.y, "website login is above the input keyboard")
	var password_login: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.BASE + 6)[0]
	check(password_login.rect.position.y > first_key.rect.end.y and password_login.rect.position.y == web_login.rect.position.y, "115 primary login and secondary website option share the row above the keyboard")
	var id: int = panel.session
	platform.android_lifecycle.emit("pause"); platform.android_lifecycle.emit("resume")
	check(panel.session == id and panel.view == "form" and not id in platform.account_cancels, "headset pause retains login session")
	panel.field = "password"; panel.input("append", "private-secret")
	check(not JSON.stringify(panel.data).contains("private-secret") and panel.data.password_length == 14, "secret input only returns mask length")
	var text := "\n".join(menu.find_children("*", "Label3D", true, false).map(func(label): return label.text))
	check(not text.contains("private-secret") and text.contains("••••"), "secret does not appear in VR labels")
	panel.action(Accounts.BASE + 6)
	check(platform.account_calls.back()[1] == "password", "password login is explicit")
	var image := Image.create(100, 40, false, Image.FORMAT_RGB8); image.fill(Color.WHITE)
	var state: Dictionary = platform.account_sessions[id]
	state.state = "captcha"; state.revision += 1; state.challenge_revision = 1
	state.prompt = Marshalls.raw_to_base64(image.save_png_to_buffer()); state.choices = state.prompt
	panel.poll()
	check(panel.view == "captcha" and panel.choices != null, "captcha images become in-app textures")
	check(menu._buttons.filter(func(b): return b.target >= Accounts.CAPTCHA and b.target < Accounts.CAPTCHA + 10).size() == 10, "ten captcha ray targets")
	for i in [4, 1, 9, 0]: panel.action(Accounts.CAPTCHA + i)
	panel.action(Accounts.BASE + 12)
	check(platform.account_calls.back()[2].code == "4190", "captcha sends user-selected order")
	panel.action(Accounts.BASE + 11); check(panel.selected.is_empty(), "captcha reselect clears order")
	state.challenge_revision = 2; state.revision += 1; panel.poll()
	check(panel.challenge_revision == 2 and panel.selected.is_empty(), "new challenge replaces old captcha selection")
	state.state = "sms"; state.sms_wait = 60; state.sms_sent = false; state.revision += 1; panel.poll()
	check(panel.view == "sms" and panel.field == "sms", "SMS stays inside app")
	first_key = menu._buttons.filter(func(button): return button.target == Accounts.KEY)[0]
	var sms_field: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.FIELD)[0]
	var sms_send: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.BASE + 9)[0]
	var sms_verify: Dictionary = menu._buttons.filter(func(button): return button.target == Accounts.BASE + 10)[0]
	check(sms_send.rect.position.y > first_key.rect.end.y and sms_verify.rect.position.y > first_key.rect.end.y,
		"SMS send and verify buttons are above the keyboard")
	check(sms_send.rect.end.y < sms_field.rect.position.y and sms_verify.rect.end.y < sms_field.rect.position.y,
		"SMS action row stays below the code field without overlapping it")
	check(not menu._buttons.filter(func(b): return b.target == Accounts.BASE + 9)[0].enabled, "SMS cooldown disables resend")
	state.sms_wait = 59; panel.poll(); check(menu.text_snapshot().contains("59s"), "cooldown updates without a network result")
	state.state = "web"; state.web = {"editing": false, "status": "", "width": 1200, "height": 720, "scroll_range": 2160, "scroll_y": 0}; state.revision += 1; panel.poll()
	check(panel.view == "web" and menu._buttons.any(func(b): return b.target == Accounts.WEB), "website is a VR panel")
	var page_rect: Rect2 = panel.web_rect()
	check(page_rect.size.x > 1.7 and is_equal_approx(page_rect.size.x / page_rect.size.y, 1200.0 / 720.0), "webpage is enlarged without stretching")
	check(not menu._buttons.any(func(b): return b.target >= Menu.NAV_BASE and b.target < Menu.NAV_BASE + 10), "webpage has a dedicated full-width panel")
	var point := menu.to_global(Vector3(0.1, 0.1, 1))
	menu.press_pointer("right_hand", point, -menu.global_basis.z, true)
	check(panel.web_hand == "right_hand" and platform.web_calls.back()[1] == "down", "ray trigger starts webpage touch")
	menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	check(panel.web_hand == "right_hand", "other hand cannot steal webpage drag")
	menu.cancel_pointer("right_hand")
	check(panel.web_hand.is_empty() and platform.web_calls.back()[1] == "cancel", "lost pointer cancels webpage touch")
	var calls: int = platform.web_calls.size()
	menu.stick_scroll(1, 0.016)
	check(platform.web_calls.size() == calls + 1 and platform.web_calls.back()[1] == "scroll", "stick only scrolls website")
	var bar_point := menu.to_global(Vector3(0.91, 0.13, 1))
	menu.press_pointer("right_hand", bar_point, -menu.global_basis.z, true)
	check(panel.web_drag_scroll and platform.web_calls.back()[1] == "scroll_to", "ray press captures the webpage scrollbar")
	menu.update_pointer("right_hand", menu.to_global(Vector3(0.91, -0.1, 1)), -menu.global_basis.z, true)
	check(platform.web_calls.back()[3] > 0.7, "scrollbar ray drag moves towards later webpage content")
	calls = platform.web_calls.size(); menu.cancel_pointer("right_hand")
	check(panel.web_hand.is_empty() and platform.web_calls.size() == calls, "scrollbar cancellation does not send a stray website touch")
	panel.action(Accounts.BASE + 23); check(platform.web_calls.back()[1] == "zoom_in", "webpage zoom has a visible ray control")
	state.web.editing = true; panel.poll()
	check(panel.web_rect() == page_rect, "input focus never shrinks or moves the webpage")
	first_key = menu._buttons.filter(func(button): return button.target == Accounts.KEY)[0]
	check(first_key.rect.end.y < page_rect.position.y, "website keyboard sits below the full webpage")
	panel.input("append", "x")
	check(platform.web_calls.back()[1] == "text" and platform.web_calls.back()[4] == "x", "ray keyboard commits into webpage")
	panel.action(Accounts.BASE + 1); check_case(menu, true, "Web Shift")
	panel.action(Accounts.KEY + 10)
	check(platform.web_calls.back()[4] == "Q" and not panel.shift, "Web Shift produces one uppercase character")
	# The web snapshot is deliberately unchanged: typing must redraw the keyboard itself.
	check_case(menu, false, "Web after uppercase without a snapshot change")
	panel.action(Accounts.KEY + 10)
	check(platform.web_calls.back()[4] == "q", "Next web character agrees with the lowercase keycap")
	menu._activate(Menu.NAV_BASE + Menu.Section.SETTINGS)
	check(not panel.active() and id in platform.account_cancels, "leaving section cancels login and clears textures")
	menu.tab = Menu.ABOUT_TAB; menu.refresh(); menu._open_licenses()
	check(menu.rows.any(func(row): return row.license_id == "115"), "115 notice lives in global About")
	var catalog: Array = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/licenses.json"))
	check(menu.rows.size() == catalog.size(), "Every catalog entry is reachable in About")
	for entry in catalog:
		if entry.id in ["godot", "godot-third-party"]: continue
		check(not menu._desktop_license_text(entry.id).is_empty(), "Bundled license text is readable: " + str(entry.id))
	check(menu._desktop_license_text("yt-dlp").contains("Meriyah") or menu._desktop_license_text("yt-dlp").contains("meriyah"), "yt-dlp includes its EJS dependency notices")
	check(menu._desktop_license_text("moonshine").contains("kaldi-native-fbank"), "Moonshine runtime keeps its dependency notices")
	var asr := menu.rows.filter(func(row): return row.license_id == "moonshine-asr")
	check(asr.size() == 1 and asr[0].detail == "MIT", "Moonshine ASR models have their own MIT row")
	if not asr.is_empty():
		menu._choose(asr[0])
		var asr_text := "".join(panel.license_lines)
		check(panel.view == "license" and asr_text.contains("tiny-streaming-ja") and asr_text.contains("tiny-streaming-ar"), "Reader names bundled and downloadable models")
		check(asr_text.contains("Copyright (c) 2025 Useful Sensors, Inc.") and asr_text.contains("Permission is hereby granted"), "Reader shows the Moonshine model copyright and MIT grant")
		panel.action(Accounts.BASE)
	check(menu._desktop_license_text("moss-tts").contains("INT8"), "Narration identifies the adapted bundled model")
	menu._about_page = 2; menu.refresh()
	check(menu.rows.size() == catalog.size() and menu.rows.any(func(row): return row.title.contains("yt-dlp")), "Credits uses the same complete catalog")
	menu._open_licenses()
	check(menu._engine_notices().contains("Permission is hereby granted"), "engine third-party notices include full license texts")
	menu._choose(menu.rows.filter(func(row): return row.license_id == "godot")[0])
	check(panel.view == "license" and panel.license_lines.size() > 10, "full engine license has scrollable text")
	check(not menu._grid() and menu._max_scroll() > 0, "license is a scrolling reader")
	for button in menu._buttons:
		if button.target >= Menu.ROW_BASE and button.target < Menu.ROW_BASE + menu._drawn_slots():
			var row: Dictionary = menu.rows[button.target - Menu.ROW_BASE]
			check(button.node.get_child(0).text == row.title, "license lines retain full text without ellipsis")
	panel.action(Accounts.BASE)
	check(menu._about_page == 3 and menu.rows.size() >= 10, "reader back returns to global license list")
	panel.open("server")
	check(menu.rows[0].get("account_discover", false) and menu.rows.slice(1).map(func(row): return row.get("account_provider", "")) == ["emby", "jellyfin", "plex", "stash", "xbvr", "fnos", "komga"], "Server chooser includes discovery and all seven types")
	panel.choose(menu.rows[1]); check(panel.fields.has("host") and panel.fields.has("port") and panel.fields.has("password"), "server editor includes address and transient secret")
	# 2026-12-17: http | https, domain or IP and port share one row; the switch is a session action.
	var http_button := button(menu, Accounts.SCHEME_HTTP)
	var https_button := button(menu, Accounts.SCHEME_HTTPS)
	var host_button := button(menu, Accounts.FIELD + panel.fields.find("host"))
	var port_button := button(menu, Accounts.FIELD + panel.fields.find("port"))
	var row_parts := [http_button, https_button, host_button, port_button]
	check(row_parts.all(func(part): return not part.is_empty()), "the address row has its switch, host and port")
	if row_parts.all(func(part): return not part.is_empty()):
		check(row_parts.all(func(part): return absf(part.rect.get_center().y - host_button.rect.get_center().y) < 0.001), "switch, host and port sit on one row")
		var overlaps := false
		for i in row_parts.size():
			for j in range(i + 1, row_parts.size()): overlaps = overlaps or row_parts[i].rect.intersects(row_parts[j].rect)
		check(not overlaps and http_button.rect.end.x <= host_button.rect.position.x and host_button.rect.end.x <= port_button.rect.position.x, "the row's parts do not overlap")
		check(http_button.base_color == menu.ACCENT and https_button.base_color != menu.ACCENT, "a new address starts on http")
		var name_button := button(menu, Accounts.FIELD)
		var client_button := button(menu, Accounts.FIELD + panel.fields.find("client"))
		check(not client_button.is_empty() and client_button.rect.end.x >= port_button.rect.end.x - 0.001 and name_button.rect.position.x <= http_button.rect.position.x + 0.001, "the name row spans the address row's width")
		if not client_button.is_empty():
			# 2026-12-17: a client name the user may type, beside the name; blank shows Thru3D dimmed.
			check(absf(client_button.rect.get_center().y - name_button.rect.get_center().y) < 0.001 and not name_button.rect.intersects(client_button.rect), "the client name sits beside the name")
			check(client_button.node.get_child(1).text == "Thru3D" and menu._tips.has(client_button.target), "a blank client name shows Thru3D and explains itself")
	check(panel.fields == ["name", "client", "host", "port", "username", "password"], "Emby asks for a client name after the name")
	panel.action(Accounts.SCHEME_HTTPS)
	check(platform.account_calls.back()[1] == "scheme" and platform.account_calls.back()[2].get("https", false) == true, "https asks the session to switch")
	# A server that refuses the app says so in its own words, not as a wrong password.
	var refused: Dictionary = platform.account_sessions[panel.session]
	refused.error = "Server refused access"; refused.error_detail = "请使用群公告中允许的客户端进行访问"; refused.error_code = "SERVER-INFO HTTP 403"; refused.revision += 1
	panel.poll(); menu.refresh()
	check(menu.text_snapshot().contains("请使用群公告中允许的客户端进行访问"), "the server's refusal is shown")
	refused.error = ""; refused.erase("error_detail"); refused.erase("error_code"); refused.revision += 1; panel.poll()
	panel.action(Accounts.BASE + 6); check(platform.account_calls.back()[1] == "save_server", "server test and save uses backend")
	menu.dismiss(); check(not panel.active() and panel.session == 0, "close explicitly cancels form")
	panel.open("cloud")
	for row in menu.rows.duplicate():
		if row.get("account_provider", "") in ["115_open", "baidu", "aliyun_open", "quark_open", "onedrive", "guangya", "pikpak"]:
			panel.choose(row)
			check(panel.fields == ["name"], "OAuth form requests a name without cookie, password or QR fields")
			check(menu.text_snapshot().contains("SVIP") == (row.account_provider == "quark_open"), "Only Quark warns of the SVIP speed limit")
			check(menu.text_snapshot().contains(menu.I18n.t("Authorize")) and not menu.text_snapshot().contains(menu.I18n.t("Sign in on website")), "OAuth providers use the authorization entry")
			panel.action(Accounts.BASE + 7)
			check(platform.account_calls.back()[1] == "web", "OAuth authorization uses the in-app VR web panel")
			panel.open("cloud")
	menu.queue_free()
	await process_frame
	platform.free()
	print("in-app account checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

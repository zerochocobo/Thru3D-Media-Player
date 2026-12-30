extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Accounts := preload("res://scripts/account_panel.gd")
const Platform := preload("res://tests/test_cloud_accounts.gd").Platform
class HiddenPlatform extends Platform:
	var unlocked_account := ""
	var private_page := {}
	func account_hidden115_active(id: String) -> bool: return not id.is_empty() and id == unlocked_account
	func account_action(id: int, action: String, json: String) -> void:
		super(id, action, json)
		if action == "hidden_key" and not unlocked_account.is_empty():
			account_sessions[id].state = "hidden115"
			account_sessions[id].result = private_page.duplicate(true)
			account_sessions[id].revision += 1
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
	var platform := HiddenPlatform.new()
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
	var open_provider := "115_open"
	panel.start("cloud", open_provider)
	check(menu._buttons.any(func(b): return b.target == Accounts.BASE + 35), "One 115 card offers both sign-in methods")
	check(menu.text_snapshot().contains(menu.I18n.t("Supports hidden mode")), "Client has visible hidden-mode caption")
	check(not button(menu, Accounts.BASE+7).rect.intersects(button(menu, Accounts.BASE+35).rect), "Distinct 115 sign-in targets")
	panel.data.fields.name = "Living room"
	panel.action(Accounts.BASE + 35)
	check(platform.account_calls.back()[4].get("name") == "Living room", "Changing 115 login keeps the chosen account name")
	check(panel.provider == "115_client" and panel.fields == ["name"], "Client uses the website login")
	panel.action(Accounts.BASE + 37)
	check(platform.account_calls.back() == [panel.session, "web_sms", {}], "SMS opens the official SMS page")
	panel.start("cloud", "115_open", "test")
	check(not menu._buttons.any(func(b): return b.target == Accounts.BASE + 35), "Existing Open account keeps authorization")
	panel.close()
	var switch_id := Menu.CloudAccountActions.HIDDEN_MODE
	menu._cloud_stack.assign([{"id":"/test","title":"115","provider":"115_open"}])
	menu.refresh()
	check(not menu._buttons.any(func(b): return b.target == switch_id), "No private control on Open")
	menu._cloud_stack.assign([{"id":"/test","title":"115","provider":"115_client"},{"id":"/test/Sample","title":"Sample"}])
	menu._cloud_busy = false; menu.refresh()
	var control: Dictionary = button(menu, switch_id)
	check(control.enabled and menu._tips[switch_id] == menu.I18n.t("View hidden files"), "Client starts with private items hidden")
	check(not menu._buttons.any(func(b): return b.target != switch_id and b.rect.intersects(control.rect)), "No collisions in folder actions")
	menu._activate(switch_id)
	check(platform.account_calls.back() == [panel.session, "hidden_key", {"path":"/Sample"}], "Unlock from current folder")
	var private_form: Dictionary = platform.account_sessions[panel.session]
	private_form.state = "hidden_key"; private_form.revision += 1; panel.poll()
	for digit in [1, 2, 3, 4, 5, 6]: panel.action(Accounts.BASE + 40 + digit)
	check(int(panel.data.password_length) == 6 and not panel.revealed and not menu.text_snapshot().contains("123456"), "Security key stays masked")
	panel.action(Accounts.BASE + 51)
	check(platform.account_calls.back() == [panel.session, "hidden_unlock", {}], "Key not in action payload")
	private_form.state = "hidden115"; private_form.revision += 1
	private_form.result = {"parent": false, "items": [{"id":"9", "name":"Confidential", "folder":true, "hidden":true}, {"id":"10", "name":"Normal", "folder":true,"hidden":false}], "total":2, "offset":0}
	panel.poll()
	check(menu.rows.size() == 2 and menu.rows[0].get("hidden_id") == "9" and menu.rows[0].hidden_item and not menu.rows[1].hidden_item, "Only marked folders have the closed eye")
	check(menu._tips[switch_id] == menu.I18n.t("Hide private files"), "Second press hides the private items")
	check(control.rect.get_center().is_equal_approx(button(menu, switch_id).rect.get_center()), "Switch stays under the ray after unlocking")
	for mode in ["grid", "list"]:
		menu.set_view_mode(mode)
		var private_row: Dictionary = button(menu,Menu.ROW_BASE)
		var normal_row: Dictionary = button(menu,Menu.ROW_BASE+1)
		check(menu._grid() == (mode == "grid") and private_row.node.get_child_count() == normal_row.node.get_child_count()+1, "Closed-eye badge in " + mode)
	platform.unlocked_account = "test"
	platform.private_page = private_form.result.duplicate(true)
	var first_session: int = panel.session
	panel.lifecycle("pause"); panel.lifecycle("resume")
	check(panel.session == first_session and panel.view == "hidden115" and menu.rows.size() == 2, "Background retains a verified session")
	check(menu.capture_position().is_empty(), "Private names do not become browse anchors")
	menu.dismiss()
	check(not panel.active() and panel.items.is_empty() and panel.data.is_empty(), "Dismissal clears rendered private data")
	menu.toggle()
	check(panel.session != first_session and panel.view == "hidden115" and menu.rows[0].hidden_item, "Reopen without password")
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	menu._activate(Menu.NAV_BASE + Menu.Section.CLOUD)
	check(panel.view == "hidden115" and not menu._cloud_busy, "Switching sources resumes without an ordinary listing")
	panel.action(Accounts.BASE)
	check(not panel.active() and menu._cloud_stack.is_empty() and not platform.account_calls.any(func(c): return c[1] == "hidden_close"), "Back at the root keeps the unlock")
	platform.answer([{"id":"/test","title":"115","provider":"115_client","container":true}, {"id":"/other","title":"115","provider":"115_client","container":true}])
	menu._choose(menu.rows[1])
	check(not panel.active(), "A same-name account cannot inherit the unlocked session")
	menu._cloud_stack.assign([{"id":"/test","title":"115","provider":"115_client"}])
	menu._load_cloud(); menu.refresh()
	panel.choose(menu.rows[0])
	check(platform.account_calls.back() == [panel.session,"hidden_pick",{"id":"9"}], "Only the selected ID is submitted")
	private_form = platform.account_sessions[panel.session]
	menu.collections.selected_location = {"type":"local","path":"/previous"}
	menu.collections.selected_entry = {"uri":"file:///previous/film.mp4"}
	var played: Array[Dictionary] = []
	menu.chosen.connect(func(uri: String, name: String): played.append({"uri":uri,"title":name}))
	var history := preload("res://scripts/recent_files.gd").new()
	private_form.state = "hidden_play"; private_form.revision += 1
	private_form.result = {"uri":"cloud://hidden115-random/Private.iso"}
	panel.poll()
	check(not menu.visible and not panel.active() and not str(menu._playback_context).contains("Confidential"), "Playback only remembers public location")
	menu.visible = true; menu.set_compact(true, true)
	check(panel.view == "hidden115" and menu.rows[0].hidden_item and button(menu,switch_id).enabled, "During playback the compact view retains private browsing")
	menu.set_compact(false, true)
	check(panel.view == "hidden115" and menu.rows[0].hidden_item, "Closing playback returns without another key")
	check(played.size() == 1 and played[0].title == menu.I18n.t("Private video") and not history.opened(played[0].uri, played[0].title, true), "Hidden item stays anonymous and out of history")
	check(menu.collections.selected_entry.is_empty() and menu.collections.selected_location.is_empty(), "Private selection cannot reuse previous film details")
	var visible_uri := "cloud://test/Movies/Ordinary.iso"
	private_form = platform.account_sessions[panel.session]
	private_form.state = "hidden_play"; private_form.revision += 1
	private_form.result = {"uri":visible_uri,"title":"Ordinary.iso"}
	panel.poll()
	check(played.size() == 2 and played.back() == {"uri":visible_uri,"title":"Ordinary.iso"}, "Ordinary video uses the same title and URI while unlocked")
	check(menu._playback_context.uri == visible_uri and not str(menu._playback_context).contains("Confidential"), "Public video retains no private directory listing")
	check(menu.collections.selected_entry.uri == visible_uri and menu.collections.selected_location.path == "/test/Movies", "Ordinary video records its actual parent folder")
	check(history.opened(played.back().uri, played.back().title, true) and history.progress(visible_uri, 42000, 3600000), "Visible video gets history and progress")
	check(history.opened(visible_uri, "Ordinary.iso", true) and history.lookup(visible_uri).get("position_ms") == 42000 and history.list_recent().size() == 1, "Same resume point after returning to ordinary mode")
	menu.visible = true; menu.set_compact(true, true); menu.set_compact(false, true)
	check(platform.account_calls.filter(func(c): return c[1] == "hidden_unlock").size() == 1, "Only one password submission")
	menu._activate(switch_id)
	check(platform.account_calls.back() == [panel.session, "hidden_close", {}], "Turning on hidden mode relocks without key")
	platform.unlocked_account = ""
	private_form = platform.account_sessions[panel.session]
	private_form.state = "hidden_closed"; private_form.revision += 1; private_form.result = {}; panel.poll()
	check(not panel.active() and menu._cloud_busy and not menu.text_snapshot().contains("Confidential"), "Manual lock returns to ordinary browsing")
	menu._cancel_cloud(); menu._cloud_stack.clear()
	panel.start("cloud", "115_client", "test")
	private_form = platform.account_sessions[panel.session]
	private_form.state = "hidden115"; private_form.revision += 1
	private_form.result = {"parent": true, "items": [{"id":"8", "name":"Secret.ISO", "folder":false}, {"id":"7", "name":"Note.txt", "folder":false}], "total":2, "offset":0}
	panel.poll()
	check(menu.rows.size() == 1 and menu.rows[0].get("hidden_id") == "8", "Hidden picker offers folders and playable files")
	panel.action(Accounts.BASE)
	check(platform.account_calls.back() == [panel.session, "hidden_parent", {}], "Back navigates to parent inside private mode")
	private_form.state = "hidden_lock"; private_form.result = {}; private_form.busy = true; private_form.revision += 1; panel.poll()
	check(menu.rows.is_empty() and not menu.text_snapshot().contains("Secret.ISO"), "Rows disappear before the server confirms the lock")
	platform.account_sessions.erase(panel.session); panel.poll()
	check(not panel.active() and panel.items.is_empty() and not menu.text_snapshot().contains("Secret.ISO") and not menu.rows.any(func(row): return row.has("hidden_id")), "Native session loss removes private rows")
	var private_uri := "cloud://hidden115-random/Private.iso"
	var privacy := preload("res://scripts/media_privacy.gd")
	check(not privacy.cache_allowed(private_uri) and not privacy.persist_allowed(private_uri) and not privacy.record_allowed(private_uri), "No history or disk cache for hidden videos")
	panel.open("cloud")
	var original_locale: String = menu.I18n.choice
	for locale in preload("res://scripts/i18n.gd").ids():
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
	var previous_kind: String = panel.kind
	panel.kind = "ps5"
	panel.data.web.width = 420
	panel.data.web.height = 560
	menu.refresh()
	var phone: Rect2 = panel.web_rect()
	check(is_equal_approx(phone.size.aspect(), 0.75), "PSN keeps phone portrait geometry")
	for uv in [Vector2(.2,.1),Vector2(.5,.5),Vector2(.85,.88)]:
		var local := Vector3(phone.position.x+uv.x*phone.size.x,phone.end.y-uv.y*phone.size.y,.007)
		var ray_origin := menu.to_global(local + Vector3(.27,.19,.85))
		var direction := (menu.to_global(local) - ray_origin).normalized()
		var hit: Variant = panel.web_project(ray_origin,direction)
		check(hit != null and panel.web_uv(hit).is_equal_approx(uv),"PSN angled ray and texture use the same plane")
	panel.data.web.editing = true
	menu.refresh()
	check(panel.web_rect()==phone,"PSN field stays in place when typing")
	panel.data.web.editing = false
	panel.kind = previous_kind
	panel.data.web.width = 1200
	panel.data.web.height = 720
	menu.refresh()
	var page_rect: Rect2 = panel.web_rect()
	check(is_equal_approx(page_rect.size.x, 1.29) and is_equal_approx(page_rect.size.x / page_rect.size.y, 1200.0 / 720.0), "webpage is compact without stretching")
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
	var track: Rect2 = button(menu, Accounts.WEB_SCROLL).rect
	var bar_point := menu.to_global(Vector3(track.get_center().x, track.get_center().y, 1))
	menu.press_pointer("right_hand", bar_point, -menu.global_basis.z, true)
	check(panel.web_drag_scroll and platform.web_calls.back()[1] == "scroll_to", "ray press captures the webpage scrollbar")
	menu.update_pointer("right_hand", menu.to_global(Vector3(track.get_center().x, track.position.y + 0.1, 1)), -menu.global_basis.z, true)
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
	menu.tab = Menu.ABOUT_TAB; menu.refresh(); menu.open_settings_page("licenses")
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
	menu.close_settings_page(); menu.open_settings_page("credits")
	check(menu.rows.size() == catalog.size() and menu.rows.any(func(row): return row.title.contains("yt-dlp")), "Credits uses the same complete catalog")
	var concert: String = menu.I18n.t("Galaxy Concert")
	var adaptation: String = menu.I18n.t("Milky Way recolored and composited")
	check(menu.rows.any(func(row):
		return row.title.contains(concert) and row.title.contains(adaptation) \
			and row.detail.contains("ESO/S. Brunier · CC BY 4.0") and row.detail.contains("https://www.eso.org/public/images/eso0932a/")
	), "Credits name the adapted concert panorama and photographer")
	menu.close_settings_page(); menu.open_settings_page("licenses")
	check(menu.rows.any(func(row): return row.license_id == "eso-milky-way" and row.title.contains(concert)), "Concert attribution links to the panorama license")
	var panorama := menu._desktop_license_text("eso-milky-way")
	check(panorama.contains("Galaxy Concert") and panorama.contains("https://creativecommons.org/licenses/by/4.0/") and panorama.contains("ESO/S. Brunier"), "Concert reader includes changes, license link and attribution")
	check(menu._engine_notices().contains("Permission is hereby granted"), "engine third-party notices include full license texts")
	menu._choose(menu.rows.filter(func(row): return row.license_id == "godot")[0])
	check(panel.view == "license" and panel.license_lines.size() > 10, "full engine license has scrollable text")
	check(not menu._grid() and menu._max_scroll() > 0, "license is a scrolling reader")
	for button in menu._buttons:
		if button.target >= Menu.ROW_BASE and button.target < Menu.ROW_BASE + menu._drawn_slots():
			var row: Dictionary = menu.rows[button.target - Menu.ROW_BASE]
			check(button.node.get_child(0).text == row.title, "license lines retain full text without ellipsis")
	panel.action(Accounts.BASE)
	check(menu.settings_page == "licenses" and menu.rows.size() >= 10, "reader back returns to global license list")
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

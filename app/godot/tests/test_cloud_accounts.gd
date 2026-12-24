extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Actions := preload("res://scripts/cloud_account_actions.gd")
var failures: Array[String] = []
var checks := 0

class Platform extends "res://tests/account_platform_fixture.gd":
	signal media_list(id: int, payload: String)
	signal android_lifecycle(state: String)
	var requests: Array[Dictionary] = []
	var cancelled: Array[int] = []
	var setups := 0
	func media_cloud_page(path: String, offset: int, force: bool) -> int:
		requests.append({"action": "browse", "path": path, "offset": offset}); return requests.size()
	func media_cloud_cancel(id: int) -> void: cancelled.append(id)
	func media_cloud_remove(id: String) -> int:
		requests.append({"action": "remove", "account_id": id}); return requests.size()
	func answer(entries: Array) -> void:
		var req: Dictionary = requests.back()
		media_list.emit(requests.size(), JSON.stringify({"state": "ready", "path": req.path, "offset": req.offset, "entries": entries}))
	func changed() -> void: media_list.emit(0, '{"source":"cloud","state":"accounts_changed"}')

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: call_deferred("_run")

func _check_115_labels(menu: Menu, platform: Platform) -> void:
	var original: String = menu.I18n.language
	var name := "我的 115 ".repeat(15)
	platform.answer([{"id": "/one", "provider": "115_open", "title": name, "container": true},
		{"id": "/two", "provider": "115_client", "title": name, "container": true}])
	for language in preload("res://scripts/i18n.gd").ids():
		menu.I18n.use(language)
		var expected := [menu.I18n.t("Authorization login"), menu.I18n.t("Client login")]
		if language == "zh": check(expected == ["授权登录", "客户端登录"], "115 Chinese login labels")
		for editing in [false, true]:
			if editing:
				menu._activate(Actions.EDIT)
				menu.account_panel.items = [{"id": "one", "provider": "115_open", "name": name},
					{"id": "two", "provider": "115_client", "name": name}]
			menu.refresh()
			var colors := []
			for i in range(2):
				var button: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.ROW_BASE + i)[0]
				var labels: Array = button.node.get_children().filter(func(c): return c is Label3D and c.text == expected[i])
				check(labels.size() == 1, "one 115 login label per account: " + expected[i])
				if labels.size() != 1: continue
				var caption: Label3D = labels[0]
				colors.append(caption.modulate)
				check(caption.font_size > Menu.TEXT_BODY * Menu.TEXT_RASTER_SCALE, "prominent login label: " + expected[i])
				var title: Label3D = button.node.get_child(0)
				if editing:
					var left := caption.position.x - caption.font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size).x * caption.pixel_size / 2
					check(title.position.x + menu.text_width(title.text, Menu.TEXT_BODY) < left and menu._tips.get(button.target) == name, "long name leaves room for " + expected[i])
				else:
					check(is_zero_approx(caption.position.x) and caption.position.y > title.position.y, "centred login label above name")
			check(colors.size() == 2 and colors[0] != colors[1], "same-name accounts use distinct label colors")
		menu.account_panel.close()
	menu._activate(Actions.REMOVE)
	check(menu.rows[0].detail == menu.I18n.t("Authorization login"), "115 removal shows login method")
	menu._choose(menu.rows[1])
	check(menu.rows[0].detail == menu.I18n.t("Client login"), "115 confirmation preserves the chosen login method")
	menu._activate(Actions.BACK)
	menu._activate(Actions.BACK)
	menu.I18n.use(original)

func _run() -> void:
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	var a: RefCounted = menu.cloud_accounts
	menu.account_panel.kind = "cloud"; menu.account_panel.view = "choose"
	check(menu.account_panel.rows().any(func(row): return row.get("account_provider", "") == "123_open"), "123 official cloud entry is available")
	check(menu.account_panel.rows().any(func(row): return row.get("account_provider", "") == "thunder"), "Thunder beta add entry is available in every build")
	for language in ["zh", "en", "ja", "ru"]:
		preload("res://scripts/i18n.gd").use(language)
		check(menu.account_panel.provider_name("123_open") != "123_open", "123 localized name: " + language)
	menu.account_panel.close()
	menu._activate(Menu.NAV_BASE + Menu.Section.CLOUD)
	_check_115_labels(menu, platform)
	menu._load_cloud()
	var quark := {"id": "/quark", "title": "Movies", "provider": "quark_open", "container": true}
	platform.answer([quark, {"id": "/another", "title": "Baidu", "provider": "baidu", "container": true}])
	check(menu.rows[0].get("hover_tip") == Menu.AccountPanel.QUARK_SPEED_NOTICE, "Bound Quark account explains its speed policy even after rename")
	var original_language: String = menu.I18n.language
	var original_view: String = menu.view_mode
	for language in preload("res://scripts/i18n.gd").ids():
		menu.I18n.use(language)
		var notice: String = menu.I18n.t(Menu.AccountPanel.QUARK_SPEED_NOTICE)
		for view in ["grid", "list"]:
			menu.view_mode = view
			menu.refresh()
			check(not menu.text_snapshot().contains(notice), "No persistent Quark notice on account list " + language)
			menu._hover = {"right_hand": Menu.ROW_BASE}
			menu._update_tooltip()
			check(is_instance_valid(menu._tooltip) and menu._tooltip.visible and menu._tooltip.get_child(0).text == notice, "Hover shows Quark tip in " + view + " " + language)
			menu._hover.clear()
			menu._update_tooltip()
			check(not is_instance_valid(menu._tooltip) or not menu._tooltip.visible, "Leaving Quark hides its tip")
			check(menu._tips.get(Menu.ROW_BASE + 1, "") != notice, "No Quark tip on another account")
	menu.I18n.use(original_language)
	menu.view_mode = original_view
	menu._choose(menu.rows[0])
	platform.answer([{"id": "/quark/folder", "title": "Folder", "container": true}])
	check(not menu.text_snapshot().contains("SVIP") and menu._footer_status().is_empty(), "Quark root has no persistent speed notice")
	menu._choose(menu.rows[0])
	platform.answer([])
	check(not menu.text_snapshot().contains("SVIP") and menu._footer_status().is_empty(), "No speed notice in Quark folders")
	menu._cloud_stack.clear()
	menu._load_cloud()
	var mounts := [{"id": "/first", "title": "115 home", "container": true}, {"id": "/second", "title": "Baidu", "container": true}]
	platform.answer(mounts)
	check(menu._buttons.any(func(b): return b.target == Actions.EDIT and b.enabled), "cloud edit is visible")
	check(menu._buttons.any(func(b): return b.target == Actions.REMOVE and b.enabled), "cloud remove is visible")
	menu._activate(Actions.EDIT)
	check(menu.account_panel.view == "accounts" and not menu._cloud_setup, "edit opens in-app account management")
	menu.account_panel.close()
	platform.changed()
	mounts[0].title = "Renamed"
	platform.answer(mounts)
	check(menu.rows[0].title == "Renamed" and not menu._cloud_setup, "rename refreshes without resume")
	menu._choose(menu.rows[0])
	platform.answer([{ "id": "/first/folder", "title": "Folder", "container": true }])
	menu._cloud_stack.append({"id": "/first/long/folder", "title": "A very long nested folder name"})
	menu._cloud_stack.append({"id": "/first/long/folder/child", "title": "Another very long nested folder name"})
	menu.refresh()
	check(not menu._buttons.any(func(b): return b.target in [Actions.EDIT, Actions.REMOVE, Menu.CLOUD_ACCOUNTS]), "nested cloud folders omit account management")
	check(menu._buttons.any(func(b): return b.target == Menu.REFRESH), "nested cloud folders keep refresh")
	menu._go_to(0); platform.answer(mounts)
	check(menu._buttons.any(func(b): return b.target == Actions.EDIT), "returning to cloud root restores account management")
	menu._activate(Actions.REMOVE)
	check(menu._cloud_stack.is_empty(), "account removal starts at cloud root")
	check(not menu._grid() and menu.rows.size() == 2 and menu.rows[0].has("cloud_remove"), "deletion selects an account rather than a remote folder")
	var count: int = platform.requests.size()
	menu._choose(menu.rows[1])
	check(a.mode == "confirm" and platform.requests.size() == count, "choosing an account requires confirmation")
	check(menu.rows[0].title.contains("Baidu"), "confirmation identifies the chosen account")
	menu._choose(menu.rows[1])
	check(a.mode == "remove" and platform.requests.size() == count, "cancel leaves account intact")
	menu._choose(menu.rows[1]); menu._choose(menu.rows[0])
	check(platform.requests.back().action == "remove" and platform.requests.back().account_id == "second", "confirmation removes only the selected account ID")
	var deletion: int = platform.requests.size()
	menu._choose(menu.rows[0])
	check(platform.requests.size() == deletion, "repeated confirmation cannot duplicate deletion")
	platform.media_list.emit(deletion, '{"state":"error","error":"Cloud connection failed"}')
	check(a.request_id == 0 and a.mode == "confirm" and menu.status == "Cloud connection failed", "failed delete preserves confirmation for retry")
	menu._choose(menu.rows[0]); deletion = platform.requests.size()
	platform.changed()
	var reload: int = platform.requests.size()
	platform.media_list.emit(deletion, '{"state":"ready"}')
	check(platform.requests.size() == reload and a.request_id == 0, "notification and delete response reload only once")
	platform.answer([mounts[0]])
	check(menu.rows.size() == 1 and menu.rows[0].title == "Renamed" and a.mode.is_empty(), "removed account disappears from browsing")
	menu._choose(menu.rows[0])
	var old_browse: int = platform.requests.size()
	menu._cloud_positions["/first"] = {"page": 2, "offsets": [0,48,96]}
	platform.changed()
	check(old_browse in platform.cancelled and menu._cloud_positions.is_empty(), "account change cancels old directory and clears saved pages")
	platform.media_list.emit(old_browse, '{"state":"ready","path":"/first","entries":[{"id":"/first/stale","title":"stale","container":true}]}')
	check(menu.rows.is_empty(), "old directory result cannot restore removed account data")
	platform.answer([])
	check(not menu._buttons.any(func(b): return b.target == Actions.REMOVE and b.enabled), "empty account list disables delete")
	menu._activate(Actions.EDIT)
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	count = platform.requests.size()
	var status: String = menu.status
	platform.android_lifecycle.emit("resume"); platform.changed()
	check(menu.section == Menu.Section.RECENT and platform.requests.size() == count and menu.status == status, "late lifecycle and account notifications leave other sections alone")
	menu.free(); platform.free()
	print("cloud accounts checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

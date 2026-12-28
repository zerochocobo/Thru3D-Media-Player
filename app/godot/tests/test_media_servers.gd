extends SceneTree

const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends "res://tests/account_platform_fixture.gd":
	signal media_list(id: int, json: String)
	signal android_lifecycle(state: String)
	var next := 0
	var requests := {}
	var cancelled: Array = []
	var setups := 0
	func media_server_request(json: String) -> int:
		next += 1; requests[next] = JSON.parse_string(json); return next
	func media_server_cancel(id: int) -> void: cancelled.append(id)
	func account_list(_kind: String) -> String: return JSON.stringify([{ "id": "emby-new", "name": "Emby NAS", "provider": "emby" }])
	func accounts_changed() -> void:
		media_list.emit(0, JSON.stringify({"source": "medialib", "state": "accounts_changed"}))
	func answer(id: int, data: Dictionary) -> void:
		var req: Dictionary = requests[id]
		data.merge({"generation": req.generation, "server_id": req.server_id, "source": "medialib", "state": "ready"})
		media_list.emit(id, JSON.stringify(data))

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Platform.new()
	var menu := Menu.new()
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	var b: RefCounted = menu.server_browser
	platform.answer(platform.next, {"servers": [{"id": "srv", "name": "Stash", "base": "http://test"}]})
	check(menu.rows.size() == 1 and menu.rows[0].server_account.id == "srv", "server list")
	menu._choose(menu.rows[0])
	var first: int = platform.next
	check(platform.requests[first].action == "home", "server begins at common homepage")
	b.capabilities = {"navigation": ["tags", "performers", "studios"], "facets": ["tags", "performers", "studios"], "filters": ["watched", "min_duration", "min_rating", "resolution"], "tag_match_all": true, "descendants": true, "exclude_facets": ["tags", "performers", "studios"], "sorts": ["created_at", "title", "date", "duration", "rating100"]}
	b.query.q = "new"; b.browse()
	var second: int = platform.next
	platform.answer(first, {"entries": [{"id": "9", "title": "stale"}], "total": 1})
	check(b.entries.is_empty() and first in platform.cancelled, "stale query discarded and cancelled")
	platform.answer(second, {"entries": [{"id": "1", "title": "Test", "uri": "medialib://srv/scene/1", "duration_ms": 62000}], "total": 100})
	check(menu.rows.size() == 1 and menu.rows[0].scene.id == "1", "scene results")
	check(b.total == 100 and menu._grid(), "server count and grid")
	b.set_filter("tags", {"id": "12", "name": "A"}, false)
	b.set_filter("tags", {"id": "34", "name": "B"}, true)
	check(b.query.tags == ["12"] and b.query.exclude_tags == ["34"], "include and exclude coexist")
	b.set_filter("tags", {"id": "12", "name": "A"}, true)
	check(b.query.tags.is_empty() and "12" in b.query.exclude_tags, "same tag cannot be both")
	menu.refresh()
	check(b.chips.size() == 2, "removable condition chips")
	b.action(Browser.ACTION + 200)
	check(b.query.exclude_tags.size() == 1 and b.query.page == 1, "chip removes filter and resets page")
	b.action(Browser.ACTION + 3)
	check(b.view == "filters" and not menu._grid(), "filter list layout")
	b.choose({"category": "tags"})
	var candidate_request: int = platform.next
	platform.answer(candidate_request, {"entries": [{"id": "7", "name": "Sample"}], "total": 1})
	check(b.view == "candidates" and menu.rows[0].candidate.id == "7", "candidate query")
	b.action(Browser.ACTION + 7); menu._choose(menu.rows[0])
	check("7" in b.query.exclude_tags, "exclude candidate")
	b.action(Browser.ACTION + 8)
	check(not b.query.all_tags, "ANY toggle")
	b.action(Browser.ACTION + 2)
	menu.system_text_input.set_text("media_server_search", "中文")
	check(b.text == "中文" and not b.keyboard.is_empty(), "system editor input")
	b.action(Browser.ACTION + 26)
	check(b.keyboard.is_empty() and platform.requests[platform.next].q == "中文", "Unicode system input search submitted as data")
	b.choose({"toggle": "watched"}); check(b.query.watched, "watched yes")
	b.choose({"toggle": "watched"}); check(not b.query.watched, "watched no")
	b.choose({"toggle": "watched"}); check(not b.query.has("watched"), "watched all")
	b.choose({"scene": {"id": "1"}})
	platform.answer(platform.next, {"detail": {"id": "1", "title": "Scene", "uri": "medialib://srv/scene/1", "basename": "test_180_SBS.mp4", "tags": [], "performers": [], "markers": [{"title": "Start", "position_ms": 45000}]}})
	check(b.view == "detail" and menu.rows.size() == 3, "detail and marker rows")
	var selected: Array = []
	menu.chosen.connect(func(uri, title): selected.append([uri, title]))
	menu._choose(menu.rows[2])
	check(selected.size() == 1 and selected[0][0] == "medialib://srv/scene/1", "play stable identity")
	check(b.selection.start_ms == 45000 and b.selection.basename == "test_180_SBS.mp4", "marker and source filename preserved")
	check(not menu.visible and b.pending.is_empty(), "play closes UI and cancels prefetch")
	check(not preload("res://scripts/file_mode_memory.gd").key_for("medialib://srv/scene/1").is_empty(), "stable history identity accepted")
	menu.toggle(); b.action(Browser.ACTION + 1)
	check(menu.account_panel.view == "choose" and menu.account_panel.kind == "server", "in-app server setup")
	platform.android_lifecycle.emit("resume")
	check(menu.account_panel.view == "choose" and not b.setup, "resume retains in-app setup")
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	check(b.pending.is_empty(), "leaving server cancels requests")
	var toolbox := Menu.NAV_ORDER.find(Menu.Section.TOOLBOX)
	check(Menu.NAV_ORDER.find(Menu.Section.MEDIA_SERVER) + 1 == toolbox and toolbox + 1 == Menu.NAV_ORDER.find(Menu.Section.SETTINGS), "toolbox between media servers and settings")
	var launches: Array[String] = []
	menu.tool_requested.connect(func(kind): launches.append(kind))
	var entry := menu._buttons.filter(func(button): return button.target == Menu.NAV_BASE + Menu.Section.TOOLBOX)
	check(entry.size() == 1, "toolbox appears in the sidebar")
	if not entry.is_empty():
		var direction: Vector3 = entry[0].node.global_position.normalized()
		menu.press_pointer("right_hand", Vector3.ZERO, direction, true)
		menu.release_pointer("right_hand", Vector3.ZERO, direction, true)
	var cards := menu._buttons.filter(func(button): return button.target >= Menu.ToolCards.BASE and button.target < Menu.ToolCards.BASE + Menu.ToolCards.ITEMS.size())
	check(menu.rows.is_empty() and cards.size() == 6, "six toolbox cards without a file")
	check(Menu.ToolCards.ITEMS.front().kind == "pc" and Menu.ToolCards.ITEMS[1].kind == "translation", "Connect to PC precedes translation")
	# Click the translation card last because it replaces the grid.
	for offset in cards.size():
		var i := (offset+2) % cards.size()
		var card: Dictionary = cards[i]
		check(card.rect.size.is_equal_approx(Vector2(0.434, 0.42)), "tool card size preserved")
		var expected_center := Vector2(0.13 + 0.46 * (i % 3 - 1.0), 0.17 if i < 3 else -0.28)
		check(card.rect.get_center().is_equal_approx(expected_center), "two rows of three cards")
		for other in cards:
			if other.target > card.target: check(not card.rect.intersects(other.rect), "tool cards do not overlap")
		var direction: Vector3 = card.node.global_position.normalized()
		check(menu.press_pointer("right_hand", Vector3.ZERO, direction, true), "card ray accepted")
		menu.release_pointer("right_hand", Vector3.ZERO, direction, true)
	check(launches == ["ruler", "stereo", "panorama", "doodle", "pc"], "scanner hidden, five tools launch, translation opens its page")
	check(menu.translation_settings.opened and menu.translation_settings.page == "home" and menu.rows.is_empty(), "the translation card opens its task home")
	var sidebar := menu._buttons.filter(func(button): return button.target >= Menu.NAV_BASE and button.target < Menu.NAV_BASE + Menu.NAV.size())
	for i in range(1, sidebar.size()):
		check(sidebar[i - 1].rect.position.y > sidebar[i].rect.end.y, "sidebar targets separated at %d" % i)
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	menu._activate(Menu.ToolCards.BASE)
	check(launches.size() == 5 and not menu.translation_settings.opened, "stale tool press ignored on home page")
	for provider in ["emby", "jellyfin"]:
		b.server = {"id": "test", "provider": provider}; b.view = "filters"
		b.capabilities = {"facets": ["genres", "tags", "performers", "studios"], "filters": ["watched", "min_rating"]}
		var rows: Array = b.rows()
		check(rows.size() == 7 and rows.filter(func(row): return row.has("category")).size() == 4, provider + " only supported filters")
	b.server = {"id": "test", "provider": "xbvr"}; b.view = "filters"
	b.capabilities = {"facets": ["tags", "performers", "studios"], "filters": ["watched"]}
	check(b.rows().size() == 5, "XBVR tag actor studio watched and reset")
	b.view = "servers"; b.servers = [{"id": "test", "name": "NAS", "provider": "jellyfin"}]
	check(b.rows()[0].detail == "Jellyfin", "provider badge")
	check(Menu.NAV_ICONS[Menu.Section.MEDIA_SERVER] not in [Menu.NAV_ICONS[Menu.Section.SMB], Menu.NAV_ICONS[Menu.Section.DLNA]], "distinct media library icon")
	b.cancel(); b.server = {"id": "srv", "provider": "stash"}; b.view = "scenes"; b.entries = []; b.failed_covers.clear()
	menu.section = Menu.Section.MEDIA_SERVER; menu.visible = true; menu._reset_navigation()
	for i in 48: b.entries.append({"id": str(i + 1), "title": "Scene %d" % i})
	menu.refresh()
	var old_covers: Array = b.pending.keys()
	check(old_covers.size() == Browser.COVER_REQUESTS, "bounded cover requests")
	menu._set_scroll(4.0)
	check(old_covers.all(func(id): return id in platform.cancelled), "scroll cancels offscreen covers")
	check(b.pending.values().all(func(req): return req.action == "cover" and int(req.scene_id) >= 17), "visible rows get priority")
	var failed_id: int = b.pending.keys()[0]
	platform.answer(failed_id, {"state": "error", "error": "Cover unavailable"})
	check(not b.failed_covers.is_empty(), "missing cover recorded")
	b.query.page = 1; b.action(Browser.ACTION + 12)
	check(b.failed_covers.is_empty() and platform.requests[platform.next].page == 1, "refresh renews scoped list and retries missing covers")
	platform.answer(platform.next, {"entries": [{"id": "49", "title": "Page two"}], "total": 100})
	check(b.pending.values().any(func(req): return req.action == "cover" and req.scene_id == "49"), "page two requests its cover")
	b.cancel(); b.view = "servers"; b.servers = [{"id": "srv", "name": "Test"}]; b.action(Browser.ACTION + 13)
	check(b.view == "remove_servers", "visible remove server action")
	b.choose(b.rows()[0]); check(b.view == "confirm_remove", "deletion requires confirmation")
	b.choose(b.rows()[1]); check(b.view == "remove_servers", "cancel deletion")
	b.choose(b.rows()[0]); b.choose(b.rows()[0])
	check(platform.requests[platform.next].action == "remove" and platform.requests[platform.next].server_id == "srv", "delete correct server")
	var removing_request: int = platform.next
	platform.accounts_changed()
	check(b.pending.has(removing_request), "store notification preserves VR removal completion and cleanup")
	platform.answer(platform.next, {})
	check(b.view == "servers" and platform.requests[platform.next].action == "servers", "deletion refreshes server list")
	platform.answer(platform.next, {"servers": []})
	b.action(Browser.ACTION + 1)
	var before_save: int = platform.next
	menu.account_panel.close()
	platform.accounts_changed() # A successful in-app save does not require Android resume.
	check(platform.next == before_save + 1 and platform.requests[platform.next].action == "servers", "saving without resume reloads servers")
	var emby := {"id": "emby-new", "name": "Emby NAS", "provider": "emby"}
	platform.answer(platform.next, {"servers": [emby]})
	check(menu.rows.size() == 1 and menu.rows[0].server_account.id == "emby-new", "new Emby has a visible entry without reopening the menu")
	check(menu._buttons.any(func(button): return button.target == Browser.ACTION + 14 and button.enabled), "server edit is visible beside add and delete")
	b.action(Browser.ACTION + 14)
	check(menu.account_panel.view == "accounts" and not b.setup, "explicit server edit opens in-app account management")
	menu.account_panel.close(); menu.refresh()
	menu._choose(menu.rows[0])
	check(platform.requests[platform.next].action == "home" and platform.requests[platform.next].server_id == "emby-new", "new Emby entry opens its library")
	b.action(Browser.ACTION + 1)
	menu.account_panel.close(); b.load_servers(); menu.refresh()
	platform.android_lifecycle.emit("resume")
	var before_change: int = platform.next
	platform.accounts_changed()
	check(before_change in platform.cancelled, "account change cancels a pre-save list request")
	platform.answer(before_change, {"servers": []})
	check(b.busy, "stale pre-save result cannot finish the replacement request")
	emby.name = "Renamed Emby"
	platform.answer(platform.next, {"servers": [emby]})
	check(menu.rows.size() == 1 and menu.rows[0].title == "Renamed Emby", "save after early resume still refreshes the entry")
	platform.accounts_changed()
	platform.answer(platform.next, {"servers": []})
	check(menu.rows.is_empty(), "native removal clears the old entry without resume")
	check(menu._buttons.any(func(button): return button.target == Browser.ACTION + 12), "empty server list offers a refresh button")
	b.action(Browser.ACTION + 12)
	check(platform.requests[platform.next].action == "servers" and b.view == "servers", "server refresh requests accounts rather than scenes")
	var refreshing: int = platform.next
	b.action(Browser.ACTION + 12)
	check(platform.next == refreshing, "busy server refresh cannot enqueue duplicates")
	platform.answer(refreshing, {"state": "error", "error": "Server unavailable"})
	b.action(Browser.ACTION + 12)
	check(platform.next == refreshing + 1, "failed list refresh can be retried")
	menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	var outside: int = platform.next
	var outside_status: String = menu.status
	platform.accounts_changed()
	check(platform.next == outside and menu.section == Menu.Section.RECENT and menu.status == outside_status, "account notification leaves other sections alone")
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	check(platform.requests[platform.next].action == "servers", "returning to servers reads the latest accounts")
	_test_emby_actions(menu, platform)
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("media server checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _test_emby_actions(menu: Node, platform: Platform) -> void:
	var b: RefCounted = menu.server_browser
	b.cancel(); b.server = {"id": "emby-test", "provider": "emby"}
	b.capabilities = {"sorts": Browser.SORTS, "artwork": true, "favorite_scope": "server"}
	b.display_preferences_path = "user://settings/emby-actions-test.cfg"
	b.view = "scenes"; b.query = {"sort": "title", "direction": "ASC"}; menu.refresh()
	menu._activate(Browser.ACTION + 4); menu._activate(Browser.ACTION + 178)
	check(b.sorting() and not menu._buttons.any(func(button): return button.target in [Browser.ACTION + 175, Browser.ACTION + 176]), "random draft hides direction controls")
	menu._activate(Browser.ACTION + 11)
	var seed: int = int(platform.requests[platform.next].random_seed)
	check(seed > 0 and b.sort_caption() == "Random", "random uses a positive seed and an arrow-free caption")
	var movies: Array = []
	for i in 48: movies.append({"id": str(i + 1), "title": "Fixture %d" % i, "uri": "medialib://emby-test/scene/%d" % (i + 1)})
	platform.answer(platform.next, {"entries": movies, "total": 96})
	b.more()
	check(platform.requests[platform.next].page == 2 and int(platform.requests[platform.next].random_seed) == seed, "next page preserves the seed")
	platform.answer(platform.next, {"state": "error", "error": "Server unavailable"})
	b.choose({"scene": movies[5]})
	var allowed: Dictionary = movies[5].merged({"delete_plan": {"token": "fixture-token", "folder": false, "count": 1, "names": ["disposable.mp4"]}})
	platform.answer(platform.next, {"detail": allowed})
	check(menu._buttons.any(func(button): return button.target == Browser.DETAIL_MORE), "authorized detail offers More")
	var deleted: Array = []
	menu.file_deleted.connect(func(uri): deleted.append(uri))
	menu._activate(Browser.DETAIL_MORE); menu._activate(Browser.DELETE_FILE)
	var before: int = platform.next
	check(b.detail_actions == "confirm" and not b.busy, "choosing Delete file only opens confirmation")
	check(menu.text_snapshot().contains("Permanently deletes the original file") and menu.text_snapshot().contains("disposable.mp4"), "confirmation explains server file deletion")
	var origin: Vector3 = menu.to_global(Vector3(0.35, -0.095, 1.0))
	var ray: Vector3 = -menu.global_basis.z
	check(menu.ray_hit(origin, ray).target == Browser.CONFIRM_DELETE, "confirmation button is the top ray target")
	menu._activate(Browser.CANCEL_DELETE)
	check(platform.next == before and b.detail_actions.is_empty(), "cancel sends no deletion")
	menu._activate(Browser.DETAIL_MORE); menu._activate(Browser.DELETE_FILE)
	menu.press_pointer("left_hand", origin, ray, true); menu.release_pointer("left_hand", origin, ray, true)
	var request_id: int = platform.next
	var sent: Dictionary = platform.requests[request_id]
	menu._activate(Browser.CONFIRM_DELETE)
	check(sent.action == "delete_file" and sent.scene_id == "6" and sent.token == "fixture-token" and platform.next == request_id, "confirmation sends exactly one scoped mutation")
	platform.answer(request_id, {"scene_id": "6", "deleted": true})
	check(b.view == "scenes" and b.entries.size() == 47 and b.total == 95 and deleted == [allowed.uri], "deletion returns to the list and propagates file cleanup")
	b.more()
	var next: Dictionary = platform.requests[platform.next]
	check(next.start_index == 47 and int(next.random_seed) == seed, "pagination resumes without skipping the shifted row")
	platform.answer(platform.next, {"entries": [movies[0]], "total": 95})
	check(b.end_reached and b.entries.size() == 47 and menu.status == "Server query unsupported", "unstable random pages are detected rather than silently dropping duplicates")
	b.cancel(); b.view = "detail"; b.detail = movies[0].duplicate(); menu.refresh()
	check(not menu._buttons.any(func(button): return button.target == Browser.DETAIL_MORE), "details without delete permission hide the menu")
	# A film in its own folder goes with that folder, a loose one with its companions: both are named before confirming.
	for sample in [[{"token": "t", "folder": true, "count": 1, "names": ["Film (2003)"]}, "Delete folder", "Permanently deletes the folder and all contents", ["Film (2003)"], ""],
			[{"token": "t", "folder": false, "count": 2, "names": ["Film.mkv", "Film.srt"]}, "Delete file", "Permanently deletes these files", ["Film.mkv", "Film.srt"], ""],
			[{"token": "t", "folder": false, "count": 21, "names": ["Film.mkv", "a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"]}, "Delete file", "Permanently deletes these files", ["Film.mkv", "a.jpg", "b.jpg", "c.jpg"], "and 17 more"]]:
		b.detail.delete_plan = sample[0]; menu.refresh()
		menu._activate(Browser.DETAIL_MORE)
		check(menu.text_snapshot().contains(sample[1]), "More names the action: " + sample[1])
		menu._activate(Browser.DELETE_FILE)
		var text: String = menu.text_snapshot()
		check(text.contains(sample[2]) and sample[3].all(func(name): return text.contains(name)), "the confirmation lists what goes: " + sample[2])
		check(sample[4].is_empty() or (text.contains(sample[4]) and not text.contains("d.jpg")), "a long list ends in a count")
		var confirm: Dictionary = menu._buttons.filter(func(button): return button.target == Browser.CONFIRM_DELETE)[0]
		var at: Vector3 = menu.to_global(Vector3(confirm.node.position.x, confirm.node.position.y, 1.0))
		check(menu.ray_hit(at, -menu.global_basis.z).target == Browser.CONFIRM_DELETE, "the delete button stays on top of the longer dialog")
		menu._activate(Browser.CANCEL_DELETE)
	b.detail.erase("delete_plan")
	for sample in [["reply", "Emby did not say which files it would delete."], ["http_404", "Emby did not say which files it would delete."],
			["outside", "Emby would also delete files outside this video's folder."], ["part", "This video has several parts and Emby would delete only one."]]:
		b.detail.delete_refused = sample[0]; menu.refresh()
		check(menu._buttons.any(func(button): return button.target == Browser.DETAIL_MORE), "an item the server lets delete keeps More")
		menu._activate(Browser.DETAIL_MORE)
		check(menu.text_snapshot().contains(sample[1]) and menu.text_snapshot().contains("Please delete it on the Emby web page.") == (sample[0] not in ["outside", "part"]), "More says why and what to do: " + sample[0])
		check(not menu._buttons.any(func(button): return button.target in [Browser.DELETE_FILE, Browser.CONFIRM_DELETE]), "an unknown scope has no deletion action")
		menu._activate(Browser.CANCEL_DELETE)
	menu._activate(Browser.DETAIL_MORE)
	before = platform.next
	menu._activate(Browser.DELETE_FILE); menu._activate(Browser.CONFIRM_DELETE)
	check(platform.next == before, "unverified scope cannot submit a deletion")

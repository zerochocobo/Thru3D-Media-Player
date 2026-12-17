extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Home := preload("res://scripts/media_server_home.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends Fixture.Platform:
	signal archive_ready(id: int, json: String)
	var opened := ""
	var closed := ""
	func pdf_open(uri: String) -> int: opened = uri; return 71
	func pdf_close(id: String) -> void: closed = id

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func answer(platform: Platform, b: RefCounted, action: String, data: Dictionary) -> void:
	for id in b.pending:
		if b.pending[id].action == action: platform.answer(id,data); return
	check(false,"Missing " + action)

func button(menu: Node, target: int) -> Dictionary:
	# The settings close button shares its target with the dismiss layer behind it.
	var matches: Array = menu._buttons.filter(func(item): return item.target == target)
	return {} if matches.is_empty() else matches.back()

func click(menu: Node, target: int) -> void:
	var item := button(menu, target)
	check(item.get("enabled",false), "enabled control %d" % target)
	if not item.get("enabled",false): return
	var pose: Transform3D = item.node.global_transform
	var origin := pose.origin + pose.basis.z * 0.3
	var direction := -pose.basis.z
	check(menu.ray_hit(origin,direction).get("target",-1) == target, "ray reaches control %d" % target)
	menu.press_pointer("right_hand",origin,direction,true)
	menu.release_pointer("right_hand",origin,direction,true)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	b.display_preferences_path = "user://komga-views-%d.cfg" % Time.get_ticks_usec()
	b.load_display_preferences()
	const I18n := preload("res://scripts/i18n.gd")
	b.server = {"id":"srv","provider":"komga","name":"Books"}
	var caps := {"home_layout":"libraries","artwork":true,"bookshelf":true,"sorts":["created_at","title","volume"],"navigation":["series","readlists","collections"]}
	var book := {"id":"b-B","title":"中文长标题 测试","basename":"中文长标题 测试.epub","kind":"book","uri":"medialib://srv/book/B.epub","format":"EPUB","ready":true,"has_cover":true}
	var pdf := {"id":"b-P","title":"漫画","kind":"pdf","uri":"medialib://srv/book/P.pages","format":"Comic","ready":true,"has_cover":true,"read_page":2,"page_count":3}
	var series := {"id":"s-S","title":"系列","container":true,"has_cover":true,"child_count":808,"unread":7,"shelf_group":"series","rtl":"RIGHT_TO_LEFT"}
	var home := {"capabilities":caps,"libraries":[{"id":"L","title":"Library"}],"library_id":"L","latest":[{"library":{"id":"Recently added","title":"Recently added","shelf":{"ready":true,"sort":"created_at"}},"items":[book,pdf]}]}
	b.open_home(); answer(platform,b,"home",home.duplicate(true))
	check(b.gallery.home_page.libraries().is_empty() and b.gallery.home_page.latest().size() == 1,"single library has a shelf, no extra navigation")
	check(b._navigation() == ["home","all","series","readlists","collections"],"book navigation")
	check(is_equal_approx(b.shelf.info(pdf).ratio,2.0/3.0),"progress counts pages")
	check(b.pending.values().any(func(req): return req.action == "cover" and req.scene_id == "b-B"),"home requests actual book covers")
	var chosen := []
	menu.chosen.connect(func(uri,title): chosen.append([uri,title,menu.archives.image_queue().size(),menu.archives.history_entry()]))
	check(not b.shelf.skip_details() and button(menu,Browser.ACTION+17).is_empty(),"default opens details without an extra info button")
	b.action(Home.LATEST)
	check(b.view == "book_info" and chosen.is_empty() and not menu.archives.opened,"home opens details before reading")
	b.action(Browser.ACTION+80)
	check(chosen.is_empty() and b.busy,"cannot open before details arrive")
	book.alternate = pdf
	answer(platform,b,"book_info",{"detail":book})
	check(b.detail.has("alternate"),"other format is a separate edition")
	check(button(menu,Browser.ACTION+80).node.get_child(0).text == I18n.t("Read book"),"unread book offers Read")
	click(menu,Browser.ACTION+80)
	check(chosen.size() == 1 and chosen[0][0] == book.uri and chosen[0][1].ends_with(".epub"),"Read starts the text reader without reopening details")
	chosen.clear()
	if not menu.visible: menu.toggle()
	b.back()
	b.action(Browser.ACTION+102)
	check(b.query.get("mode") == "series","series tab")
	answer(platform,b,"browse",{"entries":[series],"total":1})
	if not menu.rows.is_empty(): menu._choose(menu.rows[0])
	check(b.query.get("parent_id") == "s-S" and b.query.get("sort") == "volume" and b.query.get("direction") == "ASC","volumes sorted in reading order")
	answer(platform,b,"browse",{"entries":[pdf,book],"total":808})
	check(b.total == 808 and menu.rows.size() == 2,"server total retained")
	check(b.shelf.filters().size() == 4,"reading filters")
	if not menu.rows.is_empty(): menu._choose(menu.rows[0])
	check(b.view == "book_info" and not menu.archives.opened and platform.opened.is_empty(),"series volume opens details first")
	answer(platform,b,"book_info",{"detail":pdf})
	check(button(menu,Browser.ACTION+80).node.get_child(0).text == I18n.t("Comic mode"),"a volume offers the page viewer")
	check(button(menu,Browser.ACTION+83).node.get_child(0).text == I18n.t("Book mode"),"the same volume offers the book viewer")
	click(menu,Browser.ACTION+83)
	check(chosen.size() == 1 and chosen[0][0] == pdf.uri and menu.collections.selected_entry.kind == "book" and platform.opened.is_empty(),"book mode keeps the volume URI without entering the comic viewer")
	chosen.clear()
	if not menu.visible: menu.toggle()
	click(menu,Browser.ACTION+80)
	check(menu.archives.opened and platform.opened == pdf.uri,"streamed pages use the document bridge")
	var entries := []
	for i in 3: entries.append({"title":"page","uri":"pdfpage://71/%d" % i,"kind":"image","pdf_page":i,"pdf_pages":3})
	menu.archives.accept_result(71,JSON.stringify({"state":"ready","session":"71","source_file":{"read_page":2},"entries":entries}))
	menu.archives.tick()
	check(chosen.size() == 1 and chosen[0][0] == "pdfpage://71/1" and chosen[0][2] == 3,"resume directly on the second page with the whole queue")
	check(chosen.size() == 1 and chosen[0][3].get("uri") == pdf.uri and chosen[0][3].get("rtl") == "RIGHT_TO_LEFT","stable history identity and series direction")
	check(platform.closed == "71" and menu.archives.entries.is_empty(),"browser releases reference after selection")
	if not menu.visible: menu.toggle()
	b.shelf._refresh_at = 1
	b.poll()
	answer(platform,b,"book_refresh",{"book":pdf.merged({"read_page":3},true)})
	check(b.view == "book_info" and b.detail.read_page == 3,"refresh updates the open book")
	b.back()
	check(b.entries[0].read_page == 3 and b.query.get("parent_id") == "s-S","back preserves the series and new progress")
	b.set_display("list")
	click(menu,Browser.ACTION+180)
	check(button(menu,Browser.SKIP_BOOK_DETAILS).node.get_child(0).text == I18n.t("Off"),"skip details defaults to Off")
	click(menu,Browser.SKIP_BOOK_DETAILS)
	check(button(menu,Browser.SKIP_BOOK_DETAILS).node.get_child(0).text == I18n.t("On"),"toggle immediately shows On")
	click(menu,Browser.ACTION+181)
	b.load_display_preferences()
	check(b.shelf.skip_details() and b.scene_view() == "list","direct reading persists alongside display preferences")
	b.server.id = "second"
	check(not b.shelf.skip_details(),"another Komga account still defaults to details")
	b.server.id = "srv"
	b.open_home(); answer(platform,b,"home",home.duplicate(true))
	click(menu,Browser.ACTION+17)
	b.action(Home.LATEST)
	check(b.view == "book_info" and not b.shelf.inspecting and b.shelf.skip_details(),"info button overrides direct reading once")
	answer(platform,b,"book_info",{"detail":book})
	b.back()
	var pending := book.merged({"ready":false,"analysis":"UNKNOWN"},true)
	b.choose({"scene":pending})
	answer(platform,b,"book_info",{"detail":pending})
	check(b.view == "book_info" and not button(menu,Browser.ACTION+80).enabled and chosen.size() == 1,"pending analysis never launches a reader")
	b.back()
	b.action(Home.LATEST)
	check(chosen.size() == 2 and chosen.back()[0] == book.uri and chosen.back()[1].ends_with(".epub"),"skip opens the text reader directly")
	if not menu.visible: menu.toggle()
	click(menu,Browser.ACTION+180)
	click(menu,Browser.SKIP_BOOK_DETAILS)
	click(menu,Browser.ACTION+181)
	b.load_display_preferences()
	check(not b.shelf.skip_details() and button(menu,Browser.ACTION+17).is_empty(),"turning off restores default and hides the override")
	b.action(Home.LATEST)
	check(b.view == "book_info" and chosen.size() == 2,"disabling direct reading restores details")
	answer(platform,b,"book_info",{"state":"error","error":"Server unavailable"})
	b.action(Browser.ACTION+12)
	check(b.view == "book_info" and b.pending.values().any(func(req): return req.action == "book_info" and req.scene_id == book.id),"retry refreshes the same book")
	answer(platform,b,"book_info",{"detail":book})
	# A single library has no tile. Only entering the account should restore the last tab.
	b.load_display_preferences()
	var account := {"server_account":b.server.duplicate(true)}
	b.choose(account)
	answer(platform,b,"home",home.duplicate(true))
	check(b.view == "scenes" and b.query.get("mode") == "series" and b.query.library_id == "L","restore series for implicit library")
	answer(platform,b,"browse",{"entries":[series],"total":1})
	click(menu,Browser.ACTION+100)
	answer(platform,b,"home",home.duplicate(true))
	check(b.view == "home","explicit Home remains available")
	var libraries := home.duplicate(true)
	libraries.library_id = ""
	libraries.libraries.append({"id":"M","title":"Comics","collection_type":"books"})
	b.choose(account)
	answer(platform,b,"home",libraries.duplicate(true))
	click(menu,b.gallery.LIBRARY+1)
	check(b.query.mode == "all" and b.query.library_id == "M","new library defaults to Books")
	answer(platform,b,"browse",{"entries":[pdf],"total":1})
	check(button(menu,Browser.ACTION+101).base_color == menu.SELECTED,"library tile lights Books")
	click(menu,Browser.ACTION+102)
	check(b.query.mode == "series" and b.query.library_id == "M","series stays within the chosen library")
	answer(platform,b,"browse",{"entries":[series],"total":1})
	check(button(menu,Browser.ACTION+102).base_color == menu.SELECTED,"series tab is highlighted")
	b.load_display_preferences()
	b.choose({"library":libraries.libraries[1]})
	check(b.query.mode == "series" and b.scene_view() == "list","series preference survives reload alongside list view")
	answer(platform,b,"browse",{"entries":[series],"total":1})
	click(menu,Browser.ACTION+101)
	answer(platform,b,"browse",{"entries":[pdf],"total":1})
	b.load_display_preferences()
	b.choose({"library":libraries.libraries[0]})
	check(b.query.mode == "series","switching M to Books does not affect L")
	b.choose({"library":libraries.libraries[1]})
	check(b.query.mode == "all","Books is remembered too")
	b.server.id = "second"
	b.choose({"library":libraries.libraries[0]})
	check(b.query.mode == "all","same library ID on a different account stays independent")
	DirAccess.remove_absolute(b.display_preferences_path)
	b.cancel(); b.clear_poster_memory()
	menu.free(); platform.free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Komga shelf checks=%d failures=%d" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

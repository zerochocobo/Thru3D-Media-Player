extends SceneTree
## The open book on its way to the system window and back: its place, type size, and the sentence read aloud.
const Main := preload("res://scripts/main.gd")
const Hybrid := preload("res://scripts/quest_hybrid.gd")
const URI := "smb://shelf/novel.epub"
var checks := 0
var failures: Array[String] = []

## Stands in for the plugin. The book has four chapters of ten sentences; the type size decides how many go on a page.
class Platform extends Object:
	signal book_ready(id: int, payload: String)
	signal book_page(id: int, page: int, path: String)
	var opened := []
	var sentences := 2
	var reads := []
	var texts := {}
	var stopped := 0
	var released := 0
	func has_java_method(method: String) -> bool: return has_method(method)
	func book_open(uri: String, style: String) -> int:
		opened.append([uri, JSON.parse_string(style)])
		sentences = 2 if int(opened[-1][1].columns) >= 20 else 1
		return opened.size()
	func book_close(_session: int) -> void: pass
	func book_render(_session: int, _page: int, _edge: int) -> bool: return true
	func pages() -> Array:
		var found := []
		for chapter in 4:
			for first in range(0, 10, sentences): found.append(range(first, first + sentences).map(func(at): return "%d/%d/0" % [chapter, at]))
		return found
	func lay() -> void:
		var all := pages()
		book_ready.emit(opened.size(), JSON.stringify({"state": "ready", "pages": all.size(), "at": all.map(func(rows): return rows[0]), "language": "zh",
			"title": "novel", "contents": [], "partial": false}))
	func book_text(_session: int, page: int) -> String:
		var rows: Array = pages()[page]
		return JSON.stringify({"blocks": range(rows.size()).map(func(id): return {"id": id, "at": rows[id], "text": "一二三四五六七八九十", "eligible": true, "hit_rect": [1, 2, 3, 4]})})
	func narration_supported() -> bool: return true
	func book_reader_begin(_epoch: int) -> bool: return true
	func book_reader_page(_epoch: int, slot: int, _session: int, page: int, _flag: bool) -> void: texts[slot] = page
	func book_reader_next(_epoch: int, _slot: int, _id: int) -> void: pass
	func comic_reader_configure(_voice: String, _language: String) -> bool: return true
	func comic_reader_read(_epoch: int, slot: int, id: int, _voice: String, _volume: float) -> bool:
		reads.append(pages()[texts[slot]][id])
		return true
	func comic_reader_status(_epoch: int, _revision: int) -> String: return JSON.stringify({"revision": 1, "speech": "speaking", "finished": 0})
	func comic_reader_stop() -> void: stopped += 1
	func comic_reader_clear() -> void: pass
	func comic_reader_release() -> void: released += 1
	func save_capability_report(_text: String) -> bool: return true

class Bridge extends Object:
	func busy() -> bool: return false
	func can_switch() -> bool: return true
	func take_film() -> String: return ""

class Pressed extends Node:
	var count := 0
	func can_switch(_menu) -> bool: return true
	func switch_mode(_menu) -> void: count += 1

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _book_switch(bar: Node) -> bool:
	bar.open("bar")
	for target in [bar.SETTINGS, bar.SECTION_BASE + bar.SECTIONS.find_custom(func(item): return item[0] == "book"), bar.SWITCH_QUEST_MODE]:
		await create_timer(0.4).timeout # it grows into place
		if not _library_ray_click(bar, target): return false
	return true

func _library_ray_click(menu: Node, target: int) -> bool:
	for button in menu._buttons:
		if int(button.target) != target or not button.enabled: continue
		var point: Vector3 = button.node.global_position
		var front: Vector3 = menu.global_basis.z.normalized()
		var origin := point + front * 0.5
		if int(menu.ray_hit(origin, -front).get("target", -1)) != target: return false
		menu.press_pointer("account_probe", origin, -front, true)
		menu.release_pointer("account_probe", origin, -front, true)
		menu.cancel_pointer("account_probe")
		return true
	return false

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var app := Main.new(); app.settings_path = "user://book_window_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false); app.input_visuals.free(); app.input_visuals = null
	var platform := Platform.new()
	app.platform_plugin = platform
	var bridge := Bridge.new()
	var hybrid := Hybrid.new(app, bridge)
	var book: Node3D = app.book
	book.font = 3
	app._open_book(URI, "novel.epub")
	check(book.platform == platform and book.can_carry(), "A book still being laid out can already go to the window")
	platform.lay()
	# Page zero stands alone. Check the two-page spread at the handoff position.
	check(book.count == 20 and not book.single and book.open_pages() == [0], "The first page opens on the right")
	book.go_to(8)
	check(book.count == 20 and book.open_pages().size() == 2, "Twenty pages, two at a time (%d)" % book.count)
	check(book.open_pages() == [7, 8], "The handoff spread contains pages seven and eight")
	var there: String = book.place_of(book.first_page())

	# There
	var sent: Dictionary = book.carried()
	check(sent.uri == URI and sent.name == "novel.epub" and sent.at == there and sent.size == 3 and sent.sizes == book.COLUMNS, "It takes its place and type size along")
	check(not sent.reading and sent.reading_at == "" and sent.speech.language == "zh" and sent.speech.speeds == book.narration.SPEEDS, "and the voice for it, silent as it is")
	check(not sent.look.has("columns") and not sent.look.has("at") and sent.look.has("paper"), "Its look says nothing of either")
	check(str(sent.light).length() == 6 and sent.remember, "How light the page is, and that its place may be kept")
	check(book.narration.start_at("1/7/0") and platform.reads == ["1/7/0"], "Read aloud from a sentence in the middle of a page %s" % [platform.reads])
	check(7 in book.open_pages() or 8 in book.open_pages(), "with its page open")
	sent = book.carried()
	check(sent.reading and sent.reading_at == "1/7/0", "The sentence being read goes along")
	check(JSON.parse_string(JSON.stringify(sent)) is Dictionary, "as plain JSON")
	var printed: String = book.title
	book.title = "novel.pdf"
	check(not book.can_carry(), "Printed pages stay here")
	book.title = printed

	# And back, in the same type size
	platform.reads = []
	hybrid.receive_book({"uri": URI, "name": "novel.epub", "at": "2/4/0", "size": 3, "speed": 4, "open": true, "reading": true, "reading_at": "2/5/0"})
	check(platform.opened.size() == 1, "The same type size needs no new pages")
	check(book._page_at("2/4/0") in book.open_pages(), "The place reached in the window is open")
	check(platform.reads == ["2/5/0"] and book.narration.on and book.narration.speed == 4, "read on from its sentence, at the speed chosen there %s" % [platform.reads])
	hybrid.receive_book({"uri": URI, "name": "novel.epub", "at": "3/0/0", "size": 3, "speed": 4, "open": true, "reading": false, "reading_at": "2/9/0"})
	check(not book.narration.on and platform.reads.size() == 1 and book._page_at("3/0/0") in book.open_pages(), "Silent there, silent here")

	# In a larger one
	hybrid.receive_book({"uri": URI, "name": "novel.epub", "at": "1/3/0", "size": 1, "speed": 4, "open": true, "reading": true, "reading_at": "1/4/0"})
	check(platform.opened.size() == 2 and str(platform.opened[1][1].at) == "1/3/0" and int(platform.opened[1][1].columns) == book.COLUMNS[1], "Another type size lays the book out again, from its place")
	check(platform.reads.size() == 1, "Nothing is read before that is done")
	platform.lay()
	check(book.count == 40 and book._page_at("1/4/0") in book.open_pages(), "Its place is found among more pages")
	check(platform.reads == ["2/5/0", "1/4/0"], "and read on %s" % [platform.reads])
	check(book.font == 1, "The size stays")

	# Nothing usable came back
	hybrid.receive_book({"uri": URI, "at": "nonsense", "open": true, "reading": true, "reading_at": "1/9/0"})
	check(platform.opened.size() == 2 and platform.reads.size() == 2, "A place that is none changes nothing")

	# It was closed in the meantime
	app._close_book_quietly()
	platform.reads = []
	hybrid.receive_book({"uri": URI, "name": "novel.epub", "at": "3/2/0", "size": 3, "speed": 2, "open": true, "reading": true, "reading_at": "3/3/0"})
	check(book.active and platform.opened.size() == 3 and str(platform.opened[2][1].at) == "3/2/0", "A closed book opens where the window left it")
	platform.lay()
	check(platform.reads == ["3/3/0"], "and is read on %s" % [platform.reads])
	app._close_book_quietly()
	hybrid.receive_book({"uri": URI, "name": "novel.epub", "at": "2/2/0", "size": 3, "speed": 2, "open": false, "reading": false})
	check(not book.active and platform.opened.size() == 3, "Closed there, it stays closed")
	app._open_book(URI, "novel.epub")
	check(str(platform.opened[3][1].at) == "2/2/0", "but knows its place next time (%s)" % str(platform.opened[3][1].at))
	app._close_book_quietly()
	hybrid.receive_book({"uri": "smb://shelf/other.epub", "name": "other.epub", "at": "2/2/0", "size": 3, "speed": 2, "open": false, "remember": false})
	check(not book._memory.has("smb://shelf/other.epub"), "One that leaves no history leaves no place either")

	# How books from the window's own list are set, and where they stopped
	book.narration.voices = {"en": "someone"}
	var desk: Dictionary = book.desk(platform)
	check(desk.size == book.font and desk.sizes == book.COLUMNS and not desk.look.has("font") and not desk.has("at") and desk.has("light"), "The look of a book not chosen yet")
	check(desk.speech.voices.en == "someone" and not str(desk.speech.voices.zh).is_empty() and desk.speech.speeds == book.narration.SPEEDS, "a voice for each language")
	check(desk.history == "all" and JSON.parse_string(JSON.stringify(desk)) is Dictionary, "and whose places may be kept")
	const Privacy := preload("res://scripts/media_privacy.gd")
	const NEW := "file:///sdcard/Books/new.txt"
	book.keep_place(NEW, "0/9/0", "new.txt")
	check(app.video.recent_files.lookup(NEW).get("book_at") == "0/9/0" and app.video.recent_files.lookup(NEW).get("kind") == "book", "A book first read in the window is in the history")
	check(book.places(10).get(NEW) == "0/9/0" and book.places(10).get(URI) == "2/2/0", "Its place goes along the next time %s" % [book.places(10)])
	Privacy.configure(Privacy.NONE)
	check(book.places(10).is_empty() and book.desk(platform).history == "none", "but none is written while nothing may be remembered")
	book.keep_place("file:///sdcard/Books/hidden.txt", "0/3/0", "hidden.txt")
	check(app.video.recent_files.lookup("file:///sdcard/Books/hidden.txt").is_empty(), "nor is a new one recorded")
	Privacy.configure(Privacy.ALL)

	# The reading settings have the way there, the ring does not
	app.book.bar.quest_hybrid = hybrid
	app._open_book(URI, "novel.epub"); platform.lay()
	book.bar.open("bar")
	check(not book.bar._buttons.any(func(b): return b.target == book.bar.SWITCH_QUEST_MODE), "Not on the ring")
	book.bar.section = "book"; book.bar.open("settings")
	var switches: Array = book.bar._buttons.filter(func(b): return b.target == book.bar.SWITCH_QUEST_MODE)
	check(switches.size() == 1 and switches[0].enabled, "The page about the book offers the window")
	for other in book.bar._buttons:
		if not switches.is_empty() and other.target != book.bar.SWITCH_QUEST_MODE: check(not other.rect.intersects(switches[0].rect), "clear of button %d" % other.target)
	# Exercise the reading controls through the same rays as a controller.
	book.bar.section = "look"; book.bar.dismiss()
	var pressed := Pressed.new(); book.bar.quest_hybrid = pressed
	check(await _book_switch(book.bar) and pressed.count == 1, "Pressed from the ring, through the reading settings (%d)" % pressed.count)
	book.bar.quest_hybrid = hybrid; pressed.free()
	book.bar.section = "book"; book.bar.open("settings")
	book.title = "novel.pdf"; book.bar.refresh()
	check(not book.bar._buttons.any(func(b): return b.target == book.bar.SWITCH_QUEST_MODE), "not for printed pages")
	book.title = "novel.epub"
	book.bar.section = "look"
	app._close_book_quietly()

	DirAccess.remove_absolute(ProjectSettings.globalize_path(app.settings_path))
	hybrid.free(); app.free(); platform.free(); bridge.free()
	print("Book window: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: printerr("FAIL: " + failure)
	quit(0 if failures.is_empty() else 1)

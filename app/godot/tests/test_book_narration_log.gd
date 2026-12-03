extends SceneTree
## What read-aloud leaves in the diagnostic log while it works: a window of how long each paragraph
## kept the listener waiting, so a "it stutters" report can be told from one with nothing wrong.
const BookNarration := preload("res://scripts/book_narration.gd")
var checks := 0
var failures: Array[String] = []

## Stands in for the plugin's reading voice: the test says what it reports.
class Voice extends Object:
	var speech := "idle"
	var finished := 0
	var first_audio_ms := -1
	var warm := true
	var reads := 0
	func narration_supported() -> bool: return true
	func book_text(_session: int, _page: int) -> String:
		var rows := []
		for id in 4: rows.append({"id": id, "text": "一二三四五六七八九十", "eligible": true})
		return JSON.stringify({"blocks": rows})
	func book_reader_begin(_epoch: int) -> bool: return true
	func book_reader_page(_epoch: int, _slot: int, _session: int, _page: int, _flag: bool) -> void: pass
	func book_reader_next(_epoch: int, _slot: int, _id: int) -> void: pass
	func comic_reader_configure(_voice: String, _language: String) -> bool: return true
	func comic_reader_read(_epoch: int, _slot: int, _id: int, _voice: String, _volume: float) -> bool:
		reads += 1
		return true
	func comic_reader_status(_epoch: int, _revision: int) -> String:
		return JSON.stringify({"revision": reads, "speech": speech, "finished": finished, "first_audio_ms": first_audio_ms,
			"warm_hit": warm, "ready_audio": 3})
	func comic_reader_stop() -> void: pass
	func comic_reader_clear() -> void: pass

## Stands in for the open book: twelve pages, none turned by hand.
class Book extends Node3D:
	var platform: Object
	var session := 5
	var count := 12
	var active := true
	var page := 0
	var single := true
	var layout_shift := 0
	var info := {"language": "zh"}
	var _turn := {}
	var _riffle := {}
	func open_pages() -> Array: return [page]
	func first_page() -> int: return page
	func show_reading(_page: int, _rect: Array) -> void: pass
	func tell(_message: String) -> void: pass
	func tell_partial() -> void: pass
	func partial() -> bool: return false
	func _step() -> int: return 1
	func turn(direction: int) -> bool:
		page += direction
		return true
	func _refresh_bar() -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _events(name: String) -> Array:
	var found := []
	var file := FileAccess.open(DiagnosticLog.path, FileAccess.READ)
	while file and not file.eof_reached():
		var line := file.get_line()
		var entry: Variant = JSON.parse_string(line) if not line.is_empty() else null
		if entry is Dictionary and entry.get("event", "") == name: found.append(entry.details)
	return found

## Lets the voice's 100 ms poll come round.
func _poll(narration: RefCounted) -> void:
	narration._poll_at = 0
	narration.tick()

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	DiagnosticLog.path = "user://diagnostics/book_narration_log_%d.jsonl" % Time.get_ticks_usec()
	DiagnosticLog.rotated_path = DiagnosticLog.path + ".1"
	var voice := Voice.new()
	var book := Book.new(); book.platform = voice
	root.add_child(book)
	var narration := BookNarration.new(book)
	check(narration.start(), "Reading starts on the stand-in book")

	# Paragraphs read one after another, the third one cold and slow to make its first sound.
	for i in BookNarration.WINDOW_PARAGRAPHS:
		voice.speech = "speaking"; voice.warm = i != 2; voice.first_audio_ms = 2400 if i == 2 else 120
		_poll(narration)
		voice.finished += 1; voice.speech = "idle"
		_poll(narration)
	var windows := _events("book_narration_window")
	check(windows.size() == 1, "Ten paragraphs read make one window record, not ten")
	if windows.size() == 1:
		var w: Dictionary = windows[0]
		check(int(w.paragraphs) == 10 and int(w.chars) == 100, "The window counts its paragraphs and their length")
		check(int(w.wait_max_ms) == 2400 and int(w.slow) == 1 and int(w.cold) == 1, "The slow, unprepared paragraph shows in the window")
		check(int(w.wait_avg_ms) == (9 * 120 + 2400) / 10, "The wait is averaged over the paragraphs read")
		check(int(w.retries) == 0 and str(w.voice) != "" and not w.has("text"), "No retries, the voice named, and no words of the book")

	# Stopping part-way writes what there is.
	voice.speech = "speaking"; voice.first_audio_ms = 90; voice.warm = true
	_poll(narration)
	voice.finished += 1; voice.speech = "idle"
	_poll(narration)
	narration.stop()
	windows = _events("book_narration_window")
	check(windows.size() == 2 and int(windows[1].paragraphs) == 1, "Stopping records the paragraphs read since the last window")
	narration.stop()
	check(_events("book_narration_window").size() == 2, "Stopping again adds nothing")

	# Hearing one paragraph to try a voice is not reading.
	check(narration.preview(), "A voice can be tried")
	voice.speech = "speaking"; _poll(narration)
	voice.finished += 1; voice.speech = "idle"; _poll(narration)
	check(_events("book_narration_window").size() == 2, "Trying a voice leaves no window")

	DirAccess.remove_absolute(ProjectSettings.globalize_path(DiagnosticLog.path))
	book.free(); voice.free()
	if failures.is_empty(): print("BOOK_NARRATION_LOG_OK checks=%d" % checks)
	else:
		for failure in failures: printerr("FAIL: " + failure)
	quit(0 if failures.is_empty() else 1)

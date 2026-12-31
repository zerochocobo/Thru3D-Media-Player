extends RefCounted
## Reads the open book aloud from the page being read: paragraph after paragraph through the shared
## reading voice, turning the leaf when the voice reaches the next page. The pages give their own text;
## nothing is recognised from pixels. Any page the reader turns to by hand is where reading carries on.

const Methods := preload("res://scripts/platform_methods.gd")
const Narration := preload("res://scripts/narration_settings.gd")
const Memory := preload("res://scripts/file_narration_memory.gd")
## Reading speeds offered, as multiples of the voice's own pace.
const SPEEDS := [0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.8]
const DEFAULT_SPEED := 2
const POLL_MS := 100
## Above every other epoch the shared reader is given: photo comics count up from 1.
const EPOCH_BASE := 1 << 40

var reader: Node3D
var on := false
var speed := DEFAULT_SPEED
## The voice per language the books are written in.
var voices := {}
## Logical page being read, and its blocks [{"id", "text", "hit_rect", ...}].
var cursor := -1
var blocks: Array = []
var index := 0
var _epoch := EPOCH_BASE
var _finished := -1
var _poll_at := 0
var _revision := -1
## What the shared voice last reported ("preparing", "speaking", "idle", "error"), for diagnosis.
var speech_state := ""
## The language read from the book's own words: an EPUB's declared language is often wrong.
var _language := ""
var _language_for := 0
## The reader's page after our own turn; any other change is the reader's and reading follows it.
var _expect := -1
var _configured := ""
var _waiting := false
## When the voice last went quiet while a paragraph was due: losing audio focus (a system sound,
## a screenshot) cancels the utterance without finishing it, and the paragraph is read again.
var _quiet_since := 0
const QUIET_RETRY_MS := 2000
## A paragraph the voice cannot get through (a synthesis error, no sound at all, stuck preparing) is
## tried this many times, then passed over: one bad paragraph must not end an hour of reading.
const ATTEMPTS := 3
## Paragraphs passed over in a row before reading gives up: then the voice itself is not working.
const SKIP_LIMIT := 3
## Still preparing this long after being handed a paragraph: the voice is stuck, not slow.
const STALL_MS := 20000
var _attempts := 0
var _skipped := 0
var _spoken_at := 0
## The last status from the voice, for the diagnostic log.
var _status := {}
## How reading has gone since the last "book_narration_window" record: a log from a reader who heard
## it stutter must show whether the voice kept up, not only the paragraphs that failed outright.
const WINDOW_PARAGRAPHS := 10
const WINDOW_MS := 60000
## Silent this long after being handed a paragraph is a pause the listener hears.
const SLOW_WAIT_MS := 1500
var _window := {}
var _window_at := 0
var _heard_at := 0
var _session := 0
var _layout := 0
## Reading one paragraph only, to hear the chosen voice: stops by itself when it is done.
var audition := false
## The reader's own cloned voices, [{"id", "name"}], as the app's voice manager lists them.
var personal_voices: Callable

func _init(owner: Node3D) -> void:
	reader = owner

## The reading voice's downloads, as the app keeps them; null where they came with the app.
var models: Narration.Models

## The card of the download still missing, or empty: nothing can be read aloud before it is here.
func lacking() -> Dictionary:
	if models == null: return {}
	var card := models.card(Narration.Models.READING)
	return {} if card.state in ["ready", "remove"] else card

func supported() -> bool:
	var platform: Object = reader.platform
	return is_instance_valid(platform) and Methods.supports(platform, "book_reader_begin") and Methods.supports(platform, "book_text") \
		and Methods.supports(platform, "narration_supported") and platform.narration_supported() and not reader.info.get("fixed", false)

func restore(settings: ConfigFile) -> void:
	speed = clampi(int(settings.get_value("book", "speech_speed", DEFAULT_SPEED)), 0, SPEEDS.size() - 1)
	voices = {}
	for lang in Narration.VOICES:
		var saved := str(settings.get_value("book", "voice_" + lang, ""))
		if saved in Narration.VOICES[lang] or Memory.valid_custom_voice(saved): voices[lang] = saved

func store(settings: ConfigFile) -> void:
	settings.set_value("book", "speech_speed", speed)
	for lang in voices: settings.set_value("book", "voice_" + lang, voices[lang])

func language() -> String:
	if not _language.is_empty(): return _language
	var lang := str(reader.info.get("language", "zh"))
	return lang if Narration.VOICES.has(lang) else "zh"

## Kana make Japanese; Han characters without them Chinese; otherwise English.
static func detect(text: String) -> String:
	var han := 0; var kana := 0; var latin := 0
	for i in mini(text.length(), 600):
		var code := text.unicode_at(i)
		if (code >= 0x3040 and code <= 0x30FF): kana += 1
		elif code >= 0x4E00 and code <= 0x9FFF: han += 1
		elif (code >= 0x41 and code <= 0x5A) or (code >= 0x61 and code <= 0x7A): latin += 1
	if kana > 3: return "ja"
	if han * 3 > latin: return "zh"
	return "en" if latin > 0 else ""

func voice() -> String:
	var lang := language()
	return str(voices.get(lang, Narration.VOICES[lang][0]))

## The cloned voices there are now (the list arrives a moment after it is first asked for).
func cloned() -> Array:
	var listed: Variant = personal_voices.call() if personal_voices.is_valid() else []
	return (listed as Array).filter(func(item): return item is Dictionary and Memory.valid_custom_voice(str(item.get("id", "")))) if listed is Array else []

## A preset of the book's language, or one of the reader's own cloned voices (they speak any language).
func set_voice(value: String) -> void:
	if not (value in Narration.VOICES[language()] or Memory.valid_custom_voice(value)): return
	voices[language()] = value
	_restart_if_on()

## Reads the first paragraph of the open page in the chosen voice, then stops; pressed again, stops.
func preview() -> bool:
	if on:
		if audition: stop(); return true
		return false
	audition = start()
	return audition

func set_speed(value: int) -> void:
	speed = clampi(value, 0, SPEEDS.size() - 1)
	_restart_if_on()

func _restart_if_on() -> void:
	if on:
		_configured = ""
		if audition: stop(); preview()
		else: start(cursor)

func _configure() -> bool:
	var platform: Object = reader.platform
	var identity := "%s/%s/%s" % [voice(), language(), SPEEDS[speed]]
	if identity == _configured: return true
	if Methods.supports(platform, "comic_reader_speech_enabled"): platform.comic_reader_speech_enabled(true)
	if Methods.supports(platform, "comic_reader_speed"): platform.comic_reader_speed(float(SPEEDS[speed]))
	# The language comes from the words themselves; the pages carry the book's declared one.
	if not platform.comic_reader_configure(voice(), language()):
		# A cloned voice deleted since it was chosen: the book's own preset reads instead.
		if not voice() in Narration.VOICES[language()]:
			voices.erase(language())
			return _configure()
		return false
	_configured = identity
	return true

## Starts reading at [page] (the first open page by default).
## [paragraph] picks up partway down the page (the one being spoken when the pages were renumbered).
func start(page: int = -1, paragraph: int = 0) -> bool:
	if not supported() or reader.count <= 0 or reader.session <= 0:
		reader.tell("Read aloud is not available for this book"); return false
	stop(false)
	_learn_language(reader.first_page() if page < 0 else page)
	if not _configure():
		reader.tell("Read aloud is not available for this book"); return false
	_epoch += 1
	if not reader.platform.book_reader_begin(_epoch):
		reader.tell("Read aloud is not available for this book"); return false
	on = true; _session = reader.session; _layout = reader.count; _revision = -1
	# Utterances finish counting from here; the voice's count runs on across books.
	var status: Variant = JSON.parse_string(str(reader.platform.comic_reader_status(_epoch, -1)))
	_finished = int(status.get("finished", 0)) if status is Dictionary else 0
	_expect = reader.page
	_load(reader.first_page() if page < 0 else page, paragraph)
	return true

## Sampled once per opened book, from the pages where reading begins.
func _learn_language(first: int) -> void:
	if _language_for == reader.session: return
	_language_for = reader.session
	var sample := ""
	for at in range(first, mini(first + 3, reader.count)):
		for row in _rows(at): sample += str(row.get("text", ""))
	_language = detect(sample)

## Reads on from the sentence at [at] ("chapter/block/character"), wherever this layout has it.
func start_at(at: String) -> bool:
	var page: int = reader._page_at(at)
	# The end of a sentence that runs over the leaf is read with the page before it.
	if _rows(page - 1).any(func(row): return str(row.get("at", "")) == at): page -= 1
	var rows := _rows(page)
	var paragraph := 0
	for i in rows.size():
		if rows[i].has("at") and not reader._before(at, str(rows[i].at)): paragraph = i
	# The window may have had two pages open where this shows one.
	var seen := page + (1 if paragraph < rows.size() and rows[paragraph].get("next", false) else 0)
	if not seen in reader.open_pages(): reader.go_to(seen)
	return start(page, paragraph)

## The sentence being read, as [start_at] takes it, or "".
func place() -> String:
	return str(blocks[index].get("at", "")) if on and not audition and index < blocks.size() else ""

## What the system window needs to read this book as it is read here (WindowBook.Speech), or null.
func desk(platform: Object) -> Variant:
	if not is_instance_valid(platform) or not Methods.supports(platform, "narration_supported") or not platform.narration_supported(): return null
	var chosen := {}
	for lang in Narration.VOICES: chosen[lang] = str(voices.get(lang, Narration.VOICES[lang][0]))
	return {"voices": chosen, "speeds": SPEEDS, "speed": speed}

func carried() -> Variant:
	if not supported() or reader.session <= 0 or reader.count <= 0: return null
	_learn_language(reader.first_page())
	return {"voice": voice(), "language": language(), "speeds": SPEEDS, "speed": speed}

func stop(release: bool = true) -> void:
	var was := on
	_flush_window()
	on = false; cursor = -1; blocks = []; index = 0; _waiting = false; audition = false; _attempts = 0; _skipped = 0
	reader.show_reading(-1, [])
	var platform: Object = reader.platform
	if was and is_instance_valid(platform) and Methods.supports(platform, "comic_reader_stop"): platform.comic_reader_stop()
	if release and was and is_instance_valid(platform) and Methods.supports(platform, "comic_reader_clear"): platform.comic_reader_clear()

func _rows(page: int) -> Array:
	if page < 0 or page >= reader.count: return []
	var parsed: Variant = JSON.parse_string(str(reader.platform.book_text(reader.session, page)))
	if not parsed is Dictionary: return []
	return (parsed.get("blocks", []) as Array).filter(func(row): return row is Dictionary and row.get("eligible", false))

## Hands the page being read and the one after it to the voice, then reads its first paragraph.
func _load(page: int, paragraph: int = 0) -> void:
	cursor = page
	blocks = _rows(page)
	index = clampi(paragraph, 0, maxi(blocks.size() - 1, 0))
	var platform: Object = reader.platform
	platform.book_reader_page(_epoch, 0, reader.session, page, false)
	if page + 1 < reader.count: platform.book_reader_page(_epoch, 1, reader.session, page + 1, false)
	_speak()

func _speak() -> void:
	if index >= blocks.size(): _next_page(); return
	var row: Dictionary = blocks[index]
	if not reader.platform.comic_reader_read(_epoch, 0, int(row.id), voice(), 1.0):
		_log("book_narration_stop", "rejected"); stop(); reader.tell("Read aloud could not start"); return
	_waiting = true; _quiet_since = 0; _spoken_at = Time.get_ticks_msec(); _heard_at = 0
	# The words carried over from the page just read are on the next page: the leaf turns as the voice
	# reaches them, not after the sentence has ended there.
	var over: bool = row.get("next", false) and cursor + 1 < reader.count
	if over and not _shown(cursor + 1): _turn_ahead()
	# The next utterance is synthesised while this one plays.
	if index + 1 < blocks.size(): reader.platform.book_reader_next(_epoch, 0, int(blocks[index + 1].id))
	elif cursor + 1 < reader.count:
		var ahead := _rows(cursor + 1)
		if not ahead.is_empty(): reader.platform.book_reader_next(_epoch, 1, int(ahead[0].id))
	reader.show_reading(cursor + (1 if over else 0), row.get("hit_rect", []))

## Whether [page] is open, or is where the leaf now in the air will open the book.
func _shown(page: int) -> bool:
	if page in reader.open_pages(): return true
	if reader._turn.is_empty() or not reader._turn.get("commit", true): return false
	var to := int(reader._turn.get("to", -1))
	return page == to or (not reader.single and page == to - 1)

## Turns the leaf for the voice; what the reader sees next is its own turn, not one by hand.
func _turn_ahead() -> bool:
	if not reader.turn(1): return false
	_expect = reader.page + reader._step() if reader._turn.is_empty() else int(reader._turn.get("to", reader.page))
	return true

func _next_page() -> void:
	var next := cursor + 1
	if next >= reader.count:
		if reader.partial(): reader.tell_partial()
		else: reader.tell("The end of the book")
		stop(); return
	# The voice has reached a page that is not open: turn the leaf, and read on as it falls.
	if not _shown(next) and not _turn_ahead(): _log("book_narration_stop", "turn"); stop(); return
	_load(next)

func tick() -> void:
	if not on: return
	if not reader.active or reader.session != _session: stop(); return
	# A fuller layout replaced the first chapter's: the same words have new page numbers. Read on from
	# the paragraph being spoken, now on its renumbered page. (Checked first: the renumbering moves the
	# open page too, which is not a turn by hand.)
	if reader.count != _layout:
		_layout = reader.count
		var at := index
		start(clampi(cursor + reader.layout_shift, 0, reader.count - 1), at)
		return
	# The reader turned or leapt by hand: read on from where they are now.
	if reader._turn.is_empty() and reader._riffle.is_empty() and reader.page != _expect:
		_expect = reader.page
		if not cursor in reader.open_pages(): start(); return
	var now := Time.get_ticks_msec()
	if now < _poll_at: return
	_poll_at = now + POLL_MS
	# Passing the revision already seen keeps the page blocks out of every poll.
	var status: Variant = JSON.parse_string(str(reader.platform.comic_reader_status(_epoch, _revision)))
	if not status is Dictionary: return
	_revision = int(status.get("revision", _revision))
	_status = status
	speech_state = str(status.get("speech", ""))
	var finished := int(status.get("finished", 0))
	if _waiting and _heard_at == 0 and speech_state == "speaking": _heard_at = now
	if _waiting and finished > _finished:
		_measure(status, now)
		_finished = finished; _waiting = false; _attempts = 0; _skipped = 0
		if audition: stop(); reader._refresh_bar(); return
		index += 1
		_speak()
		return
	if speech_state == "error":
		if not _waiting or audition: stop(); reader.tell("Read aloud could not start"); return
		_retry("error", finished); return
	if _waiting and speech_state == "preparing" and now - _spoken_at > STALL_MS:
		_retry("stalled", finished); return
	if _waiting and speech_state == "idle":
		# Losing audio focus cancels an utterance unfinished; so does a paragraph that makes no sound.
		if _quiet_since == 0: _quiet_since = now
		elif now - _quiet_since > QUIET_RETRY_MS: _retry("quiet", finished)
	else:
		_quiet_since = 0

## The paragraph did not get read: try it again, and after a few tries read on from the next one.
func _retry(reason: String, finished: int) -> void:
	_finished = finished; _attempts += 1
	if _window.is_empty(): _window_at = _spoken_at
	_window["retries"] = int(_window.get("retries", 0)) + 1
	if _attempts < ATTEMPTS:
		_log("book_narration_retry", reason); _speak(); return
	_attempts = 0; _skipped += 1
	if _skipped >= SKIP_LIMIT:
		_log("book_narration_stop", reason); stop(); reader.tell("Read aloud could not start"); return
	_log("book_narration_skip", reason)
	index += 1
	_speak()

## One paragraph read to its end: how long the listener waited for its first sound, whether it had
## been synthesised ahead, and how long it took against its length.
func _measure(status: Dictionary, now: int) -> void:
	if audition: return
	if _window.is_empty(): _window_at = _spoken_at
	var wait := int(status.get("first_audio_ms", -1))
	if wait < 0: wait = (_heard_at if _heard_at > 0 else now) - _spoken_at
	var text := str((blocks[index] as Dictionary).get("text", "")) if index < blocks.size() and blocks[index] is Dictionary else ""
	_window["paragraphs"] = int(_window.get("paragraphs", 0)) + 1
	_window["chars"] = int(_window.get("chars", 0)) + text.length()
	_window["wait_ms"] = int(_window.get("wait_ms", 0)) + wait
	_window["wait_max_ms"] = maxi(int(_window.get("wait_max_ms", 0)), wait)
	if wait > SLOW_WAIT_MS: _window["slow"] = int(_window.get("slow", 0)) + 1
	if not bool(status.get("warm_hit", true)): _window["cold"] = int(_window.get("cold", 0)) + 1
	_window["read_ms"] = int(_window.get("read_ms", 0)) + now - _spoken_at
	if int(_window.paragraphs) >= WINDOW_PARAGRAPHS or now - _window_at >= WINDOW_MS: _flush_window()

func _flush_window() -> void:
	if int(_window.get("paragraphs", 0)) <= 0 and int(_window.get("retries", 0)) <= 0: _window = {}; return
	var count := maxi(int(_window.get("paragraphs", 0)), 1)
	DiagnosticLog.record("book_narration_window", {"page": cursor, "paragraphs": int(_window.get("paragraphs", 0)),
		"chars": int(_window.get("chars", 0)), "window_ms": Time.get_ticks_msec() - _window_at,
		"read_ms": int(_window.get("read_ms", 0)), "wait_avg_ms": int(_window.get("wait_ms", 0)) / count,
		"wait_max_ms": int(_window.get("wait_max_ms", 0)), "slow": int(_window.get("slow", 0)),
		"cold": int(_window.get("cold", 0)), "retries": int(_window.get("retries", 0)),
		"runaways": int(_status.get("speech_runaways", -1)),
		"ready_audio": int(_status.get("ready_audio", -1)), "language": language() if on else "",
		"voice": ("custom" if voice().begins_with("custom:") else voice()) if on else "", "speed": SPEEDS[speed]})
	_window = {}

## Where and why reading faltered. The words themselves stay out of the log: only their size and how
## many of them are letters, which tells a paragraph of dashes or symbols from an ordinary one.
func _log(event: String, reason: String) -> void:
	var text := str((blocks[index] as Dictionary).get("text", "")) if index >= 0 and index < blocks.size() and blocks[index] is Dictionary else ""
	var letters := 0
	for i in text.length():
		var code := text.unicode_at(i)
		if (code >= 0x30 and code <= 0x39) or (code >= 0x41 and code <= 0x5A) or (code >= 0x61 and code <= 0x7A) or code >= 0x3040: letters += 1
	DiagnosticLog.record(event, {"reason": reason, "page": cursor, "paragraph": index, "paragraphs": blocks.size(),
		"attempt": _attempts, "skipped": _skipped, "chars": text.length(), "letters": letters, "language": language(),
		"voice": "custom" if voice().begins_with("custom:") else voice(), "speed": SPEEDS[speed], "speech": speech_state,
		"speech_error": str(_status.get("speech_error", "")), "preparation_error": str(_status.get("preparation_error", ""))})

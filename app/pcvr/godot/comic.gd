extends Node
## Comic pages on Windows: the page reader's process, the words of each bubble and which of them
## the voice prepares. Same rules as the headset's ComicReaderController. Nothing reaches the disk.
const Voice := preload("res://pcvr/comic_voice.gd")
const Narration := preload("res://scripts/narration_settings.gd")
const LANGUAGES := ["zh","en","ja","de","es","fr","it","hu","ko","ru","fa","ar","pl","pt","cs","da","sv","el","tr"]
const GREETINGS := {"zh":"你好，现在开始朗读漫画。","en":"Hello. Let's read this comic.","ja":"こんにちは。漫画を読みましょう。"}
const KEPT := 4 # Pages remembered by their pixels, never by their address.
const SECTIONS := 32 # Of a strip or of the pages around the reader, as ComicSpeechRouting has it.
const PAGE_MS := 120000
var document := 0
var revision := 0
var state := "idle"
var pages := {}
var keys := {}
var requested := {}
var sections := false # Many small pages come and go, and the player says which words come next.
var stamps := {} # The revision each page came with.
var known := {}
var known_order := []
var speaking := true
var voice := ""
var language := "auto"
var mode := ""
var target := "" # Speech language of a translated page. The original is never read instead of it.
var translated := {}
var speech := Voice.new()
var hovered := ""
var _child := {}
var _task: Thread
var _started := 0
var _job := {}
var _waiting := []
var _lock := Mutex.new() # For "sent" and "dropped" of the running job.
var _useful := 0 # The document that turned out to need the running job.
var _list: Variant = null # What can be read aloud, until a page, its words or the voice change.

static func program() -> String:
	return preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Comic.exe")

func _ready() -> void:
	speech.changed.connect(_touch)

func _touch() -> void: revision += 1

func configure(selected: String,wanted: String) -> bool:
	if not Narration.VOICES.values().any(func(row: Array) -> bool: return selected in row) or (wanted!="auto" and wanted not in LANGUAGES): return false
	if voice==selected and language==wanted: return true
	voice = selected
	language = wanted
	_list = null
	speech.clear()
	_prepare_pages()
	return true

func translation_mode(value: String,wanted: String) -> bool:
	if not wanted.is_empty() and wanted not in LANGUAGES: return false
	if value==mode and wanted==target: return true
	mode = value
	target = wanted
	translated.clear()
	_list = null
	speech.clear()
	_touch()
	_prepare_pages()
	return true

func translations(epoch: int,version: String,json: String) -> bool:
	if target.is_empty() or epoch!=document or version!=mode: return false
	var rows: Variant = JSON.parse_string(json)
	if not rows is Array: return false
	var next := {}
	for row: Variant in rows:
		if not row is Dictionary: return false
		var words := str(row.get("text","")).strip_edges()
		var place := Vector2i(int(row.get("page",-1)),int(row.get("id",-1)))
		if place.x not in range(_places()) or place.y<0 or words.is_empty() or words.length()>2000 or next.has(place): return false
		next[place] = words
	translated = next
	_list = null
	_touch()
	_prepare_pages()
	return true

func speech_enabled(value: bool) -> void:
	if speaking==value: return
	speaking = value
	if value: _prepare_pages()
	else: speech.clear(true)
	_touch()

## The words, language and identity of one bubble, or nothing when it cannot be read.
func _request(page: int,block: int) -> Dictionary:
	for row: Dictionary in pages.get(page,{}).get("blocks",[]):
		if int(row.get("id",-1))!=block or not row.get("eligible",false): continue
		var words := str(row.text)
		var spoken := original_language(language,str(row.language),words)
		var suffix := ""
		if not target.is_empty():
			words = translated.get(Vector2i(page,block),"")
			spoken = target
			suffix = ":"+target+":"+words.sha256_text()
		if words.is_empty(): return {}
		return {"key":":".join([keys.get(page,""),str(block),voice,spoken])+suffix,"text":words,"language":spoken,"voice":voice}
	return {}

## One kana is enough evidence for Japanese in a short reply.
static func original_language(selected: String,detected: String,words: String) -> String:
	if selected!="auto": return selected
	for i in words.length():
		var c := words.unicode_at(i)
		if (c>=0x3041 and c<=0x3096) or (c>=0x30a1 and c<=0x30fa) or (c>=0xff66 and c<=0xff9d and c!=0xff70): return "ja"
	return detected

func _requests() -> Array:
	if _list==null: _list = _collect()
	return _list

func _collect() -> Array:
	var result := []
	var order := pages.keys()
	order.sort()
	for page: int in order:
		for row: Dictionary in pages[page].get("blocks",[]):
			var item := _request(page,int(row.get("id",-1)))
			if not item.is_empty(): result.append(item)
	return result

func _prepare_pages() -> void:
	if not speaking or document<=0 or voice.is_empty() or sections: return
	for item: Dictionary in _requests().slice(0,8): speech.prepare(item,false)

func warm() -> void:
	if _child.is_empty() and not _task: _recognise({})

func _places() -> int: return SECTIONS if sections else 2

func begin(epoch: int,many := false) -> bool:
	if epoch<=0 or not FileAccess.file_exists(program()): return false
	speech.stop()
	_leave()
	document = epoch
	sections = many
	state = "recognizing"
	_touch()
	warm()
	return true

## A section that is far away by now; its place may be given to another.
func forget(epoch: int,index: int) -> bool:
	if not sections or epoch!=document: return false
	requested.erase(index)
	keys.erase(index)
	stamps.erase(index)
	for place: Vector2i in translated.keys():
		if place.x==index: translated.erase(place)
	_list = null
	return pages.erase(index)

func _leave() -> void:
	document = 0
	stamps.clear()
	speech.retain()
	_waiting.clear()
	pages.clear()
	keys.clear()
	requested.clear()
	translated.clear()
	_list = null
	hovered = ""

func page(epoch: int,index: int,width: int,height: int,rgb: PackedByteArray,ahead := false) -> bool:
	if epoch<=0 or epoch!=document or index not in range(_places()) or width<16 or width>1600 or height<16 or height>1600 or rgb.size()!=width*height*3: return false
	if not ahead:
		if requested.has(index): return false
		requested[index] = true
	_waiting.append({"epoch":epoch,"index":index,"width":width,"height":height,"rgb":rgb,"ahead":ahead,"sent":false,"dropped":false})
	return true

func prepare(epoch: int,index: int,block: int) -> bool:
	if not speaking or voice.is_empty() or epoch!=document: return false
	var item := _request(index,block)
	if item.is_empty(): return false
	hovered = item.key
	speech.hover_at = Time.get_ticks_msec()
	speech.prepare(item,true)
	return true

## Prepared behind what is being read.
func queue(epoch: int,index: int,block: int) -> bool:
	if not speaking or voice.is_empty() or epoch!=document: return false
	var item := _request(index,block)
	if not item.is_empty(): speech.prepare(item,false)
	return not item.is_empty()

func read(epoch: int,index: int,block: int,selected: String,volume: float) -> bool:
	if not speaking or epoch!=document or selected!=voice or not is_finite(volume) or volume<=0 or volume>1: return false
	var item := _request(index,block)
	if item.is_empty(): return false
	if item.key!=hovered: speech.hover_at = Time.get_ticks_msec()
	speech.read(self,item,volume)
	return true

func preview(selected: String,wanted: String,volume: float) -> bool:
	if not configure(selected,wanted) or not is_finite(volume) or volume<=0 or volume>1: return false
	var spoken := "zh" if wanted=="auto" else wanted
	speech.read(self,{"key":"preview:"+selected+":"+spoken,"text":GREETINGS.get(spoken,GREETINGS.en),"language":spoken,"voice":selected},volume)
	return true

func status(epoch: int,seen: int) -> String:
	var result := {"epoch":document,"revision":revision,"state":state,"speech":speech.state,"finished":speech.finished,"speech_error":speech.problem,
		"ready_audio":_requests().filter(func(item: Dictionary) -> bool: return speech.ready(item.key)).size(),
		"first_audio_ms":speech.first_ms,"hover_audio_ms":speech.hover_ms,"warm_hit":speech.warm_hit}
	if epoch==document and seen!=revision:
		var list := []
		var order := pages.keys()
		order.sort()
		for index: int in order:
			if sections and int(stamps.get(index,0))<=seen: continue
			list.append({"page":index,"page_size":pages[index].get("page_size",[]),"blocks":pages[index].get("blocks",[]),"state":pages[index].get("state","error")})
		result.pages = list
	return JSON.stringify(result)

func stop() -> void: speech.stop()

func clear() -> void:
	speech.stop()
	_leave()
	state = "idle"
	_touch()

func release() -> void:
	clear()
	known.clear()
	known_order.clear()
	speech.clear(true)
	_end()

func _end() -> void:
	var pid := int(_child.get("pid",0))
	if pid>0 and OS.is_process_running(pid): preload("res://pcvr/children.gd").end(pid)
	if _task: _task.wait_to_finish()
	_task = null
	_job = {}
	_child = {}

## An empty job only starts the process, which loads its models while the page is still being drawn.
func _recognise(job: Dictionary) -> void:
	if _child.is_empty():
		_child = preload("res://pcvr/children.gd").start(program(),[])
		if _child.is_empty():
			_failed(job)
			return
	if job.is_empty(): return
	_job = job
	_useful = 0
	_started = Time.get_ticks_msec()
	_task = Thread.new()
	if _task.start(_exchange.bind(_child.stdio,job,known.duplicate()))!=OK:
		_task = null
		_failed(job)

func _exchange(pipe: FileAccess,job: Dictionary,seen: Dictionary) -> Dictionary:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update((str(job.width)+":"+str(job.height)+":").to_ascii_buffer())
	digest.update(job.rgb)
	var key := digest.finish().hex_encode()
	if seen.has(key): return {"key":key,"page":seen[key]}
	var size := PackedByteArray()
	size.resize(12)
	size.encode_u32(0,job.width)
	size.encode_u32(4,job.height)
	size.encode_u32(8,int(job.ahead))
	if _dropped(job): return {"dropped":true}
	if not pipe.store_buffer(size) or not pipe.store_buffer(job.rgb): return {}
	if _dropped(job,true): _give_up(pipe)
	var header := pipe.get_buffer(4)
	var length := header.decode_u32(0) if header.size()==4 else 0
	if length<1 or length>=16777216: return {}
	var body := pipe.get_buffer(length)
	var value: Variant = JSON.parse_string(body.get_string_from_utf8()) if body.size()==length else null
	if not value is Dictionary: return {}
	if str(value.get("error",""))=="cancelled": return {"dropped":true}
	# Raw lines and the engine's own measurements stay here.
	return {"key":key,"page":{"page_size":value.get("page_size",[]),"blocks":value.get("blocks",[]),"state":value.get("state","error")}}

func _dropped(job: Dictionary,sent := false) -> bool:
	_lock.lock()
	if sent: job.sent = true
	var result: bool = job.dropped
	_lock.unlock()
	return result

## Three zeros, understood at any time except in the middle of a page.
static func _give_up(pipe: FileAccess) -> void:
	var nothing := PackedByteArray()
	nothing.resize(12)
	pipe.store_buffer(nothing)

## A page that was turned over gives way to the one on screen, unless it is that very page, read
## ahead or shown once more. With nothing on screen only a page read ahead may still be of use.
func _give_way() -> void:
	if (_job.epoch==document and not _job.ahead) or (document>0 and _useful==document) or _dropped(_job): return
	if document<=0:
		if _job.ahead: return
	else:
		var wanted := _waiting.filter(func(row: Dictionary) -> bool: return row.epoch==document and not row.ahead)
		if wanted.is_empty(): return
		if wanted.any(func(row: Dictionary) -> bool: return row.width==_job.width and row.height==_job.height and row.rgb==_job.rgb):
			_useful = document
			return
	_lock.lock()
	_job.dropped = true
	var sent: bool = _job.sent
	_lock.unlock()
	if sent: _give_up(_child.stdio) # Otherwise the thread sees it before or right after sending.

func _failed(job: Dictionary) -> void:
	if job.is_empty() or job.epoch!=document or job.ahead: return
	pages[job.index] = {"state":"error"}
	_list = null
	state = "unavailable"
	_touch()
	stamps[job.index] = revision

func _process(_delta: float) -> void:
	speech.advance(self)
	if _task:
		if _task.is_alive():
			if Time.get_ticks_msec()-_started<PAGE_MS:
				_give_way()
				return
			preload("res://pcvr/children.gd").end(int(_child.pid))
		var result: Dictionary = _task.wait_to_finish()
		_task = null
		var job := _job
		_job = {}
		if result.is_empty():
			_end()
			_failed(job)
		elif not result.has("dropped"): _recognised(job,result)
	while not _task and not _waiting.is_empty():
		var next: Dictionary = _waiting.pop_front()
		if next.epoch==document: _recognise(next)

func _recognised(job: Dictionary,result: Dictionary) -> void:
	if result.page.state=="ready":
		known_order.erase(result.key)
		known[result.key] = result.page
		known_order.append(result.key)
		while known_order.size()>(SECTIONS if sections else KEPT): known.erase(known_order.pop_front())
	if job.epoch!=document: return
	if not job.ahead:
		keys[job.index] = result.key
		pages[job.index] = result.page
		_list = null
		state = "ready" if result.page.state=="ready" else "unavailable"
		_touch()
		stamps[job.index] = revision
		_prepare_pages()
	elif speaking and target.is_empty() and not voice.is_empty():
		var rows: Array = result.page.blocks.filter(func(row: Dictionary) -> bool: return row.get("eligible",false))
		for row: Dictionary in rows.slice(0,4):
			var spoken := original_language(language,str(row.language),str(row.text))
			speech.prepare({"key":":".join([result.key,str(int(row.id)),voice,spoken]),"text":str(row.text),"language":spoken,"voice":voice},false)

func _exit_tree() -> void:
	release()

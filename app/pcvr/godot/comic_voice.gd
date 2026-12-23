extends "res://pcvr/read_aloud.gd"
## Speech for comic bubbles. The page's bubbles are spoken into memory ahead of time, one piece
## after another. A bubble pointed at goes first as soon as the piece in progress is finished.
signal changed
const LIMIT := 24*1024*1024 # About two minutes of speech.
var bubbles := {}
var order := []
var working := {} # The bubble the voice or its text preparation is busy with.
var reading := ""
var at := 0
var gain := 1.0
var asked_at := 0
var hover_at := 0
var first_ms := -1
var hover_ms := -1
var warm_hit := false

func _init() -> void: state = "idle"

func prepare(item: Dictionary,urgent: bool) -> void:
	var bubble: Dictionary = bubbles.get(item.key,{})
	if bubble.is_empty():
		bubble = item.duplicate()
		bubble.merge({"cues":null,"streams":[],"bytes":0,"complete":false})
		bubbles[item.key] = bubble
		order.append(item.key)
	bubble.used = Time.get_ticks_msec()
	if urgent and not bubble.complete:
		order.erase(item.key)
		order.push_front(item.key)

func ready(key: String) -> bool: return bubbles.get(key,{}).get("complete",false)

func read(owner: Node,item: Dictionary,volume: float) -> void:
	stop()
	asked_at = Time.get_ticks_msec()
	first_ms = -1
	hover_ms = -1
	problem = ""
	warm_hit = ready(item.key)
	reading = item.key
	at = 0
	gain = volume
	prepare(item,true)
	_say("preparing")
	_next(owner)

func _say(value: String) -> void:
	if state==value: return
	state = value
	changed.emit()

## Silence now. What has been prepared stays.
func stop() -> void:
	reading = ""
	if is_instance_valid(audio): audio.stop()
	_say("idle")

## A page turn keeps finished speech and gives up the rest.
func retain() -> void:
	for key: String in bubbles.keys():
		if not bubbles[key].complete: bubbles.erase(key)
	order.clear()

func clear(release := false) -> void:
	stop()
	bubbles.clear()
	order.clear()
	working = {}
	if plan.thread or release: plan.close()
	if release: engine.stop()
	else: engine.invalidate()
	changed.emit()

## A page turned away and back starts its bubbles afresh. An old answer must not reach the new ones.
func _current() -> bool: return not working.is_empty() and is_same(bubbles.get(working.key),working)

func _fail(key: String,why: String) -> void:
	bubbles.erase(key)
	order.erase(key)
	if key==reading:
		problem = why
		reading = ""
		_say("error")
	changed.emit()

func _room(bytes: int,keep: String) -> void:
	var total := bytes
	for bubble: Dictionary in bubbles.values(): total += bubble.bytes
	while total>LIMIT:
		var oldest := ""
		for key: String in bubbles:
			if key in [keep,reading] or not bubbles[key].complete: continue
			if oldest.is_empty() or bubbles[key].used<bubbles[oldest].used: oldest = key
		if oldest.is_empty(): return
		total -= bubbles[oldest].bytes
		bubbles.erase(oldest)

func advance(owner: Node) -> void:
	if plan.thread:
		var reply: Variant = plan.poll()
		if reply==null: return
		if _current():
			if reply.get("cues",[]).is_empty(): _fail(working.key,"plan")
			else: working.cues = voiced(reply)
		working = {}
	if engine.busy():
		var result := engine.poll()
		if engine.busy(): return
		if _current() and not result.is_empty(): _spoken(owner,working.key,result)
		working = {}
	if order.is_empty(): return
	var key: String = order.front()
	var bubble: Dictionary = bubbles[key]
	if bubble.cues==null:
		if plan.begin({"op":"comic_speech","text":bubble.text,"language":bubble.language,"voice":bubble.voice,
			"folder":preload("res://pcvr/voice_helper.gd").folder()}): working = bubble
		else: _fail(key,"plan")
		return
	var cue: Dictionary = bubble.cues.front()
	var request: Dictionary = cue.attempts.pop_front()
	request.merge({"text":cue.text,"voice":cue.voice})
	if cue.has("codes"): request.codes = cue.codes
	if engine.send("moss",JSON.stringify(request).to_utf8_buffer(),0,0): working = bubble
	else: _fail(key,"launch")

func _spoken(owner: Node,key: String,result: Dictionary) -> void:
	var bubble: Dictionary = bubbles[key]
	var cue: Dictionary = bubble.cues.front()
	var pcm: PackedByteArray = result.get("data",PackedByteArray())
	if pcm.is_empty() or pcm.size()%4!=0:
		if result.has("error") or cue.attempts.is_empty(): _fail(key,"pipe" if result.has("error") else "synthesis")
		return
	_room(pcm.size(),key)
	var stream := AudioStreamWAV.new()
	stream.mix_rate = 48000
	stream.stereo = true
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.data = pcm
	bubble.streams.append(stream)
	bubble.bytes += pcm.size()
	bubble.cues.pop_front()
	if bubble.cues.is_empty():
		bubble.complete = true
		order.erase(key)
		changed.emit()
	if key==reading and not (is_instance_valid(audio) and audio.playing): _next(owner)

func _next(owner: Node) -> void:
	if reading.is_empty() or not owner.is_inside_tree(): return
	var bubble: Dictionary = bubbles.get(reading,{})
	if at>=bubble.get("streams",[]).size():
		if bubble.get("complete",false):
			reading = ""
			finished += 1
			_say("idle")
			changed.emit()
		return
	if not is_instance_valid(audio):
		audio = AudioStreamPlayer.new()
		owner.add_child(audio)
		audio.tree_exiting.connect(_release_bus,CONNECT_ONE_SHOT)
		audio.finished.connect(_next.bind(owner))
	audio.stream = bubble.streams[at]
	at += 1
	_tempo(audio.stream.get_length(),INF)
	audio.volume_linear = gain
	audio.play()
	if at==1:
		var now := Time.get_ticks_msec()
		first_ms = now-asked_at
		hover_ms = now-hover_at
	_say("speaking")

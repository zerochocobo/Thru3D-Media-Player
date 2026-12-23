extends Node
## Voices of the user's own on Windows. The shared panels send the headset's requests and read its states:
## one desk serves the film being watched, the other the voice manager of the library. The rules and the
## saved voices are the Kotlin of the headset, the audio work is Thru3D-Voice.exe, and the narration
## engine speaks. Nothing waits on this thread, and one request at a time gives up the one before.
const Helper := preload("res://pcvr/voice_helper.gd")
const Services := preload("res://pcvr/services.gd")
const Speaker := preload("res://pcvr/read_aloud.gd")
const Pdf := preload("res://pcvr/pdf.gd")
const OPERATIONS := ["list","open","open_source","mode","scan","manual","trim","candidates","original","clone","save","rename","delete","preview","stop","close"]
const AT_WORK := ["preparing","extracting","encoding","model_verifying","model_loading","generating","playing_original","playing_clone"]
const CAPTIONS := ["subrip","ass","ssa","webvtt","mov_text","text","sami","microdvd","subviewer","ttml"]
const KEPT := ["voice_list","voice_save","voice_rename","voice_delete"] # Carried out even when the panel moved on.
const PAGE := 32 # Caption samples added at a time, as on the headset.
const REST_MS := 60000

var video: Node
var film := Desk.new(self)
var library := Desk.new(self)
var session := 0
var voices := []
var voices_revision := 0
var _plan := Services.new()
var _asked := [] # [desk, its token, packet, callback]
var _leaving := [] # Helpers given up, until their threads are back.
var _speaker := Speaker.new()
var _original: AudioStreamPlayer
var _heard_by: Desk
var _finished := 0
var _used := 0

static func supported() -> bool:
	return FileAccess.file_exists(Helper.program()) and Speaker.supported()

func _ready() -> void: set_process(false)

func mpv_voice_clone_request(id: int,raw: String) -> bool:
	if id<=0 or id!=video.media.session_id: return false
	_same_film()
	return film.request(raw)

func mpv_voice_clone_status(id: int) -> String:
	_same_film()
	return film.status() if id==session else "{}"

func narration_voice_manager_request(raw: String) -> bool: return library.request(raw)
func narration_voice_manager_status() -> String: return library.status()

func _same_film() -> void:
	if session==video.media.session_id: return
	session = video.media.session_id
	film.leave()

func wake() -> void:
	_used = Time.get_ticks_msec()
	set_process(true)

func ask(desk: Desk,op: String,packet: Dictionary,done: Callable) -> void:
	_asked.append([desk,desk.token,packet.merged({"op":"voice_"+op,"folder":Helper.folder(),"operation":desk.state.get("operation","")}),done])
	wake()

func retire(helper: RefCounted) -> void:
	helper.stop()
	_leaving.append(helper)

func _process(_delta: float) -> void:
	_same_film()
	_leaving = _leaving.filter(func(helper): return not helper.gone())
	_serve()
	film.tick()
	library.tick()
	_sound()
	if film.idle() and library.idle() and _asked.is_empty() and _leaving.is_empty() and not _heard_by:
		if not (film.state.opened or library.state.opened) and Time.get_ticks_msec()-_used>REST_MS: _rest()
	else: _used = Time.get_ticks_msec()

## The panels are closed. The next request starts these again.
func _rest() -> void:
	_plan.close()
	var reader: RefCounted = video.read_aloud
	if reader.session==0 and not reader.preview and not reader.lent: reader.engine.stop()
	set_process(false)

func _serve() -> void:
	if _plan.thread:
		var reply: Variant = _plan.poll()
		if reply==null: return
		_answer(_asked.pop_front(),reply)
	while not _plan.thread and not _asked.is_empty():
		var row: Array = _asked.front()
		if row[0].token!=row[1] and row[2].op not in KEPT: _asked.pop_front()
		elif not _plan.begin(row[2]): _answer(_asked.pop_front(),{})

func know(found: Array) -> void:
	if voices_revision==0 or voices!=found: voices_revision += 1
	voices = found
	film.state.voices_ready = true
	library.state.voices_ready = true

func _answer(row: Array,reply: Dictionary) -> void:
	if reply.has("voices"): know(reply.voices)
	var desk: Desk = row[0]
	if desk.token!=row[1]: return
	if reply.is_empty(): reply = {"failed":"prepare_failed","detail":"internal","message":"Unable to prepare voice. Try another sample."}
	if reply.has("failed"): desk.refuse(reply)
	else: row[3].call(reply)

func gain(original := false) -> float:
	var heard := 1.0 if video.system_volume.supported() else 0.0 if video.audio_muted else float(video.audio_volume)*0.01
	return clampf(heard*(1.0 if original else video.narration.volume*0.01),0,1)

func play(desk: Desk,wav: PackedByteArray) -> void:
	_quiet()
	_heard_by = desk
	var stream := AudioStreamWAV.new()
	stream.mix_rate = 48000
	stream.stereo = true
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.data = wav.slice(44)
	if not is_instance_valid(_original):
		_original = AudioStreamPlayer.new()
		add_child(_original)
	_original.stream = stream
	_original.volume_linear = gain(true)
	_original.play()

func speak(desk: Desk,reply: Dictionary) -> void:
	_quiet()
	_heard_by = desk
	_speaker.engine = video.read_aloud.lend(true)
	_speaker.pending = Speaker.voiced(reply)
	_speaker.continuous = true
	_speaker.state = "preparing"
	_finished = _speaker.finished

func _quiet() -> void:
	if _heard_by: _heard_by.hushed()
	silence(_heard_by)

func silence(desk: Desk) -> void:
	if not desk or _heard_by!=desk: return
	_heard_by = null
	if is_instance_valid(_original):
		_original.stop()
		_original.stream = null
	if _speaker.state!="off":
		_speaker.reset()
		video.read_aloud.lend(false)

func _sound() -> void:
	if not _heard_by: return
	var desk := _heard_by
	# Watching again, or taking the headset off, ends an audition.
	if video._suspended or (video.media.session_id>0 and video.requested_play):
		_quiet()
		return
	if _speaker.state=="off":
		_original.volume_linear = gain(true)
		if not _original.playing:
			silence(desk)
			desk.played()
		return
	_speaker.tick_reader(self,gain())
	if _speaker.state=="error":
		var loading: bool = _speaker.problem=="launch" or not _speaker.engine.verified
		silence(desk)
		desk.fail("model_loading" if loading else "generating","voice_synthesis_failed")
		return
	if _speaker.finished!=_finished:
		silence(desk)
		desk.played()
		return
	var speaking: bool = is_instance_valid(_speaker.audio) and _speaker.audio.playing
	desk.phase("playing_clone" if speaking else "generating" if _speaker.engine.verified else "model_loading")

func stop() -> void:
	film.leave()
	library.leave()
	_asked.clear()
	_plan.close()
	for helper in _leaving: helper.gone(true)
	_leaving.clear()
	set_process(false)

func _exit_tree() -> void: stop()

class Desk extends RefCounted:
	var lab: Node
	var token := 0
	var state := {"state":"idle","revision":0,"opened":false,"voices_ready":true}
	var rows := []
	var params := {}
	var uri := ""
	var place: Helper.Place
	var clip := {} # The prepared sample: its row, recording, codes, and whether its clone has been heard.
	var next := 0.0
	var _locating: Helper.Place
	var _located := Callable()
	var _ticket := 0
	var _job := {} # {helper, stage, limit, each, done}

	func _init(owner: Node) -> void: lab = owner

	func publish(values: Dictionary) -> void:
		state.merge(values,true)
		state.revision += 1

	func phase(value: String) -> void:
		if state.state!=value: publish({"state":value,"error":"","error_code":"","error_detail":""})

	func status() -> String:
		var said := state.duplicate()
		# Both desks always show the same voices, whichever of them changed one.
		if lab.voices_revision>0: said.merge({"voices":lab.voices,"voices_revision":lab.voices_revision},true)
		return JSON.stringify(said)

	func idle() -> bool: return _job.is_empty() and not _locating

	## The second press stops, even when the panel still shows the state before.
	func _operation(q: Dictionary) -> String:
		var op := str(q.get("operation",""))
		if op not in ["original","clone","preview"] or op!=state.get("operation","") or state.state not in AT_WORK: return op
		var same: bool = q.get("id","")==state.preview_id if op=="preview" else q.get("key","")==state.active_key
		return "stop" if same else op

	func cancel() -> void:
		token += 1
		if _ticket and is_instance_valid(lab.video.sources): lab.video.sources.cancel_prepare(_ticket)
		_ticket = 0
		if _locating: lab.retire(_locating.helper)
		_locating = null
		if not _job.is_empty(): lab.retire(_job.helper)
		_job = {}
		lab.silence(self)

	## The film changed or the player closes: nothing of the old request may reach the new one.
	func leave() -> void:
		cancel()
		_forget()
		publish({"state":"idle","opened":false,"operation":"","ready_key":""})

	func _forget() -> void:
		clip = {}
		place = null
		uri = ""
		params = {}
		_rows([])
		publish({"source_ready":false,"audio_options":[]})

	func _rows(found: Array) -> void:
		rows = found
		publish({"candidates":rows})

	func request(raw: String) -> bool:
		if raw.length()>8192: return false
		var q: Variant = JSON.parse_string(raw)
		if not q is Dictionary: return false
		var op := _operation(q)
		if op not in OPERATIONS: return false
		cancel()
		lab.wake()
		if op in ["open","open_source","mode","scan","manual"] or (op=="candidates" and (q.has("start") or q.get("all",false))): _rows([])
		if op in ["open","open_source"]: publish({"opened":true,"source_ready":false})
		var starting := {"operation":op,"active_key":str(q.get("key","")),"preview_id":str(q.get("id","")),"notice":"","played_frames":0,
			"state":"pausing" if op=="open" else "saving" if op in ["save","rename","delete"] else "preparing","error":"","error_code":"","error_detail":""}
		if op in ["open","open_source","mode","scan","manual","trim","candidates"]:
			clip = {}
			starting.ready_key = ""
		publish(starting)
		match op:
			"list":
				# Every film asks for the voices. Only the manager's own look goes to the disk again.
				if not DirAccess.dir_exists_absolute(Helper.folder()): lab.know([])
				if lab.voices_revision>0 and (lab.voices.is_empty() or not q.get("pause",false)): phase("ready")
				else:
					publish({"voices_ready":false})
					lab.ask(self,"list",{},func(_reply): phase("ready"))
			"open":
				_forget()
				params = q
				if lab.video._dvd: fail("probing","voice_input_unavailable")
				else: _locate(lab.video.local_uri,_captions.bind(maxf(0,float(q.get("position",0))-20),true) if q.get("mode","subtitles")=="subtitles" else _audio)
			"open_source":
				_forget()
				params = q
				_locate(str(q.get("uri","")),_audio)
			"mode":
				params.mode = str(q.get("mode","speech"))
				_with_place(_captions.bind(0.0,true) if params.mode=="subtitles" else _audio)
			"scan": _with_place(_scan.bind(q))
			"manual": _with_place(_manual.bind(q))
			"trim":
				lab.ask(self,"trim",{"rows":rows,"key":q.get("key",""),"start":q.get("start"),"end":q.get("end")},func(reply):
					_rows(reply.candidates)
					phase("ready"))
			"candidates":
				if q.has("audio_id"): params.audio_id = q.audio_id
				_with_place(_captions.bind(0.0 if q.get("all",false) else float(q.get("start",next)),q.get("all",false) or q.has("start")))
			"original","clone": _with_place(_render.bind(str(q.get("key","")),op=="clone"))
			"save":
				if not clip.get("heard",false) or q.get("key","")!=clip.key: fail("saving","voice_unavailable")
				else: lab.ask(self,"save",{"name":q.get("name",""),"wav":Marshalls.raw_to_base64(clip.wav),"codes":Marshalls.raw_to_base64(clip.codes)},func(reply):
					publish({"saved":reply.saved,"save_request":int(q.get("request",0)),"state":"saved"}))
			"rename": lab.ask(self,"rename",{"id":q.get("id",""),"name":q.get("name","")},func(_reply): phase("ready"))
			"delete": lab.ask(self,"delete",{"id":q.get("id","")},func(_reply): publish({"deleted":q.id,"state":"ready"}))
			"preview": _speak({"voice":q.get("id",""),"language":q.get("language","zh")})
			"stop": phase("ready")
			"close":
				_forget()
				publish({"opened":false,"state":"idle","ready_key":""})
		return true

	func fail(stage: String,word: String) -> void:
		lab.ask(self,"failed",{"stage":stage,"word":word},Callable())

	func refuse(reply: Dictionary) -> void:
		cancel()
		if state.get("operation","")=="open_source": place = null
		publish({"state":"error","error":reply.message,"error_code":reply.failed,"error_detail":reply.detail})

	func hushed() -> void: phase("ready")

	func played() -> void:
		if state.operation=="clone":
			clip.heard = true
			publish({"ready_key":clip.key})
		phase("ready")

	func _with_place(then: Callable) -> void:
		if place: then.call()
		else: fail("probing","voice_input_unavailable")

	## Where the recording can be read, and its audio tracks.
	func _locate(address: String,then: Callable) -> void:
		uri = address
		_located = then
		_locating = Helper.Place.new()
		phase("probing")
		var path := Pdf.local_path(uri)
		if not path.is_empty():
			var place_now := _locating
			if not place_now.helper.begin({"op":"probe","file":path}): fail("probing","voice_unavailable")
			else: place_now.where = {"file":path}
			return
		var sources: Variant = lab.video.sources
		if is_instance_valid(sources): _ticket = sources.prepare(uri,-1,_resolved.bind(token),true,0,_locating)
		if _ticket<=0: fail("probing","voice_input_unavailable")

	func _resolved(found: Variant,asked: int) -> void:
		if asked!=token: return
		_ticket = 0
		_settle(found!=null)

	func _settle(good: bool) -> void:
		var found := _locating
		_locating = null
		if not good or not found.facts.has("audio_tracks"):
			found.helper.stop()
			fail("probing",found.helper.word if not found.helper.word.is_empty() else "voice_input_unavailable")
			return
		place = found
		_located.call()

	## A step of the helper. When the address ran out it is looked up again, and the step repeated once.
	func _run(packet: Dictionary,stage: String,limit: int,each: Callable,done: Callable,again := Callable(),wav := PackedByteArray()) -> void:
		var helper := Helper.new()
		_job = {"helper":helper,"stage":stage,"limit":limit,"each":each,"done":done,"again":again}
		if not helper.begin(packet.merged(place.where) if wav.is_empty() else packet,wav):
			_job = {}
			fail(stage,"voice_unavailable")

	func tick() -> void:
		if _locating and not _ticket and not _locating.helper.busy():
			_locating.helper.gone()
			for row: Array in _locating.helper.take():
				var reply: Variant = JSON.parse_string(row[1].get_string_from_utf8())
				if reply is Dictionary: _locating.facts = reply
			_settle(_locating.helper.word.is_empty())
		elif _locating and not _ticket and Time.get_ticks_msec()-_locating.helper.heard>40000:
			lab.retire(_locating.helper)
			_locating = null
			fail("probing","voice_timeout")
		if _job.is_empty(): return
		var job := _job
		var over: bool = not job.helper.busy()
		var said: Array = job.helper.take()
		if not said.is_empty(): job.each.call(said)
		if not is_same(job,_job): return
		if over:
			_job = {}
			job.helper.gone()
			if job.helper.word.is_empty(): job.done.call()
			elif job.helper.word=="voice_input_network" and place.where.has("url") and job.again.is_valid(): _locate(uri,job.again)
			else: fail(job.stage,job.helper.word)
		elif Time.get_ticks_msec()-job.helper.heard>job.limit:
			_job = {}
			lab.retire(job.helper)
			fail(job.stage,"voice_timeout")

	func _tracks() -> Dictionary: return {"audio_tracks":place.facts.audio_tracks,"audio_track_id":str(lab.video.audio_track_id) if self==lab.film else ""}

	func _duration() -> float: return maxf(0,float(place.facts.get("duration",0)))

	func _pick(wanted: Variant,then: Callable) -> void:
		lab.ask(self,"track",{"audio_id":int(wanted),"details":_tracks()},func(reply):
			params.audio_id = int(reply.track.id)
			then.call(reply.track))

	func _audio() -> void:
		_pick(params.get("audio_id",0),func(track):
			params.mode = "speech"
			publish({"source_ready":true,"mode":"speech","audio_options":place.facts.audio_tracks,"audio_id":int(track.id),"duration":_duration(),
				"eof":false,"ready_key":"","state":"ready"}))

	func _manual(q: Dictionary) -> void:
		_pick(q.get("audio_id",params.get("audio_id",0)),func(track):
			params.language = str(q.get("language",params.get("language","zh")))
			lab.ask(self,"manual",{"start":q.get("start"),"end":q.get("end"),"track":int(track.id),"duration":_duration()},func(reply):
				_rows(reply.candidates)
				publish({"audio_id":int(track.id),"mode":"manual","state":"ready"})))

	func _scan(q: Dictionary,last := false) -> void:
		_pick(q.get("audio_id",params.get("audio_id",0)),func(track):
			params.language = str(q.get("language",params.get("language","zh")))
			publish({"mode":"speech","audio_id":int(track.id),"scan_start":q.get("start"),"scan_end":q.get("end"),"next":q.get("start"),"eof":false})
			lab.ask(self,"scan",{"start":q.get("start"),"end":q.get("end"),"track":int(track.id),"duration":_duration()},func(_ready):
				phase("model_verifying")
				_run({"op":"scan","index":int(track.stream_index),"start":q.start,"end":q.end},"scanning",45000,_frames,_nothing,Callable() if last else _scan.bind(q,true))))

	func _nothing() -> void: pass

	func _frames(said: Array) -> void:
		phase("scanning")
		lab.ask(self,"frames",{"frames":said.map(func(row): return Marshalls.raw_to_base64(row[1]))},func(reply):
			_rows(reply.candidates)
			publish({"next":reply.next,"eof":reply.eof})
			if reply.eof:
				phase("ready")
				if rows.is_empty(): publish({"notice":"No suitable clips found. Try another range."}))

	## Samples from subtitle lines, a page at a time from the asked position on.
	func _captions(start: float,replace: bool) -> void:
		var id := int(params.get("subtitle_id",0))
		var tracks: Array = lab.video._captions.tracks
		var at := tracks.find_custom(func(track): return int(track.id)==id)
		if at<0 or str(tracks[at].get("codec","")) not in CAPTIONS:
			fail("reading","voice_subtitles_required")
			return
		phase("reading")
		_pick(params.get("audio_id",0),_captioned.bind(id,tracks[at].get("external",false),start,replace))

	func _captioned(track: Dictionary,id: int,external: bool,start: float,replace: bool,last := false) -> void:
		if replace: _rows([])
		publish({"mode":"subtitles","source_ready":true,"duration":_duration(),"audio_options":place.facts.audio_tracks,"audio_id":int(track.id),"eof":false})
		var wanted := rows.size()+PAGE
		if not external:
			_run({"op":"subtitles","index":id-1,"start":start},"reading",20000,_batches.bind(wanted,Time.get_ticks_msec()+30000),_nothing,
				Callable() if last else _captioned.bind(track,id,external,start,replace,true))
			return
		var lines := []
		for row: Array in lab.video._captions._events.get(id,[]):
			if row[1]>start*1000: lines.append({"start":row[0]*0.001,"end":row[1]*0.001,"text":row[2]})
		if lines.is_empty(): _read_to(INF,true)
		else: lab.ask(self,"captions",{"cues":lines,"line":int(params.get("line",0))},_loaded.bind(wanted))

	func _loaded(reply: Dictionary,wanted: int) -> void:
		var more := _add(reply.candidates,wanted)
		_read_to(rows.back().end if more else INF,not more)

	func _batches(said: Array,wanted: int,until: int) -> void:
		for row: Array in said:
			var batch: Variant = JSON.parse_string(row[1].get_string_from_utf8())
			if batch is Dictionary: lab.ask(self,"captions",{"cues":batch.get("cues",[]),"line":int(params.get("line",0))},_batch.bind(batch,wanted,until))

	func _batch(reply: Dictionary,batch: Dictionary,wanted: int,until: int) -> void:
		var more := _add(reply.candidates,wanted)
		next = rows.back().end if more else float(batch.get("to",0))
		publish({"next":next})
		var over: bool = batch.get("last",false)
		if not (more or over or Time.get_ticks_msec()>until): return
		cancel() # Batches still on their way belong to the next page.
		_read_to(next,over and not more)

	## True when this page is full and more was found.
	func _add(found: Array,most: int) -> bool:
		var known := {}
		for row in rows: known[row.key] = true
		var all := rows.duplicate()
		var more := false
		for row in found:
			if known.has(row.key): continue
			if all.size()>=most:
				more = true
				break
			all.append(row)
		_rows(all)
		return more

	func _read_to(seconds: float,all: bool) -> void:
		next = seconds if is_finite(seconds) else 0.0
		publish({"next":next,"eof":all})
		if rows.is_empty(): refuse({"failed":"no_candidates" if all else "no_candidates_in_range","detail":"",
			"message":"This video has no subtitles suitable for a 3–10 second voice sample." if all else "No suitable samples found yet. Continue searching."})
		else: phase("ready")

	func _render(key: String,clone: bool,last := false) -> void:
		var at := rows.find_custom(func(row): return row.key==key)
		if at<0:
			fail("preparing","voice_candidate_missing")
			return
		var row: Dictionary = rows[at]
		if clip.get("key","")==key:
			publish({"ready_key":key if clip.heard else ""})
			_prepared(clone,row)
			return
		clip = {}
		publish({"ready_key":""})
		var chosen: Array = place.facts.audio_tracks.filter(func(track): return int(track.id)==int(params.get("audio_id",0)))
		if chosen.is_empty():
			fail("extracting","voice_audio_required")
			return
		# Subtitle lines follow the picture. Sound moved against it for watching is moved back.
		var shift := 0.0
		if row.get("timing","")!="audio":
			shift = float(params.get("subtitle_delay",0))-float(params.get("audio_delays",{}).get(str(int(chosen[0].id)),0))
		if row.start+shift<0:
			fail("extracting","voice_invalid_range")
			return
		phase("extracting")
		var cut := {}
		var prepared := func(reply):
			clip = {"key":key,"wav":Marshalls.base64_to_raw(reply.wav),"codes":PackedByteArray(),"heard":false}
			publish(reply.levels)
			if row.get("timing","")=="audio": row.waveform = reply.waveform
			_prepared(clone,row)
		var heard := func(said):
			for part: Array in said: cut["dialogue" if part[0]==Helper.DIALOGUE else "wav"] = Marshalls.raw_to_base64(part[1])
		var done := func():
			phase("preparing")
			lab.ask(self,"sample",cut.merged({"stage":"preparing"}),prepared)
		_run({"op":"extract","index":int(chosen[0].stream_index),"start":row.start+shift,"end":row.end+shift},"extracting",45000,heard,done,
			Callable() if last else _render.bind(key,clone,true))

	func _prepared(clone: bool,row: Dictionary) -> void:
		if not clone:
			if lab.gain(true)<=0:
				fail("playing_original","voice_preview_muted")
				return
			var frames: int = (clip.wav.size()-44)/4
			publish({"preview_frames":frames})
			lab.play(self,clip.wav)
			phase("playing_original")
			return
		var words := {"voice":clip.get("voice",""),"language":str(params.get("language","zh"))}
		if row.get("timing","")!="audio": words.text = row.text
		if not clip.codes.is_empty():
			_speak(words)
			return
		phase("encoding")
		_run({"op":"encode"},"encoding",60000,func(said): clip.codes = said.back()[1],_encoded.bind(words),Callable(),clip.wav)

	func _encoded(words: Dictionary) -> void:
		var name := Crypto.new().generate_random_bytes(16).hex_encode()
		clip.voice = "custom:%s-%s-%s-%s-%s"%[name.substr(0,8),name.substr(8,4),name.substr(12,4),name.substr(16,4),name.substr(20,12)]
		words.voice = clip.voice
		_speak(words)

	func _speak(words: Dictionary) -> void:
		if lab.gain()<=0:
			fail("generating","voice_preview_muted")
			return
		if not clip.is_empty() and words.voice==clip.get("voice",""): words.codes = Marshalls.raw_to_base64(clip.codes)
		phase("generating" if lab.video.read_aloud.engine.verified else "model_loading")
		lab.ask(self,"lines",words.merged({"stage":"generating"}),func(reply): lab.speak(self,reply))

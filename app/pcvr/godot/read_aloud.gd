extends RefCounted
## The shared NarrationSettings supplies track, voice, language and per-file
## settings. NarrationPolicy merges simultaneous cues, selects authored lines,
## normalizes numbers and splits sentences. The playback clock is FFmpeg's.
const Worker := preload("res://pcvr/inference.gd")
const Plan := preload("res://pcvr/services.gd")
var plan := Plan.new()
var engine := Worker.new()
var audio: AudioStreamPlayer
var pending := []
var prepared := []
var active := {}
var config := {}
var state := "off"
var session := 0
var _speech_bus := ""
var _pitch: AudioEffectPitchShift
var scan_at := -1
var scanned := {}
var duck := 1.0
var applied := 1.0
var finished := 0
var preview := false
var continuous := false
var speed := 1.0
var generation := 0
var problem := ""
var report := {}
var audition_source := []
# Trying out a cloned voice borrows the engine, so the model is never loaded twice. Subtitles wait.
var lent := false

static func supported() -> bool:
	return FileAccess.file_exists(Worker.program().get_base_dir().path_join("Thru3D-Speech.exe")) and FileAccess.file_exists(Plan.program())

func set_mpv_narration(id: int,payload: String) -> bool:
	var options: Variant = JSON.parse_string(payload)
	if id<=0 or not options is Dictionary: return false
	if session!=id or config!=options:
		reset(not options.enabled)
		session = id
		config = options
	return true

func lend(value: bool) -> Worker:
	if value!=lent:
		if value: reset()
		lent = value
		engine.invalidate()
		signature = []
	return engine

func reset(release := false) -> void:
	if is_instance_valid(audio):
		audio.stop()
		audio.stream = null
	if release:
		plan.close()
		if not lent: engine.stop()
		session = 0
		config = {}
	else:
		if plan.thread: plan.close()
		if not lent: engine.invalidate()
	pending.clear()
	prepared.clear()
	active.clear()
	scanned.clear()
	scan_at = -1
	duck = 1.0
	preview = false
	continuous = false
	state = "off"
	report = {}
	problem = ""
	generation += 1

func _plan(events: Array,voice: String,language: String,line: int) -> bool:
	if events.is_empty() or plan.thread: return false
	return plan.begin({"op":"speech","voice":voice,"language":language,"events":events,"line":line,"folder":preload("res://pcvr/voice_helper.gd").folder()})

## A voice of the user's own is spoken from its codes, sent once beside the lines.
static func voiced(reply: Dictionary) -> Array:
	var cues: Array = reply.get("cues",[])
	if reply.has("codes"):
		for cue: Dictionary in cues: cue.codes = reply.codes
	return cues

func speak(words: String,voice: String,language: String,audition := false) -> bool:
	reset()
	continuous = true
	preview = audition
	state = "preparing"
	return _plan([{"text":words,"start":0,"end":10}],voice,language,0)

func audition(video: Node,voice: String,language: String) -> bool:
	if preview:
		reset()
		return true
	if language.is_empty() or video.cast_token or video._suspended or video.media.session_id<=0: return false
	var text := str(video.dual_subtitles.state.text if video.narration.source_secondary else video.subtitles.text)
	if text.is_empty(): return false
	video.pause_for_voice_clone()
	audition_source = _tracks(video)
	speed = 1.0
	return speak(text,voice,language,true)

func _tracks(video: Node) -> Array:
	return [video.media.session_id,video.subtitles.requested_track,video.dual_subtitles.state.requested_track,
		video._caption_epoch,video.narration.selected_voice(),video.narration.resolved_language()]

func _advance(time: int) -> void:
	if plan.thread:
		var response: Variant = plan.poll()
		if response!=null:
			if not response.has("cues"):
				problem = "plan"
				state = "error"
			elif response.get("line_missing",false): state = "line_missing"
			else:
				if state=="line_missing": state = "ready"
				pending.append_array(voiced(response))
	if engine.busy():
		var result := engine.poll()
		if not result.is_empty() and not active.is_empty():
			var pcm: PackedByteArray = result.get("data",PackedByteArray())
			if pcm.size()>0 and pcm.size()%4==0:
				if continuous or active.end*1000>time:
					var stream := AudioStreamWAV.new()
					stream.mix_rate = 48000
					stream.stereo = true
					stream.format = AudioStreamWAV.FORMAT_16_BITS
					stream.data = pcm
					active.stream = stream
					prepared.append(active)
			elif not result.has("error") and not active.get("attempts",[]).is_empty() and (continuous or active.end*1000>time):
				pending.push_front(active)
			else:
				problem = "pipe" if result.has("error") else "synthesis"
				state = "error"
			active = {}
	if not engine.busy() and prepared.size()<3:
		while not pending.is_empty():
			active = pending.pop_front()
			if not continuous and active.end*1000<=time:
				active = {}
				continue
			if not active.get("attempts",[]).is_empty():
				active.merge(active.attempts.pop_front(),true)
			if not engine.send("moss",JSON.stringify(active).to_utf8_buffer(),0,generation):
				problem = "launch"
				active = {}
				state = "error"
			break

func _release_bus() -> void:
	if _speech_bus.is_empty(): return
	var index := AudioServer.get_bus_index(_speech_bus)
	if index>0: AudioServer.remove_bus(index)
	_speech_bus = ""
	_pitch = null

func _tempo(seconds: float,remaining: float) -> void:
	# NarrationPolicy.fittedTempo in Android uses wall-clock time and a 1.8x cap.
	# The pitch compensation lives on this voice only, never on the movie mix.
	var tempo := clampf(maxf(speed,seconds/maxf(0.05,remaining)),0.25,1.8)
	if is_equal_approx(tempo,1.0):
		audio.pitch_scale = 1.0
		audio.bus = "Master"
		return
	if not _pitch:
		_speech_bus = "Thru3D speech "+str(audio.get_instance_id())
		var index := AudioServer.bus_count
		AudioServer.add_bus()
		AudioServer.set_bus_name(index,_speech_bus)
		_pitch = AudioEffectPitchShift.new()
		AudioServer.add_bus_effect(index,_pitch)
	_pitch.pitch_scale = 1.0/tempo
	audio.bus = _speech_bus
	audio.pitch_scale = tempo

func _play(owner: Node,time: int,volume: float) -> void:
	if not is_instance_valid(audio):
		audio = AudioStreamPlayer.new()
		owner.add_child(audio)
		audio.tree_exiting.connect(_release_bus,CONNECT_ONE_SHOT)
	if not audio.playing:
		while not prepared.is_empty():
			var cue: Dictionary = prepared.front()
			if not continuous and time<cue.start*1000: break
			prepared.pop_front()
			if not continuous and time>=cue.end*1000: continue
			audio.stream = cue.stream
			_tempo(audio.stream.get_length(),INF if continuous else (float(cue.end)-time*0.001)/maxf(speed,0.25))
			audio.volume_linear = clampf(volume,0,1)
			audio.play()
			break
	if audio.playing:
		state = "speaking"
	elif state not in ["error","line_missing"]:
		state = "preparing" if plan.thread or not active.is_empty() or not pending.is_empty() else "ready"

func tick_reader(owner: Node,volume: float) -> void:
	if not continuous: return
	_advance(0)
	_play(owner,0,volume)
	if state=="ready" or state=="error":
		if state=="ready":
			finished += 1
			state = "idle"
		continuous = false
		preview = false

func _schedule(video: Node,time: int,track: int,language: String) -> void:
	if plan.thread or pending.size()>12 or time<scan_at: return
	scan_at = time+300
	var events := []
	var embedded: Array = video._desktop_texture.get_meta("pcvr_cues",[])
	for key in scanned.keys():
		if scanned[key]<time: scanned.erase(key)
	for row in video._captions.window(track,time,time+15000,embedded):
		var key := str(row[0])+"/"+str(row[1])+"/"+str(row[2])
		if scanned.has(key): continue
		scanned[key] = row[1]
		events.append({"start":row[0]*0.001,"end":row[1]*0.001,"text":row[2]})
		if events.size()>=128: break
	if not events.is_empty() and not _plan(events,config.voice_override,language,int(config.line)):
		state = "error"

func tick(video: Node) -> void:
	if lent: return
	var n = video.narration
	var vol := float(video.audio_volume)*0.01 if not video.audio_muted else 0.0
	if video.system_volume.supported(): vol = 1.0
	if preview:
		if video.requested_play or audition_source!=_tracks(video) or not n.available(): reset()
		else: tick_reader(video,vol*n.volume*0.01)
	elif config.get("enabled",false) and session==video.media.session_id and n.available():
		var track := int(config.source)
		var delay := float(config.get("source_delay",video.subtitle_delay))
		if track<=0: track = video.subtitles.requested_track
		var ms := int(video._desktop_clock_ms if video._desktop_clock_ms>=0 else maxi(0,video._drawn_pts))
		var time := ms-roundi((delay+float(config.offset))*1000)
		var lang := str(n.resolved_language())
		var key := [track,delay,lang,video._caption_epoch]
		if key!=signature:
			reset()
			signature = key
		if not lang.is_empty():
			_schedule(video,time,track,lang)
			_advance(time)
			speed = video.playback_speed
			if video.requested_play and not video.control.in_flight and not video._suspended:
				_play(video,time,vol*float(config.volume))
			else:
				if is_instance_valid(audio): audio.stop()
				if state not in ["line_missing","error"]:
					state = "preparing" if prepared.is_empty() and (engine.busy() or plan.thread) else "ready"
			duck = 1.0-float(config.duck) if is_instance_valid(audio) and audio.playing and config.volume>0 else 1.0
		else: state = "language_required"
	elif state!="off":
		reset()
	if applied!=duck:
		applied = duck
		video._apply_desktop_audio()
	if is_instance_valid(audio) and audio.playing:
		audio.volume_linear = clampf(vol*n.volume*0.01,0,1)
	var code := "loading" if state=="preparing" else ("speech_error" if state=="error" else state)
	report = {"state":code,"model_ready":engine.verified,"preview":preview,"synthesizing":engine.busy()}
	video.media.playback.narration = report

var signature := []

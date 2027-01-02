extends "res://scripts/live_interpretation.gd"
## Keep the shared language controls, subtitle memory and translation queue.
## Capture only the active player's own bus, never the microphone or the master mix.
const Inference := preload("res://pcvr/inference.gd")
var worker := Inference.new()
var capture: AudioEffect # ears.gd
var route := ""
var sequence := 0
var attached: VideoStreamPlayer
var prior_bus: StringName
var paused := false
var language := ""
var samples := 0

# Godot's mixer may still hold the previous bus index while the live stream
# moves between player and PiP. Keep that index stable for this player's life.
func _init(owner: Node3D) -> void:
	super(owner)
	route = "Thru3D-Voice-" + str(get_instance_id())
	var index := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(index,route)

func release_bus() -> void:
	var index := AudioServer.get_bus_index(route)
	if index>0: AudioServer.remove_bus(index)
	route = ""

func attach_model(folder: String) -> void:
	if model or folder.is_empty(): return
	model = Model.new(folder)
	video.add_child(model)
	packs = preload("res://pcvr/language_packs.gd").new(folder,Inference.program().get_base_dir())
	video.add_child(packs)
	_refresh_installation()
	_refresh_packs()

func model_state() -> Dictionary:
	var state := super.model_state()
	if _action=="loading" and model and _pending.version==SENSE:
		for card: Dictionary in state.listening_speech.versions:
			if card.id==SENSE and card.state=="loading": card.note = _download_note()
	return state

func _download_note() -> String:
	model._lock.lock()
	var got: int = model._received+(int(Model.FILES[0].bytes) if model._expected==int(Model.FILES[1].bytes) else 0)
	model._lock.unlock()
	# One per cent of the model is 2.4 MB: say what has arrived, and when nothing has yet.
	return I18n.t("Connecting…") if got<=0 else "%d%% · %.1f MB" % [model.percent(),got/1000000.0]

var _next_note := 0
var _shown_note := ""

func poll_download() -> bool:
	var changed := super.poll_download()
	if changed or _action!="loading" or _pending.version!=SENSE or not model or Time.get_ticks_msec()<_next_note: return changed
	_next_note = Time.get_ticks_msec()+1000
	var note := _download_note()
	if note==_shown_note: return false
	_shown_note = note
	return true

func _mode() -> String:
	return "sense-"+source if backend()==SENSE else source

func _allowed() -> bool:
	return video._has_desktop_video() and video.audio_track_id != 0 and Inference.available()

func available() -> bool:
	if not is_mirror(): return super.available()
	# In player mode the existing PC speech bus receives the decoded AAC
	# directly. Never attach to PiP or a previous sender's audio.
	return _allowed() and _cast_token>0 and _cast_token==video.cast_token \
		and _source==video.local_uri and _source_session==video.media.session_id \
		and is_instance_valid(video.sources.mirror) and video.sources.mirror.player \
		and video.sources.mirror.epoch==_cast_token

func load_settings(config: ConfigFile) -> void:
	attach_model(Inference.data_dir())
	super.load_settings(config)

func snapshot() -> Dictionary:
	var info := super.snapshot()
	# Capture has no look-ahead audio, so hide lead and cache controls.
	info.listening_live_source = true
	return info

func set_option(key: String, value: Variant) -> bool:
	var before := _mode()
	var applied := super.set_option(key,value)
	if applied and (before != _mode() or key in ["listening_enabled","listening_target"]):
		clear_audio()
		if not enabled or language!=_mode(): detach()
		video._clear_caption()
	return applied

func clear_audio() -> void:
	worker.invalidate()
	if capture: capture.clear_buffer()
	_mirror_sequence = -1
	_mirror_cues.clear()
	report = {}
	translator.reset(true)
	samples = 0

func detach() -> void:
	var player := attached
	attached = null
	if is_instance_valid(player):
		player.volume_db = -80.0
		player.bus = prior_bus
		if player == video._desktop_player: video._apply_desktop_audio()
	if capture and not route.is_empty():
		var index := AudioServer.get_bus_index(route)
		if index>0:
			for effect in AudioServer.get_bus_effect_count(index):
				if AudioServer.get_bus_effect(index,effect)==capture:
					AudioServer.remove_bus_effect(index,effect)
					break
			AudioServer.set_bus_volume_db(index,0)
	capture = null
	worker.stop()
	language = ""

func _attach() -> void:
	_failure_until = 0
	var index := AudioServer.get_bus_index(route)
	attached = video._desktop_player
	prior_bus = attached.bus
	AudioServer.set_bus_send(index,prior_bus)
	capture = preload("res://pcvr/ears.gd").recorder(3.0)
	AudioServer.add_bus_effect(index,capture)
	attached.bus = route
	language = _mode()
	paused = false
	volume()

func volume() -> void:
	if not is_instance_valid(attached) or attached != video._desktop_player: return
	var index := AudioServer.get_bus_index(route)
	if index<=0: return
	var muted: bool = not video._frame_ready or video.audio_track_id == 0 or video.audio_muted or video.audio_volume<=0 or video._suspended or video._waiting_audio or video.control.in_flight!=0
	AudioServer.set_bus_volume_db(index,-80.0 if muted else linear_to_db(video.audio_volume/100.0))
	attached.volume_db = 0.0

func _failure_notice() -> String:
	return I18n.t(status_label(_failure_state)) if _allowed() and Time.get_ticks_msec() < _failure_until else ""

func _failed() -> void:
	_auto_mode = "off"
	enabled = false
	clear_audio()
	detach()
	_failure_state = "listening_error"
	_failure_until = Time.get_ticks_msec()+6000
	video._clear_caption()
	video.changed.emit()

func tick_audio() -> void:
	if not active() or video.media.state=="ended" or (is_mirror() and not available()):
		if capture:
			clear_audio()
			detach()
			video._clear_caption()
		return
	if language != _mode() or attached != video._desktop_player:
		clear_audio()
		detach()
		_attach()
	if video._desktop_player.paused:
		paused = true
		capture.clear_buffer()
		return
	if paused:
		capture.clear_buffer()
		paused = false
	var answer := worker.poll()
	if answer.has("error"):
		_failed()
		return
	if answer.has("data"):
		var text: String = answer.data.get_string_from_utf8().strip_edges()
		sequence += 1
		report = _mirror_report({"sequence":sequence,"generation":worker.epoch,"state":"ready","cues":[{"text":text}]})
	if not worker.busy():
		var rate := roundi(AudioServer.get_mix_rate())
		var count: int = mini(capture.get_frames_available(),mini(rate,96000))
		if count >= int(rate*0.32):
			var frames: PackedVector2Array = capture.get_buffer(count)
			if not worker.send(language,frames.to_byte_array(),(rate<<8)|4,video._drawn_pts):
				_failed()
				return
			samples += frames.size()
	# Offline by default. Never send private-space captions to a remote service.
	var translate: bool = needs_translation(source,target) and not video.local_uri.begins_with("cloud://hidden115-")
	translator.enabled = translate
	if translate:
		var cues: Array = report.get("cues",[])
		translator.observe_sentences(cues,Protocol.listening_language(source),target)
		translator.urgent = true
		translator.tick(true)

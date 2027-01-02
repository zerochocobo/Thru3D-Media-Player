extends "res://scripts/environments/cinema_desktop_video.gd"
## Render a complete decoded frame with the same per-eye material as the headset player.
var _suspended := false
var _frame_ready := false
var _presenting := 0
var _deadline := 0
var _captions := preload("res://pcvr/captions.gd").new()
var read_aloud := preload("res://pcvr/read_aloud.gd").new()
const Backwards := preload("res://pcvr/reverse.gd")
var reverse_source := Backwards.Film.new(self)
var pc_reverse := Backwards.new(self)
var voice_lab: Node
var pc_device := preload("res://pcvr/device.gd").new()
var _audio_tracks: Array[Dictionary] = []
var _drawn_pts := -1
var _submitted_pts := -1
var _draw_epoch := 0
var _waiting_audio := false
var buffering := preload("res://pcvr/buffering.gd").new()
const DVDInput := preload("res://pcvr/disc.gd")
var two_views := preload("res://pcvr/two_views.gd").new()
var _views := 0
var _dvd: DVDInput
var _next_dvd: DVDInput
var _disc_remembered := true # a menu itself leaves no traces

const OpenFailure := preload("res://pcvr/open_failure.gd")
const Surround := preload("res://pcvr/surround.gd")
const TrackChoice := preload("res://pcvr/track_choice.gd")
const Recording := preload("res://pcvr/recording.gd")

func _desktop_error(message: String) -> bool:
	return super._desktop_error(preload("res://scripts/i18n.gd").t(message))

func _open_failed(facts: Dictionary, uri: String) -> bool:
	var source := OpenFailure.source_of(uri)
	var told := OpenFailure.report(facts,source)
	OpenFailure.record(told,facts,source)
	return _desktop_error(OpenFailure.message(told))

func _load_dvd(request: Dictionary, playlist := -1, source := {}) -> bool:
	_cancel_candidate()
	if not is_instance_valid(sources) or not _load_decoder(): return false
	var reader := DVDInput.new()
	var path: String = str(source.get("file","")).replace("\\","/") if source.has("file") else _local_path(request.uri)
	if not reader.start(path,playlist,request,source if source.has("url") else {}): return _desktop_error("DVD unavailable")
	if playlist!=-1 and request.uri==disc.uri:
		reader.selection.main = disc.main
		if disc.menu_kind=="unsupported": reader.selection.menu_kind = disc.menu_kind
	if playlist==-1: reader.selection.first_view = recent_files.lookup(request.uri).is_empty()
	_next_dvd = reader
	return true

var _disc_asked := 0

## A disc on a share, in a cloud drive or on a media server. Its reader gets the pieces it asks for.
func _open_network_disc(request: Dictionary,playlist := -1) -> bool:
	_cancel_candidate()
	_disc_asked += 1
	_opening = sources.disc_source(request.uri,_disc_found.bind(request,playlist,_disc_asked))
	if _opening<=0:
		_opening = 0
		return false
	picker_error = ""
	_began("connecting")
	changed.emit()
	return true

static func _network_disc(uri: String,title: String) -> bool:
	var leaf := uri.get_file().uri_decode()
	return preload("res://pcvr/two_views.gd").remote_disc(uri,title) or preload("res://pcvr/sources.gd").is_disc_folder(uri) or \
		(uri.begins_with("smb://") and (DiscTitles.folder_index(leaf) or leaf.to_upper()=="BDMV"))

func _disc_found(result: Dictionary,request: Dictionary,playlist: int,asked: int) -> void:
	if asked!=_disc_asked or not _opening: return
	_opening = 0
	var source: Dictionary = result.get("source",{})
	if source.has("report"): request.report = source.report.merged({"epoch":sources._epochs.get(request.uri.get_slice("/",2),0)})
	request.disc_seen = true
	if not source.is_empty() and _load_dvd(request,playlist,source): return
	if preload("res://pcvr/sources.gd").is_disc_folder(request.uri):
		_open_failed(result.get("failure",{"kind":"timeout"}),request.uri)
		return
	if request.get("disc_change",false): _desktop_error("DVD unavailable")
	else: _open_network(request)

func select_disc_title(playlist: int) -> bool:
	if _next_dvd and _next_dvd.selection.menu_session: _cancel_candidate()
	if disc.menu_session: _remember_file = _disc_remembered
	return super.select_disc_title(playlist)

## [tracks]: what the disc's menu chose. The position is then the chapter it chose.
func _open_disc_title(playlist: int,position_ms: int,tracks: Dictionary = {}) -> void:
	if not _dvd or playlist<0: return
	if playlist==disc.main and tracks.is_empty() and (not ModeMemory.Privacy.record_allowed(local_uri) or recent_files.suppressed.has(ModeMemory.key_for(local_uri))):
		position_ms = 0
	_open_disc(playlist,{"start_ms":position_ms,"disc_tracks":tracks})

func _open_disc(playlist: int,how: Dictionary) -> bool:
	var context := _bookmark_metadata.duplicate(true)
	context.location = source_location.duplicate(true)
	var request := {"uri":local_uri,"title":display_name,"metadata":context,"disc_change":true,"finished":false}.merged(how)
	return _load_dvd(request,playlist) if local_uri.begins_with("file:") else _open_network_disc(request,playlist)

func open_disc_menu() -> bool:
	if not _dvd or local_uri!=disc.uri or not disc.menu_available() or disc.menu_session or _next_dvd or _opening or _candidate: return false
	if not disc.extra(): _record_history(true)
	_disc_remembered = _remember_file
	return _open_disc(DiscTitles.MENU,{"start_ms":0,"restore":false})

## Some menus need more than this player has. The film goes on where it was left, and the menu is no longer offered.
func _menu_failed() -> void:
	disc.menu_kind = "unsupported"
	diagnostic("disc_menu_failed")
	if disc.menu_session and disc.main>=0: select_disc_title(disc.main)

static func diagnostic(what: String) -> void: preload("res://scripts/diagnostic_log.gd").record(what,{})

func _menu_sound(tracks: Dictionary,bluray: bool) -> int:
	var choice := int(tracks.get("audio_index",-1))
	return -1 if choice<0 else -10-choice if bluray else -1000-choice

func _menu_captions(tracks: Dictionary,bluray: bool) -> void:
	var choice := int(tracks.get("subtitle_index",-1))
	if choice==-2: set_subtitle_track(0,false)
	if choice<0: return
	var drawn := _captions.tracks.filter(func(t): return not t.has("path") and t.has("source_id"))
	var row: Dictionary = drawn[choice] if bluray and choice<drawn.size() else {}
	if not bluray:
		for track: Dictionary in drawn:
			if int(track.source_id)==choice: row = track
	if not row.is_empty(): set_subtitle_track(int(row.id),false)

func _dvd_stream(reader: DVDInput,request: Dictionary) -> bool:
	if reader.feed:
		var fed = ClassDB.instantiate("VideoStreamFFmpeg")
		Surround.expect(request.uri,self)
		Surround.mark(fed)
		_opening = _files.open(reader.feed.address(),fed,-1,_network_ready.bind(request))
		_opening_file = true
		_began("reading_disc")
		if _opening>0: return true
		_cancel_candidate()
		return false
	if request.has("disc_tracks"): request.audio = _menu_sound(request.disc_tracks,reader.report.get("bluray",false))
	Surround.expect(request.uri,self)
	if two_views.disc(self,reader,request): return true
	var stream = _track_stream(request,reader)
	# A damaged disc is one plain stream of both eyes: say so when this computer was too slow for them.
	if reader.report.has("recovered") and int(request.get("views",two_views.AUTO)): two_views.ask(stream,two_views.FLAT)
	stream.set_meta("pcvr_dvd_map",PackedInt64Array(reader.report.addresses))
	stream.set_meta("pcvr_dvd_interval",int(reader.report.interval))
	for title in reader.report.titles:
		if int(title.playlist)==int(reader.report.playlist): stream.set_meta("pcvr_dvd_ms",int(title.duration_ms))
	_opening = sources._dispatch("stream",{"loopback":reader.address()},{"uri":request.uri,
		"stream":stream,"audio":request.get("audio",-1),"gpu":stream.supports_gpu()},_network_ready.bind(request))
	_began("reading_disc")
	if _opening>0: return true
	_cancel_candidate()
	return false

func _poll_dvd() -> void:
	if _dvd:
		_dvd.poll()
		if _dvd.feed:
			if _desktop_player: _dvd.menu_clock = roundi(_desktop_player.stream_position*1000.0)
			_poll_disc_menu(Time.get_ticks_msec())
			if _dvd and _dvd.failed and not _next_dvd and not _opening and not _candidate:
				if not _dvd.left:
					_dvd.left = true
					_menu_failed()
				else: # The film cannot be read either.
					close_video()
					_desktop_error("DVD read failed")
		elif _dvd.failed:
			close_video()
			_desktop_error("DVD read failed")
	if not _next_dvd: return
	_next_dvd.poll()
	if _next_dvd.failed:
		var menu: bool = _next_dvd.selection.menu_session
		var request := _next_dvd.opening
		var holds := str(_next_dvd.failure.get("reason",""))
		_cancel_candidate()
		if menu: _menu_failed()
		elif holds=="film": # named as a disc image
			request.merge({"views":two_views.AUTO,"disc_seen":true},true)
			if _local_path(request.uri).is_empty(): _open_network(request)
			else: _open_file(request)
		elif not holds.is_empty(): _open_failed({"reason":holds},request.uri)
		# Nobody has read it yet: the other reader knows some discs this one does not, and says why it failed.
		elif request.get("disc_seen",false) and not request.get("disc_change",false) \
				and not preload("res://pcvr/sources.gd").is_disc_folder(request.uri): _open_network(request)
		else: _desktop_error("DVD unavailable")
	elif not _next_dvd.opening.is_empty() and (_next_dvd.proxy or (_next_dvd.feed and not _next_dvd.report.is_empty())):
		var request := _next_dvd.opening
		_next_dvd.opening = {}
		_dvd_stream(_next_dvd,request)
var _caption_epoch := 0
var _caption_jobs := []
var pc_subtitles := preload("res://pcvr/subtitle_store.gd").new(self)
var _dual_restoring := false
var sources: Node
var _opening := 0
var _open_began := 0
var _open_phase := ""
var _files := preload("res://pcvr/film_opener.gd").new()
var _opening_file := false

var vision := preload("res://pcvr/vision.gd").new()
var pc_focus := preload("res://pcvr/autofocus.gd").new(self)
const PcSpeech := preload("res://pcvr/speech.gd")
var _report := {}
var _next_report := 0

func _report_frame(force := false) -> void:
	if _report.is_empty() or _drawn_pts<0 or not is_instance_valid(sources) or control.in_flight: return
	var now := Time.get_ticks_msec()
	_report.position_ms = control.duration_ms if skip_range.over(_drawn_pts) else _drawn_pts
	if now < _next_report and not force: return
	_report.paused = not requested_play or _suspended
	_report.muted = audio_muted
	_report.volume = audio_volume
	_report.speed = playback_speed
	_report.audio = audio_track_id
	_report.subtitle = subtitles.requested_track
	sources.media_server_playback(JSON.stringify(_report))
	_report.event = "progress"
	_next_report = now + sources.report_interval

func _end_report() -> void:
	if _report.get("event") == "progress" and is_instance_valid(sources):
		_report.event = "stop"
		sources.media_server_playback(JSON.stringify(_report))
	_report = {}
	_next_report = 0

var pc_exports := preload("res://pcvr/capture.gd").new()
var pc_picture := preload("res://pcvr/picture.gd").new()

var _pc_caption := ""
var _pc_caption_until := 0

func _pc_check_stereo(layout: Dictionary) -> void:
	_pc_caption_until = 0
	var unpaired: String = two_views.describe(self,layout)
	if not unpaired.is_empty(): pc_notice(unpaired,5000)

## The mode fixed for every film, or the last one used, for a film that says nothing of its own.
## A choice kept for this very film is put over it afterwards. Same rules as the shared open_local.
func _pc_default_mode(stated: Dictionary,request: Dictionary) -> bool:
	if not request.get("restore",true) or request.metadata.get("web_fullscreen",false) or cast_token!=0 \
		or local_uri.begins_with("airplayvideo://") or local_uri.begins_with("pcvr-room://") or disc.menu_session \
		or media.format.get("insv",false) or not two_views.found(self).is_empty() or media.format.get("stereo_mode","") in ["al","ar"]: return false
	if not mode_lock.is_empty() and not stated.has("geometry") and not stated.has("stereo"):
		var layout := int(mode_lock.layout)
		geometry = int(mode_lock.geometry)
		youtube_eac = bool(mode_lock.get("youtube_eac", false))
		stereo_sbs = layout!=0
		top_bottom = layout in [2,4]
		stereo_half = layout in [3,4]
		fisheye_fov = int(mode_lock.fisheye_fov)
		_layout_pending = null
		return true
	if reuse_last_mode and not last_mode.is_empty() and stated.is_empty():
		fisheye_fov = int(last_mode.fisheye_fov)
		_layout_pending.last_mode = last_mode.duplicate()
		if local_uri.begins_with("externalvideo://"): _layout_pending.external_unknown = true
	return false

func pc_notice(text: String, ms: int) -> void:
	_pc_caption = I18n.t(text)
	_pc_caption_until = Time.get_ticks_msec()+ms

func is_spatial_video() -> bool: return _spatial_video and _has_desktop_video()

func _frame_sequential_possible() -> bool: return two_views.possible(self)

func set_frame_sequential(enabled: bool, automatic: bool = false) -> void: two_views.pair(self,enabled,automatic)

func pc_model_message(text: String) -> void:
	_pc_caption = I18n.t(text)
	_pc_caption_until = Time.get_ticks_msec()+3200
	preload("res://scripts/diagnostic_log.gd").record("pcvr_model",{"ok":text=="Using CPU","error_code":["Using CPU","3D unavailable","AI unavailable"].find(text)})

var _model_since := 0
var _model_first := false
var _model_wait := ""

func model_cold() -> bool: return _model_since>0 and _model_first

func _tick_model_wait() -> void:
	var on := _has_desktop_video() and _frame_ready and not _suspended
	var model := ""
	if on and depth_requested and not vision.settled: model = "depth"
	elif on and alpha_requested and not (vision.mask_worker.settled if vision.mask_worker else vision.settled): model = vision.matte_model
	if model.is_empty(): _model_since = 0
	elif _model_since==0 or model!=_model_wait:
		_model_wait = model
		_model_since = Time.get_ticks_msec()
		_model_first = not (vision.depth_cpu if model=="depth" else vision.matte_cpu) and not vision.seen(model)

func loading_caption() -> String:
	if Time.get_ticks_msec()<_pc_caption_until and _has_desktop_video(): return _pc_caption
	# Opening and jumping on a server take their time. Say what is being waited for.
	var since := _open_began if _opening else (_deadline-maxi(open_timeout_ms,30000) if control.in_flight and buffering.distant else 0)
	if since>0 and Time.get_ticks_msec()-since>600:
		return Loading.caption({"remote":true,"phase":_open_phase if _opening else "buffering","elapsed_ms":Time.get_ticks_msec()-since})
	# The film goes on without the effect. Say why it is not there yet.
	if _model_since>0 and Time.get_ticks_msec()-_model_since>700:
		return I18n.t("First use: preparing the model" if _model_first else "Preparing the model")+" · %d s"%((Time.get_ticks_msec()-_model_since)/1000)
	return super.loading_caption()

func picture_quality_supported() -> bool: return true

func picture_quality_available(_uri: String = "") -> bool:
	return _has_desktop_video() and _desktop_texture!=null and not packed_file and not chroma.wanted() \
		and not pip.active() \
		and _desktop_texture.get_width()*_desktop_texture.get_height()<=PC_BETWEEN_PIXELS

func _sync_picture_lock() -> void:
	# Desktop grades are applied by the eye material, including without upscaling.
	var mono := _mono_values()
	if not color_grade.curves_locked and mono==color_grade.mono: return
	color_grade.curves_locked = false
	color_grade.mono = mono
	color_grade.apply(material)

# A desktop GPU takes an 8K film's frames too. The refreshes it misses stop it, as on the headset.
const PC_BETWEEN_PIXELS := 8192*4096
const PC_ANIME4K_PIXELS := 3840*2160
var _anime4k_slow := 0
var _anime4k_checked := 0

func picture_interpolation_blocker() -> String:
	if not pc_picture.supported(): return "windows"
	if _anime4k_running(): return "anime4k"
	# The shader's own parallax pairs a frame with its depth map. A picture between two has none.
	if alpha_requested or packed_file or chroma.wanted() or (depth_enabled and not _binding.warped): return "mode"
	if pc_picture.overloaded=="between": return "load"
	var fps := str(media.playback.get("details",{}).get("container_fps",""))
	if fps.is_valid_float() and float(fps)>INTERPOLATION_MAX_FPS: return "fps"
	var size: Vector2 = pc_picture_source().get_size() if _desktop_texture else Vector2.ZERO
	return "size" if size.x*size.y>PC_BETWEEN_PIXELS else ""

func pc_picture_source() -> Texture2D:
	return vision.pair.output if _binding.warped else _desktop_texture

func picture_interpolating() -> bool:
	return picture_quality and picture_interpolation and picture_quality_available() \
		and picture_interpolation_blocker().is_empty() and interpolation_speed_fits()

func retry_interpolation() -> void:
	if pc_picture.overloaded=="between": pc_picture.overloaded = ""

func interpolation_sample(now: int) -> Dictionary:
	var sample := super(now)
	if sample.get("state","")=="playing" and pc_picture.between:
		sample.merge({"total":pc_picture.between.total,"between":pc_picture.between.made,"time":now})
	return sample

func picture_anime4k_blocker() -> String:
	if not pc_picture.supported(): return "windows"
	if depth_requested or alpha_requested or geometry==Geometry.Geometry.FISHEYE or stereo_sbs or packed_file or chroma.wanted(): return "mode"
	if pc_picture.refused: return "unsupported"
	if not str(media.playback.get("details",{}).get("video_hdr","")).is_empty(): return "hdr"
	if pc_picture.overloaded=="anime4k": return "load"
	if not _desktop_texture: return ""
	var size := Vector2i(_desktop_texture.get_size())
	if picture_anime4k_mode==Anime4k.C and anime4k_doublings(size)==0: return "c_size"
	return "tier" if size.x*size.y>PC_ANIME4K_PIXELS else ""

## The eye shader straightens the picture itself, so unlike the headset's layer copy it goes with
## any other effect that hands over a finished frame.
func picture_perspective_blocker() -> String:
	if geometry!=Geometry.Geometry.HALF_EQUIRECT or not stereo_sbs or top_bottom or stereo_half or frame_sequential \
			or _stream_mesh_active(): return "hidden"
	if alpha_requested or depth_requested or chroma.wanted(): return "mode"
	if space_locked_view(): return "lock"
	return "" if is_zero_approx(view_horizontal) and is_zero_approx(view_vertical) else "offset"

func _set_viewer_seat(seat: Vector3) -> void:
	super(seat)
	var straight := picture_quality and picture_perspective and view_zoom>0.0 and picture_quality_available() \
		and picture_perspective_blocker().is_empty()
	material.set_shader_parameter("pc_perspective_zoom",view_zoom if straight else 0.0)

func anime4k_tiers() -> Array:
	var fits: bool = not _desktop_texture or _desktop_texture.get_width()*_desktop_texture.get_height()<=PC_ANIME4K_PIXELS
	return [fits,fits,fits,fits]

func pc_anime4k_mode() -> Vector3i:
	if not _anime4k_running(): return Vector3i.ZERO
	return Vector3i(picture_anime4k_mode,picture_anime4k_tier,anime4k_doublings(Vector2i(_desktop_texture.get_size())))

func preview_picture(key: String, value: Variant) -> void:
	if key.begins_with("picture_anime4k") and pc_picture.overloaded=="anime4k": pc_picture.overloaded = ""
	super(key,value)

## Four seconds under three quarters of the display's refreshes, the measure super resolution stops by.
func _pc_check_anime4k(now: int, rate: float, fps: float) -> void:
	if now-_anime4k_checked<1000: return
	_anime4k_checked = now
	if rate<=0.0 or pc_picture.enhanced_state!="ready" or not requested_play or media.state!="playing" or fps>=rate*UPSCALE_SLOW_RATIO:
		_anime4k_slow = 0
		return
	_anime4k_slow += 1
	if _anime4k_slow<UPSCALE_SLOW_SECONDS: return
	_anime4k_slow = 0
	pc_picture._stop_enhanced("slow")
	changed.emit()

## The picture in between is shown a frame later than it came. The sound waits as long.
func pc_sync_delay() -> void:
	if not _desktop_texture: return
	var delay: float = audio_delay*1000.0+pc_picture.delay_ms()
	if not is_equal_approx(float(_desktop_texture.get_meta("pcvr_delay_ms",0.0)),delay): _desktop_texture.set_meta("pcvr_delay_ms",delay)

func shown_picture() -> Dictionary:
	if not _desktop_texture: return super.shown_picture()
	var original := Vector2i(_desktop_texture.get_size())
	var size := original if pc_picture.output==Vector2i.ZERO else pc_picture.output
	var shown := {"size":[size.x,size.y],"upscaled":size!=original,"reduced":false,"for_3d":false}
	if int(_desktop_texture.get_meta("pcvr_dolby_profile",0))==7: shown.fel_composited = bool(_desktop_texture.get_meta("pcvr_fel",false))
	return shown

func _init() -> void:
	reverse = pc_reverse
	super()
	var lab := preload("res://pcvr/voice_lab.gd")
	if lab.supported():
		voice_lab = lab.new()
		voice_lab.video = self
		add_child(voice_lab)
	_binding = preload("res://pcvr/texture_binding.gd").new()
	decoder_extension_path = "res://pcvr/decoder/player.gdextension"
	listening = PcSpeech.new(self)
	dual_subtitles = preload("res://pcvr/dual_captions.gd").new(self)
	disc_menu = preload("res://pcvr/disc_menu.gd").new(self)

func open_local(uri: String, title: String, start_ms: int = 0, restore: bool = true, alpha: bool = false, basename: String = "", metadata: Dictionary = {}) -> bool:
	if cast_token>0 and uri=="airplayvideo://"+str(cast_token) and is_instance_valid(sources):
		var mirror: Node = sources.mirror
		if not mirror or not mirror.player or mirror.epoch!=cast_token or not mirror.texture: return false
		_cancel_candidate()
		_candidate = _new_player()
		_candidate_request = {"uri":uri,"title":title,"start_ms":0,"cast_play":true,
			"metadata":{"external_temporary":true},"finished":false}
		_candidate.stream = mirror.stream
		_candidate.play()
		bind_output(mirror.texture)
		_commit_candidate(mirror.texture)
		return local_uri==uri
	if cast_token>0 and uri=="pcvr-cast://"+str(cast_token):
		_cancel_candidate()
		return _open_network({"uri":uri,"title":title,"start_ms":start_ms,"cast_play":requested_play,
			"metadata":{"external_temporary":true},"finished":false})
	var leaf := _local_path(uri).get_file()
	if DiscTitles.folder_index(leaf) or leaf.to_upper()=="BDMV" or leaf.get_extension().to_lower()=="iso":
		return _load_dvd({"uri":uri,"title":title,"start_ms":maxi(0,start_ms),"metadata":metadata.duplicate(true),"finished":false})
	_cancel_candidate()
	var request := {"uri":uri,"title":title,"start_ms":maxi(0,start_ms),"metadata":metadata.duplicate(true),"finished":false,"restore":restore,
		"views":two_views.wanted(self,uri,title if basename.is_empty() else basename,metadata,restore)}
	if alpha: request.pcvr_alpha = true
	return _open_file(request)

## Films are shown by their stored size on Windows. One eye kept of a squeezed pair says in its stream that its pixels are
## exactly twice as wide, or as tall, as they are stored; without that it would stay squeezed.
func _pixel_aspect() -> float:
	var told := float(_desktop_texture.get_meta("pcvr_pixel_aspect",1.0)) if _desktop_texture else 1.0
	return told if told in [2.0,0.5] else super()

## Both lenses of an Insta360 original come as one panorama.
func _pc_recording(texture: Texture2D, switching: bool) -> void:
	var film: Dictionary = Recording.shown(texture,_desktop_player.stream)
	_insta360_named = not film.is_empty()
	if film.is_empty(): return
	media.format.merge(film,true)
	texture.set_meta("pcvr_steady",insta360_steady)
	if switching or str(film.insv_preview).is_empty(): return
	pc_notice(INSTA360_LENS_NOTICE if film.insv_preview=="lens" else INSTA360_PREVIEW_NOTICE,SOFTWARE_DECODE_NOTICE_MS)

func set_insta360_steady(enabled: bool) -> void:
	if insta360_steady==enabled: return
	insta360_steady = enabled
	if not _has_desktop_video() or not media.format.get("insv_steady",false): return
	_desktop_texture.set_meta("pcvr_steady",enabled)
	# A paused picture is drawn again by decoding it again.
	if not requested_play and media.state in ["paused","ended"]: seek_absolute(control.display_position_ms(),SeekPolicy.EXACT)

## Reading the headers of an 8K film and starting its decoder take up to a second.
func _open_file(request: Dictionary) -> bool:
	if preload("res://pcvr/strm.gd").named(request.uri): return _open_network(request)
	var path := _local_path(request.uri)
	if path.is_empty() or not FileAccess.file_exists(path):
		_cancel_candidate()
		return _open_failed({"kind":"file","error":ERR_FILE_NOT_FOUND},request.uri)
	if not _load_decoder(): return false
	var stream = _track_stream(request)
	stream.set_meta("pcvr_steady",insta360_steady)
	Surround.expect(request.uri,self)
	Surround.mark(stream)
	two_views.ask(stream,int(request.views))
	if request.has("sound"): stream.set_meta("pcvr_sound",{"id":request.sound.id,"path":path.get_base_dir().path_join(request.sound.name)})
	_opening = _files.open(path,stream,request.get("audio",-1),_network_ready.bind(request))
	if _opening<=0: return _desktop_error("Desktop video decoder unavailable")
	_opening_file = true
	picker_error = ""
	_began("reading")
	changed.emit()
	return true

func _began(phase: String) -> void:
	_open_phase = phase
	_open_began = Time.get_ticks_msec()

func open_library(uri: String, title: String, metadata: Dictionary = {}, from_start: bool = false) -> bool:
	var position := int(metadata.get("start_ms", -1))
	if uri.begins_with("webvideo://capture/"):
		_cancel_candidate()
		return _open_network({"uri":uri,"title":title,"start_ms":maxi(0,position),
			"metadata":metadata.merged({"web_handoff":true,"external_temporary":true},true),"finished":false})
	if uri.get_slice("://",0) in ["smb","cloud","medialib","dlna"]:
		_cancel_candidate()
		var start := 0 if from_start else (_resume(uri) if position < 0 else position)
		return _open_network({"uri":uri,"title":title,"start_ms":maxi(0,start),"metadata":metadata.duplicate(true),"finished":false})
	return open_local(uri, title, 0 if from_start else (_resume(uri) if position < 0 else position), true, false, "", metadata)

func _pc_restore_cast(saved: Dictionary) -> void:
	var metadata: Dictionary = saved.metadata.duplicate(true)
	metadata.start_ms = int(saved.position)
	metadata._pc_restore = {"mode":saved.mode,"playing":saved.playing}
	open_library(saved.uri,saved.title,metadata)

func open_recent(uri: String, from_start: bool = false, metadata: Dictionary = {}) -> bool:
	var row := recent_files.lookup(uri)
	if row.is_empty(): return false
	var data := metadata.duplicate(true)
	if row.has("location") and not data.has("location"): data.location = row.location
	return open_library(uri, str(row.title), data, from_start)

var room_pending := ""
func cancel_room_stream(source: String) -> void:
	if not source.is_empty() and source==room_pending: _cancel_candidate()

var _room_owner: Node
func open_room_stream(uri: String,info: Dictionary,start: int,playing := true,owner: Node = null) -> bool:
	if not OS.is_debug_build() or not uri.begins_with("http://127.0.0.1:") or not is_instance_valid(sources): return false
	if cast_token or not owner or not owner.get("co_watch") or owner.photo_active: return false
	var proxy = owner.co_watch.room.media_proxy
	if not proxy or proxy.url(int(info.stream),str(info.get("name","video")))!=uri: return false
	var address := uri.get_slice("/",2)
	var port := address.get_slice(":",1)
	if not port.is_valid_int() or int(port)<1024 or int(port)>65535 or address!="127.0.0.1:"+str(int(port)): return false
	if not _load_decoder(): return false
	_cancel_candidate()
	var request := {"uri":"pcvr-room://"+str(Time.get_ticks_usec())+"/"+str(int(info.stream)),"title":str(info.get("name","Video")).get_file().left(160),
		"start_ms":maxi(0,start),"cast_play":playing,"metadata":{"external_temporary":true},"finished":false}
	var stream = ClassDB.instantiate("VideoStreamFFmpeg")
	Surround.expect(request.uri,self)
	_opening = sources._dispatch("stream",{"loopback":uri},{"uri":request.uri,"stream":stream,"audio":-1,"gpu":stream.supports_gpu()},_network_ready.bind(request))
	if _opening>0:
		_began("connecting")
		_room_owner = owner
		room_pending = request.uri
	return _opening>0

func _open_network(request: Dictionary) -> bool:
	if not is_instance_valid(sources) or not _load_decoder(): return _desktop_error("Server unavailable")
	sources.open_facts = {}
	if not request.has("disc_seen") and not request.has("audio") and _network_disc(request.uri,request.title) and _open_network_disc(request): return true
	if not request.has("views"): request.views = two_views.wanted(self,request.uri,request.title,request.metadata,true)
	sources.steady = insta360_steady
	Surround.expect(request.uri,self)
	_opening = sources.prepare(request.uri,request.get("audio",-1),_network_ready.bind(request),request.has("audio"),request.views,_track_stream(request),request.get("sound",{}))
	if _opening <= 0:
		_cancel_candidate()
		return _desktop_error("Server unavailable")
	picker_error = ""
	_began("connecting")
	changed.emit()
	return true

func _network_ready(stream: VideoStream, request: Dictionary) -> void:
	var facts: Dictionary = _files.facts if _opening_file else sources.open_facts if is_instance_valid(sources) else {}
	_opening = 0
	_opening_file = false
	if not stream:
		var menu: bool = _next_dvd!=null and _next_dvd.selection.menu_session
		_cancel_candidate()
		if menu: _menu_failed()
		else: _open_failed(facts,request.uri)
		return
	_candidate = _new_player()
	_candidate.volume_db = -80.0
	if stream.has_meta("pcvr_report"): request.report = stream.get_meta("pcvr_report")
	_candidate_request = request
	_candidate_request.started = Time.get_ticks_msec()
	_candidate.stream = stream
	_candidate.play()
	if request.start_ms > 0: _candidate.stream_position = request.start_ms / 1000.0
	_candidate.paused = _suspended

func _cancel_candidate() -> void:
	if _next_dvd:
		_next_dvd.stop()
		_next_dvd = null
	room_pending = ""
	if _opening_file: _files.cancel(_opening)
	elif _opening and is_instance_valid(sources): sources.cancel_prepare(_opening)
	_opening = 0
	_opening_file = false
	super._cancel_candidate()
	if _waiting_audio:
		_waiting_audio = false
		_sync_transport()

# Match the production material probe. Only the GL compatibility renderer exposes a GL name.
static func bind_output(texture: Texture2D) -> void:
	if not texture or texture.has_meta("pcvr_gl"): return
	var gl := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	texture.set_meta("pcvr_gl", RenderingServer.texture_get_native_handle(texture.get_rid()) if gl else 0)

func _poll_candidate() -> void:
	var texture := _candidate.get_video_texture()
	bind_output(texture)
	var now := Time.get_ticks_msec()
	var age := now-int(_candidate_request.started)
	if texture and texture.get_width()>0 and texture.get_height()>0 and age>=40 and _decoded_image_ready(texture):
		_commit_candidate(texture)
		return
	var facts: Dictionary = _candidate.stream.get_open_failure() if _candidate.stream.has_method("get_open_failure") else {}
	var waiting := age<open_timeout_ms
	if texture and texture.get_meta("pcvr_distant",false):
		# A jump into a film on a slow server may take a while. Wait as long as its data comes in.
		var received := int(texture.get_meta("pcvr_received",0))
		if received>int(_candidate_request.get("received",-1)):
			_candidate_request.received = received
			_candidate_request.heard = now
		waiting = age<60000 and now-int(_candidate_request.heard)<15000
		if not waiting: facts = {"kind":"timeout","status":int(texture.get_meta("pcvr_read_status",0))}
	if waiting and facts.is_empty() and not (_candidate_request.get("finished",false) and age>=100): return
	var uri: String = _candidate_request.uri
	_cancel_candidate()
	if facts.is_empty(): _desktop_error("Video could not be decoded or contains no video track")
	else: _open_failed(facts,uri)

func _decoded_image_ready(texture: Texture2D) -> bool:
	if not texture.has_meta("pcvr_pts_ms") or int(texture.get_meta("pcvr_seek_id", -1)) < 0:
		return false
	return not texture.has_meta("pcvr_request_id") or texture.get_meta("pcvr_seek_id") == texture.get_meta("pcvr_request_id")

func _commit_candidate(texture: Texture2D) -> void:
	var request := _candidate_request
	if not room_pending.is_empty():
		if request.uri!=room_pending or cast_token or not is_instance_valid(_room_owner) or _room_owner.photo_active:
			_cancel_candidate()
			return
		room_pending = ""
	var switching := _waiting_audio
	if switching:
		request.restore = _remember_file
		request.metadata.external_temporary = not _remember_file
		request.metadata.web_handoff = _web_handoff
	if switching and int(request.audio) > 0 and int(texture.get_meta("pcvr_audio", 0)) != int(request.audio):
		_cancel_candidate()
		_desktop_error("Audio track unavailable")
		return
	captures.stop()
	if not switching: captures.cancel_export(local_uri)
	pc_picture.clear(self)
	_binding.detach_windows()
	var was_playing := requested_play
	var keep_matte := switching and alpha_requested
	var keep_packed := switching and packed_mask_on()
	if switching and chroma.wanted() and chroma.material_or_null(): chroma.material_or_null().set_shader_parameter("color_texture",null)
	var keep_depth := switching and depth_requested
	var was_manual := switching and _depth_manual
	if switching:
		vision.clear(self)
		listening.clear_audio()
		listening.detach()
	var layout := [geometry, stereo_sbs, top_bottom, stereo_half, swap_eyes]
	_waiting_audio = false
	if not switching:
		_record_history(true)
		_end_report()
		_reset_media()
		if request.has("report"): _report = request.report.merged({"event":"start","uri":request.uri})
		if is_instance_valid(sources): sources.film_playing(str(request.uri))
	_draw_epoch += 1
	_submitted_pts = -1
	_drawn_pts = -1
	_presenting = 0
	_frame_ready = false
	_candidate.paused = true
	var remember_before := _remember_file
	var session_before := media.session_id
	super._commit_candidate(texture)
	if switching and is_instance_valid(sources): sources.keep_comments(session_before,media.session_id)
	if switching: _remember_file = remember_before
	_pc_recording(texture,switching)
	_web_handoff = bool(request.metadata.get("web_handoff",false))
	if not switching and _next_dvd:
		_dvd = _next_dvd
		_next_dvd = null
		disc = _dvd.selection
		disc.poll(_dvd,_desktop_session,Time.get_ticks_msec())
	narration.reset_source(local_uri)
	_binding.material = material
	pc_exports.bind(self)
	if request.has("cast_play"): requested_play = request.cast_play
	if local_uri.begins_with("pcvr-room://"): loop_enabled = false
	_desktop_player.speed_scale = 1.0 if local_uri.begins_with("airplayvideo://") else playback_speed
	if request.metadata.get("location") is Dictionary:
		source_location = request.metadata.location.duplicate(true)
	if switching:
		requested_play = was_playing
		geometry = layout[0]
		stereo_sbs = layout[1]
		top_bottom = layout[2]
		stereo_half = layout[3]
		swap_eyes = layout[4]
		two_views.settle(self,request,true)
		audio_track_id = request.audio
		audio_volume = request.volume
		audio_muted = request.muted
		audio_options_changed.emit(audio_volume, audio_muted)
	else:
		audio_track_id = -1
		viewing_eye = 0
		mirror_horizontal = false
		mirror_vertical = false
		stereo_horizontal = 0.0
		stereo_vertical = 0.0
		auto_vertical = false
		_alignment_probe = null
		stereo_size = 0
		file_rotation = 0.0
		screen_rotation = 0.0
		cinema.free_rotation = 0.0
		if not pip.reopening and not _aspect_lock_applies():
			video_aspect_preset = "original"
			video_aspect_factor = 1.0
		_default_depth_pending = false
		black_bars.restore(null)
		_depth_manual = false
		for key in ImmersiveAdjustments.KEYS: set(key,0.0)
		_layout_basename = display_name if not display_name.is_empty() else MediaUri.filename(local_uri)
		if request.metadata.get("web_fullscreen",false): _layout_basename = ""
		_mode_user_changed = false
		_layout_pending = Naming.from_metadata(_layout_basename, request.metadata, match_filename)
		var stated: Dictionary = _layout_pending.duplicate()
		_match_excluded = _layout_pending.get("server_stereo",false) or request.get("pcvr_alpha",false) or cast_token != 0 \
			or not request.get("restore",true) or local_uri.begins_with("airplayvideo://") or local_uri.begins_with("pcvr-room://")
		if _dvd and disc.menu_session: _layout_pending = {"geometry":Geometry.Geometry.FLAT,"stereo":false}
		if media.format.get("insv",false): _layout_pending.merge({"geometry":Geometry.Geometry.EQUIRECT_360,"stereo":false},true)
		_pc_check_stereo(_layout_pending)
		keep_packed = bool(_layout_pending.get("packed",false))
		swap_eyes = false
		if not _pc_default_mode(stated,request): _resolve_layout(texture.get_width(), texture.get_height())
		preload("res://pcvr/page_view.gd").take(self)
		_remember_file = _keeps_choices(request)
		_mode_memory_cleared = false
		film_sound.begin(local_uri,_remember_file)
		skip_range.begin(local_uri,source_location,request.metadata,true,bool(request.get("restore",true)) and cast_token==0 and not _web_handoff \
			and not request.metadata.get("external_temporary",false) and not local_uri.begins_with("pcvr-room://"))
		skip_range.open_late(int(request.start_ms))
		var remembered := _matching_memory(mode_memory.lookup(local_uri), stated) if _remember_file else {}
		_match_signature = _matching_key() if remembered.is_empty() else str(remembered.get("auto_match",""))
		if not remembered.is_empty():
			_layout_match = null
			_restore_saved_mode(remembered)
			keep_packed = bool(remembered.get("packed_mask",keep_packed))
		two_views.settle(self,request,false,remembered)
		_open_picture(local_uri,_remember_file)
		_picture_pending = false
		_remember_last_picture()
		var path := _local_path(local_uri)
		_bookmark_metadata = request.metadata.duplicate(true)
		_bookmark_metadata.basename = path.get_file() if not path.is_empty() else str(request.metadata.get("basename",_layout_basename))
		_bookmark_metadata.size = int(request.metadata.get("size",0)) if path.is_empty() else -1 if DirAccess.dir_exists_absolute(path) else FileAccess.get_size(path)
		if not cast_token and not disc.menu_session and (not _web_handoff or str(request.metadata.get("bilibili_cid","")).is_empty()): danmaku.open_api(self)
		_bookmark_resolve()
		_request_timeline_points(local_uri)
		if not request.get("disc_change",false): recent_files.suppressed.erase(ModeMemory.key_for(local_uri))
		if local_uri.begins_with("airplayvideo://"):
			_audio_tracks.append({"type":"audio","id":1,"title":"AirPlay"})
		_track_start = request.get("tracks",TrackChoice.new())
		_track_order = _track_start.order
		for item in texture.get_meta("pcvr_tracks", []):
			if item.type == "audio": _audio_tracks.append(_track_start.named(item))
			else: _captions.tracks.append(_track_start.named(item))
		if subtitle_auto_load:
			var preferred := _track_start.caption(_captions.tracks)
			if preferred>0: subtitles.select(preferred)
			else:
				for track in _captions.tracks:
					if track.get("forced", false) or track.get("default", false):
						subtitles.select(track.id)
						break
		if not path.is_empty(): _read_captions(path, true)
		elif is_instance_valid(sources): sources.find_captions(local_uri,_captions_beside.bind(_bookmark_scope_sequence))
		if is_instance_valid(sources):
			if _web_handoff and not str(request.metadata.get("bilibili_cid","")).is_empty(): danmaku.open(sources,str(request.metadata.bilibili_cid))
			elif not path.is_empty(): sources.read_comments(path,media.session_id)
	_apply_geometry()
	buffering.begin(self,texture)
	_frame_ready = true
	if request.metadata.has("_pc_restore"):
		requested_play = bool(request.metadata._pc_restore.playing)
		restore_cast_view(request.metadata._pc_restore.mode)
		_bookmark_metadata.erase("_pc_restore")
	if not switching: listening.reset_source(local_uri)
	if local_uri!=_upscale_overloaded_uri: upscale_overloaded = false
	_upscale_slow_seconds = 0
	if switching and chroma.wanted():
		chroma.bind_session(local_uri,media.session_id)
		_sync_portrait()
	elif keep_packed and packed_mask_available(): set_packed_mask(true)
	else:
		if keep_matte or request.get("pcvr_alpha",false): set_alpha(true)
		if _layout_match != null:
			_default_depth_pending = default_auto_depth and vision.Inference.available()
		elif keep_depth or _default_depth_pending or (not switching and default_auto_depth and not stereo_sbs and geometry==0 and (not _remember_file or _matching_memory(mode_memory.lookup(local_uri)).is_empty())):
			var remember := _remember_file
			_remember_file = false
			_automatic_depth = true
			set_depth(true)
			_automatic_depth = false
			vision.sweep.wanted = false
			_remember_file = remember
			_depth_manual = was_manual
			_default_depth_pending = false
	_sync_transport()
	_update_desktop_state(true)
	_sync_audio_timing()
	var saved := str(texture.get_meta("pcvr_layout",""))
	if not switching and not saved.is_empty() and local_uri.begins_with("file://"):
		media.playback.details.capture_mode = saved
		_capture_layout_pending = true
		_capture_preference_exists = not mode_memory.lookup(local_uri).is_empty()
		_mode_user_changed = false
		_restore_capture_layout()
	if switching:
		if request.get("chosen",false): _remember_sound(audio_track_id)
	elif request.has("tracks"):
		var prefs: Dictionary = _track_start.kept.duplicate()
		var chosen: Dictionary = request.get("disc_tracks",{})
		if int(chosen.get("audio_index",-1))>=0: prefs.erase("audio")
		if int(chosen.get("subtitle_index",-1))!=-1: prefs.erase("subtitle")
		_queue_track_restore(prefs)
		var selected := _track_start.resolve(prefs.subtitle,_captions.tracks) if prefs.has("subtitle") else subtitles.requested_track
		if selected!=TrackMemory.UNRESOLVED and (selected>0 or prefs.has("subtitle")): set_subtitle_track(selected,false)
		if _remember_file and not request.get("pcvr_alpha",false):
			chroma.apply_saved(chroma_memory.lookup(local_uri))
			if chroma.wanted():
				chroma.requested = false
				set_chroma_key(true)
		var playing := int(texture.get_meta("pcvr_audio",0))
		if prefs.has("audio"):
			var audio := _track_start.resolve(prefs.audio,_audio_tracks)
			if audio!=TrackMemory.UNRESOLVED and set_audio_options(audio,audio_volume,audio_muted): _track_restore.erase("audio")
		# Already playing. Named here, so that the menu shows it and both eyes or one keep it.
		elif playing>0 and (_track_start.picked==playing or int(chosen.get("audio_index",-1))>=0):
			if _track_start.picked==playing:
				preload("res://scripts/diagnostic_log.gd").record("track_language",{"channel":"audio","session_id":media.session_id,"automatic":_track_start.order.automatic})
			set_audio_options(playing,audio_volume,audio_muted)
	if not switching and _dvd and request.has("disc_tracks"): _menu_captions(request.disc_tracks,_dvd.report.get("bluray",false))
	if not switching: _captions_open = -1 if _track_choices.has("subtitle") or int(request.get("disc_tracks",{}).get("subtitle_index",-1))!=-1 else _caption_epoch

func pip_available(count: int = 1) -> bool:
	return not _suspended and not cast_token and not _dvd and captures.recording.is_empty() and super.pip_available(count)

func _layout_match_image(pair: Dictionary) -> Image:
	return await _sample_stereo_frame(pair, Vector4(0, 0, 1, 1), _layout_sample_size())

func _sample_stereo_frame(_pair: Dictionary, crop: Vector4, size: Vector2i) -> Image:
	if not _frame_ready or not _desktop_texture: return null
	var source := _desktop_texture
	var image := await Thumbnails.capture(self, source.get_rid(), false, false,
		crop, Vector2.ONE, false, size)
	return image if source == _desktop_texture else null

func pc_eye_light(owner: Node,pair: Dictionary) -> Image:
	if not _frame_ready or not _desktop_texture or int(pair.get("session_id",-1))!=media.session_id: return null
	var frame := _desktop_texture
	var crop := Thumbnails.crop_for(geometry,Vector2(frame.get_size()))
	var pixels := await Thumbnails.capture(owner,frame.get_rid(),false,stereo_sbs,crop,Vector2.ONE,top_bottom,Vector2i(32,18) if owner.get("detail")==true else Vector2i(16,9)) # the terrace's pool shows the picture itself
	if not is_inside_tree() or frame!=_desktop_texture or pair.session_id!=media.session_id: return null
	return pixels

func _update_desktop_state(notify: bool) -> void:
	if not _has_desktop_video(): return
	super._update_desktop_state(false)
	if not read_aloud.report.is_empty(): media.playback.narration = read_aloud.report
	var hardware := bool(_desktop_texture.get_meta("pcvr_d3d11", false))
	media.decoder = "FFmpeg D3D11VA" if hardware else "FFmpeg software"
	media.playback.backend = "pcvr_ffmpeg"
	var direct := bool(_desktop_texture.get_meta("pcvr_gpu", false))
	media.playback.details.hwdec_current = "no" if direct and not hardware else "d3d11va" if direct else ("d3d11va-copy" if hardware else "no")
	var hdr := int(_desktop_texture.get_meta("pcvr_hdr",0))
	media.playback.details.hdr_source = hdr!=0
	media.playback.details.video_hdr = "HDR10" if hdr==1 else ("HLG" if hdr==2 else "")
	var profile := int(_desktop_texture.get_meta("pcvr_dolby_profile",0))
	var layer := int(_desktop_texture.get_meta("pcvr_dolby_layer",0)) # negative: there, and not to be had
	media.playback.details.dolby_vision_profile = str(profile) if profile else ""
	media.playback.details.dolby_vision_el_type = ["","FEL","MEL"][absi(layer)]
	media.playback.details.fel_enabled = layer>=0
	var convert := hdr if hdr_to_sdr_mode()==HdrToSdr.ON else 0
	if material:
		var key := chroma.material_or_null()
		if key and key.get_shader_parameter("pc_hdr")!=convert: key.set_shader_parameter("pc_hdr",convert)
		if material.get_shader_parameter("pc_hdr")!=convert: material.set_shader_parameter("pc_hdr",convert)
		var matrix := bool(_desktop_texture.get_meta("pcvr_709",false))
		if material.get_shader_parameter("pc_matrix709")!=matrix: material.set_shader_parameter("pc_matrix709",matrix)
		if key and key.get_shader_parameter("pc_matrix709")!=matrix: key.set_shader_parameter("pc_matrix709",matrix)
	media.playback.details.pcvr_views = two_views.found(self).get("kind","")
	media.playback.details.pcvr_transfer = "d3d11-gl" if direct else "cpu-rgba"
	media.playback.details.playback_speed = _desktop_player.speed_scale
	media.playback.details.merge(buffering.details(_desktop_texture,Time.get_ticks_msec(),int(_bookmark_metadata.get("size",0))),true)
	if local_uri.begins_with("airplayvideo://") and (media.format.width!=_desktop_texture.get_width() or media.format.height!=_desktop_texture.get_height()):
		media.format.width = _desktop_texture.get_width()
		media.format.height = _desktop_texture.get_height()
		media.format_revision += 1
		bind_output(_desktop_texture)
		material.set_shader_parameter("source_size",_desktop_texture.get_size())
		_apply_geometry()
	media.playback.details.container_fps = str(_desktop_texture.get_meta("pcvr_fps",0.0))
	media.playback.details.audio_tracks = _audio_tracks
	media.playback.details.pcvr_model = vision.active
	media.playback.details.pcvr_inference = vision._live().backend
	media.playback.details.audio_track_id = 0 if audio_track_id == 0 else int(_desktop_texture.get_meta("pcvr_audio", 0))
	media.playback.details.subtitle_tracks = _captions.tracks
	media.playback.details.subtitle_track_id = subtitles.requested_track
	pc_reverse.correct()
	if _suspended and media.state == "playing":
		media.state = "paused"
		media.playback.state = media.state
	if notify and _frame_ready:
		_desktop_notify_after = Time.get_ticks_msec() + 200
		changed.emit()

func layout_snapshot() -> Dictionary:
	var value := super.layout_snapshot()
	value.backend = "pcvr_ffmpeg"
	if value.has("subtitles"):
		value.subtitles.erase("text")
		value.subtitles.erase("cue")
	value.device_validation = "unverified"
	value["decoded_pts_ms"] = _desktop_texture.get_meta("pcvr_pts_ms", -1) if _desktop_texture else -1
	value["decoded_seek"] = _desktop_texture.get_meta("pcvr_seek_id", -1) if _desktop_texture else -1
	return value

func snapshot() -> Dictionary:
	var result := super.snapshot()
	result.backend = "pcvr_ffmpeg"
	result.media.backend = result.backend
	result.media.device_validation = "unverified"
	return result

func mode_action_allowed(operation: String) -> bool:
	# What a spatial video is stays with the file, as on the headset.
	if is_spatial_video() and (operation in ["stereo","projection","depth","depth_strength","depth_position","depth_foreground"] \
			or operation.begins_with("stereo_") or operation.begins_with("projection_") or operation.begins_with("fov_")): return false
	return preload("res://pcvr/capabilities.gd").allows(operation)

func _packed_mask_shown() -> bool:
	return packed_mask_on() and packed_mask_available() and Geometry.packed_frame_compatible(media.format,stereo_sbs)

func packed_mask_available() -> bool:
	return _has_desktop_video() and super.packed_mask_available() and Geometry.packed_frame_compatible(media.format,stereo_sbs)

func _apply_packed() -> void:
	if not material: return
	super._apply_packed()
	if alpha_requested and (vision.mask_worker.preview if vision.mask_worker else vision.preview if vision.active!="depth" else null): alpha_enabled = true

func set_packed_mask(enabled: bool) -> void:
	if enabled and not packed_mask_available(): return
	if enabled:
		if chroma.wanted(): _stop_key()
		if alpha_requested: set_alpha(false)
		if depth_requested: set_depth(false)
	packed_file = enabled
	packed_alpha = enabled
	_apply_packed()
	_remember_mode()
	changed.emit()

func chroma_available() -> bool:
	return _has_desktop_video() and not is_spatial_video()

func _stop_key() -> void:
	chroma.reset_and_restore(panel,_binding,material)
	# Drop the reference to the decoder's texture on close or stream replacement.
	if chroma.material_or_null(): chroma.material_or_null().set_shader_parameter("color_texture",null)

func set_chroma_key(enabled: bool) -> bool:
	if enabled==chroma.wanted(): return true
	if enabled:
		if not chroma_available(): return false
		chroma.suspended_session = {"alpha":alpha_requested,"depth":depth_requested,"packed":packed_mask_on()}
		if alpha_requested: set_alpha(false)
		if depth_requested: set_depth(false)
		if packed_mask_on(): set_packed_mask(false)
		chroma.requested = true
		chroma.bind_session(local_uri,media.session_id)
		_sync_portrait()
		if chroma.active: _remember_chroma()
		else:
			set_chroma_key(false)
			return false
	else:
		_forget_chroma()
		var saved := chroma.suspended_session.duplicate()
		_stop_key()
		if saved.get("packed",false): set_packed_mask(true)
		else:
			if saved.get("alpha",false): set_alpha(true)
			if saved.get("depth",false):
				set_depth(true)
				vision.sweep.wanted = false
	changed.emit()
	return true


func _sync_portrait() -> void:
	if not chroma.wanted():
		super._sync_portrait()
		return
	if not material or not panel or not _desktop_texture: return
	if not chroma.material_or_null():
		chroma._chroma_material = chroma.create_standalone_material()
	var key := chroma.material_or_null()
	if not key or not key.shader: return
	# Same RGBA path and uniforms as the shared eye-buffer shader. The Windows
	# decoder has no Android texture ticket and owns the texture lifetime.
	for param in key.shader.get_shader_uniform_list():
		var name := StringName(param.name)
		if name.begins_with("chroma_"): continue
		var value: Variant = material.get_shader_parameter(name)
		if value!=null: key.set_shader_parameter(name,value)
	key.set_shader_parameter("color_texture",_desktop_texture)
	chroma.apply_uniforms(key)
	panel.material_override = key
	chroma.active = true

## The eyedropper reads the desktop texture, through the same shader the key draws with.
func share_key_pick(target: ShaderMaterial) -> bool:
	if not material or not _desktop_texture: return false
	target.shader = chroma.pick_shader(false)
	if not target.shader: return false
	for param in target.shader.get_shader_uniform_list():
		var name := StringName(param.name)
		if name.begins_with("chroma_"): continue
		var value: Variant = material.get_shader_parameter(name)
		if value!=null: target.set_shader_parameter(name,value)
	target.set_shader_parameter("color_texture",_desktop_texture)
	return true

func release_key_pick(target: ShaderMaterial) -> void:
	target.set_shader_parameter("color_texture",null)

# The key owns a copy of the picture material. No Android frame rebind refreshes
# it here, so view changes and the per-frame eye axis have to reach both.
func _apply_stereo_view() -> void:
	super._apply_stereo_view()
	if chroma.active and chroma.wanted(): _sync_portrait()

## Nothing to measure before the first picture.
func pc_focus_frame() -> Vector2i:
	if not _frame_ready or not _desktop_texture or not pc_focus.available(): return Vector2i.ZERO
	pc_focus.source = _desktop_texture
	return Vector2i(_desktop_texture.get_size())

func _autofocus_lens() -> Dictionary:
	var size := pc_focus_frame()
	if size==Vector2i.ZERO or packed_file: return {}
	return {"texture":0,"external":false,"fov":float(fisheye_fov),"half":stereo_half,"size":Vector2(size),"scale":Vector2.ONE}

func _apply_stereo_focus() -> void:
	super._apply_stereo_focus()
	var key := chroma.material_or_null()
	if not material or not chroma.active or not key: return
	for name in ["focus_scale","focus_offset","focus_centre"]:
		key.set_shader_parameter(name,material.get_shader_parameter(name))

func set_alpha(enabled: bool) -> bool:
	if enabled and (not _has_desktop_video() or disc.menu_session or not vision.Inference.available()): return false
	if enabled==alpha_requested: return true
	if enabled and chroma.wanted(): _stop_key()
	if enabled and packed_mask_on(): set_packed_mask(false)
	# Toggling the independent mask must not reload the live depth model.
	if depth_requested and vision.active=="depth":
		vision.reset_matte(self)
	else:
		vision.clear(self,not depth_requested)
	alpha_requested = enabled
	if enabled: vision.sweep.end() # it would cover the room
	_apply_geometry()
	changed.emit()
	return true

var _automatic_depth := false # a film just opened, not the viewer

func set_depth(enabled: bool) -> bool:
	if enabled and (not _has_desktop_video() or geometry!=0 or stereo_sbs or disc.menu_session or not vision.Inference.available()): return false
	if enabled==depth_requested: return true
	if enabled and chroma.wanted(): _stop_key()
	if enabled and packed_mask_on(): set_packed_mask(false)
	if not _automatic_depth: _unlock_mode()
	vision.clear(self,true)
	depth_requested = enabled
	auto_depth = enabled
	_depth_manual = enabled
	vision.sweep.wanted = enabled
	_remember_mode()
	_apply_geometry()
	changed.emit()
	return true

## The headset cannot run both models, so its 3D button bends the cutout by its mask instead.
## Here the depth model works next to the mask: the button and its strength are those of any film.
func portrait_requested() -> bool: return false

func alpha_ready() -> bool: return alpha_enabled and (vision.mask_worker.shown if vision.mask_worker else vision.shown)>=0
func depth_ready() -> bool: return depth_enabled and vision.shown>=0

func set_projection(value: int) -> void:
	if not _choose_projection(value): return
	if depth_requested and geometry!=0: set_depth(false)
	if alpha_requested: vision.clear(self)
	_clear_incompatible_packed_mask()
	if geometry == Geometry.Geometry.HALF_EQUIRECT and not stereo_sbs:
		stereo_sbs = true
		top_bottom = false
		stereo_half = false
	_apply_geometry()
	_remember_mode()
	changed.emit()

func cycle_projection() -> void:
	set_projection((geometry + 1) % 4)

func set_stereo_layout(layout: int) -> void:
	if layout < 0 or layout > 4 or is_spatial_video(): return
	if frame_sequential:
		two_views.leave(self,layout)
		return
	if layout!=stereo_layout(): _unlock_mode()
	if depth_requested and layout!=0: set_depth(false)
	if alpha_requested: vision.clear(self)
	stereo_sbs = layout != 0
	top_bottom = layout in [2, 4]
	stereo_half = layout in [3, 4]
	_clear_incompatible_packed_mask()
	_apply_geometry()
	_remember_mode()
	changed.emit()

func toggle_stereo() -> void:
	set_stereo_layout(0 if stereo_sbs and top_bottom else (2 if stereo_sbs else 1))

func _request_revision(_position_ms: int = -1, _mode: String = "", _source_reset: bool = false,
		_initial_layout: bool = false, _forward_keyframe: bool = false) -> void:
	_apply_geometry()

func suspend_for_xr(value: bool) -> void:
	if _suspended == value: return
	if value: captures.stop()
	_suspended = value
	if value:
		read_aloud.reset()
		vision.clear(self)
		listening.clear_audio()
		_clear_caption()
	if _candidate: _candidate.paused = value
	if not value:
		if _candidate: _candidate_request.started = Time.get_ticks_msec()
		if control.in_flight:
			_deadline = Time.get_ticks_msec() + _seek_wait()
			_desktop_seek_after = _deadline
	_sync_transport()
	_update_desktop_state(true)

func _apply_desktop_audio() -> void:
	if _desktop_player and (not _frame_ready or _suspended or _waiting_audio or audio_track_id == 0 or control.in_flight != 0):
		_desktop_player.volume_db = -80.0
	else:
		super._apply_desktop_audio()
		if _desktop_player and system_volume.supported(): _desktop_player.volume_db = 0
		if _desktop_player and read_aloud.duck<1.0:
			_desktop_player.volume_db = maxf(-80,_desktop_player.volume_db+linear_to_db(maxf(0.0001,read_aloud.duck)))
	if listening is PcSpeech and listening.capture: listening.volume()

func _sync_transport() -> void:
	if not _has_desktop_video(): return
	_desktop_player.paused = _suspended or _waiting_audio or reverse.active or (_presenting != 0) or ((not requested_play or _tune_hold) and control.in_flight == 0)
	if reverse.active and control.in_flight == 0: reverse.play(requested_play and not _tune_hold and not _suspended and not vr_passthrough.active())
	_apply_desktop_audio()

## The end of a loop being moved stands still (bookmark_loop.gd). The shared code tells the headset's player.
func set_tune_hold(held: bool, resume: bool = true) -> void:
	if held == _tune_hold: return
	super(held, resume)
	_sync_transport()
	_update_desktop_state(true)

## Reading aloud and the effects have a state of their own here (scrub_push in the shared code).
func scrub_push() -> bool:
	return super() and not alpha_enabled and read_aloud.session<=0

## There is no compositor layer here to ask for (scrub_live): a film on this PC or its network drive,
## with nothing that starts over on every seek.
func tune_live() -> bool:
	if not (ModeMemory.Privacy.is_local(local_uri) or local_uri.begins_with("smb://")): return false
	if alpha_requested or alpha_enabled or depth_requested or depth_enabled or narration.enabled or read_aloud.session>0 or listening.enabled: return false
	return disc.playing<0 and not disc.menu_session and not MediaUri.filename(local_uri).to_lower().ends_with(".iso")

## The film starts to play backwards: its own player rests, and the words of the place it was left at go.
func pc_backwards() -> void:
	_sync_transport()
	_clear_caption()
	_update_desktop_state(true)

## Shared code settles requested_play first and then asks for this, which there is the headset's player.
func _set_backend_playing(_id: int, _playing: bool) -> void:
	_sync_transport()

func set_playback_speed(value: float, remember: bool = true) -> bool:
	if local_uri.begins_with("airplayvideo://"): return false
	if not _has_desktop_video() or not is_finite(value) or value < 0.25 or value > 3.0: return false
	if not is_equal_approx(value,1.0): captures.stop()
	_desktop_player.speed_scale = value
	if not is_equal_approx(_desktop_player.speed_scale, value): return false
	playback_speed = value
	if remember: preferred_playback_speed = value
	_update_desktop_state(true)
	return true

func _can_save_timing(uri: String) -> bool:
	return not _web_handoff and cast_token==0 and ModeMemory.Privacy.persist_allowed(uri)

func set_audio_delay(seconds: float) -> bool:
	if not _has_desktop_video() or not is_finite(seconds): return false
	audio_delay = AudioTiming.delay(seconds)
	pc_sync_delay()
	_audio_delay_pending = false
	changed.emit()
	return true

func pause_playback() -> void:
	read_aloud.reset()
	requested_play = false
	_sync_transport()
	_update_desktop_state(true)

func toggle_play() -> void:
	super.toggle_play()
	if not requested_play: read_aloud.reset()
	elif buffering.retry(self): seek_absolute(control.display_position_ms(),SeekPolicy.EXACT)
	_sync_transport()
	_report_frame(true)

func _seek_wait() -> int: return maxi(open_timeout_ms,30000 if buffering.distant else 15000)

## In speed mode a film goes on from a key picture, at once: the one before the target, or for a skip
## forward the one after it, or a short step would end where it began. Near the end, where there may
## be none, and for films of two files or two eyes the decoder goes to the very place (pcvr_demux.inc).
const KEY_AFTER_LIMIT_MS := 10000

func seek_absolute(position_ms: int, mode: String = "", _loop_return: bool = false, forward_keyframe: bool = false) -> bool:
	if not _has_desktop_video() or control.duration_ms <= 0 or disc.menu_session: return false
	if _waiting_audio: _cancel_candidate()
	captures.stop()
	if not _loop_return:
		bookmark_loop.manual_seek(position_ms)
		skip_range.manual_seek()
	if reverse.active:
		if not bookmark_loop.active: return reverse.seek(position_ms)
		reverse.leave()
	buffering.retry(self)
	read_aloud.reset()
	_draw_epoch += 1
	_submitted_pts = -1
	_drawn_pts = -1
	vision.hold(self)
	listening.clear_audio()
	_clear_caption()
	if media.state == "ended" or _desktop_completed: _desktop_player.play()
	_desktop_completed = false
	control.seek_absolute(position_ms)
	var request := control.take_pending()
	_presenting = 0
	_deadline = Time.get_ticks_msec() + _seek_wait()
	_desktop_seek_after = _deadline
	media.state = "seeking"
	_sync_transport()
	_last_seek_mode = SeekPolicy.EXACT if bookmark_loop.active else SeekPolicy.normalize(seek_mode if mode.is_empty() else mode)
	if _last_seek_mode==SeekPolicy.SPEED:
		_desktop_texture.set_meta("pcvr_near_key",2 if forward_keyframe and request.target_ms+KEY_AFTER_LIMIT_MS<control.duration_ms else 1)
	elif _desktop_texture.has_meta("pcvr_near_key"): _desktop_texture.remove_meta("pcvr_near_key")
	_desktop_player.stream_position = float(request.target_ms) / 1000.0
	changed.emit()
	return true

func _process(_delta: float) -> void:
	_poll_dvd()
	_finish_captions()
	vision.rest(_has_desktop_video() and (depth_requested or alpha_requested))
	_tick_model_wait()
	if _suspended: return
	if _candidate: _poll_candidate()
	if not _has_desktop_video(): return
	var now := Time.get_ticks_msec()
	if control.in_flight and not reverse.active:
		if now >= _deadline:
			control.reject()
			_desktop_seek_after = 0
			_presenting = 0
			_sync_transport()
			if buffering.distant and float(_desktop_texture.get_meta("pcvr_ahead_ms",0.0))<=0.0: buffering.fail(self,"MPV_READ_STALL",0)
			else: _desktop_error("Seek failed")
		elif not _presenting and _desktop_texture.has_meta("pcvr_request_id") and _decoded_image_ready(_desktop_texture):
			_presenting = control.in_flight
			_sync_transport()
			RenderingServer.frame_post_draw.connect(_presented.bind(_desktop_session, _presenting,
				roundi(float(_desktop_texture.get_meta("pcvr_pts_ms")))), CONNECT_ONE_SHOT)
	# Held as a ball in the room: as in the shared player, nothing below runs, or it would bring captions back over it.
	if vr_passthrough.active():
		danmaku.suspend()
		vr_passthrough.poll(minf(_delta,1.0/30.0))
		if vr_passthrough.active():
			narration.apply()
			return
	if _desktop_player.paused and _desktop_player.stream.has_method("publish"): _desktop_player.stream.publish()
	_update_desktop_state(now >= _desktop_notify_after)
	reverse.tick()
	if Surround.tell(film_sound,_desktop_texture,media.session_id): changed.emit()
	subtitle_search.observe()
	pc_subtitles.deliver()
	_restore_captions()
	_restore_sound()
	buffering.tick(self,now)
	two_views.tick(self)
	if is_instance_valid(sources) and sources.comments_ready(media.session_id):
		danmaku.open_sidecar(sources)
		changed.emit()
	if reverse.active: danmaku.suspend()
	else: danmaku.tick(self,_delta)
	if panel and geometry!=Geometry.Geometry.FLAT:
		_center_on_view()
	_tick_autofocus(_delta) # also stereo size and a locked view, which follow the viewer's eye axis
	pip.sync()
	# Run the shared view-angle controller at render cadence, even on pause.
	_tick_subtitle_follow(_delta)
	if not control.in_flight and _frame_ready and _decoded_image_ready(_desktop_texture):
		if _layout_match != null: _tick_layout_match()
		var pts := roundi(float(_desktop_texture.get_meta("pcvr_pts_ms")))
		if pts != _submitted_pts:
			_submitted_pts = pts
			RenderingServer.frame_post_draw.connect(_drawn.bind(_desktop_session, _draw_epoch, pts), CONNECT_ONE_SHOT)
		vision.tick(self,pts)
		pc_picture.tick(self,pts)
		check_upscale_load()
		_pc_check_anime4k(now,pc_picture.Between.refresh_rate(),Engine.get_frames_per_second())
	if not reverse.active and not control.in_flight and _frame_ready and _decoded_image_ready(_desktop_texture):
		if _caption_jobs.is_empty(): listening.try_auto_start()
		listening.tick_audio()
		if media.state!="ended" and not _waiting_audio and (narration.enabled or read_aloud.session>0 or read_aloud.preview):
			narration.apply()
			read_aloud.tick(self)
		_poll_subtitles()
		bookmark_loop.tick()
		skip_range.tick()
	_film_depth.sync(material,_solid_screen(),_screen_edge,_surface_front_only)
	_refresh_scene_overlay()

var _film_depth := preload("res://pcvr/film_depth.gd").new()

## A whole picture on a flat screen, with nothing cut out of it.
func _solid_screen() -> bool:
	return geometry==Geometry.Geometry.FLAT and panel and panel.material_override==material and not alpha_enabled \
		and not _packed_mask_shown() and not chroma.wanted()

## The person drawn before a room's walls is a copy of the picture's material. On the headset every frame that is
## bound renews it; the mask, the depth and the eyes' axis reach only the original here.
func _refresh_scene_overlay() -> void:
	if not _cinema_alpha_overlay or not _scene_overlay or panel.material_override!=_scene_overlay.material: return
	_scene_overlay.restore(panel)
	_sync_scene_overlay()

func _drawn(session: int, epoch: int, pts: int) -> void:
	if session != _desktop_session or epoch != _draw_epoch or _suspended or not _frame_ready or control.in_flight: return
	if pts != _drawn_pts: media.frame_counter += 1
	_drawn_pts = pts
	media.last_pair = {"session_id":media.session_id,"source_pts_verified":true,"pts_us":pts*1000}
	frame_step.presented(pts*1000)
	_report_frame()
	_record_history()

func _presented(session: int, id: int, pts: int) -> void:
	if session != _desktop_session or id != _presenting or id != control.in_flight: return
	_presenting = 0
	if _suspended or not control.first_frame(pts): return
	_desktop_seek_after = 0
	_sync_transport()
	_update_desktop_state(true)
	_drawn(session, _draw_epoch, pts)
	seek_presented.emit(id, pts)

## The player's own platform stays empty here; the chapters come from the same place as the film.
func _request_timeline_points(uri: String) -> void:
	_episode = EpisodeLabel.playing(_episode,uri,_bookmark_metadata)
	if cast_token>0: return
	if not _point_source.loaded.is_connected(_on_timeline_points): _point_source.loaded.connect(_on_timeline_points)
	if not _point_source.identified.is_connected(_on_episode_identified): _point_source.identified.connect(_on_episode_identified)
	_point_source.platform = sources
	_point_source.start(uri,_bookmark_metadata)

func close_video() -> void:
	if not pip.reopening: vr_passthrough.finish(false)
	captures.stop()
	captures.cancel_export(local_uri)
	_end_report()
	if is_instance_valid(sources): sources._active_private.clear(); sources.film_playing("")
	_record_history(true)
	_presenting = 0
	_frame_ready = false
	_reset_media()
	super.close_video()

func _reset_media() -> void:
	reverse.drop()
	_clear_layout_match()
	pc_focus.source = null # A closed film's last picture is not kept.
	if _dvd:
		_dvd.stop()
		_dvd = null
	disc.reset()
	disc_menu.reset()
	network.finish()
	buffering.reset()
	read_aloud.reset(true)
	narration.reset_source()
	pip.clear()
	pc_picture.clear(self)
	_binding.detach_windows()
	frame_step.clear()
	_audio_timing_key = ""
	audio_delay = 0.0
	danmaku.close()
	if is_instance_valid(sources): sources.close_comments()
	if chroma.wanted(): _stop_key()
	packed_alpha = false
	packed_file = false
	if material: material.set_shader_parameter("packed_alpha",false)
	vision.clear(self,true)
	alpha_requested = false
	depth_requested = false
	auto_depth = false
	listening.clear_audio()
	listening.detach()
	listening.reset_source()
	_bookmark_scope_sequence += 1
	bookmark_loop.reset()
	_bookmark_metadata.clear()
	_bookmark_media_id = ""
	_bookmark_cache_revision = -1
	_bookmark_rows.clear()
	_point_source.cancel()
	_timeline_points = []
	_history_started = false
	_history_save_ms = 0
	_audio_tracks.clear()
	_caption_epoch += 1
	_reset_subtitle_files()
	_subtitle_timing_key = ""
	_remember_file = false
	dual_subtitles.reset()
	_captions.reset()
	_clear_caption()
	subtitles.select(0)
	subtitle_delay = 0.0
	subtitles.set_delay(0.0)
	_track_restore.clear()
	_track_choices.clear()
	_dual_restoring = false
	pc_subtitles.close()

# Reuse the same left-eye crop, GPU downsample and played-picture cache as
# the standalone player. Take one sample per session, never a full 8K readback.
var _pc_cover_session := -1

func _pc_cover(session: int, uri: String, generation: int) -> void:
	if not _desktop_texture or _desktop_session!=session or local_uri!=uri or _web_handoff: return
	if not pc_exports.original_capture_supported() or Thumbnails.has_played_picture(uri): return
	var packed: PackedByteArray = _desktop_texture.get_meta("pcvr_cover",PackedByteArray())
	if _wants_embedded_cover() and not packed.is_empty():
		var found := {}
		var task := WorkerThreadPool.add_task(func(): found.merge(preload("res://pcvr/sources.gd")._cover(packed)))
		while not WorkerThreadPool.is_task_completed(task): await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if session!=_desktop_session or local_uri!=uri or generation!=Thumbnails.generation: return
		if found.has("image") and Thumbnails.store(uri,found.image): return
	var size := Vector2(_desktop_texture.get_size())
	if stereo_sbs: size *= Vector2(1,0.5) if top_bottom else Vector2(0.5,1)
	var image := await Thumbnails.capture(self,_desktop_texture.get_rid(),false,stereo_sbs,Thumbnails.crop_for(geometry,size),Vector2.ONE,top_bottom)
	if image and session==_desktop_session and local_uri==uri and generation==Thumbnails.generation and pc_exports.original_capture_supported():
		Thumbnails.store(uri,image)

# "Set as preview picture": the frame on the screen, cut the same way.
func preview_ready() -> bool: return _desktop_texture!=null and _desktop_session==media.session_id and _frame_ready and not _suspended

func preview_needs() -> String:
	if local_uri.begins_with("pcvr-cast://") or local_uri.begins_with("pcvr-room://") or not pc_exports.original_capture_supported(): return "Unavailable for this video"
	return super()

func _preview_image(_pair: Dictionary) -> Array:
	var size := Vector2(_desktop_texture.get_size())
	if stereo_sbs: size *= Vector2(1,0.5) if top_bottom else Vector2(0.5,1)
	return [await Thumbnails.capture(self,_desktop_texture.get_rid(),false,stereo_sbs,Thumbnails.crop_for(geometry,size),Vector2.ONE,top_bottom),""]

func _record_history(force: bool = false) -> void:
	if _web_handoff or local_uri.begins_with("webvideo://"): return
	if disc.extra(): return
	if cast_token>0 or local_uri.begins_with("pcvr-cast://") or local_uri.begins_with("pcvr-room://"): return
	if not history_enabled or not _frame_ready or _drawn_pts < 0 or control.in_flight or not _has_desktop_video(): return
	if not ModeMemory.Privacy.record_allowed(local_uri): return
	var removed := recent_files.suppressed.has(ModeMemory.key_for(local_uri))
	if removed and (not force or not _history_started): return
	var now := Time.get_ticks_msec()
	if not removed and _pc_cover_session!=_desktop_session and _drawn_pts>=350 and pc_exports.original_capture_supported():
		_pc_cover_session = _desktop_session
		_pc_cover.call_deferred(_desktop_session,local_uri,Thumbnails.generation)
	if not force and now < _history_save_ms: return
	_history_save_ms = now + 5000
	if not _history_started:
		if not recent_files.opened(local_uri, display_name, true): return
		recent_files.set_location(local_uri, source_location)
		_history_started = true
		force = true
	if not recent_files.save_progress(local_uri, _drawn_pts, control.duration_ms, media.state == "ended" or skip_range.over(_drawn_pts), force):
		Log.record("recent_file_save_failed", {"error": recent_files.last_error})

func bookmark_snapshot() -> Dictionary:
	if not _frame_ready or _suspended or _candidate or control.in_flight or control.pending or not bookmark_seekable(): return {}
	if _drawn_pts < 0 or _drawn_pts >= control.duration_ms or not panel.visible: return {}
	return {"scope": bookmark_scope(), "position_ms": _drawn_pts}

func _new_player() -> VideoStreamPlayer:
	var player := super._new_player()
	player.bus = preload("res://pcvr/ears.gd").bus()
	return player

func _on_desktop_finished(player: VideoStreamPlayer) -> void:
	if player==_desktop_player: read_aloud.reset()
	if player == _desktop_player: captures.stop()
	if player == _desktop_player and loop_enabled and requested_play:
		vision.clear(self)
		listening.clear_audio()
		_clear_caption()
	super._on_desktop_finished(player)
	if player == _desktop_player and media.state == "ended":
		_end_report()
		_record_history(true)
		_clear_caption()

## Only this is a choice of the viewer's, kept for the film. The volume, a remembered track and a preferred language are not.
var _choosing_audio := false
func select_audio_track(track_id: int) -> bool:
	_choosing_audio = true
	var taken := set_audio_options(track_id, audio_volume, audio_muted)
	_choosing_audio = false
	return taken

## "Automatic" would later be the language preferred then. What it is for this film now is what was chosen.
func _remember_sound(id: int) -> void:
	if id<0: id = int(_desktop_texture.get_meta("pcvr_audio",0))
	if id>0 or audio_track_id==0: _remember_track("audio",id)

var _track_start := TrackChoice.new()
var _captions_open := -1 # the state of _caption_epoch in which a file beside the film may still go on by itself

func _keeps_choices(request: Dictionary) -> bool:
	return bool(request.get("restore",true)) and cast_token==0 and not request.metadata.get("web_handoff",false) \
		and not request.metadata.get("external_temporary",false) and not request.metadata.get("web_fullscreen",false) \
		and not request.uri.begins_with("pcvr-room://") and not request.uri.begins_with("cloud://hidden115-") \
		and ModeMemory.Privacy.settings_allowed(request.uri)

## A stream that knows which sound to start with. One that is only opened again is told.
func _track_stream(request: Dictionary,reader: DVDInput = null) -> Object:
	var stream: Object = ClassDB.instantiate("VideoStreamFFmpeg")
	request.erase("tracks")
	if _waiting_audio or not (request.get("restore",true) or cast_token>0): return stream
	var start := TrackChoice.new()
	start.order = TrackLanguage.resolve(track_preferences,I18n.choice,OS.get_locale())
	start.disc = reader!=null or skip_range.disc(request.uri) or two_views.remote_disc(request.uri,request.title)
	if reader: start.names = reader.track_names()
	if _keeps_choices(request): start.kept = track_memory.lookup(request.uri)
	elif request.get("disc_change",false): start.kept = _track_choices.duplicate(true) # until it is closed
	# Changing the volume used to be taken for a choice of the film's own sound.
	if int(start.kept.get("audio",{}).get("id",0))==-1: start.kept.erase("audio")
	request.tracks = start
	stream.set_meta(TrackChoice.META,func(found: Array) -> int: return start.sound(found)) # keeps it while a worker asks
	return stream

## The same file at the same place through another stream: a different sound track, or its eyes paired or not.
func _pc_reopen(track_id: int, volume: float, muted: bool, how: Dictionary) -> bool:
	read_aloud.reset()
	_waiting_audio = true
	_sync_transport()
	var request := {"uri":local_uri,"title":display_name,"start_ms":control.observed_position_ms,
		"metadata":{"location":source_location.duplicate(true)},"finished":false,"audio":track_id,"volume":volume,"muted":muted}.merged(how)
	if _dvd: return _dvd_stream(_dvd,request)
	for track in _audio_tracks:
		if track.id==track_id and track.get("external",false): request.sound = {"id":track_id,"name":track.title}
	if _local_path(local_uri).is_empty(): return _open_network(request)
	return _open_file(request)

func set_audio_options(track_id: int, volume: float, muted: bool) -> bool:
	if not _has_desktop_video() or track_id < -1 or not is_finite(volume) or volume < 0 or volume > 100: return false
	if track_id > 0 and not _audio_tracks.any(func(t): return t.id == track_id): return false
	if not local_uri.begins_with("airplayvideo://") and track_id != audio_track_id and track_id != 0 and (track_id == -1 or track_id != int(_desktop_texture.get_meta("pcvr_audio", 0))):
		# The menu itself chooses the sound of what it shows.
		if control.in_flight or _candidate or _opening or _next_dvd or media.state == "ended" or (_dvd and _dvd.feed): return false
		return _pc_reopen(track_id,volume,muted,{"views":_views,"chosen":_choosing_audio})
	if _waiting_audio: _cancel_candidate()
	audio_track_id = track_id
	audio_volume = volume
	audio_muted = muted or volume <= 0.0
	_apply_desktop_audio()
	audio_options_changed.emit(audio_volume, audio_muted)
	_update_desktop_state(true)
	if _choosing_audio: _remember_sound(track_id)
	_sync_audio_timing()
	return true

func set_subtitle_track(track_id: int, _remember: bool = true) -> bool:
	if not _has_desktop_video() or track_id < -1: return false
	if track_id > 0:
		var index := _captions.tracks.find_custom(func(t): return t.id == track_id)
		if index < 0: return false
		var track := _captions.tracks[index]
		if track.has("path") and not _captions.loaded(track_id): return _load_caption(track.path,false,_remember,int(track.get("stream",-1)))
	if dual_subtitles.enabled and (track_id<=0 or track_id==dual_subtitles.state.requested_track):
		dual_subtitles.reset()
	listening.subtitle_selected(track_id,_remember)
	_caption_epoch += 1
	subtitle_file_loading = ""
	subtitle_file_error = ""
	_clear_caption()
	subtitles.select(maxi(track_id, 0))
	if _remember: _remember_track("subtitle",track_id)
	var key := ""
	for item in _captions.tracks:
		if item.id==track_id: key = SubtitleTiming.track_key(item)
	if key!=_subtitle_timing_key:
		_subtitle_timing_key = key
		subtitle_delay = subtitle_timing.for_track(local_uri,key) if not key.is_empty() and _caption_preferences() else 0.0
		subtitles.set_delay(subtitle_delay)
	_update_desktop_state(true)
	_poll_subtitles()
	return true

func set_subtitle_delay(seconds: float) -> bool:
	if not _has_desktop_video() or not is_finite(seconds): return false
	subtitle_delay = SubtitleTiming.delay(seconds)
	subtitles.set_delay(subtitle_delay)
	if not _subtitle_timing_key.is_empty() and _caption_preferences():
		if subtitle_timing.remember_track(local_uri,_subtitle_timing_key,subtitle_delay): subtitle_timing.save()
	_poll_subtitles()
	changed.emit()
	return true

func select_subtitle_uri(uri: String, _restoring: bool = false, secondary: bool = false) -> bool:
	return _load_caption(uri,secondary,true)

var _kept_language := "" ## of the choice that is being put back
## [stream]: the language of an IDX, where one was chosen.
func _load_caption(uri: String,secondary: bool,remember: bool,stream := -1) -> bool:
	if not _has_desktop_video() or (secondary and not dual_subtitles.enabled): return false
	if uri.get_slice("://",0) in ["smb","cloud","sidecar"]:
		if not is_instance_valid(sources): return false
		_caption_epoch += 1
		if sources.fetch_caption(uri,_remote_caption.bind(_caption_epoch,_bookmark_scope_sequence,secondary,remember),stream,_track_start.language.bind(_kept_language))<=0: return false
		subtitle_file_loading = MediaUri.filename(uri)
		for track in _captions.tracks: if track.get("path","")==uri and uri.begins_with("sidecar://"): subtitle_file_loading = str(track.title)
		subtitle_file_error = ""
		changed.emit()
		return true
	if uri.begins_with("substore://"):
		for row in subtitle_search.state.get("files",[]):
			if row.uri==uri: return _start_captions(uri,false,secondary,row,remember)
		return false
	var path := _local_path(uri)
	var ext := path.get_extension().to_lower()
	if not path.is_absolute_path() or path.contains("://"): return false
	if not _captions.CODECS.has(ext) and (secondary or not _captions.BITMAP.has(ext)): return false
	return _start_captions(path,false,secondary,{},remember,stream)

func _accept_caption(result: Dictionary, secondary: bool, remember := true) -> bool:
	if secondary and not dual_subtitles.enabled: return false
	var keep := dual_subtitles.primary_id() if secondary else dual_subtitles.state.requested_track
	var id := _captions.accept(result,keep) if result.has("path") else 0
	if id<=0: return false
	for item in _captions.tracks:
		if item.id==id: _encoding_attempts.erase(SubtitleTiming.track_key(item))
	# A file read just now is not in the published track list, which names the remembered choice.
	_update_desktop_state(false)
	if secondary:
		if not dual_subtitles.select(id): return false
	elif not set_subtitle_track(id,remember): return false
	_restore_subtitle_encodings()
	return true

func _caption_preferences() -> bool:
	return _remember_file and _can_save_timing(local_uri) and not local_uri.begins_with("cloud://hidden115-") and ModeMemory.Privacy.settings_allowed(local_uri)

func set_subtitle_encoding(value: Dictionary, restoring: bool = false) -> bool:
	# A user's choice on the same track supersedes an in-flight automatic
	# restore. Keep the original request alive if validation or dispatch fails.
	if restoring or not _encoding_pending.get("restoring",false) or value.get("track_id")!=_encoding_pending.get("track_id"):
		return super.set_subtitle_encoding(value,restoring)
	var old := _encoding_pending
	_encoding_pending = {}
	if super.set_subtitle_encoding(value,false): return true
	_encoding_pending = old
	return false

func _pc_encoding(session: int, request: int, id: int, encoding: String) -> bool:
	if not _has_desktop_video() or session!=media.session_id or _caption_jobs.size()>=4 or not _captions.originals.has(id): return false
	if id!=subtitles.requested_track and id!=dual_subtitles.state.requested_track: return false
	for item in _captions.tracks:
		if item.id!=id: continue
		var reader := preload("res://pcvr/captions.gd").new()
		var task := Thread.new()
		if task.start(reader.reinterpret.bind(_captions.originals[id],item.duplicate(),encoding))!=OK: return false
		_caption_jobs.append({"thread":task,"reader":reader,"scope":_bookmark_scope_sequence,"session":session,
			"request":request,"track_id":id,"epoch":_caption_epoch,"encoding":encoding})
		return true
	return false

func _encoding_completed(job: Dictionary, result: Dictionary) -> void:
	if job.request!=_encoding_pending.get("request",-1): return
	if job.epoch!=_caption_epoch or job.session!=media.session_id or job.track_id not in [subtitles.requested_track,dual_subtitles.state.requested_track]:
		_encoding_attempts.erase(_encoding_pending.subtitle_key)
		_encoding_pending.clear()
		changed.emit()
		return
	var ok := _captions.replace_events(job.track_id,job.encoding,result.get("rows",[]))
	_encoding_result = {"track_id":job.track_id,"state":"ready" if ok else "error"}
	_finish_subtitle_encoding()
	if ok: _poll_subtitles()
	else: changed.emit()

func _remote_caption(result: Dictionary, epoch: int, scope: int, secondary: bool, remember: bool) -> void:
	if epoch!=_caption_epoch or scope!=_bookmark_scope_sequence or not _has_desktop_video(): return
	subtitle_file_loading = ""
	if not _accept_caption(result,secondary,remember):
		subtitle_file_error = "Unable to load subtitles"
		changed.emit()

## The files beside a film elsewhere become tracks; as with a film of this PC the first one goes on by itself.
func _captions_beside(found: Dictionary, scope: int) -> void:
	if scope!=_bookmark_scope_sequence or not _has_desktop_video(): return
	var beside := []
	var pictures := []
	for row in found.get("tracks",[]):
		var id := _captions.register(row.uri)
		for item in _captions.tracks: if item.id==id: item.merge({"title":row.title,"language":row.get("language","")},true)
		if id>0: (pictures if _captions.BITMAP.has(str(row.uri).get_extension().to_lower()) else beside).append({"title":row.title,"language":row.get("language",""),"uri":row.uri})
	_sounds_beside(found.get("sounds",[]))
	if not beside.is_empty() or not pictures.is_empty(): _update_desktop_state(true)
	if not str(found.get("comments","")).is_empty():
		sources.fetch_comments(found.comments,func(reply: Dictionary):
			if scope==_bookmark_scope_sequence and _has_desktop_video(): sources.take_comments(reply.get("bytes",PackedByteArray()),media.session_id))
	# Pictures run to tens of megabytes. They are fetched by themselves only where there is no text beside the film.
	if beside.is_empty(): beside = pictures
	var order := _track_start.beside(beside,_own_captions(),subtitles.requested_track)
	if order.is_empty() or not subtitle_auto_load or _captions_open!=_caption_epoch or _track_restore.has("subtitle"): return
	var arrived := func(result: Dictionary):
		if _captions_open==_caption_epoch and scope==_bookmark_scope_sequence and _has_desktop_video(): _accept_caption(result,false,false)
	sources.fetch_caption(beside[order[0]].uri,arrived,-1,_track_start.language.bind(""))

## Turned on while the film plays.
func _auto_select_subtitle() -> void:
	if subtitle_auto_load and _subtitle_auto_pending and not _track_restore.has("subtitle") and not _track_choices.has("subtitle"):
		var track := _track_start.caption(_captions.tracks)
		if track>0:
			if set_subtitle_track(track,false): _subtitle_auto_pending = false
			return
	super()

func _own_captions() -> Array: return _captions.tracks.filter(func(track): return not track.has("path"))

const Sidecars := preload("res://pcvr/sidecars.gd")
## Sound files beside the film are tracks to choose; none goes on by itself, unless it was chosen before.
func _sounds_beside(names: Array) -> void:
	_audio_tracks.assign(_audio_tracks.filter(func(track): return not track.get("external",false)))
	# A recording of two lenses may already read a second file, and a .strm names a film that is elsewhere.
	if names.is_empty() or _dvd or _web_handoff or not Dictionary(_desktop_texture.get_meta("pcvr_insv",{})).is_empty() or preload("res://pcvr/strm.gd").named(local_uri): return
	_audio_tracks.append_array(Sidecars.sound_rows(names))
	_update_desktop_state(true)

func _restore_sound() -> void:
	if not _track_restore.has("audio") or not _audio_tracks.any(func(track): return track.get("external",false)): return
	if control.in_flight or _candidate or _opening or _waiting_audio or media.state=="ended": return
	var id := TrackMemory.resolve(_track_restore.audio,_audio_tracks)
	_track_restore.erase("audio")
	if id!=TrackMemory.UNRESOLVED: set_audio_options(id,audio_volume,audio_muted)

func _read_captions(path: String, discover: bool) -> bool:
	return _start_captions(path,discover,false)

func _start_captions(path: String, discover: bool, secondary: bool, stored := {}, remember := true, stream := -1) -> bool:
	if _caption_jobs.size() >= 4: return false
	var task := Thread.new()
	var reader := preload("res://pcvr/captions.gd").new()
	reader.stream = stream
	reader.pick = _track_start.language.bind(_kept_language)
	if discover: reader.order = _track_start.beside_names.bind(_own_captions(),subtitles.requested_track)
	var work: Callable = reader.read_files.bind(path, discover, not discover or subtitle_auto_load)
	if not stored.is_empty(): work = pc_subtitles.read.bind(reader,stored.duplicate())
	if task.start(work) != OK: return false
	_caption_epoch += 1
	_caption_jobs.append({"thread":task, "reader":reader, "epoch":_caption_epoch, "secondary":secondary, "discover":discover, "remember":remember and not discover, "scope":_bookmark_scope_sequence})
	if not discover:
		subtitle_file_error = ""
		subtitle_file_loading = path.get_file()
		changed.emit()
	return true

func _finish_captions() -> void:
	for index in range(_caption_jobs.size() - 1, -1, -1):
		var job: Dictionary = _caption_jobs[index]
		if job.thread.is_alive(): continue
		var result: Dictionary = job.thread.wait_to_finish()
		_caption_jobs.remove_at(index)
		if job.scope != _bookmark_scope_sequence or not _has_desktop_video(): continue
		if job.has("encoding"):
			_encoding_completed(job,result)
			continue
		if job.discover:
			for path in result.files: _captions.register(path,result.several.get(path,[]))
			_sounds_beside(result.sounds)
			_update_desktop_state(true)
			# The remembered file goes back on instead of the first one found.
			if _track_restore.has("subtitle"): continue
		if (_captions_open if job.discover else job.epoch) != _caption_epoch: continue
		subtitle_file_loading = ""
		if not _accept_caption(result,job.secondary,job.remember) and not job.discover:
			subtitle_file_error = "Unable to load subtitles"
			changed.emit()

func pc_subtitle_service() -> RefCounted:
	return pc_subtitles if pc_subtitles.usable() else null

# A remembered file from elsewhere is not a track until it has been read again.
func _restore_captions() -> void:
	if not _caption_jobs.is_empty() or not subtitle_file_loading.is_empty(): return
	if _dual_restoring:
		_dual_restoring = false
		if dual_subtitles.state.requested_track<=0: dual_subtitles.reset()
	for channel in ["subtitle",dual_subtitles.CHANNEL]:
		if not _track_restore.has(channel): continue
		var second: bool = channel!="subtitle"
		if second and not dual_subtitles.available(): return
		var choice: Dictionary = _track_restore[channel]
		var uri := str(choice.get("uri",""))
		if uri.begins_with("substore://") and subtitle_search.state.get("busy","")=="list": return
		_track_restore.erase(channel)
		var id := TrackMemory.resolve(choice,_captions.tracks)
		if id==TrackMemory.UNRESOLVED and uri.is_empty(): continue
		_kept_language = str(choice.get("language",""))
		if second:
			if id<=0 and id!=TrackMemory.UNRESOLVED: continue
			dual_subtitles.enabled = true
			_dual_restoring = true
			if id>0: dual_subtitles.select(id,false)
			else: select_subtitle_uri(uri,true,true)
		elif id==TrackMemory.UNRESOLVED: select_subtitle_uri(uri,true)
		elif maxi(id,0)!=subtitles.requested_track: set_subtitle_track(id,false)
		_kept_language = ""
		return

func _exit_tree() -> void:
	if _next_dvd: _next_dvd.stop() # its opener may wait for more of a menu
	_files.close()
	pc_subtitles.stop()
	if _dvd: _dvd.stop()
	if _next_dvd: _next_dvd.stop()
	read_aloud.reset(true)
	pc_picture.clear(self)
	pc_exports.stop()
	pip.clear()
	_binding.detach_windows()
	if chroma.wanted(): _stop_key()
	vision.clear(self,true)
	vision.stop()
	pc_focus.close()
	listening.detach()
	_end_report()
	super._exit_tree()
	listening.release_bus()
	for job in _caption_jobs: job.thread.wait_to_finish()
	_caption_jobs.clear()

func _clear_caption() -> void:
	if material: bitmap_subtitles.clear(material)
	if _desktop_texture: _desktop_texture.set_meta("pcvr_sub",0)
	subtitles.clear()
	if caption:
		caption.visible = false
		caption.text = ""
	if material and projected_subtitles: projected_subtitles.clear(material)
	if _subtitle_surface: _subtitle_surface.visible = false

## Seconds before their own time that lines inside the film are wanted: they have to be read that much earlier.
func _caption_lead() -> float:
	var lead := 0.0
	var wanted := [[subtitles.requested_track,subtitle_delay],[dual_subtitles.state.requested_track,dual_subtitles.state.requested_delay]]
	if read_aloud.config.get("enabled",false):
		var source := int(read_aloud.config.get("source",0))
		wanted.append([source if source>0 else subtitles.requested_track,float(read_aloud.config.get("source_delay",subtitle_delay))+float(read_aloud.config.get("offset",0.0))])
	for one in wanted:
		if one[0]>0 and one[0]<1000000: lead = maxf(lead,-one[1])
	return lead

func _poll_subtitles() -> void:
	if not caption or not _frame_ready or control.in_flight or media.state == "ended": return
	if disc.menu_session:
		# The buttons are drawn like a bitmap caption; a menu has no captions of its own.
		caption.visible = false
		if geometry==Geometry.Geometry.FLAT and not disc_menu.bitmap.is_empty(): bitmap_subtitles.apply(material,disc_menu.bitmap,-1,disc_menu.pixels)
		elif bitmap_subtitles.texture: bitmap_subtitles.clear(material)
		return
	if _desktop_texture: _desktop_texture.set_meta("pcvr_cue_lead",_caption_lead()*1000.0)
	if not listening.active() and subtitles.requested_track <= 0: return
	var clock_ms := _desktop_clock_ms if _desktop_clock_ms>=0 else maxi(0,_drawn_pts)
	var pos := clock_ms - roundi(subtitle_delay * 1000.0)
	var track := 0 if listening.active() else subtitles.requested_track
	if _desktop_texture:
		_desktop_texture.set_meta("pcvr_sub",track)
		_desktop_texture.set_meta("pcvr_sub_delay",subtitle_delay*1000.0)
		var rgb := SubtitleStyle.pgs_rgb(subtitle_pgs_tint)
		_desktop_texture.set_meta("pcvr_tint",rgb)
		_desktop_texture.set_meta("pcvr_opacity",roundi(100.0-subtitle_transparency))
		var bitmap: Dictionary = _captions.bitmap(track,pos,rgb,roundi(100.0-subtitle_transparency)) if track>=1000000 else _desktop_texture.get_meta("pcvr_bitmap",{})
		if track>0 and bitmap.get("id")==track:
			var shape := _eye_aspect() if geometry==Geometry.Geometry.FLAT and not material.get_shader_parameter("rotation_degrees") in [90,270] else 0.0
			bitmap_subtitles.apply(material,_captions.shaped(bitmap,shape),_desktop_session,bitmap.pixels,subtitle_size,subtitle_flat_position,bitmap.tint,bitmap.opacity/100.0)
		elif bitmap_subtitles.texture: bitmap_subtitles.clear(material)
	var displayed: String
	if listening.active(): displayed = listening.text_at(pos/1000.0)
	else:
		var embedded: Array = _desktop_texture.get_meta("pcvr_cues", [])
		subtitles.text = _captions.text_at(subtitles.requested_track, pos, embedded)
		dual_subtitles.render_at(clock_ms,embedded)
		displayed = subtitles.text
	caption.text = dual_subtitles.compose(displayed, subtitle_line)
	caption.visible = not caption.text.is_empty() and not (narration.hides_display() and read_aloud.state not in ["error","language_required","line_missing"])
	if caption.visible: _place_caption()
	else: projected_subtitles.clear(material)
	_sync_subtitle_surface()

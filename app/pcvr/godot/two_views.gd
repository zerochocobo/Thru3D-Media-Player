extends RefCounted
## Films whose second eye is a second coded view (MVC, MV-HEVC), and frame sequential ones. The decoder
## finds the views in the stream itself and hands over both eyes side by side at full width; this asks for
## them where a name, a saved mode or the viewer decides, and follows the answer.
enum { AUTO, FLAT, LEFT, RIGHT, DISC, LOOK, TITLE }
const Naming := preload("res://scripts/media_naming.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const SpatialMetadata := preload("res://scripts/spatial_video_metadata.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const FRAME_RATE_LIMIT := 121.0
const SOUND := -10 # and below: the first, second ... sound track, whatever its number
const SLOW := "This PC cannot decode both eyes in time. Playing in 2D"
const BROKEN := "The second eye cannot be decoded. Playing in 2D"
const UNPAIRED := "This 3D format cannot be paired on Windows"
## Films that lost their second view stay in 2D until the player restarts.
var _flat := {}
## When to leave the second view again after the file did not reopen without it.
var _retry := 0
## Disc titles the library does not read.
var _plain := {}

static func found(video: Node) -> Dictionary:
	var texture: Texture2D = video._desktop_texture
	return texture.get_meta("pcvr_stereo",{}) if texture else {}

## A disc image that is not on this computer: its longest title is read straight from it.
static func remote_disc(uri: String, title: String) -> bool:
	return not uri.begins_with("file:") and "iso" in [uri.uri_decode().get_extension().to_lower(),title.get_extension().to_lower()]

func wanted(video: Node, uri: String, title: String, metadata: Dictionary, restore: bool) -> int:
	if remote_disc(uri,title): return TITLE if _flat.has(uri) else DISC
	if _flat.has(uri): return FLAT
	var saved: Dictionary = video._matching_memory(video.mode_memory.lookup(uri)) if restore and video.ModeMemory.Privacy.settings_allowed(uri) else {}
	if saved.has("frame_sequential"): return LEFT if saved.frame_sequential else FLAT
	if saved.is_empty() and Naming.from_metadata(title if not title.is_empty() else uri.get_file().uri_decode(),metadata,video.match_filename).get("frame_sequential",false): return LEFT
	return AUTO

func ask(stream: Object, views: int, playlist := -1) -> void:
	if views!=AUTO: stream.set_meta("pcvr_stereo",views)
	if views in [DISC,TITLE]: stream.set_meta("pcvr_playlist",playlist)

## A 3D title's plain sectors hold one eye, and a title made of several clips starts its clock again at
## each: both are read from the image itself. False: play the title's sectors as they come.
func disc(video: Node, reader: Object, request: Dictionary) -> bool:
	var title := [request.uri,int(reader.report.playlist)]
	var stereo: bool = reader.report.get("stereo",false)
	if reader.image.is_empty() or _plain.has(title) or not (stereo or int(reader.report.get("clips",1))>1): return false
	var views := DISC if stereo and int(request.get("views",AUTO))!=FLAT and not _flat.has(request.uri) else TITLE
	var stream = video._track_stream(request,reader)
	ask(stream,views,title[1])
	video._opening = video.sources.prepare(request.uri,request.get("audio",-1),_disc_ready.bind(video,reader,request,views),false,views,stream) \
		if reader.image.has("network") else video.sources._dispatch("stream",reader.image,{"uri":request.uri,"stream":stream,
		"audio":request.get("audio",-1),"gpu":stream.supports_gpu()},_disc_ready.bind(video,reader,request,views))
	video._began("reading_disc")
	return video._opening>0

func _disc_ready(stream: VideoStream, video: Node, reader: Object, request: Dictionary, views: int) -> void:
	if stream:
		request.views = views
		video._network_ready(stream,request)
		return
	# A server that did not answer this time says nothing about the title.
	var why: Dictionary = video.sources.open_facts
	if why.get("kind","") not in ["timeout","source","read"] and int(why.get("status",0))<400 and not int(why.get("fault",0)):
		_plain[[request.uri,int(reader.report.playlist)]] = true
	video._opening = 0
	request.erase("views")
	video._dvd_stream(reader,request)

## What the first picture says about the layout, before names and earlier files have their say.
func describe(video: Node, layout: Dictionary) -> String:
	video._spatial_video = false
	video._spatial_metadata = {}
	video._multiview_uri = ""
	video.frame_sequential = false
	video._frame_sequential_declined = false
	video._frame_sequential_refused = ""
	var views := found(video)
	if views.has("kind"):
		layout.merge({"geometry":Geometry.Geometry.FLAT,"stereo":true,"top_bottom":false,"stereo_half":false},true)
		Log.record("pcvr_views",{"kind":views.kind})
		return ""
	# One picture at a time is one eye, whatever the name says.
	if layout.get("frame_sequential",false) or video.media.format.get("stereo_mode","") in ["al","ar"]:
		layout.merge({"stereo":false,"top_bottom":false,"stereo_half":false,"swap":false},true)
		layout.erase("frame_sequential")
	if not views.has("refused"): return ""
	Log.record("pcvr_views",{"refused":str(views.refused).left(48)})
	return UNPAIRED

## After saved modes and a reopened file's old layout are back in place.
func settle(video: Node, request: Dictionary, switching: bool, saved := {}) -> void:
	if request.get("audio",-1)<=SOUND:
		request.audio = int(video._desktop_texture.get_meta("pcvr_audio",0)) if video.audio_track_id>0 else -1
		_renumber(video)
	video._views = int(request.get("views",AUTO))
	_settle(video,request,switching,saved)
	if request.get("remember",false): video._remember_mode()

func _settle(video: Node, request: Dictionary, switching: bool, saved: Dictionary) -> void:
	var kind := str(found(video).get("kind",""))
	if kind.is_empty():
		if request.get("views",AUTO) in [LEFT,LOOK]:
			video._frame_sequential_refused = video.local_uri
			video.stereo_sbs = false
		if video.frame_sequential or saved.get("multiview",false): video.stereo_sbs = false
		if request.has("layout"): _set_layout(video,int(request.layout))
		video.frame_sequential = false
		video._spatial_video = false
		video._spatial_metadata = {}
		return
	video.frame_sequential = kind=="fs3d"
	if video.frame_sequential: video._frame_sequential_declined = false
	video.media.format.stereo_mode = "sbsl"
	if kind=="mvhevc":
		video._spatial_video = true
		video._spatial_metadata = SpatialMetadata.normalize(found(video))
	elif kind=="mvc":
		video._multiview_uri = video.local_uri
		# The viewer's own layout for this film, chosen when both eyes were there.
		if saved.get("multiview",false): return
	if not switching or kind!="mvc":
		video.geometry = Geometry.Geometry.FLAT
		_set_layout(video,1)

## Another route lists the same tracks in the same order, but can number them differently.
static func _renumber(video: Node) -> void:
	var now := {"audio":[],"sub":[]}
	for row: Dictionary in video._desktop_texture.get_meta("pcvr_tracks",[]): now[row.type].append(video._track_start.named(row))
	video._audio_tracks.assign(now.audio+video._audio_tracks.filter(func(row): return row.get("external",false)))
	var shown: Array = video._captions.tracks.filter(func(row): return not row.has("path"))
	if shown.size()!=now.sub.size(): return
	var moved := {}
	for index in shown.size():
		moved[shown[index].id] = now.sub[index].id
		shown[index].merge(now.sub[index],true)
	for state: Object in [video.subtitles,video.dual_subtitles.state]:
		if moved.has(state.requested_track): state.select(moved[state.requested_track])

static func _set_layout(video: Node, layout: int) -> void:
	video.stereo_sbs = layout!=0
	video.top_bottom = layout in [2,4]
	video.stereo_half = layout in [3,4]

func possible(video: Node) -> bool:
	return video._has_desktop_video() and not video.is_spatial_video() and video.cast_token==0 and not video._web_handoff \
		and not video._dvd and not video.local_uri.begins_with("pcvr-room://") and str(found(video).get("kind","fs3d"))=="fs3d" \
		and not _flat.has(video.local_uri)

func pair(video: Node, enabled: bool, automatic: bool) -> void:
	video._frame_sequential_pending = false
	if enabled==video.frame_sequential: return
	if not enabled:
		leave(video,0)
		return
	if not possible(video) or video.frame_sequential_refused(): return
	if automatic and (video.stereo_sbs or video._frame_sequential_declined or video.geometry!=Geometry.Geometry.FLAT): return
	if video.depth_requested: video.set_depth(false)
	if video.alpha_requested: video.set_alpha(false)
	if video.packed_mask_on(): video.set_packed_mask(false)
	video._frame_sequential_declined = false
	Log.record("frame_sequential",{"enabled":true,"automatic":automatic})
	_reopen(video,{"views":LOOK if automatic else LEFT,"layout":0,"remember":not automatic})

func leave(video: Node, layout: int) -> void:
	video._frame_sequential_declined = true
	_reopen(video,{"views":FLAT,"layout":layout,"remember":true})

func _reopen(video: Node, how: Dictionary) -> bool:
	video._cancel_candidate()
	var order: int = video._audio_tracks.find_custom(func(row): return row.id==int(video._desktop_texture.get_meta("pcvr_audio",0)))
	var playing: Dictionary = video._audio_tracks[order] if order>=0 else {}
	if playing.get("external",false) and video.audio_track_id: how.sound = {"id":playing.id,"name":playing.title}
	return video._pc_reopen(SOUND-order if order>=0 and video.audio_track_id else video.audio_track_id,video.audio_volume,video.audio_muted,how)

## A stream can say that its pictures alternate, and a paired one can break down or fall behind.
func tick(video: Node) -> void:
	if video._waiting_audio or video._candidate or video._opening or video.control.in_flight or video.media.state=="ended": return
	var texture: Texture2D = video._desktop_texture
	if texture.has_meta("pcvr_stereo_failed"):
		var again := _flat.has(video.local_uri)
		if again and Time.get_ticks_msec()<_retry: return
		_retry = Time.get_ticks_msec()+30000
		var slow := str(texture.get_meta("pcvr_stereo_failed"))=="slow"
		_flat[video.local_uri] = true
		Log.record("pcvr_views",{"kind":found(video).kind,"failed":"slow" if slow else "broken"})
		if not again: video.pc_notice(SLOW if slow else BROKEN,6000)
		_reopen(video,{"views":TITLE if remote_disc(video.local_uri,video.display_name) else FLAT,"layout":0,"remember":false})
	elif texture.has_meta("pcvr_alternating"):
		if video._remember_file and possible(video) and video.frame_sequential_offered() and float(texture.get_meta("pcvr_fps",0.0))<=FRAME_RATE_LIMIT \
				and not video.frame_sequential and not video.stereo_sbs and not video._frame_sequential_declined \
				and not video.frame_sequential_refused(): pair(video,true,true)

extends SceneTree
## A source is not blamed for the time the headset lay there, and a page's own sphere shapes its film.
const Buffering := preload("res://pcvr/buffering.gd")
var checks := 0
var failures := 0

class Quiet:
	func active() -> bool: return false
	func shortfall() -> Dictionary: return {}

class Media:
	var state := "playing"
	var session_id := 1
	var playback := {}
	var error := ""
	var error_report := {}

class Transport:
	var in_flight := 0
	var duration_ms := 60000
	var observed_position_ms := 9000
	func display_position_ms() -> int: return observed_position_ms

class Film extends Node:
	const SeekPolicy := preload("res://scripts/seek_policy.gd")
	signal changed
	signal playback_failed
	var _desktop_texture := ImageTexture.create_from_image(Image.create(2,2,false,Image.FORMAT_RGB8))
	var network := Quiet.new()
	var media := Media.new()
	var control := Transport.new()
	var requested_play := true
	var local_uri := "cloud://a/b"
	var _loading_status := {}
	var _buffering_started_ms := 0
	var _dvd: RefCounted
	var asked := []
	func seek_absolute(position: int,_mode := "") -> bool:
		asked.append(position)
		return true
	func pause_playback() -> void: requested_play = false
	func _local_path(uri: String) -> String: return uri

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_RETURN "+label)

func _initialize() -> void: run.call_deferred()

func film(metas := {}) -> Film:
	var out := Film.new()
	out._desktop_texture.set_meta("pcvr_holding",true)
	for key in metas: out._desktop_texture.set_meta("pcvr_"+key,metas[key])
	return out

## Frames 100 ms apart from one moment to another.
func watch(buffering: Object,video: Film,from: int,to: int) -> void:
	for now in range(from,to+1,100):
		buffering.holding = bool(video._desktop_texture.get_meta("pcvr_holding"))
		if video.requested_play: buffering.tick(video,now)

func waiting() -> void:
	var video := film()
	var buffering := Buffering.new()
	watch(buffering,video,1000,21000)
	check(video.media.error.is_empty(),"Twenty seconds are no failure")
	# An hour away.
	watch(buffering,video,3621000,3630000)
	check(video.media.error.is_empty(),"The hour does not count")
	check(video._buffering_started_ms>3590000,"Nor is it shown as waiting")
	watch(buffering,video,3630100,3632000)
	check(video.media.error_report.get("code")=="MPV_BUFFER_TIMEOUT" and not video.requested_play,"Thirty watched seconds are")
	video.free()

## A disc's menu that stands still, silent, for minutes.
func menu() -> void:
	var video := film()
	video._dvd = preload("res://pcvr/disc.gd").new()
	video._dvd.feed = RefCounted.new()
	watch(Buffering.new(),video,1000,200000)
	check(video.media.error.is_empty() and video.requested_play and video._buffering_started_ms==0,"A still menu is not a wait")
	video._dvd.feed = null
	watch(Buffering.new(),video,1000,32000)
	check(not video.media.error.is_empty(),"Its film can be")
	video._dvd = null
	video.free()

func again() -> void:
	var video := film({"holding":false})
	var buffering := Buffering.new()
	watch(buffering,video,1000,3000)
	video._desktop_texture.set_meta("pcvr_read_error",-5)
	watch(buffering,video,900000,905000)
	check(video.asked.is_empty(),"What was read still plays")
	video._desktop_texture.set_meta("pcvr_holding",true)
	watch(buffering,video,905100,905100)
	check(video.asked==[9000] and video.media.error.is_empty(),"Asks the source again on return")
	watch(buffering,video,905200,905200)
	check(video.asked.size()==1 and not video.media.error.is_empty(),"But only once")
	video.free()
	video = film({"read_error":-5,"read_status":403})
	buffering = Buffering.new()
	watch(buffering,video,1000,1000)
	check(video.asked.is_empty() and video.media.error_report.get("reason")=="access_denied","A lost source is reported")
	video.free()

func reasons() -> void:
	for row in [["cloud://a/b",429,"","download_limited"],["cloud://a/b",509,"","download_limited"],["cloud://a/b",403,"cdn_connections_limited","connections_limited"],
			["cloud://a/b",403,"","access_denied"],["cloud://a/b",502,"","http_error"],["medialib://a/b",503,"","server_busy"],["medialib://a/b",404,"","not_found"],["dlna://a/b",410,"","link_expired"]]:
		var video := film({"read_error":-5,"read_status":row[1],"read_refusal":row[2]})
		video.local_uri = row[0]
		watch(Buffering.new(),video,1000,1000)
		check(video.media.error_report.get("reason")==row[3] and video.media.error_report.http_status==row[1],"%s %d %s"%[row[0],row[1],video.media.error_report.get("reason","")])
		video.free()

func plane(x: float) -> Dictionary:
	return {"vertices":[-x,-1,-1,0,0, x,-1,-1,1,0, x,1,-1,1,1, -x,1,-1,0,1],"indices":[0,1,2,0,2,3]}

func sphere(told: Dictionary,uri := "webvideo://capture/test") -> Node:
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	check(stream.prepare_source(OS.get_cmdline_user_args()[0],"","",-1,false,""),"Opened")
	var video: Node = load("res://pcvr/video.gd").new()
	video.default_auto_depth = true
	video.sources = load("res://pcvr/network.gd").new()
	video.sources._web_ticket = "webvideo://capture/test"
	video.sources._web_projection = told
	root.add_child(video)
	video._network_ready(stream,{"uri":uri,"title":"Plain title","start_ms":0,"metadata":{"web_handoff":true,"external_temporary":true},"finished":false})
	var end := Time.get_ticks_msec()+15000
	while not video._has_desktop_video() and Time.get_ticks_msec()<end: await process_frame
	check(video._has_desktop_video(),"Shown")
	return video

func close(video: Node) -> void:
	var services: Node = video.sources
	video.close_video()
	video.queue_free()
	await process_frame
	services.free()

func spheres() -> void:
	var half := {"version":1,"kind":"mesh","geometry":1,"stereo_mode":2,"pose":[0,0,0],"meshes":[plane(1)],"source":"selected_stream_container"}
	var video: Node = await sphere(half)
	check(video.geometry==1 and video.stereo_sbs and not video.top_bottom and not video.swap_eyes and not video.stereo_half,"Two eyes in half a sphere")
	check(not video.depth_requested,"No conversion of a sphere")
	check(video._stream_mesh_active() and video.panel.mesh==video._stream_mesh and video.material.get_shader_parameter("projection_mesh"),"On the page's own mesh")
	video.set_projection(0)
	check(not video._stream_mesh_active() and not video.material.get_shader_parameter("projection_mesh"),"The viewer's choice wins")
	await close(video)
	var full := {"version":1,"kind":"equirectangular","geometry":3,"stereo_mode":1,"pose":[0,0,0],"bounds":[0,0,0,0]}
	video = await sphere(full)
	check(video.geometry==3 and video.stereo_sbs and video.top_bottom and not video._stream_mesh_active(),"Whole sphere, one eye above the other")
	await close(video)
	for told in [{},full]:
		# Another film's address has nothing to do with the page.
		video = await sphere(told,"webvideo://capture/test" if told.is_empty() else "webvideo://capture/other")
		check(video.geometry==0 and not video.stereo_sbs and video._stream_projection.is_empty(),"A flat page film stays flat")
		await close(video)

func run() -> void:
	waiting()
	menu()
	again()
	reasons()
	await spheres()
	print("PCVR_RETURN checks=",checks," failures=",failures)
	quit(1 if failures else 0)

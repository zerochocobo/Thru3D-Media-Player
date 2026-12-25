extends SceneTree
## Films with two coded views and frame sequential ones, in the whole player. Argument: a folder holding
## MVC, SPATIAL_VIDEO and FS3D samples (docs of the standalone player list them).
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Views := preload("res://pcvr/two_views.gd")
var failed := false
var checks := 0
var app: Node
var video: Node
var folder := ""

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(done: Callable,ms := 20000) -> bool:
	var deadline := Time.get_ticks_msec()+ms
	while not done.call() and Time.get_ticks_msec()<deadline: await process_frame
	return done.call()

func address(name: String) -> String:
	var path := folder.path_join(name) if not name.contains(":/") else name
	return app.recent_menu.platform.video_uri(path)

func open(name: String,title := "") -> bool:
	var uri := address(name)
	var session: int = video._desktop_session
	if not video.open_local(uri,title): return false
	return await until(func(): return video._desktop_session>session and video.local_uri==uri and video._drawn_pts>=0)

func switched(session: int) -> bool:
	return await until(func(): return video._desktop_session>session and not video._waiting_audio and video._drawn_pts>=0)

## How far the halves of the shown picture differ, and its mean: a pair is alike but not the same.
func halves() -> Vector2:
	await RenderingServer.frame_post_draw
	var picture: Image = video._desktop_texture.get_image()
	picture.convert(Image.FORMAT_L8)
	picture.resize(192,54,Image.INTERPOLATE_BILINEAR)
	var data := picture.get_data()
	var far := 0.0
	for y in 54: for x in 96: far += absf(data[y*192+x]-data[y*192+x+96])
	return Vector2(far/5184.0,picture.get_width())

func layout(kind: String,label: String) -> void:
	var found: Dictionary = Views.found(video)
	check(str(found.get("kind",""))==kind,label+": "+(kind if not kind.is_empty() else "one view")+" "+str(found))
	var paired := not kind.is_empty()
	check(video.stereo_sbs==paired and not video.top_bottom and not video.stereo_half and video.geometry==0,label+" layout")
	check(video.material.get_shader_parameter("stereo_sbs")==paired,label+" material")
	check(video.frame_sequential==(kind=="fs3d") and video.is_spatial_video()==(kind=="mvhevc"),label+" source type")
	var shape: Vector2 = video.panel.mesh.size if video.panel.mesh is PlaneMesh or video.panel.mesh is QuadMesh else Vector2.ZERO
	print("PCVR_VIEWS ",label," kind=",kind," size=",video._desktop_texture.get_size()," shape=",shape," fps=",video._desktop_texture.get_meta("pcvr_fps",0),
		" caption=",video._pc_caption_until>Time.get_ticks_msec())
	if shape!=Vector2.ZERO: check(absf(shape.x/shape.y-16.0/9.0)<0.03,label+" shows one eye's shape "+str(shape))

func play(label: String,seconds := 2.0) -> void:
	if not video.requested_play: video.toggle_play()
	var pts: int = video._drawn_pts
	var from := Time.get_ticks_msec()
	await until(func(): return Time.get_ticks_msec()-from>=int(seconds*1000) or video.media.state=="ended",int(seconds*1000)+500)
	var moved: int = video._drawn_pts-pts
	check(moved>seconds*600,label+" plays "+str(moved))
	video.pause_playback()
	await create_timer(0.3).timeout
	var still: int = video._drawn_pts
	await create_timer(0.4).timeout
	check(video._drawn_pts==still,label+" pauses")

func jump(label: String,target: int) -> void:
	var from := Time.get_ticks_msec()
	check(video.seek_absolute(target,"exact"),label+" accepts a jump")
	check(await until(func(): return video.control.in_flight==0),label+" jumps")
	check(absi(video._drawn_pts-target)<90,label+" lands "+str(video._drawn_pts)+" for "+str(target))
	print("PCVR_VIEWS ",label," jump_ms=",Time.get_ticks_msec()-from," wanted=",target," shown=",video._drawn_pts)

func run() -> void:
	folder = OS.get_cmdline_user_args()[0].replace("\\","/")
	app = Harness.new()
	app.settings_path = "user://pcvr-two-views.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000)

	# A camera's transport stream with the second eye on its own PID.
	check(await open("MVC/Sony-NX3D_MVC-in-MTS_1080p23.976_00024.MTS"),"MTS opens")
	await layout("mvc","MTS")
	var apart: Vector2 = await halves()
	check(apart.x>1.0 and apart.x<30.0,"MTS has two different eyes "+str(apart))
	await play("MTS")
	await jump("MTS",4000)
	await jump("MTS",1000)
	video.toggle_eye_order()
	check(video.swap_eyes and video.material.get_shader_parameter("swap_eyes")==true,"Eyes swap")
	video.toggle_eye_order()
	check(video.mode_memory.lookup(video.local_uri).get("multiview",false),"Two views remembered")
	check(not app._menu_state().frame_sequential_offered,"MVC is not offered as frame sequential")
	# The same film is found again with its own layout.
	check(await open("MVC/Sony-NX3D_MVC-in-MTS_1080p23.976_00024.MTS"),"MTS opens again")
	await layout("mvc","MTS again")
	# The PC falls behind: 2D, with a word about it, and it stays that way.
	var session: int = video._desktop_session
	video.audio_track_id = int(video._desktop_texture.get_meta("pcvr_audio",0))
	print("PCVR_VIEWS sound=",video.audio_track_id)
	video._desktop_texture.set_meta("pcvr_stereo_failed","slow")
	check(await switched(session),"Falls back")
	await layout("","Too slow")
	print("PCVR_VIEWS sound=",video.audio_track_id)
	check(video.audio_track_id>0 and video.audio_track_id==int(video._desktop_texture.get_meta("pcvr_audio",0)),"The chosen sound track stays")
	check(video._pc_caption_until>Time.get_ticks_msec() and video.loading_caption()!="","Says so")
	check(await open("MVC/Sony-NX3D_MVC-in-MTS_1080p23.976_00024.MTS"),"Opens in 2D")
	await layout("","Still 2D")
	video.two_views._flat.clear()

	# Interlaced pairs have no decoder: 2D as before.
	check(await open("MVC/JVC-GS-TD1_MVC-in-MP4_1080i59.94_ez0027.mp4"),"Interlaced opens")
	check(Views.found(video).get("kind","")=="" and not video.stereo_sbs,"Interlaced stays 2D")

	# Spatial video keeps its layout and brings the camera's numbers.
	check(await open("SPATIAL_VIDEO/iPhone16Pro_SVD_0001.mov"),"Spatial opens")
	await layout("mvhevc","Spatial")
	check(absf(float(video.spatial_metadata().get("horizontal_fov_degrees",0))-63.4)<0.1 and absf(float(video.spatial_metadata().get("baseline_meters",0))-0.019271)<0.0001,"Camera numbers")
	video.set_stereo_layout(0)
	check(video.stereo_sbs and not video.mode_action_allowed("stereo_tb") and not video.mode_action_allowed("projection_1"),"Spatial layout is fixed")
	check(app._menu_state().spatial_video,"Menu knows")
	var viewer: Node3D = video.view_camera
	video.view_camera = null
	check(video.spatial_fov_scale()>0,"Matches the camera angle")
	video.view_camera = viewer
	await jump("Spatial",2500)
	await play("Spatial",1.5)

	# Frame sequential: the stream's own tag, a name, the viewer.
	check(await open("FS3D/FS3D_hevc_mkvtag_R-first_1080p47.952.mkv","tagged"),"Tagged MKV opens")
	await layout("fs3d","Tagged MKV")
	session = video._desktop_session
	app._on_menu_action("stereo_2d")
	check(await switched(session),"Tagged MKV leaves FS3D")
	await layout("","Tagged MKV in 2D")
	check(await open("FS3D/FS3D_hevc_mkvtag_R-first_1080p47.952.mkv","tagged"),"Tagged MKV opens again")
	await layout("","Tagged MKV stays 2D")
	session = video._desktop_session
	app._on_menu_action("stereo_fs3d")
	check(await switched(session),"Tagged MKV pairs again")
	await layout("fs3d","Tagged MKV again")
	session = video._desktop_session
	check(await open("FS3D/FS3D_h264_tagged_L-first_1080p47.952.mp4","signalled"),"Signalled opens")
	if not video.frame_sequential: check(await switched(video._desktop_session),"Signal is followed")
	await layout("fs3d","Signalled")
	check(app._menu_state().frame_sequential and app._menu_state().frame_sequential_offered,"Menu shows FS3D")
	await jump("Signalled",3000)
	session = video._desktop_session
	app._on_menu_action("stereo_2d")
	check(await switched(session),"Leaves FS3D")
	await layout("","Left FS3D")
	check(absi(video._drawn_pts-3000)<150,"Place kept "+str(video._drawn_pts))
	await create_timer(1.0).timeout
	check(not video.frame_sequential,"The signal does not overrule the viewer")
	check(await open("FS3D/FS3D_h264_tagged_L-first_1080p47.952.mp4","signalled"),"Reopens")
	await create_timer(1.0).timeout
	await layout("","2D remembered")
	check(await open("FS3D/FS3D_h264_untagged_L-first_1080p47.952.mp4","plain name"),"Untagged opens")
	await layout("","Untagged")
	check(app._menu_state().frame_sequential_offered,"FS3D is offered")
	session = video._desktop_session
	app._on_menu_action("stereo_fs3d")
	check(await switched(session),"Pairs on request")
	await layout("fs3d","On request")
	check(await open("FS3D/FS3D_h264_untagged_L-first_1080p47.952.mp4","plain name"),"Reopens")
	await layout("fs3d","Request remembered")
	check(await open("FS3D/FS3D_hevc_untagged_L-first_1080p47.952.mp4","Film FS3D"),"Named opens")
	await layout("fs3d","Named")
	check(await open("FS3D/Control_2D_h264_1080p47.952.mp4","plain"),"2D opens")
	await layout("","Ordinary film")
	video.close_video()
	check(not video.is_spatial_video(),"Closed")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

extends SceneTree
## The room behind cut-outs over a stream: what the eye buffers hold when they are handed over.
## The engine's own two-eyed interface stands in for the headset, so both layers are really drawn.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	func _pc_present() -> bool: return true
	func _head_pose() -> Variant: return xr_camera.global_transform if xr_camera else null

const Room := preload("res://pcvr/key_room.gd")
var failed := false
var checks := 0
var http := TCPServer.new()
var peers := []
var picture := PackedByteArray()

func _initialize() -> void:
	run.call_deferred()

# The page for web(): a picture of a person when there is one, on a page that keeps drawing.
func _process(_delta: float) -> bool:
	while http.is_listening() and http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: peers.erase(peer); continue
		if peer.get_available_bytes()<=0: continue
		var wants := peer.get_utf8_string(peer.get_available_bytes())
		var body := picture
		var kind := "image/jpeg"
		if not wants.begins_with("GET /person.jpg "):
			kind = "text/html"
			body = ("<!doctype html><title>Ready</title><style>body{margin:0;background:#1273d1}img{width:100vw;height:100vh;object-fit:cover;display:block}#t{position:fixed;right:0;bottom:0;width:4vw;height:4vh}</style>"
				+("" if picture.is_empty() else "<img src='/person.jpg'>")
				+"<div id=t></div><script>function u(){t.style.background='hsl('+performance.now()/8%360+',90%,50%)';requestAnimationFrame(u)}u()</script>").to_utf8_buffer()
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: %s\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[kind,body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func close(a: Color,b: Color,by := 0.02) -> bool:
	return absf(a.r-b.r)<=by and absf(a.g-b.g)<=by and absf(a.b-b.b)<=by

# How far a colour stands towards the key, as the streaming apps judge it.
func leaning(c: Color,key: Color) -> float:
	var lit := 1.0
	var unlit := 0.0
	for i in 3:
		if key[i]>0.5: lit = minf(lit,c[i])
		else: unlit = maxf(unlit,c[i])
	return lit-unlit

func painted(painter: Object,colors: Array,key: Color) -> Array:
	var port := SubViewport.new()
	port.size = Vector2i(32*colors.size(),32)
	port.transparent_bg = true
	port.disable_3d = true
	port.render_target_update_mode = SubViewport.UPDATE_ONCE
	for i in colors.size():
		var patch := ColorRect.new()
		patch.color = colors[i]
		patch.position = Vector2(i*32,0)
		patch.size = Vector2(32,32)
		port.add_child(patch)
	root.add_child(port)
	await RenderingServer.frame_post_draw
	var before := port.get_texture().get_image()
	check(before.get_pixel(16,16).a==0.0,"The clear patch starts without alpha")
	check(painter.fill(RenderingServer.texture_get_native_handle(RenderingServer.viewport_get_texture(port.get_viewport_rid())),1,key),"One picture is painted")
	var image := port.get_texture().get_image()
	port.queue_free()
	return range(colors.size()).map(func(i): return image.get_pixel(i*32+16,16))

func eyes(paint: Callable) -> Array:
	await RenderingServer.frame_post_draw
	paint.call()
	var texture := RenderingServer.viewport_get_texture(root.get_viewport_rid())
	return [RenderingServer.texture_2d_layer_get(texture,0),RenderingServer.texture_2d_layer_get(texture,1)]

func share(image: Image,key: Color) -> float:
	var hits := 0
	var total := 0
	for y in range(8,image.get_height(),16):
		for x in range(8,image.get_width(),16):
			total += 1
			if close(image.get_pixel(x,y),key,0.004): hits += 1
	return float(hits)/total

func until(done: Callable,seconds := 12.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not done.call() and Time.get_ticks_msec()<end: await process_frame
	return done.call()

## A film with its person cut out: over the scene first, over the room once the scene is let go.
func cut_out(app: Node,room: Node,folder: String) -> void:
	var video: Node3D = app.video
	var clips := OS.get_cmdline_user_args()
	if clips.is_empty() or not video.vision.Inference.available(): return
	app.recent_menu.dismiss()
	check(video.open_local(clips[0],"Person"),"Film opens")
	check(await until(func(): return video.has_active_presentation()),"Film shows")
	video.loop_enabled = true # the suite's sample lasts four seconds
	check(video.set_alpha(true) and await until(video.alpha_ready,25.0),"Person is cut out")
	for i in 5: await process_frame
	check(not app.display.applied_passthrough,"The scene stays behind the person by default")
	check(app._cabin_presented or app._cottage_presented,"The case stands in a built-in room")
	video.set_projection(1)
	await until(video.alpha_ready)
	for i in 10: await process_frame
	check(video._scene_overlay!=null and video.panel.material_override==video._scene_overlay.material,"A VR film's person is drawn before the room's walls")
	var scene: Array = await eyes(room.paint)
	scene[0].save_png(folder.path_join("room-scene.png"))
	video.set_projection(0)
	app._on_setting_changed("alpha_keep_background",false)
	for i in 5: await process_frame
	check(app.display.applied_passthrough and room.shown,"Without the background, the room is behind the person")
	app.video_menu.dismiss()
	for shape in [0,1]:
		if shape: video.set_projection(shape)
		await until(video.alpha_ready)
		for i in 30: await process_frame
		var both: Array = await eyes(room.paint)
		var shares := both.map(func(image): return snappedf(share(image,Color.GREEN),0.001))
		print("PCVR_ROOM film ",shape," ",shares," alpha=",video.alpha_enabled," gpu_ms=",snappedf(room.painter.gpu_ms(),0.001))
		check(shares.all(func(part): return part>0.3),"The room is around the person in both eyes")
		if FileAccess.file_exists(clips[0].get_basename()+".jpg"): check(shares.all(func(part): return part<0.9995),"And the person is still there")
		both[0].save_png(folder.path_join("room-film-%d.png" % shape))
	var clock := Time.get_ticks_usec()
	for i in 60: await eyes_only(room.paint)
	print("PCVR_ROOM gpu_ms=",snappedf(room.painter.gpu_ms(),0.001)," frame_ms=",snappedf((Time.get_ticks_usec()-clock)/60000.0,0.1))
	app._on_setting_changed("alpha_keep_background",true)
	for i in 5: await process_frame
	check(not app.display.applied_passthrough and not room.shown,"The scene comes back with the setting")
	video.set_alpha(false)
	# From its start again: a short sample has ended by now.
	var last: int = video._desktop_session # the picture before stays until the new one is there
	check(video.open_local(clips[0],"Person") and await until(func(): return video._desktop_session!=last and video.has_active_presentation() and video.requested_play),"Film opens again")
	if video.geometry!=0: video.set_projection(0)
	for i in 10: await process_frame
	app.passthrough_window.saved["plane"] = Rect2(-1.0,-0.6,2.0,1.2)
	app._begin_window_passthrough(false)
	for i in 10: await process_frame
	check(app.passthrough_window.shown() and app.display.applied_passthrough,"A window opens in a flat film")
	app.video_menu.dismiss()
	for i in 4: await process_frame
	var hole: Array = await eyes(room.paint)
	hole[0].save_png(folder.path_join("room-window.png"))
	var holes := hole.map(func(image): return snappedf(share(image,Color.GREEN),0.0001))
	print("PCVR_ROOM window=",holes)
	check(holes.all(func(part): return part>0.0003 and part<0.5),"The room is only in the window")
	app._end_window_passthrough()
	for i in 5: await process_frame
	check(not app.display.applied_passthrough,"The window closes")
	video.set_projection(1)
	for i in 10: await process_frame
	app._on_session_control("temporary_passthrough")
	check(await until(func(): return video.vr_passthrough.held(),4.0) and app.display.applied_passthrough and not video.requested_play,"A VR film pauses as a ball in the room")
	for i in 40: await process_frame
	var ball: Array = await eyes(room.paint)
	ball[0].save_png(folder.path_join("room-ball.png"))
	var around := share(ball[0],Color.GREEN)
	check(around>0.5 and around<0.999,"The ball stands in the room")
	print("PCVR_ROOM ball=",around)
	app.vr_passthrough_menu.exit_requested.emit()
	check(await until(func(): return not video.vr_passthrough.active(),4.0),"And opens again")
	for i in 10: await process_frame
	check(not app.display.applied_passthrough and video.panel.layers!=0 and video.requested_play,"The film is back round the viewer")
	var stood: int = video.control.observed_position_ms
	check(not video._desktop_player.paused and await until(func(): return video.control.observed_position_ms>stood+80,4.0),"And plays on")
	# Taken away while it is held: nothing of it may stay.
	last = video._desktop_session # the picture before stays until the new one is there
	check(video.open_local(clips[0],"Person") and await until(func(): return video._desktop_session!=last and video.has_active_presentation() and video.requested_play),"Film opens once more")
	if video.geometry==0: video.set_projection(1)
	for i in 10: await process_frame
	app._on_session_control("temporary_passthrough")
	check(await until(func(): return video.vr_passthrough.held(),4.0) and not video.caption.visible,"The ball is held without captions")
	video.close_video()
	for i in 10: await process_frame
	check(not video.vr_passthrough.active() and not app.vr_passthrough_menu.visible and app.display.applied_passthrough,"A film closed as a ball leaves only the room, as on the headset")
	app._on_session_control("temporary_passthrough")
	for i in 5: await process_frame
	check(not app.temporary_passthrough and not app.display.applied_passthrough,"And the button brings the scene back")

## A photo's person, when a picture of the film's name lies beside it.
func cut_photo(app: Node,room: Node,folder: String) -> void:
	var clips := OS.get_cmdline_user_args()
	var picture := clips[0].get_basename()+".jpg" if not clips.is_empty() else ""
	if picture.is_empty() or not FileAccess.file_exists(picture): return
	app._on_setting_changed("alpha_keep_background",false)
	var row := {"uri":picture.replace("\\","/"),"title":"person.jpg","kind":"image"}
	app._close_current_media(false)
	app.photo_active = true
	app.photo.open_image(row.uri,row.title,[row])
	check(await until(func(): return app.photo_active and not app.photo.loading and app.photo._texture!=null and not app.photo._presentation_pending and app.photo.can_portrait()),"Photo opens")
	check(app.photo.set_portrait(true) and await until(func(): return app.photo.portrait_enabled or not app.photo.portrait_requested,25.0) and app.photo.portrait_enabled,"The photo's person is cut out")
	for i in 40: await process_frame
	check(app.display.applied_passthrough and room.shown,"The room is behind a photo's person too")
	var both: Array = await eyes(room.paint)
	both[0].save_png(folder.path_join("room-photo.png"))
	check(both.all(func(image): return share(image,Color.GREEN)>0.3),"The room is around the photo's person")
	app._on_setting_changed("alpha_keep_background",true)

## A web page's person: the page around them goes, and the room is there instead.
func cut_page(app: Node,room: Node,folder: String) -> void:
	var clips := OS.get_cmdline_user_args()
	if clips.is_empty() or not app.video.vision.Inference.available(): return
	var beside := clips[0].get_basename()+".jpg"
	if FileAccess.file_exists(beside): picture = FileAccess.get_file_as_bytes(beside)
	app._close_current_media(false)
	app._show_recent_menu()
	var library: Node = app.recent_menu
	library.platform.set_playback_privacy("local",false)
	check(http.listen(0,"127.0.0.1")==OK,"Page is served")
	library._activate(library.NAV_BASE+library.Section.WEB)
	library.web_video.address = "127.0.0.1:%d/"%http.get_local_port()
	library.web_video.home.action(library.web_video.home.BASE+1)
	check(await until(func(): return library.platform.pc_web.state.get("title","")=="Ready" and library.platform.pc_web_frame()!=null,40.0),"Page opens")
	if failed: return
	var window: Node = library.web_browser.windows[1]
	app._on_setting_changed("alpha_keep_background",false)
	for i in 60: await process_frame
	check(not app.display.applied_passthrough,"A page alone leaves the scene")
	window._activate(library.web_browser.BASE+21)
	check(await until(func(): return window.depth.state!="preparing",60.0) and window.depth.state=="ready","The page's person is cut out: "+str(window.depth.error))
	for i in 30: await process_frame
	check(app.display.applied_passthrough and room.shown,"The room is behind a page's person too")
	var both: Array = await eyes(room.paint)
	both[0].save_png(folder.path_join("room-page.png"))
	print("PCVR_ROOM page=",both.map(func(image): return snappedf(share(image,Color.GREEN),0.001)))
	check(both.all(func(image): return share(image,Color.GREEN)>0.5),"The room is around the page's person")
	window._activate(library.web_browser.BASE+21)
	for i in 20: await process_frame
	check(not app.display.applied_passthrough,"The scene comes back when the page is whole again")
	app._on_setting_changed("alpha_keep_background",true)

func eyes_only(paint: Callable) -> void:
	await RenderingServer.frame_post_draw
	paint.call()

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-room.cfg"
	root.add_child(app)
	current_scene = app
	for i in 10: await process_frame
	var room: Node = app.key_room
	check(room!=null and app.display.room==room and room.painter!=null,"Without a runtime that blends, the key room is used")
	if not room or not room.painter: quit(1); return
	# Pixels
	var skin := Color(0.78,0.58,0.47)
	var hair := Color(0.05,0.04,0.04)
	for id in Room.COLORS:
		var key: Color = Room.COLORS[id]
		var seen: Array = await painted(room.painter,[Color(0,0,0,0),skin,hair,Color.WHITE,key,key.lerp(Color(0.5,0.5,0.5),0.5),Color(1,1,1,0.5),Color(skin,0.1)],key)
		check(close(seen[0],key,0.0) and seen[0].a==1.0,id+": what is clear becomes the key, opaque")
		check(close(seen[1],skin) and close(seen[2],hair) and close(seen[3],Color.WHITE),id+": skin, dark hair and white are left alone")
		check(leaning(seen[4],key)<=0.29 and leaning(seen[5],key)<=0.29,id+": the player's own key colour is moved away from it")
		check(close(seen[6],Color.WHITE,0.03),id+": a half clear ray is not tinted")
		check(close(seen[7],key,0.01),id+": a faint edge goes with the room")
	# The setting
	for id in ["blue","magenta","green"]:
		app._on_setting_changed(Room.SETTING,id)
		check(room.choice==id and app._library_settings().get(Room.SETTING)==id,"Key color is applied: "+id)
	app._on_setting_changed(Room.SETTING,"plaid")
	check(room.choice=="green","An unknown color is refused")
	var saved := ConfigFile.new()
	saved.load("user://pcvr-room.cfg")
	check(saved.get_value("pcvr",Room.SETTING,"")=="green","Key color is saved")
	var rows: Array = app.recent_menu._video_alpha_rows(app._library_settings())
	var keys := rows.map(func(row): return row.get("key"))
	check(keys.find(Room.SETTING)==keys.find("alpha_keep_background")+1,"The color stands beside the room or scene choice")
	check(app.background.library.allowed("video","passthrough") if app.background.get("library") else true,"Passthrough can be chosen as a background")
	# Two eyes
	var goggles := XRServer.find_interface("Native mobile")
	check(goggles!=null and goggles.initialize(),"Two-eyed interface")
	goggles.set("oversample",3.0)
	XRServer.primary_interface = goggles
	root.use_xr = true
	app.display.xr = goggles
	app.display.preview = false
	for i in 10: await process_frame
	check(app.display.supports_passthrough(),"Passthrough is offered")
	check(not app.display.applied_passthrough,"The scene shows at first")
	var plain: Array = await eyes(room.paint)
	check(plain.all(func(image): return image and share(image,Color.GREEN)<0.01),"Nothing is painted over the scene")
	app._on_session_control("temporary_passthrough")
	for i in 10: await process_frame
	check(app.display.applied_passthrough and room.shown,"Passthrough button shows the room")
	check(room.hint==null,"Nothing is said before pictures are taken")
	for i in 50: await eyes_only(room.paint)
	for i in 3: await process_frame
	var both: Array = await eyes(room.paint)
	print("PCVR_ROOM eyes=",both.map(func(image): return [image.get_size(),snappedf(share(image,Color.GREEN),0.001)])," gpu_ms=",room.painter.gpu_ms())
	check(both.all(func(image): return share(image,Color.GREEN)>0.2),"Both eyes show the room")
	check(room.hint!=null and both.all(func(image): return image.get_size()==both[0].get_size() and share(image,Color.GREEN)<1.0),"The first time, the key color says what to do")
	room._end_hint()
	var spoken: String = Room.Words.language
	for id in Room.Words.ids():
		Room.Words.language = id
		var words := Room.hint_label()
		root.add_child(words)
		await process_frame
		var tall := words.get_line_count()*(words.get_line_height()+22)
		check(tall<=Room.HINT_SIZE.y and words.get_visible_line_count()==words.get_line_count(),"The hint fits in %s: %d lines, %d"%[id,words.get_line_count(),tall])
		words.queue_free()
	Room.Words.language = spoken
	var folder := ProjectSettings.globalize_path("res://../../logs")
	DirAccess.make_dir_recursive_absolute(folder)
	both[0].save_png(folder.path_join("room-hint.png"))
	app._show_recent_menu()
	for i in 20: await process_frame
	both = await eyes(room.paint)
	print("PCVR_ROOM menu=",share(both[0],Color.GREEN)," at ",app.recent_menu.global_position," camera ",root.get_camera_3d().global_position)
	both[0].save_png(folder.path_join("room-menu.png"))
	app._on_session_control("temporary_passthrough")
	for i in 10: await process_frame
	check(not app.display.applied_passthrough and not room.shown,"Pressing it again brings the scene back")
	await cut_out(app,room,folder)
	await cut_photo(app,room,folder)
	await cut_page(app,room,folder)
	http.stop()
	print("PCVR_TEST checks=",checks," failed=",failed)
	root.use_xr = false
	XRServer.primary_interface = null
	goggles.uninitialize()
	app.queue_free()
	for i in 5: await process_frame
	quit(1 if failed else 0)

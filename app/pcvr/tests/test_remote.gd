extends SceneTree
## Exercise the real setup panel, child, DPAPI and picture. All endpoints are
## fixtures. No advertisements, connection attempts or remote input.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failed := false
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void:
	run.call_deferred()

func wait_state(service: Node,phase: String) -> bool:
	var deadline := Time.get_ticks_msec()+5500
	while service._status.state!=phase and Time.get_ticks_msec()<deadline:
		await process_frame
	return service._status.state==phase

## 3D, the cut-out and both, on the chosen half of the desktop.
func effects(remote: Node,screen: Node3D,picture: Dictionary) -> void:
	for want in [[1,false],[0,true],[1,true]]:
		check(screen.set_mode(want[0],want[1]),"Effect begins %s"%[want])
		var node: Node3D = screen.depth.node
		check(screen.material_override!=node.page or want[1],"The plain picture stays until 3D is there")
		var end := Time.get_ticks_msec()+17000
		while not (screen.switched and screen.material_override==node.page and node.complete(want[0]==1)) and Time.get_ticks_msec()<end:
			remote.frame_number += 1 # the same picture again, as from a still desktop
			check(screen.present()=="","No failure %s"%[want])
			await process_frame
		var page: ShaderMaterial = node.page
		print("PCVR_REMOTE ",want," ",Time.get_ticks_msec()-end+17000," ms ",screen.depth.effect_state," ",screen.depth.effect_info," ",node.picture.frame.get_size())
		check(screen.depth.effect_state=="ready" and screen.material_override==page and screen.visible,"Effect shown %s"%[want])
		check((page.get_shader_parameter("stereo")==true)==(want[0]==1) and (page.get_shader_parameter("matte")==true)==want[1],"Drawn as asked %s"%[want])
		check(node.picture.frame.get_size()==Vector2(picture.picture.width/2,picture.picture.height),"Only the chosen half")
		check(screen.set_mode(0) and screen.depth==null and screen.present()=="" and screen.material_override.get_shader_parameter("page")==remote.texture,"Plain picture again")
		await process_frame
		await process_frame
		check(not is_instance_valid(node),"Producer gone")
	screen.set_sbs(screen.SBS.FULL,false)
	check(not screen.set_mode(1),"A 3D desktop is not made 3D again")
	screen.set_sbs(screen.SBS.OFF,false)

## Picture quality mode from the desktop's own panel: the screen draws the processed picture, a setting at a time.
func quality(app: Node,remote: Node,desktop: Node,screen: Node3D) -> void:
	var shown := func() -> Texture2D:
		remote.frame_number += 1
		screen.present()
		return screen.material_override.get_shader_parameter("page")
	var pixels := func(texture: Texture2D) -> Image:
		for i in 3: await process_frame
		await RenderingServer.frame_post_draw
		var image := texture.get_image()
		image.convert(Image.FORMAT_RGB8)
		return image
	var size := Vector2i(remote.texture.get_size())
	# The recorded streams are one flat colour. Edges, thin lines and grain show what each step does.
	var streamed: Texture2D = remote.texture
	var drawn := Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8)
	var chance := RandomNumberGenerator.new()
	for y in size.y:
		for x in size.x:
			var v := 0.75 if (x/23+y/17)%2==0 else 0.3
			if x%41==0 or y%37==0: v = 0.9
			drawn.set_pixel(x,y,Color(v+chance.randf_range(-0.03,0.03),v,v*0.8))
	remote.texture = ImageTexture.create_from_image(drawn)
	desktop._stream_panel()
	check(desktop._buttons.any(func(b): return b.target==desktop.PICTURE_BUTTON),"The panel offers picture quality")
	check(shown.call()==remote.texture,"Off: the picture as it came")
	desktop._setting("picture_quality",true)
	desktop._setting("picture_sharpness",150)
	var plain: Image = await pixels.call(remote.texture)
	var sharp: Texture2D = shown.call()
	check(sharp!=remote.texture and Vector2i(sharp.get_size())==size,"Sharpened in its own size")
	var made: Image = await pixels.call(sharp)
	var changed := 0
	for i in range(0,plain.get_data().size(),97): changed += int(absi(plain.get_data()[i]-made.get_data()[i])>2)
	check(changed>0,"The picture changed: %d"%changed)
	desktop._setting("picture_denoise",2)
	desktop._setting("picture_upscale",2)
	var goal: Vector2i = screen.Video.upscale_size(size,0,1,1,2,3840)
	var large: Texture2D = shown.call()
	check(Vector2i(large.get_size())==goal and (goal!=size or size.x>=3840),"Super resolution %s to %s"%[size,large.get_size()])
	var big: Image = await pixels.call(large)
	big.resize(size.x,size.y,Image.INTERPOLATE_BILINEAR)
	var apart := 0.0
	for y in range(8,size.y,maxi(size.y/12,1)):
		for x in range(8,size.x,maxi(size.x/12,1)):
			var a := plain.get_pixel(x,y)
			var b := big.get_pixel(x,y)
			apart = maxf(apart,absf(a.get_luminance()-b.get_luminance()))
	print("PCVR_REMOTE quality ",size," -> ",large.get_size()," changed ",changed," apart ",snappedf(apart,0.001))
	check(apart<0.35,"Still the same picture: %.3f"%apart)
	if OS.has_environment("THRU3D_SHOTS"): large.get_image().get_region(Rect2i(0,0,960,540)).save_png(OS.get_environment("THRU3D_SHOTS").path_join("remote-%d.png"%size.x))
	# Each half of a 3D desktop is worked on by itself.
	screen.set_sbs(screen.SBS.FULL,false)
	check(shown.call()!=large and screen.material_override.get_shader_parameter("stereo")==true,"A 3D desktop too")
	screen.set_sbs(screen.SBS.OFF,false)
	# 2D to 3D keeps denoising and sharpening, in its own size.
	if screen.set_mode(1):
		var node: Node3D = screen.depth.node
		var end := Time.get_ticks_msec()+17000
		while not node.complete(true) and Time.get_ticks_msec()<end:
			shown.call()
			await process_frame
		for i in 4:
			shown.call()
			await process_frame
		check(node.complete(true) and node.page.get_shader_parameter("page")!=node._web_pair.output,"Quality on the 3D picture")
		screen.set_mode(0)
	desktop._setting("picture_quality",false)
	check(shown.call()==remote.texture,"Off again")
	desktop._setting("picture_upscale",0)
	desktop._setting("picture_denoise",0)
	remote.texture = streamed
	remote.frame_number += 1
	screen.present()

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-remote-test.cfg"
	root.add_child(app)
	current_scene = app
	var remote: Node = app.video.sources.remote
	remote.discovery = false
	var desktop: Node = app.pc_desktop
	check(remote._host.child.is_empty(),"No automatic browse at startup")
	var store = remote._pairs
	store.path = "user://pcvr-test-saved-"+str(Time.get_ticks_usec())+".dat"
	var example := {"192.168.0.9:47989":{"name":"Fixture","ip":"192.168.0.9","port":47989,"id":"SECRET_EXAMPLE"}}
	check(store.load_text("{}")=="{}" and store.write_text(JSON.stringify(example)),"Protect fixture")
	# PcDesktop adds its screen deferred from _ready().
	await process_frame
	app._open_toolbox("pc")
	check(desktop.platform==remote and desktop.screen.pc_source==remote,"Toolbox to remote adapter")
	check(await wait_state(remote,"list"),"Read only saved hosts without discovery")
	desktop._poll(Time.get_ticks_msec())
	check(desktop.state=="list" and desktop.data.get("hosts",[]).size()==1,"Shared PC setup panel")
	check(not remote.pc_status().contains("SECRET_EXAMPLE"),"Private record absent from status")
	var old: int = remote._epoch
	check(remote.pc_command("quit",JSON.stringify({"epoch":old+1}))==-1,"Reject stale confirmation")
	desktop._command("forget",{"ip":"192.168.0.9","port":47989})
	check(await wait_state(remote,"list"),"Forget waits for protected store")
	check(remote._status.get("hosts",[1]).is_empty() and store.load_text("")=="{}","Removed only fixture")
	desktop._probe({"ip":"127.0.0.1","port":47989})
	check(await wait_state(remote,"error") and remote._status.get("error")=="address","Shared private endpoint guard")
	desktop.data = {"pin":"0123","name":"Fixture"}
	desktop._panel("pin")
	check(app.recent_menu.pc_setup==desktop,"Pair prompt owned by setup")
	app._remote_focus(false)
	check(app.recent_menu.pc_setup==null and desktop.data.is_empty() and desktop.state=="","Focus loss dismisses stale PIN and clears setup")
	check(await wait_state(remote,"idle"),"Close after cancelled setup")
	app._remote_focus(true)
	app._open_toolbox("pc")
	check(await wait_state(remote,"list"),"Reopen after cancellation")
	desktop.leave_setup()
	check(await wait_state(remote,"idle"),"Repeated stop")
	check(remote._host.child.is_empty(),"Child retired")
	var screen: Node = desktop.screen
	var dir := OS.get_cmdline_user_args()[0].get_base_dir()
	for test in [[0,264,"air-wide.h264",320],[2,265,"remote.hevc",2560]]:
		check(screen.open(test[0],Transform3D.IDENTITY),"Open shared screen")
		check(screen.present()=="" and not screen.ready_for_input,"No blind input before first frame")
		var stream: VideoStream = ClassDB.instantiate("PcvrLiveStream")
		stream.use_desktop()
		remote._stream = stream
		var raw := FileAccess.get_file_as_bytes(dir.path_join(test[2]))
		var unit := [[test[1],25,"",Marshalls.raw_to_base64(raw)],[0,25,"","AEAAwA=="]]
		var result := preload("res://pcvr/airplay.gd")._decode(stream,unit)
		check(result.picture.get("width",0)==test[3],"Decode real H264 or HEVC")
		check(result.audio==PackedFloat32Array([.5,-.5]),"Stereo signed PCM")
		if result.picture.is_empty(): break
		remote._present(result)
		screen.crop = Rect2(.25,0,.5,1)
		screen.resize()
		check(screen.present()=="" and screen.ready_for_input and screen.visible,"Present decoded frame")
		check(remote._player.is_playing() and remote._player.stream==stream,"Single live audio owner")
		check(screen.material_override.get_shader_parameter("page")==remote.texture,"Shared page shader")
		check(screen.material_override.get_shader_parameter("crop")==Vector4(.25,0,.5,1),"Picture crop")
		check(screen.hit([Vector3.ZERO,Vector3.FORWARD]).is_equal_approx(Vector2(.5,.5)),"Center ray hits cropped screen")
		await effects(remote,screen,result)
		await quality(app,remote,desktop,screen)
		await process_frame
		remote._status.state = "playing"
		remote.pc_input(old,1,1,1,"")
		check(remote._events.is_empty(),"Old input rejected")
		remote.pc_input(remote._epoch,0,3,4,"")
		remote.pc_input(remote._epoch,0,5,6,"")
		remote.pc_input(remote._epoch,1,1,0,"")
		check(remote._events.size()==2 and remote._events[0][1]==5,"Only consecutive pointer positions coalesce")
		remote.focus(false)
		check(remote._events.is_empty() and not remote.texture and not remote._player and remote.pc_command("pair","{}")==-1,"Focus loss releases input, video and audio")
		screen.close()
		remote.focus(true)
	app.queue_free()
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

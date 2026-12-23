extends SceneTree
## Moving pictures, formats only Thru3D-Photo.exe opens, and stills beyond one texture.
## --samples=folder opens every picture below it and prints what it became.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const COLORS := [Color(0.9,0.1,0.1),Color(0.1,0.9,0.1),Color(0.1,0.1,0.9)]
var checks := 0
var failed := false
var app: Node
var photo: Node
var stamp := str(Time.get_ticks_usec())

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func wait(ready: Callable,seconds := 45.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if ready.call(): return true
		await process_frame
	return false

func pause(seconds: float) -> void: await wait(func(): return false,seconds)

func path(name: String) -> String: return ProjectSettings.globalize_path("user://motion-%s-%s"%[stamp,name])

func open(file: String) -> bool:
	var row := {"title":file.get_file(),"uri":app.video.sources.video_uri(file),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row]) and await wait(func(): return not photo.loading) and photo.error.is_empty() \
		and await wait(func(): return photo._texture!=null and not photo._presentation_pending)

## Uncompressed GIF: every code is one byte while a clear code comes before the table fills.
func gif(size: Vector2i,frames: int,hundredths: int,loops: int) -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	out.put_data("GIF89a".to_ascii_buffer())
	out.put_u16(size.x); out.put_u16(size.y)
	out.put_u8(0xF6); out.put_u8(0); out.put_u8(0)
	for i in 128:
		var c: Color = COLORS[i] if i<3 else Color.BLACK
		out.put_u8(c.r8); out.put_u8(c.g8); out.put_u8(c.b8)
	if loops>=0:
		out.put_data(PackedByteArray([0x21,0xFF,11])+"NETSCAPE2.0".to_ascii_buffer()+PackedByteArray([3,1,loops&255,loops>>8,0]))
	for f in frames:
		out.put_data(PackedByteArray([0x21,0xF9,4,0,hundredths&255,hundredths>>8,0,0,0x2C,0,0,0,0]))
		out.put_u16(size.x); out.put_u16(size.y)
		out.put_u8(0); out.put_u8(7)
		var codes := PackedByteArray()
		for i in size.x*size.y:
			if i%120==0: codes.append(128)
			codes.append(f%3)
		codes.append(129)
		for i in range(0,codes.size(),255):
			var part := codes.slice(i,i+255)
			out.put_u8(part.size())
			out.put_data(part)
		out.put_u8(0)
	out.put_u8(0x3B)
	return out.data_array

func write(name: String,data: PackedByteArray) -> String:
	var file := FileAccess.open(path(name),FileAccess.WRITE)
	file.store_buffer(data)
	file.close()
	return path(name)

func shown_color() -> int:
	var c: Color = photo._texture.get_image().get_pixel(20,20)
	for i in 3:
		if absf(c.r-COLORS[i].r)+absf(c.g-COLORS[i].g)+absf(c.b-COLORS[i].b)<0.1: return i
	return -1

func moving() -> void:
	check(await open(write("three.gif",gif(Vector2i(64,48),3,10,0))),"Open a moving GIF")
	check(photo.animation.available() and photo.snapshot().animated,"It is offered as moving")
	check(photo._texture.get_size()==Vector2(64,48),"Its own size")
	var colors := {}
	var began := Time.get_ticks_msec()
	check(await wait(func():
		colors[shown_color()] = true
		return photo.motion._shown.get("loop",0)>=2,5.0),"It loops")
	var spent := Time.get_ticks_msec()-began
	check(colors.size()==3 and not colors.has(-1),"Three frames, each in its colour: "+str(colors.keys()))
	print("PCVR_TEST two turns ms=",spent)
	check(spent>450 and spent<4000,"At the file's own pace")
	photo.animation.toggle()
	await pause(0.1)
	var token: int = photo.animation.token
	await pause(0.4)
	check(photo.animation.paused and photo.animation.token==token,"Pause holds the frame")
	photo.animation.toggle()
	check(await wait(func(): return photo.animation.token>token,3.0),"And goes on from it")
	app.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	token = photo.animation.token
	check(await wait(func(): return photo.animation.token>token+2,3.0),"The desktop taking the focus does not stop it")
	if photo.animation.supports_depth():
		check(photo.snapshot().depth_available and photo.set_depth(true),"3D is offered while it moves")
		check(await wait(func(): return photo.depth_enabled or not photo.depth_error.is_empty()),"3D starts")
		print("PCVR_TEST motion depth backend=",photo.motion._deep.worker.backend if photo.motion._deep else "-"," error=",photo.depth_error)
		check(photo.depth_enabled and photo._depth_texture!=null and photo._stereo_texture==null,"Depth from the video model")
		token = photo.animation.token
		check(await wait(func(): return photo.animation.token>token+3,5.0),"It keeps moving in 3D")
		check(photo.set_depth_strength(1.4) and is_equal_approx(photo.depth_strength,1.4) and photo.depth_enabled,"Strength applies at once")
		check(photo.set_depth(false) and not photo.depth_enabled and photo.motion._deep==null,"Back to 2D")
	var pid: int = photo.motion._codec._child.pid
	check(await open(write("one.gif",gif(Vector2i(64,48),1,10,0))),"Open a still GIF")
	check(not photo.animation.available() and not photo.snapshot().animated,"One frame does not move")
	check(await wait(func(): return photo.motion.id==0 and not OS.is_process_running(pid),3.0),"The decoder left with its picture")
	check(await open(write("twice.gif",gif(Vector2i(64,48),3,10,1))),"Open a GIF that plays twice")
	check(await wait(func(): return photo.animation.ended,4.0) and photo.motion._shown.loop==1,"It ends after the second turn")
	photo.animation.toggle()
	check(await wait(func(): return photo.animation.token>1 and not photo.animation.ended,4.0),"And can be started again")
	var remote: Dictionary = preload("res://pcvr/photo_codec.gd").still("a.gif",gif(Vector2i(64,48),3,10,0))
	check(remote.get("header",{}).get("animated",false) and not remote.header.pc_motion.bytes.is_empty(),"A picture from the network plays from memory")
	check(preload("res://pcvr/photo_codec.gd").still("a.gif",gif(Vector2i(64,48),3,10,0),true).is_empty(),"A thumbnail takes the short way")
	var broken := gif(Vector2i(64,48),3,10,0)
	await open(write("broken.gif",broken.slice(0,broken.size()/2)))
	check(not photo.animation.available(),"A cut off GIF does not play")

func large() -> void:
	var image := Image.create_empty(9200,5400,false,Image.FORMAT_RGB8)
	image.fill(Color.SEA_GREEN)
	image.fill_rect(Rect2i(0,0,4600,2700),Color.ORANGE)
	image.save_jpg(path("wide.jpg"),0.9)
	var began := Time.get_ticks_msec()
	check(await open(path("wide.jpg")) and photo._texture.get_size()==Vector2(9200,5400),"50 megapixels keep their size")
	print("PCVR_TEST 50MP ms=",Time.get_ticks_msec()-began)
	began = Time.get_ticks_msec()
	check(photo.set_depth(true) and await wait(func(): return photo.depth_enabled) and photo.snapshot().depth_enabled,"3D from a picture that large")
	print("PCVR_TEST 50MP 3D ms=",Time.get_ticks_msec()-began," pair=",photo._pc_depth.pair.output.get_size() if photo._pc_depth.pair.output else "-")
	photo.set_depth(false)
	image = Image.create_empty(18000,1200,false,Image.FORMAT_RGB8)
	image.fill(Color.SEA_GREEN)
	image.fill_rect(Rect2i(0,0,9000,1200),Color.ORANGE)
	image.save_png(path("long.png"))
	check(await open(path("long.png")),"A picture wider than a texture opens")
	var size := Vector2i(photo._texture.get_size())
	check(size.x==16384 and absi(size.y-1092)<=1,"Shrunk to fit: "+str(size))
	var seen: Image = photo._texture.get_image()
	check(seen.get_pixel(100,500).is_equal_approx(Color.ORANGE) or seen.get_pixel(100,500).r>0.9,"Left half")
	check(seen.get_pixel(16000,500).g>seen.get_pixel(16000,500).r,"Right half")

func samples(folder: String) -> void:
	for name in DirAccess.get_directories_at(folder): await samples(folder.path_join(name))
	for name in DirAccess.get_files_at(folder):
		if not photo.Info.is_image(name): continue
		var began := Time.get_ticks_msec()
		var ok := await open(folder.path_join(name))
		var spent := Time.get_ticks_msec()-began
		var frames := 0
		if ok and photo.animation.available():
			await wait(func(): return photo.animation.token>=6 or photo.animation.ended or photo.animation.failed,3.0)
			frames = photo.animation.token
		print("PCVR_TEST sample ",folder.get_file(),"/",name," ok=",ok," size=",photo._size if ok else photo.error," ms=",spent," moving=",ok and photo.animation.available()," frames=",frames," failed=",photo.animation.failed)

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var folder := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--samples="): folder = argument.trim_prefix("--samples=")
	app = Harness.new()
	app.settings_path = "user://pcvr-photo-motion.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	check(preload("res://pcvr/photo_codec.gd").available(),"Thru3D-Photo.exe is beside the player")
	if folder.is_empty():
		await moving()
		await large()
	else: await samples(folder)
	photo.close_image()
	check(photo.motion.id==0,"Closed")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

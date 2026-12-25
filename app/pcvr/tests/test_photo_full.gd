extends SceneTree
## Pictures above 8K: shown shrunk at once, then at their own size. Makes its own 16K pair; --pair=picture uses a
## real one, and --shots=folder keeps what was seen.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

## Hands a picture over as shares and drives do.
class Share extends RefCounted:
	var path := ""
	func fetch_photo(_uri: String,done: Callable) -> int:
		done.call_deferred({"bytes":FileAccess.get_file_as_bytes(path)})
		return 1

const SIZE := Vector2i(16384,8192)
var checks := 0
var failed := false
var app: Node
var photo: Node
var stamp := str(Time.get_ticks_usec())
var shots := ""
var longest := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func wait(ready: Callable,seconds := 60.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	var last := Time.get_ticks_usec()
	longest = 0
	while Time.get_ticks_msec()<end:
		if ready.call(): return true
		await process_frame
		longest = maxi(longest,Time.get_ticks_usec()-last)
		last = Time.get_ticks_usec()
	return false

func open(path: String,uri := "") -> bool:
	var row := {"title":path.get_file(),"uri":uri if not uri.is_empty() else str(app.video.sources.video_uri(path)),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row]) and await wait(func(): return not photo.loading and photo._texture!=null)

func eye(which: int,name: String) -> Image:
	photo.material.set_shader_parameter("test_eye",which)
	for i in 3: await process_frame
	var image := root.get_texture().get_image()
	if not shots.is_empty(): image.save_png(shots.path_join(name+".png"))
	return image

## How much neighbouring pixels differ around the middle, and the mean colour there.
func look(image: Image) -> Array:
	var step := 0.0
	var mean := Color(0,0,0)
	var area := Rect2i(image.get_size()/2-Vector2i(60,60),Vector2i(120,120))
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			var c := image.get_pixel(x,y)
			step += absf(c.g-image.get_pixel(x+1,y).g)
			mean += c
	return [step/14400.0,mean/14400.0]

## Every column of the left eye's middle is black or white, four pixels a pair of lines; the right eye is plain.
func picture() -> String:
	var tile := Image.create_empty(1024,1024,false,Image.FORMAT_RGB8)
	for x in range(0,1024,4): tile.fill_rect(Rect2i(x,0,2,1024),Color.WHITE)
	var image := Image.create_empty(SIZE.x,SIZE.y,false,Image.FORMAT_RGB8)
	image.fill(Color(0.2,0.4,0.6))
	for y in range(3072,5120,1024):
		for x in range(3072,5120,1024): image.blit_rect(tile,Rect2i(0,0,1024,1024),Vector2i(x,y))
	var path := ProjectSettings.globalize_path("user://full-%s.jpg"%stamp)
	image.save_jpg(path,0.97)
	return path

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://photo-full-%s.cfg"%stamp
	root.add_child(app)
	current_scene = app
	photo = app.photo
	var pair := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--pair="): pair = argument.trim_prefix("--pair=")
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
	check(photo.full.supported(),"This computer can show it")
	var made := pair.is_empty()
	var path := picture() if made else pair
	var small := Image.create_empty(640,640,false,Image.FORMAT_RGB8)
	small.fill(Color.GREEN)
	var other := ProjectSettings.globalize_path("user://small-%s.jpg"%stamp)
	small.save_jpg(other)

	var began := Time.get_ticks_msec()
	check(await open(path),"Opens")
	print("PCVR_TEST shrunk ms=",Time.get_ticks_msec()-began," longest_us=",longest," size=",photo._size," room=",photo.full._store.photo_room())
	check(photo._size.x<12000,"Shrunk at first")
	var wide := int(photo._metadata.width)
	photo.set_projection(0)
	await create_timer(1.0).timeout
	check(not photo.full.busy(),"A flat picture is left as it is")
	photo.set_projection(1)
	photo.set_stereo_layout(1)
	check(photo.geometry!=0 and photo.stereo_sbs and not photo.top_bottom,"Shown as a 180 pair %d %s"%[photo.geometry,photo.stereo_sbs])
	photo.panel.visible = true
	app.photo_menu.visible = false
	var fov: float = app.get_viewport().get_camera_3d().fov
	app.get_viewport().get_camera_3d().fov = 9.0
	var before := look(await eye(0,"before"))
	began = Time.get_ticks_msec()
	check(await wait(func(): return photo.full.texture!=null or photo.full._refused,90),"Finishes")
	print("PCVR_TEST full ms=",Time.get_ticks_msec()-began," longest_us=",longest," refused=",photo.full._refused," layout=",photo.detail_parts.layout)
	check(photo.full.texture!=null and photo.detail_parts.size().x==wide,"At its own size")
	check(photo.material.get_shader_parameter("photo_texture")==photo.full.texture and photo._texture!=photo.full.texture,"On show")
	check(longest<400000,"No long wait: %d us"%longest) # the card makes room once, about 0.1 s
	var after := look(await eye(0,"after"))
	print("PCVR_TEST detail before=",before," after=",after)
	if made:
		check(after[0]>before[0]*1.3 and after[0]>0.05,"Finer lines")
		check(absf(after[1].g-before[1].g)<0.1,"As bright")
		var right := look(await eye(1,"right"))
		check(right[0]<0.02 and absf(right[1].b-0.6)<0.08 and absf(right[1].r-0.2)<0.08,"The other eye's half "+str(right))
	app.get_viewport().get_camera_3d().fov = fov
	for i in 3: await process_frame
	await eye(0,"smaller")
	check(str(photo.snapshot()).contains(str(wide)),"The information page tells")

	check(await open(other) and photo.full.texture==null and photo.detail_parts.layout.is_empty() \
		and photo.material.get_shader_parameter("photo_texture")==photo._texture,"The next picture shows itself")
	check(await open(path),"Again")
	photo.set_projection(1)
	check(await wait(func(): return photo.full._codec!=null and not photo.full._codec._child.is_empty(),10),"At work")
	var pid := int(photo.full._codec._child.pid)
	check(await open(other) and await wait(func(): return not photo.full.busy() and not OS.is_process_running(pid),5),"Leaving ends the work")

	# A neighbour that was loaded ahead, and turning back without closing.
	var rows := [other,path].map(func(file): return {"title":file.get_file(),"uri":str(app.video.sources.video_uri(file)),"kind":"image"})
	check(photo.open_image(rows[0].uri,rows[0].title,rows) and await wait(func(): return photo._prefetched.get(1,{}).get("decoded",false),20),"Loaded ahead")
	check(photo.navigate(1) and await wait(func(): return not photo.loading and photo.index==1),"Turned to")
	photo.set_projection(1)
	check(photo._display_request<0 and await wait(func(): return photo.full.texture!=null or photo.full._refused,90) and photo.full.texture!=null,"Full size as well %d"%photo._display_request)
	check(photo.navigate(-1) and await wait(func(): return not photo.loading and photo.index==0) and photo.full.texture==null and photo.detail_parts.layout.is_empty() \
		and not str(photo.snapshot()).contains(str(wide)),"The one before tells its own size")

	if wide>8192: # smaller ones from a share are shown whole at once
		var share := Share.new()
		share.path = path
		photo.cast_source = weakref(share)
		check(await open(path,"smb://server/full.jpg") and photo.full._bytes.size()==2,"From a share")
		photo.set_projection(1)
		check(await wait(func(): return photo.full.texture!=null or photo.full._refused,90) and photo.full.texture!=null,"Also at its own size")
		check(photo.full._bytes.is_empty(),"The file is not kept any longer")
		check(await open(other) and photo.full._bytes.is_empty(),"And its file is let go")
	photo.close_image()
	app.queue_free()
	for i in 5: await process_frame
	for file in [path,other]: if made or file==other: DirAccess.remove_absolute(file)
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

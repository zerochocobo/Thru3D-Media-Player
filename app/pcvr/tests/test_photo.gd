extends SceneTree
## Photo effects of the picture viewer. A real picture of a person can be given as an argument
## (--person=path, and --shots=folder to look at the results); without one the same steps run on
## pictures of nobody.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failed := false
var app: Node
var photo: Node
var shots := ""
var wide := "" # a 180 or 360 picture with people in it, its layout in its name
var stamp := str(Time.get_ticks_usec())

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func wait(ready: Callable,seconds := 60.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if ready.call(): return true
		await process_frame
	return false

func save(image: Image,name: String) -> String:
	var path := ProjectSettings.globalize_path("user://photo-%s-%s"%[stamp,name])
	var ok := image.save_jpg(path,0.95) if name.ends_with(".jpg") else image.save_png(path)
	return path if ok==OK else ""

func open(path: String,all := []) -> bool:
	var row := {"title":path.get_file(),"uri":app.video.sources.video_uri(path),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row] if all.is_empty() else all) and await wait(func(): return not photo.loading and photo._texture!=null and not photo._presentation_pending)

func shot(name: String) -> void:
	if shots.is_empty(): return
	for i in 4: await process_frame
	root.get_texture().get_image().save_png(shots.path_join(name+".png"))
	if photo._portrait_texture: photo._portrait_texture.get_image().save_png(shots.path_join(name+"-mask.png"))

func cutouts(person: String) -> void:
	var source: Image = Image.load_from_file(person) if not person.is_empty() else null
	if not source:
		source = Image.create_empty(640,480,false,Image.FORMAT_RGB8)
		source.fill(Color.STEEL_BLUE)
	source.convert(Image.FORMAT_RGB8)
	if source.get_height()>1600: source.resize(source.get_width()*1600/source.get_height(),1600,Image.INTERPOLATE_LANCZOS)
	var w := source.get_width()
	var h := source.get_height()
	var pair := Image.create_empty(w*2,h,false,Image.FORMAT_RGB8)
	pair.blit_rect(source,Rect2i(0,0,w,h),Vector2i.ZERO)
	pair.blit_rect(source,Rect2i(0,0,w,h),Vector2i(w,0))
	for item in [["flat","person.jpg",source,Vector2i(1,1)],["pair","person_sbs.jpg",pair,Vector2i(2,1)]]:
		var path := save(item[2],item[1])
		check(await open(path),"Open "+item[0])
		check(photo.can_portrait() and photo.snapshot().portrait_available,"Portrait offered for "+item[0])
		var began := Time.get_ticks_msec()
		check(photo.set_portrait(true),"Start portrait "+item[0])
		check(await wait(func(): return photo.portrait_enabled or not photo.portrait_requested),"Portrait finishes "+item[0])
		print("PCVR_TEST portrait ",item[0]," ms=",Time.get_ticks_msec()-began," backend=",photo._pc_matte.worker.backend," error=",photo.portrait_error)
		if person.is_empty():
			check(photo.portrait_error=="No person detected" and not photo.portrait_requested,"Nobody in "+item[0])
			continue
		check(photo.portrait_enabled and photo.portrait_error.is_empty(),"Person found in "+item[0])
		if not photo.portrait_enabled: continue
		check(Vector2i(photo._portrait_texture.get_size())==item[3]*512,"Mask packing "+item[0])
		if item[0]=="flat":
			check(await wait(func(): return photo.depth_enabled),"Flat cutout gains depth")
			check(photo._stereo_texture==null and photo._pc_depth.pair.output==null,"Depth is looked up with the mask, not filled")
		await shot(item[0])
		check(photo.material.get_shader_parameter("portrait_enabled") and photo.material.get_shader_parameter("portrait_native"),"Shader cuts "+item[0])
		if item[0]=="flat":
			var serial: int = photo._portrait_serial
			check(photo.set_depth_strength(1.6 if photo.depth_strength<1.5 else 0.8),"Change strength")
			for i in 5: await process_frame
			check(photo.portrait_enabled and photo._portrait_serial==serial,"One mask for every strength")
		photo.set_portrait(false)
		check(not photo.portrait_enabled and photo._portrait_texture==null,"Leave portrait "+item[0])
		if item[0]=="flat" and photo.fill_mode=="fill":
			check(await wait(func(): return photo._pc_depth.pair.output!=null,5.0),"The whole picture is filled again")
	if not wide.is_empty() and await open(wide):
		check(photo.set_portrait(true) and await wait(func(): return photo.portrait_enabled or not photo.portrait_requested),"Wide portrait")
		print("PCVR_TEST portrait wide geometry=",photo.geometry," sbs=",photo.stereo_sbs," error=",photo.portrait_error)
		if photo._portrait_texture: print("PCVR_TEST portrait wide mask=",photo._portrait_texture.get_size())
		check(photo.portrait_enabled,"Person found in the wide picture")
		await shot("wide")
		photo.set_portrait(false)
	check(photo._pc_cut_grid(Vector2(8192,4096),0,true)==Vector2i(2,1) and photo._pc_cut_grid(Vector2(4096,4096),2,true)==Vector2i(2,2)
		and photo._pc_cut_grid(Vector2(8192,4096),1,true)==Vector2i(2,1) and photo._pc_cut_grid(Vector2(3000,1000),0,false)==Vector2i(1,1),"Shares of a wide eye")

## Edge stretching: a near map for each eye, side by side, and turned with the picture.
func stretched() -> void:
	var source := Image.create_empty(960,540,false,Image.FORMAT_RGB8)
	for y in 540:
		for x in 960: source.set_pixel(x,y,Color(0.25+0.1*((x/24+y/24)%2),0.35,0.45))
	source.fill_rect(Rect2i(360,120,240,420),Color(0.85,0.7,0.55))
	check(await open(save(source,"stretched.png")),"Open a still to stretch")
	photo.set_fill_mode("stretch")
	check(photo.set_depth(true) and await wait(func(): return photo.depth_enabled and photo._pc_id==0),"Depth of the stretched still")
	var side: int = photo._pc_model_size.x
	for turned in 2:
		if turned:
			# Not while the 3D still sweeps in.
			check(await wait(photo.can_rotate_image) and photo.rotate_clockwise() and await wait(func(): return photo.depth_enabled and not photo._rotation_preview),"Depth of the turned still")
			for i in 5: await process_frame
		var near: Texture2D = photo.material.get_shader_parameter("depth_texture")
		check(near!=null and Vector2i(near.get_size())==Vector2i(side*2,side) and photo._pc_depth.pair.output==null,"A map for each eye, turned %d"%turned)
		if near==null: return
		var both := near.get_image()
		check(both.get_region(Rect2i(0,0,side,side)).get_data()!=both.get_region(Rect2i(side,0,side,side)).get_data(),"The eyes' maps differ, turned %d"%turned)
		check(photo.material.get_shader_parameter("depth_shift_axis")==(Vector2.UP if turned else Vector2.RIGHT),"The eyes separate across the turned picture %d"%turned)
		check(photo._display_depth_data.image.get_size()==Vector2i(side,side),"One map for the 3D scene, turned %d"%turned)
	await shot("stretched")
	photo.set_depth(false)

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var person := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--person="): person = argument.trim_prefix("--person=")
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
		if argument.begins_with("--wide="): wide = argument.trim_prefix("--wide=")
	app = Harness.new()
	app.settings_path = "user://pcvr-photo.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	await cutouts(person)
	await stretched()
	photo.close_image()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

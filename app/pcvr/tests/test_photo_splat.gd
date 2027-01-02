extends SceneTree
## A photo turned into Gaussians: from the menu's answer to the viewer and the copy in Downloads.
## --person=picture also cuts somebody out first; --shots=folder looks at the results. --model=file, with a person, is the
## fine model the menu downloads: the same person once more with it. --fine does only that.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failed := false
var app: Node
var photo: Node
var shots := ""
var made := {}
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

func open(path: String) -> bool:
	var row := {"title":path.get_file(),"uri":app.video.sources.video_uri(path),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row]) and await wait(func(): return not photo.loading and photo._texture!=null and not photo._presentation_pending)

func make(label: String,fine := false) -> bool:
	made = {}
	var began := Time.get_ticks_msec()
	photo.toggle_photo_splat(fine)
	check(photo.portrait_splat.requested and photo.snapshot().splat_requested,label+" starts")
	check(await wait(func(): return not made.is_empty() or not photo.portrait_splat.requested,90),label+" finishes")
	print("PCVR_TEST splat ",label," ms=",Time.get_ticks_msec()-began," points=",made.get("points",[]).size()," bounds=",made.get("bounds")," error=",photo.portrait_error)
	check(not made.is_empty() and photo.portrait_error.is_empty(),label+" makes a model")
	return not made.is_empty()

func shoot(name: String) -> void:
	if shots.is_empty(): return
	for i in 40: await process_frame
	root.get_texture().get_image().save_png(shots.path_join("splat-%s.png"%name))

func viewer() -> bool:
	var ok := await wait(func(): return app.model_viewer.active and not app.model_viewer._loading and is_instance_valid(app.model_viewer._photo_raster),20)
	check(ok,"The viewer shows it")
	return ok

func leave() -> void:
	app.model_viewer.close()
	await wait(func(): return not app.model_viewer.active,10)

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var person := ""
	var model := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--person="): person = argument.trim_prefix("--person=")
		if argument.begins_with("--model="): model = argument.trim_prefix("--model=")
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
	app = Harness.new()
	app.settings_path = "user://pcvr-photo-splat.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	photo.splat_created.connect(func(model): made = model)
	var folder := ProjectSettings.globalize_path("user://splat-downloads-"+stamp)
	photo.splat.folder = folder
	# A floor running away from the viewer below a sky, and a ball on it.
	var image := Image.create_empty(1200,800,false,Image.FORMAT_RGB8)
	for y in 800:
		for x in range(0,1200,8):
			var c := Color(0.55,0.7,0.95) if y<330 else Color(0.5,0.4,0.3)*(0.6+0.4*float(int(x/40.0*(1.0+300.0/(y-320)))%2))
			if Vector2(x-600,y-480).length()<150: c = Color(0.9,0.25,0.2)*(1.2-Vector2(x-560,y-430).length()/300.0)
			image.fill_rect(Rect2i(x,y,8,1),c)
	var path := ProjectSettings.globalize_path("user://splat-%s.png"%stamp)
	image.save_png(path)
	check(await open(path),"Open a picture")
	check(not photo.depth_enabled and photo.can_photo_splat() and photo.snapshot().splat_available,"Offered without 3D first")
	DirAccess.remove_absolute(photo.portrait_model.file_path()) # a helper that was ended may have kept it a moment longer
	var offer: Dictionary = photo.snapshot().splat_model
	check(offer.get("state","?")=="" and offer.get("size")==115,"The fine model is offered with its size")
	if "--fine" in OS.get_cmdline_user_args():
		await finer(person,model)
		await finish()
		return
	if await make("photo"):
		var count: int = made.points.size()
		check(count>100000 and count<=300000 and made.bounds.size.x>1.5 and made.bounds.size.z>0.02,"Dense, and not flat")
		if await viewer():
			await shoot("photo")
			check(app.model_viewer._can_export_photo(),"The copy is offered")
			app.model_viewer._export_photo()
			check(await wait(func(): return app.model_viewer._photo_saved or app.model_viewer.status.begins_with("Could not"),30) and app.model_viewer._photo_saved,"Saved")
			var files := DirAccess.get_files_at(folder.path_join("Thru3D/Portraits"))
			check(files.size()==1 and files[0].begins_with("Portrait-") and files[0].ends_with(".splat") and not files[0].contains(stamp),"One file, not named after the picture")
			if files.size()==1:
				var saved := folder.path_join("Thru3D/Portraits").path_join(files[0])
				check(FileAccess.get_size(saved)==32*count,"Complete")
				DirAccess.remove_absolute(saved)
			await leave()
	check(photo.splat.runner.worker.child.is_empty(),"The depth process is gone")
	if not app.photo_active or not photo._texture: check(await open(path),"Open it again")
	check(photo.set_depth(true) and await wait(func(): return photo.depth_enabled),"3D")
	photo.set_depth_mode("quality")
	await wait(func(): return photo._pc_raw_id==photo._display_request and photo._pc_model_size.x==518)
	if await make("photo in 3D"): await leave()
	# Cancelling, and turning the page meanwhile.
	if not photo._texture: check(await open(path),"Open it again")
	photo.toggle_photo_splat()
	for i in 5: await process_frame
	photo.toggle_photo_splat()
	check(not photo.portrait_splat.requested and photo.splat.id==0,"Cancelled")
	photo.toggle_photo_splat()
	for i in 5: await process_frame
	check(await open(path),"Another page")
	made = {}
	for i in 120: await process_frame
	check(made.is_empty() and photo.splat.id==0,"Nothing arrives for the page before")
	if not person.is_empty():
		check(await open(person),"Open the person")
		check(photo.set_portrait(true) and await wait(func(): return photo.portrait_enabled or not photo.portrait_error.is_empty()) and photo.portrait_enabled,"Cut out")
		if await make("person"):
			check(made.points.size()<=300000,"Bounded")
			if await viewer(): await shoot("person")
			await leave()
		photo.set_portrait(false)
		if not model.is_empty(): await finer(person,model)
	await finish()

## How uneven the front of a model is in small: the fine one has folds and a face, the plain one a smooth relief.
func finer(person: String,model: String) -> void:
	var store: String = photo.portrait_model.file_path()
	DirAccess.make_dir_recursive_absolute(store.get_base_dir())
	check(DirAccess.copy_absolute(model,store)==OK and photo.snapshot().splat_model.get("state")=="ready","The model is there")
	var depth := {}
	for fine in [false,true]:
		var label: String = "fine person" if fine else "plain person"
		check(await open(person),label+": open") # the viewer took the page
		if await make(label,fine):
			check(made.points.size()>50000 and made.points.size()<=300000,label+": bounded")
			depth[fine] = made.bounds.size
			if await viewer(): await shoot(label.replace(" ","-"))
			await leave()
	check(depth.size()==2 and not depth[true].is_equal_approx(depth[false]),"The fine one is another: "+str(depth))
	# Turning the page ends the helper.
	check(await open(person),"Open it again")
	photo.toggle_photo_splat(true)
	check(await wait(func(): return photo.splat._running!=0,30),"The helper works")
	var began := Time.get_ticks_msec()
	check(await open(person) and Time.get_ticks_msec()-began<4000,"Turning the page does not wait for it: %d ms"%(Time.get_ticks_msec()-began))
	check(await wait(func(): return photo.splat._running==0 and not photo.portrait_splat.requested,5),"And it is gone")
	DirAccess.remove_absolute(store)

func finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://splat-%s.png"%stamp))
	photo.close_image()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

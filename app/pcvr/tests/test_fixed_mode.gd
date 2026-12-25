extends SceneTree
## A mode fixed for all films and pictures, and the last one used, when Windows opens the next.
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

func until(done: Callable,seconds := 12.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not done.call() and Time.get_ticks_msec()<end: await process_frame
	return done.call()

func open(app: Node,path: String,name := "") -> void:
	var v: Node = app.video
	var uri: String = v.MediaUri.from_path(path) if v.MediaUri.has_method("from_path") else "file://"+path
	check(v.open_local(path,name if not name.is_empty() else path.get_file()),"Open "+path.get_file())
	await until(func(): return not v._opening and not v._candidate and v._frame_ready and v.local_uri.uri_decode().ends_with(path.get_file()))
	for i in 3: await process_frame
	prints("PCVR_MODE",path.get_file(),v.current_lock(),uri.length()>0)

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-fixed-mode-test.cfg"
	DirAccess.remove_absolute(app.settings_path)
	root.add_child(app)
	current_scene = app
	await process_frame
	var v: Node = app.video
	check(v.Capabilities.allows("lock_mode") if "Capabilities" in v else preload("res://pcvr/capabilities.gd").allows("lock_mode"),"Shown on Windows")
	var from := OS.get_cmdline_user_args()[0].get_base_dir()
	var dir := OS.get_user_data_dir().path_join("fixed-mode-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(dir)
	for name in ["one.mp4","two.mp4","three.mp4","four_180_LR.mp4","five.mp4","six.mp4"]:
		DirAccess.copy_absolute(from.path_join("pcvr-stride.mp4"),dir.path_join(name))
	await open(app,dir.path_join("one.mp4"))
	check(v.geometry==0 and not v.stereo_sbs,"Plain film first")
	app._run_player_action("lock_mode") if app.has_method("_run_player_action") else v.toggle_mode_lock()
	if v.mode_lock.is_empty(): v.toggle_mode_lock()
	v.toggle_mode_lock()
	check(v.mode_lock.is_empty(),"Open again after a second press")
	v.set_projection(1)
	v.set_stereo_layout(1)
	v.toggle_mode_lock()
	check(int(v.mode_lock.get("geometry",-1))==1 and int(v.mode_lock.get("layout",-1))==1,"180 side by side is fixed")
	await open(app,dir.path_join("two.mp4"))
	check(v.geometry==1 and v.stereo_sbs and not v.top_bottom,"The next film takes it")
	check(not v.mode_lock.is_empty(),"And leaves it fixed")
	await open(app,dir.path_join("four_180_LR.mp4"))
	check(v.geometry==1 and v.stereo_sbs,"A film that says its own keeps it")
	# A choice for one film is its own from then on and lifts the fixed one.
	await open(app,dir.path_join("three.mp4"))
	check(v.geometry==1 and v.stereo_sbs,"Fixed for the third")
	v.set_projection(0)
	v.set_stereo_layout(0)
	check(v.mode_lock.is_empty(),"Another choice lifts it")
	await open(app,dir.path_join("two.mp4"))
	await open(app,dir.path_join("three.mp4"))
	check(v.geometry==0 and not v.stereo_sbs,"Kept for that film")
	await open(app,dir.path_join("five.mp4"))
	check(v.geometry==0 and not v.stereo_sbs,"Nothing fixed: as the film is")
	# Flat, with 3D made for every flat film: opening does not lift it, the viewer's own 3D does.
	v.toggle_mode_lock()
	v.default_auto_depth = true
	await open(app,dir.path_join("one.mp4"))
	check(v.geometry==0 and not v.mode_lock.is_empty(),"Automatic 3D leaves it fixed")
	if v.vision.Inference.available():
		check(v.set_depth(not v.depth_requested) and v.mode_lock.is_empty(),"The viewer's 3D lifts it")
	v.default_auto_depth = false
	v.set_depth(false)
	# The last one used.
	v.set_reuse_last_mode(true)
	v.set_projection(3)
	v.set_stereo_layout(2)
	await until(func(): return int(v.last_mode.get("geometry",-1))==3,3)
	prints("PCVR_LAST",v.last_mode)
	await open(app,dir.path_join("six.mp4"))
	check(v.geometry==3 and v.stereo_sbs and v.top_bottom,"The last mode carries on")
	var saved := ConfigFile.new()
	saved.load(app.settings_path)
	check(saved.get_value("video","reuse_last_mode",false) and int(saved.get_value("video","last_mode",{}).get("geometry",-1))==3,"Kept in the settings")
	# From the menu: the lit tile fixes the mode and frees it, and both ways to jump are offered.
	for on in [true,false]:
		app._on_menu_action("lock_mode")
		check(v.mode_lock.is_empty()!=on,"The tile "+("fixes" if on else "frees"))
	check(preload("res://pcvr/capabilities.gd").supports_row({"key":"seek_mode"}),"The jump setting is offered")
	for mode in ["exact","speed"]:
		app._on_setting_changed("seek_mode",mode)
		check(v.seek_mode==mode,"The jump setting takes "+mode)
	check(not v.reuse_last_mode,"Fixing one mode ends carrying on with the last")
	v.close_video()
	# Pictures keep their own.
	for name in ["one.png","two.png"]: DirAccess.copy_absolute(from.path_join("pcvr-photo.png"),dir.path_join(name))
	var photo: Node = app.photo
	for name in ["one.png","two.png"]:
		var row := {"title":name,"uri":v.sources.video_uri(dir.path_join(name)),"kind":"image"}
		app.photo_active = true
		check(photo.open_image(row.uri,row.title,[row]) and await until(func(): return not photo.loading and photo._texture!=null),"Picture "+name)
		prints("PCVR_MODE",name,photo.current_lock())
		if name=="one.png":
			photo.set_projection(1)
			photo.set_stereo_layout(1)
			photo.toggle_mode_lock()
	check(photo.geometry==1 and photo.stereo_sbs,"The next picture takes it")
	photo.set_projection(0)
	check(photo.mode_lock.is_empty(),"Another choice for a picture lifts it")
	app.queue_free()
	await process_frame
	for name in DirAccess.get_files_at(dir): DirAccess.remove_absolute(dir.path_join(name))
	DirAccess.remove_absolute(dir)
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

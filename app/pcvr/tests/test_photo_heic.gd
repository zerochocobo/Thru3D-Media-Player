extends SceneTree
## HEIC without a codec from the Windows store, and both eyes of a spatial photo.
## --samples=folder opens every HEIC in it; --shots=folder keeps what each eye saw.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

## 120x60 for each eye: red and green for the left, blue and yellow for the right. test_photo_codec.py makes it.
const SPATIAL := "AAAAGGZ0eXBoZWljAAAAAG1pZjFoZWljAAAC2G1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBpY3QAAAAAAAAAAAAAAAAAAAAADnBpdG0AAAAAAAUAAACMaWluZgAAAAAABgAAABVpbmZlAgAAAAABAABodmMxAAAAABVpbmZlAgAAAAACAABodmMxAAAAABVpbmZlAgAAAAAFAABncmlkAAAAABVpbmZlAgAAAAALAABodmMxAAAAABVpbmZlAgAAAAAMAABodmMxAAAAABVpbmZlAgAAAAAPAABncmlkAAAAAHBpbG9jAQAAAEQAAAYAAQAAAAAAAQAAAvgAAAAeAAIAAAAAAAEAAAMWAAAAHgAFAAEAAAABAAAAAAAAAAgACwAAAAAAAQAAAzQAAAAeAAwAAAAAAAEAAANSAAAAHgAPAAEAAAABAAAACAAAAAgAAAAsaXJlZgAAAAAAAAAQZGltZwAFAAIAAQACAAAAEGRpbWcADwACAAsADAAAATlpcHJwAAAA/WlwY28AAAB2aHZjQwEECAAAAJ+oAAAAAB7wAPz9+PgAAA8DoAABABdAAQwB//8ECAAAAwCfqAAAAwAAHroCQKEAAQAqQgEBBAgAAAMAn6gAAAMAAB6gIIEFlupJMrwFuBAQMCAAAAMAIAAAAwAhogABAAdEAcFysCJAAAAAFGlzcGUAAAAAAAAAQAAAAEAAAAAUaXNwZQAAAAAAAAB4AAAAPAAAABNjb2xybmNseAABAA0ABoAAAAAodXVpZCLMBMfW2U4HnZBOtuy686MAABAAAACAAAAAgAAAAIAAAAAAHHV1aWTeIlCFNstDZYdDL4cF58eK////BgAAADRpcG1hAAAAAAAAAAcAAQIBAgACAgECAAUDAwQFAAsCAQIADAIBAgAPAwMEBQBjAQYAAAAYaWRhdAAAAAEAeAA8AAAAAQB4ADwAAAAkZ3JwbAAAABxzdGVyAAAAAAAAAGMAAAACAAAABQAAAA8AAACAbWRhdAAAABooAa8E+EEyUzf+jUl//+ZV+//x8d6jTfOt+AAAABooAa8E+EEyUtp8QCn//ynv///Bz3qNN8634AAAABooAa8E+EEyUzf/OZYdf/c3P//6g3qNN8634AAAABooAa8E+EEyUtp/Ne8f//dDv7/6M3qNN8634A=="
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

func option(name: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--%s="%name): return arg.trim_prefix("--%s="%name)
	return ""

func write(name: String,data: PackedByteArray) -> String:
	var path := ProjectSettings.globalize_path("user://heic-%s-%s"%[stamp,name])
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_buffer(data)
	file.close()
	return path

func open(file: String) -> bool:
	var row := {"title":file.get_file(),"uri":app.video.sources.video_uri(file),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row]) and await wait(func(): return not photo.loading) and photo.error.is_empty() \
		and await wait(func(): return photo._texture!=null and not photo._presentation_pending)

func near(a: Color,b: Color) -> bool: return maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))<0.06

func relief(label: String) -> void:
	check(photo.can_spatial(),label+" offers its relief")
	var started := Time.get_ticks_msec()
	check(photo.set_spatial_mode(true) and await wait(func(): return photo.spatial_requested,10),label+" starts it")
	check(await wait(func(): return photo._spatial.prepared or not photo.spatial_requested,60) and photo.spatial_requested and photo.spatial_error.is_empty(),
		label+" shows it: "+photo.spatial_error)
	print("PCVR_HEIC relief ",Time.get_ticks_msec()-started," ms coverage ",photo._spatial.coverage)

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://pcvr-photo-heic.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	photo.auto_depth = false
	photo.spatial_preferred = false
	var data := Marshalls.base64_to_raw(SPATIAL)
	var file := write("pair.heic",data)
	check(await open(file),"a spatial photo opens: "+photo.error)
	var meta: Dictionary = photo._metadata
	check(meta.get("native_stereo",false) and photo.stereo_sbs and not photo.top_bottom and photo.geometry==0,"both eyes are used")
	check(is_equal_approx(meta.get("spatial_disparity",0.0),-0.025),"the file's disparity is kept")
	check(is_equal_approx(photo.spatial_metadata().get("horizontal_fov_degrees",0.0),90.0) ,"the camera's view is kept")
	var pair: Image = photo._texture.get_image()
	check(pair.get_size()==Vector2i(240,60),"the eyes sit side by side: %s"%pair.get_size())
	check(near(pair.get_pixel(20,30),Color.RED) and near(pair.get_pixel(100,30),Color.GREEN) and near(pair.get_pixel(140,30),Color.BLUE)
		and near(pair.get_pixel(220,30),Color.YELLOW),"left comes first")
	check(not photo.set_depth(true),"a picture with two eyes is not converted again")
	await relief("a spatial photo")
	check(photo.set_spatial_mode(false) and not photo.spatial_requested and photo.stereo_sbs,"and returns to the plain pair")
	var still: Dictionary = preload("res://pcvr/photo_codec.gd").still(file,PackedByteArray(),true)
	check(not still.is_empty() and still.image.get_size()==Vector2i(120,60) and near(still.image.get_pixel(20,30),Color.RED)
		and not still.header.get("native_stereo",false),"its thumbnail is the left eye")
	check([still.header.pc_width,still.header.pc_height]==[120,60] and [meta.get("pc_width"),meta.get("pc_height")]==[120,60],"its size is one eye's")
	check(preload("res://pcvr/photo_codec.gd").still(file,PackedByteArray(),false,true).has("later"),"it is not decoded ahead")
	check(not await open(write("broken.heic",data.slice(0,500))),"a damaged file reports an error")
	check(await open(file),"and the next one opens")
	photo.close_image()
	var folder := option("samples")
	var shots := option("shots")
	if not folder.is_empty():
		for name in DirAccess.get_files_at(folder):
			if name.get_extension().to_lower()!="heic": continue
			var started := Time.get_ticks_msec()
			var opened := await open(folder.path_join(name))
			check(opened,name+" opens: "+photo.error)
			if not opened: continue
			print("PCVR_HEIC ",name," ",Time.get_ticks_msec()-started," ms ",photo._texture.get_size()," stereo ",photo.stereo_sbs," ",photo._metadata.get("spatial_disparity"))
			check(photo._metadata.get("native_stereo",false)==not name.begins_with("control"),name+" has the right number of eyes")
			if not shots.is_empty(): await shot(shots.path_join(name.get_basename()+".png"))
			if photo._metadata.get("native_stereo",false):
				await relief(name)
				if not shots.is_empty(): await shot(shots.path_join(name.get_basename()+"-relief.png"))
				photo.set_spatial_mode(false)
	for name in ["pair.heic","broken.heic"]: DirAccess.remove_absolute(ProjectSettings.globalize_path("user://heic-%s-%s"%[stamp,name]))
	photo.close_image()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

func shot(path: String) -> void:
	for i in 30: await process_frame
	root.get_texture().get_image().save_png(path)

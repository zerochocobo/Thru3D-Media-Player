extends "res://pcvr_tests/test_photo_heic.gd"
## Insta360 photos (.insp) open as the panorama they stand for. --samples=folder of real ones, --shots=folder.
const Codec := preload("res://pcvr/photo_codec.gd")

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://pcvr-photo-lenses.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	photo.auto_depth = false
	photo.spatial_preferred = false
	# The end of such a file without lenses to read: the picture as it is, and not a panorama.
	var plain := Image.create_empty(1024,512,false,Image.FORMAT_RGB8)
	plain.fill(Color.RED)
	var data := plain.save_jpg_to_buffer(0.9)
	data.append_array("8db42d694ccc418790edff439fe026bf".to_ascii_buffer())
	var file := write("plain.insp",data)
	check(Codec._kind(file,PackedByteArray())=="insp" and Codec._kind("",data)=="insp","told by its end")
	check(Codec._kind("",data.slice(0,data.size()-1)).is_empty(),"and by nothing else")
	check(await open(file),"a photo without lenses opens: "+photo.error)
	check(photo.geometry==0 and near(photo._texture.get_image().get_pixel(500,250),Color.RED),"as an ordinary picture")
	DirAccess.remove_absolute(file)
	var folder := option("samples")
	var shots := option("shots")
	if not folder.is_empty():
		for name in DirAccess.get_files_at(folder):
			if name.get_extension().to_lower()!="insp": continue
			var started := Time.get_ticks_msec()
			var opened := await open(folder.path_join(name))
			check(opened,name+" opens: "+photo.error)
			if not opened: continue
			var size: Vector2 = photo._texture.get_size()
			print("PCVR_INSP ",name," ",Time.get_ticks_msec()-started," ms ",size," geometry ",photo.geometry)
			check(photo.geometry==3 and not photo.stereo_sbs and size.x==size.y*2,name+" is a panorama")
			if not shots.is_empty(): await shot(shots.path_join(name.get_basename()+".png"))
			var still := Codec.still(folder.path_join(name),PackedByteArray(),true)
			check(not still.is_empty() and still.image.get_size()==Vector2i(1024,512) and int(still.header.pc_width)>=int(size.x),name+" has its panorama in a list")
	photo.close_image()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

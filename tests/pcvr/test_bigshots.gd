extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var app:=Harness.new()
	app.settings_path="user://pcvr-photo-qa.cfg"
	root.add_child(app)
	current_scene=app
	await process_frame
	var base:=Image.create(4608,3072,false,Image.FORMAT_RGB8)
	var colors:=[Color.RED,Color.GREEN,Color.BLUE,Color.WHITE]
	for i in 4:
		base.fill_rect(Rect2i(2304*(i%2),1536*(i/2),2304,1536),colors[i])
	var data:=base.save_jpg_to_buffer(.95)
	base=null
	var ok:=true
	var photo:Node=app.photo
	for orientation in [1,6,3,8]:
		var header:PackedByteArray="ffe1002245786966000049492a0008000000010012010300010000000100000000000000".hex_decode()
		header[28]=orientation
		var path:=ProjectSettings.globalize_path("user://qa-photo-%d.jpg"%orientation)
		var f:=FileAccess.open(path,FileAccess.WRITE)
		f.store_buffer(data.slice(0,2))
		f.store_buffer(header)
		f.store_buffer(data.slice(2))
		f.close()
		var uri:String=app.video.sources.video_uri(path)
		var opened:bool=photo.open_image(uri,"Sample")
		var start:=Time.get_ticks_msec()
		while not photo._texture and Time.get_ticks_msec()-start<9500: await process_frame
		if not photo._texture:
			print("PCVR_PHOTO error=",photo.snapshot().get("error",""))
			ok=false
			break
		var tex:Texture2D=photo._texture
		var image:=tex.get_image()
		var size:=image.get_size()
		var pixel:=image.get_pixel(size.x/4,size.y/4)
		var expected:Color=colors[{1:0,6:2,3:3,8:1}[orientation]]
		var correct:=absf(pixel.r-expected.r)+absf(pixel.g-expected.g)+absf(pixel.b-expected.b)<.05
		photo.close_image(false)
		await process_frame
		var closed:bool=not photo._texture
		var success:bool=opened and closed and correct and size==(Vector2i(3072,4608) if orientation in [6,8] else Vector2i(4608,3072))
		print("PCVR_PHOTO orientation=",orientation," texture=",size," correct=",correct," closed=",closed," ms=",Time.get_ticks_msec()-start," ok=",success)
		ok=ok and success
	app.queue_free()
	await process_frame
	quit(0 if ok else 1)

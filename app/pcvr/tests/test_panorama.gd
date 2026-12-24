extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var failed := false
var checks := 0
func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

## A speaker that takes its time, as Windows does.
class Speaker extends RefCounted:
	var percent := 40.0
	var muted := false
	var asked := []
	func speaker(value: float) -> Dictionary:
		var heard := {"available":true,"writable":true,"percent":percent,"muted":muted}
		OS.delay_msec(60)
		asked.append(value)
		if value<0: return heard
		if value>0: percent = value
		muted = value==0
		return {"available":true,"writable":true,"percent":percent,"muted":muted}

func check_volume() -> void:
	var device: RefCounted = load("res://pcvr/device.gd").new()
	var slow := Speaker.new()
	device.storage = slow
	device._state = slow.speaker(-1)
	device.device_ok = true
	device.user_control = true
	var worst := 0
	var levels := []
	for step in 45:
		var before := Time.get_ticks_usec()
		if step in [4,5,6,7]: check(device.set_system_media_volume(50.0+step,true)>0,"Volume accepted")
		var state: Dictionary = JSON.parse_string(device.system_media_volume())
		worst = maxi(worst,Time.get_ticks_usec()-before)
		levels.append(state.percent)
		if step==30: slow.percent = 23.0 # turned down outside the player
		await create_timer(0.02).timeout
	check(worst<20000,"The player does not wait for the speaker %d us"%worst)
	check(levels.slice(7,30).all(func(v): return v==57.0),"An older reading does not undo a newer level "+str(levels))
	check(57.0 in slow.asked and slow.asked.size()<12,"The last level is set, and few questions asked "+str(slow.asked))
	check(levels[-1]==23.0,"A change from outside is noticed")
	check(device.set_system_media_volume(0,true)>0 and JSON.parse_string(device.system_media_volume()).muted,"Muted at once")
	await create_timer(0.15).timeout
	device.system_media_volume()
	await create_timer(0.15).timeout
	check(slow.muted and slow.percent==23.0,"Muting keeps the level")

func run() -> void:
	await check_volume()
	var app := Harness.new()
	app.settings_path = "user://pcvr-region-tests.cfg"
	root.add_child(app)
	current_scene = app
	var host: Node = app.video.sources
	var device: RefCounted = app.video.pc_device
	var power = JSON.parse_string(host.device_status())
	check(power is Dictionary and int(power.get("level",-1)) in range(-1,101),"Real battery or no battery")
	var level = JSON.parse_string(device.system_media_volume())
	check(level is Dictionary and (level.is_empty() or float(level.percent)>=0 and float(level.percent)<=100),"Query audio endpoint")
	check(not app.video.system_volume.supported() and not device.device_ok,"No system changes in editor")
	var path := ProjectSettings.globalize_path("user://pcvr-test-360-"+Crypto.new().generate_random_bytes(10).hex_encode()+".jpg")
	var size := Vector2i(8448,4224)
	var image := Image.create(size.x,size.y,false,Image.FORMAT_RGB8)
	image.fill(Color(0,0,1))
	image.fill_rect(Rect2i(0,0,1024,1024),Color.RED)
	check(image.save_jpg(path,0.94)==OK,"Synthetic panorama")
	image = null
	var photo: Node = app.photo
	var reader = photo.regions
	var key: int = reader.panorama_regions_open(path)
	check(key>0 and not reader.panorama_regions_request(key,-1,0) and not reader.panorama_regions_request(key,9,0),"Region bounds")
	if key>0:
		check(reader.panorama_regions_request(key,0,0),"Read first tile")
		var report: Dictionary = JSON.parse_string(reader.panorama_regions_status(key))
		var detail: Image = reader.decode_job(report).call()
		check(detail and detail.get_width()==1026 and detail.has_mipmaps() and detail.get_pixel(45,50).r>0.95 and detail.get_pixel(1025,50).b>0.75,"Native region pixels and neighboring border")
		reader.panorama_regions_close(key)
		check(not reader.panorama_regions_request(key,0,0),"Reject closed window")
	check(photo.open_image(host.video_uri(path),"Test 360.jpg",[],{},{"projection":"sphere","layout":0}),"Open original gallery")
	var expiry := Time.get_ticks_msec()+18000
	while not photo._texture and Time.get_ticks_msec()<expiry: await process_frame
	check(photo._texture!=null and photo._texture.get_width()==4096,"Rendered low-resolution panorama")
	if photo._texture:
		photo.set_projection(3)
		var tiles: Node = photo.panorama_tiles
		while tiles.tiles.is_empty() and Time.get_ticks_msec()<expiry: await process_frame
		print("PCVR_PANORAMA active=",tiles.active()," count=",tiles.tiles.size()," source=",not tiles.source.is_empty()," size=",tiles.dimensions)
		check(tiles.active() and tiles.dimensions==size and not tiles.tiles.is_empty() and tiles.error.is_empty(),"Viewport requests original-pixel tiles")
		if not tiles.tiles.is_empty():
			var mesh: MeshInstance3D = tiles.tiles.values()[0]
			check(mesh.mesh!=null and mesh.mesh.get_surface_count()>0,"Sphere patch geometry")
		photo.close_image()
		await process_frame
		check(tiles.session==0 and tiles.tiles.is_empty(),"Close drops region textures")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

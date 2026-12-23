extends SceneTree
## Exercise the real photo player and its normal close routes, with a synthetic camera.
const Camera := preload("res://tests/test_camera_panel.gd").Camera
const Studio := preload("res://scripts/toolbox/camera_panel.gd")
var failures := 0
var checks := 0
var app: Node3D
var folder := "user://test-camera-review"

class Harness extends "res://scripts/main.gd":
	var control_mode := "eye"
	func pc_input_mode(_hand: String = "") -> String: return control_mode
	func _controller_allowed(_hand: String) -> bool: return true
	func _controller_ray(hand: String) -> Variant:
		return [Vector3.ZERO,Vector3.FORWARD] if hand=="right_hand" else null
	func _head_pose() -> Variant: return Transform3D.IDENTITY

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks+=1
	if not ok:
		failures+=1
		push_error(label)

## A clip opens in the ordinary player. Closing it, also after moving on to an
## earlier one, returns to the camera with video still selected.
func _clips() -> void:
	var recorder := preload("res://tests/test_camera_video.gd").Recorder.new()
	app.platform_plugin = recorder
	app.video.platform = recorder
	app.video.history_enabled = false
	var clip := {"path":"content://test/video/2","name":"Thru3D-2_Flat_FullSBS.mp4"}
	var result := {"video":clip,"camera_review":true,"entries":[{"uri":clip.path,"title":clip.name,"kind":"video"},
		{"uri":"content://test/video/1","title":"Thru3D-1_Flat_FullSBS.mp4","kind":"video"}]}
	for next in [false,true]:
		app.photo_active = false
		app._open_toolbox("stereo",true,true)
		app.toolbox.tick(Transform3D.IDENTITY,{})
		check(app.toolbox._phase=="finder" and app.toolbox._camera.video,"camera open for video")
		app.toolbox.leave(result)
		check(app.video.local_uri==clip.path and not app.toolbox.visible and app.player_menu==app.video_menu,"clip opens in the video player")
		check(app.video.geometry==app.video.Geometry.Geometry.FLAT and app.video.stereo_sbs and not app.video.stereo_half and not app.video.top_bottom,"as full-width side by side")
		check(app.video_queue.size()==2 and app._reviewing_clip(),"earlier clips can follow")
		if next:
			app._open_queued_video(app.video_queue[1],false)
			check(app.video.local_uri=="content://test/video/1" and app._reviewing_clip(),"the next clip keeps the way back")
		app._close_current_media()
		app.toolbox.tick(Transform3D.IDENTITY,{})
		check(app.toolbox.visible and app.toolbox._camera.video and not app._has_open_media(),"closing returns to recording")
		check(recorder.requests.is_empty() and not app.recent_menu.visible,"without starting a clip or showing the library")
	app.toolbox._camera._changed("grid",1,app.toolbox)
	var saved := ConfigFile.new()
	check(saved.load(app.settings_path)==OK and saved.get_value("toolbox","camera",{}).get("grid")==1,"camera choices survive a restart")
	app.toolbox.leave(result)
	app._camera_clips = []
	app._close_current_media()
	check(not app.toolbox.visible and app.recent_menu.visible,"the same file opened from the library closes to the library")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	DirAccess.remove_absolute(folder.path_join("settings.cfg"))
	var path := ProjectSettings.globalize_path(folder.path_join("review_Flat_FullSBS.jpg"))
	var pixels := Image.create(512,256,false,Image.FORMAT_RGB8)
	pixels.fill(Color("578899"))
	pixels.fill_rect(Rect2i(256,0,256,256),Color("478099"))
	check(pixels.save_jpg(path)==OK,"generate a stereo test picture")
	app = Harness.new()
	app.settings_path = folder.path_join("settings.cfg")
	root.add_child(app)
	app.set_process(false)
	app.photo.history_enabled = false
	app.photo.auto_depth = false
	var device := Camera.new()
	app.platform_plugin = device
	app.display.preview = true
	app._open_toolbox("stereo")
	app.toolbox.tick(Transform3D.IDENTITY,{})
	check(app.toolbox._phase=="finder" and not app.toolbox.camera_controller_hint,"eyes hide controller hints")
	app.control_mode="controller"
	check(app._camera_has_controller(),"tracked controller has a shortcut hint")
	app.control_mode="hand"
	check(not app._camera_has_controller(),"bare hands hide controller hints")
	app.toolbox._activate(Studio.SETTINGS)
	app.toolbox._activate(Studio.SECTION)
	app.toolbox._activate(app.toolbox._camera.fields.BASE)
	var result := {"photo":{"name":path.get_file(),"path":"file://"+path,"layout":1},"panorama":false,"camera_review":true}
	var other := ProjectSettings.globalize_path(folder.path_join("another_Flat_FullSBS.jpg"))
	check(pixels.save_jpg(other)==OK,"generate a second local picture for navigation")
	result["entries"] = [{"uri":"file://"+path,"title":"Thru3D-example_Flat_FullSBS.jpg","kind":"image"},
		{"uri":"file://"+other,"title":"Thru3D-example.heic","kind":"image","retained_source":{"projection":"flat","layout":1}}]
	for close_with_back in [true,false]:
		app.toolbox.leave(result)
		check(app.photo_active and app.photo.camera_review and not app.toolbox.visible,"camera closes for full 3D playback")
		var until := Time.get_ticks_msec()+5000
		while app.photo.loading and Time.get_ticks_msec()<until: await create_timer(.01).timeout
		check(not app.photo.loading and app.photo.error.is_empty(),"picture opens in the player")
		check(app.photo.queue.size()==2,"siblings passed to the player")
		app.photo_menu._activate(100)
		check(app.photo_menu._gallery_open and not app.recent_menu.visible,"folder button opens the camera pictures")
		var labels := []
		for b in app.photo_menu._buttons:
			if b.target in [app.photo_menu.PHOTO_THUMB,app.photo_menu.PHOTO_THUMB+1]:
				for child in b.node.get_children():
					if child is Label3D: labels.append(child.text)
		check(labels.any(func(t): return t.ends_with(" · HEIC")) and labels.any(func(t): return t.ends_with(" · JPG")),"both file types are legible")
		app.photo_menu._activate(app.photo_menu.PHOTO_THUMB+1)
		check(not app.photo_menu._gallery_open,"selecting a camera file closes the strip")
		until = Time.get_ticks_msec()+5000
		while app.photo.loading and Time.get_ticks_msec()<until: await create_timer(.01).timeout
		check(app.photo.index==1 and app.photo.camera_review,"switching files keeps the return path")
		if close_with_back: app._navigate_back()
		else: app.photo_menu._activate(107)
		app.toolbox.tick(Transform3D.IDENTITY,{})
		check(not app.photo_active and app.toolbox.visible and app.toolbox._phase=="finder","close goes straight back to the finder")
		check(not app.recent_menu.visible and app.toolbox._camera.values.grid==1 and device.shots.is_empty(),"no library detour, lost settings or accidental shutter")
	app.toolbox.leave(result)
	app.photo.open_image("file://"+path,path.get_file())
	check(not app.photo.camera_review,"replacing the camera photo clears the return destination")
	app._close_current_media()
	check(not app.toolbox.visible and app.recent_menu.visible,"ordinary photos still return to the library")
	_clips()
	app.video.platform=null
	app.platform_plugin=null
	app.queue_free()
	await process_frame
	print("Camera review: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

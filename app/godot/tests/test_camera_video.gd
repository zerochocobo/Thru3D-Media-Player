extends SceneTree
## The video half of the spatial camera: mode, settings, recording and its limits.
## With -- --render it also draws every state in both layouts and four languages.
const Session := preload("res://scripts/toolbox/tool_session.gd")
const Studio := preload("res://scripts/toolbox/camera_panel.gd")
const I18n := preload("res://scripts/i18n.gd")
const Camera := preload("res://tests/test_camera_panel.gd").Camera
const T := Transform3D.IDENTITY
var failures := 0
var checks := 0
var render := false
var viewport: SubViewport
var camera: Camera3D
var panel: Session
var kept := {}
var output := ProjectSettings.globalize_path("res://../../build/toolbox/space-video")

class Recorder extends Camera:
	# The least the player needs to open and close a clip.
	var sessions := 0
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth := false, _top_bottom := false, _exact := false) -> int:
		sessions += 1
		return sessions
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	var opened := []
	var requests := []
	var clip := false
	var settling := false
	var refuse := false
	var asleep := false
	var recording := false
	var saving := false
	var elapsed := 0
	var clips := 0
	var accepted := 0
	var note := ""
	var hearing := "on"
	var microphone := true # what the user answers when asked
	var rates := [30,60]
	var measured := 29.9
	func _init() -> void:
		direct = false
		finder = {"fx":1171,"fy":1171,"cx":864,"cy":864,"q":[0,0,0,1],"t":[-.032,0,0],
			"right_fx":1171,"right_fy":1171,"right_cx":864,"right_cy":864,"right_q":[0,0,0,1],"right_t":[.032,0,0]}
	func toolbox_camera_start_photo() -> void:
		clip = false
		super.toolbox_camera_start_photo()
	func toolbox_camera_start_video(json: String) -> void:
		var o: Dictionary = JSON.parse_string(json)
		opened.append(o)
		clip = true
		accepted = 0
		if hearing != "none":
			if not o.sound: hearing = "off"
			elif microphone: hearing = "on"
			else: hearing = "denied"
	func toolbox_camera_status() -> String:
		if settling: return JSON.stringify({"state":"starting","stereo":true})
		if asleep: return JSON.stringify({"state":"idle","stereo":false})
		if not clip: return super.toolbox_camera_status()
		if refuse: return JSON.stringify({"state":"error","stereo":true,"detail":"frames"})
		var w := int(opened.back().width)
		var h := int(opened.back().height)
		if w == 0:
			w = 1728
			h = 1728
		var lens := finder.duplicate()
		for key in ["cx","right_cx"]: lens[key] = w*.5
		for key in ["cy","right_cy"]: lens[key] = h*.5
		lens.w = w
		lens.h = h
		var status := {"state":"ready","stereo":true,"studio":true,"video":true,"direct_photo":direct,"finder":lens,
			"eye_width":w,"eye_height":h,"fps":int(opened.back().fps) if int(opened.back().fps) in rates else 30,
			"sizes":[[1728,1728],[1280,1280],[1280,720]],"rates":rates,"sound":hearing,"measured_fps":measured,
			"recording":recording,"elapsed_ms":elapsed if recording else 0,"exposing":false,"accepted":accepted,
			"saved_count":clips,"pending":int(saving),"limit":1,"failed":0,"notice":note,"recent":0,"editing":false,
			"issue":"","rendering":false,"revision":0}
		if clips > 0: status.latest = {"path":"content://test/video/%d"%clips,"name":"test_Flat_FullSBS.mp4","layout":1,
			"aspect":float(w)/h,"duration_ms":12400}
		return JSON.stringify(status)
	func toolbox_video_record(json: String) -> bool:
		if recording or saving or note == "storage": return false
		requests.append(JSON.parse_string(json))
		recording = true
		accepted += 1
		note = ""
		return true
	func toolbox_video_finish() -> bool:
		if not recording: return false
		recording = false
		saving = true
		accepted += 1
		return true
	func done(problem := "") -> void:
		saving = false
		note = problem
		if problem != "save": clips += 1
	func toolbox_video_files() -> String:
		var list := []
		for i in range(clips,0,-1): list.append({"uri":"content://test/video/%d"%i,"title":"test_Flat_FullSBS.mp4","kind":"video"})
		return JSON.stringify(list)

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(what)

func _shot(name: String) -> void:
	if not render: return
	for i in 2: await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := output.path_join("%s-%s-%s.png"%[name,"modern" if panel.modern else "classic",I18n.language])
	check(viewport.get_texture().get_image().save_png(path)==OK,path)
	var width: float = panel._backdrop.mesh.size.x*.5
	for button in panel._buttons:
		for caption in button.node.get_children():
			if caption is Label3D: check(caption.get_aabb().size.x<button.rect.size.x,"Button overflow "+caption.text)
	var spans := []
	for node in panel.get_children():
		if node is Label3D and node.visible and not node.text.is_empty():
			var half: float = node.get_aabb().size.x*.5
			check(absf(node.position.x)+half<width,"%s: text leaves the panel: %s"%[name,node.text])
			spans.append([node.position.x-half,node.position.x+half,node.position.y,node.text])
	for a in spans: for b in spans:
		if a!=b and absf(a[2]-b[2])<.02 and a[0]<b[0]: check(a[1]<b[0],"%s: texts collide: %s | %s"%[name,a[3],b[3]])

func _has(target: int) -> bool:
	return panel._buttons.any(func(b): return b.target==target)

func _button(target: int) -> Dictionary:
	return panel._buttons.filter(func(b): return b.target==target)[0]

## The target of one choice in the shared control.
func _choice(key: String, value: Variant) -> int:
	for target in panel._camera.fields.targets:
		var item: Dictionary = panel._camera.fields.targets[target]
		if item.key==key and Studio.ChoiceFields.same(item.value,value): return target
	return -1

func _tap(target: int) -> void:
	var direction: Vector3 = _button(target).node.global_position.normalized()
	panel.press_pointer("right_hand",Vector3.ZERO,direction,true)
	panel.release_pointer("right_hand",Vector3.ZERO,direction,true)
	panel.tick(T,{})

func _states(device: Recorder) -> void:
	panel._camera.expanded = false
	panel.tick(T,{})
	panel.refresh()
	await _shot("video")
	panel._activate(Studio.SETTINGS)
	await _shot("video-size")
	panel._activate(Studio.SECTION+Studio.RATE)
	await _shot("video-rate")
	panel._activate(Studio.SECTION+Studio.SOUND)
	await _shot("video-sound")
	panel._activate(Studio.SETTINGS)
	panel.action("right_hand")
	device.elapsed = 754000
	panel.tick(T,{})
	await _shot("recording")
	panel.camera_controller_hint = true
	panel.tick(T,{})
	await _shot("recording-controller")
	panel.camera_controller_hint = false
	panel.tick(T,{})
	panel._activate(Studio.START)
	panel.tick(T,{})
	await _shot("saving")
	device.done("limit")
	panel.tick(T,{})
	await _shot("saved-limit")
	device.note = ""
	panel._camera._saved_until = 0

func _run() -> void:
	render = "--render" in OS.get_cmdline_user_args()
	if render: DirAccess.make_dir_recursive_absolute(output)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1500,900)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	camera = Camera3D.new()
	viewport.add_child(camera)
	panel = Session.new()
	viewport.add_child(panel)
	panel.camera_settings_changed.connect(func(values): kept = values)
	I18n.use("zh")

	var device := Recorder.new()
	panel.begin("stereo",device,T)
	panel.tick(T,{})
	check(panel._phase=="finder" and not panel._camera.video,"opens for stills")
	check(_choice("video",true)>0,"photo and video sit in the shooting panel")
	var shutter: Vector2 = _button(Studio.START).rect.get_center()
	panel._activate(Studio.SETTINGS)
	check(_choice("grid",true)<0 and _choice("format",1)>0,"still settings open in the same panel")
	panel._activate(Studio.SETTINGS)
	for b in panel._buttons:
		var p: Vector2 = b.rect.get_center()
		check(absf(p.x)<.45 and p.y<-.10 and p.y>-.30,"all targets are just below centre")
		if b.enabled: check(panel.ray_hit(Vector3.ZERO,b.node.global_position.normalized()).get("target")==b.target,"each control is reachable by gaze")

	# A still that is being saved keeps the camera.
	panel.action("right_hand")
	panel.tick(T,{})
	_tap(_choice("video",true))
	check(not panel._camera.video and device.opened.is_empty(),"no change of mode while a picture is saved")
	device.pending = 0
	panel._camera._busy_until = 0
	panel.tick(T,{})
	device.settling = true
	_tap(_choice("video",true))
	check(panel._camera.video and device.opened.size()==1,"tapping video opens the video camera")
	check(device.opened[0]=={"width":0.0,"height":0.0,"fps":30.0,"sound":true,"ask_sound":false},"opened with the camera's own size at 30 fps")
	check(panel._phase=="finder" and panel._reticle.visible,"the viewfinder stays while the camera changes over")
	check(panel._camera._status.text==I18n.t("Starting camera…") and not _button(Studio.START).enabled,"the shutter waits for the camera")
	panel.action("right_hand")
	check(device.requests.is_empty() and device.shots.size()==1,"no shot from a camera that is not ready")
	device.settling = false
	panel.tick(T,{})
	check(_button(Studio.START).enabled and _button(Studio.START).rect.get_center()==shutter,"the shutter keeps its place")
	check(not _has(Studio.ROLL) and not _button(Studio.LATEST).enabled,"no still roll and no still thumbnail in video")
	check(panel._camera._status.text==I18n.t("Pinch or trigger to record"),"says how to record")

	# Settings
	panel._activate(Studio.SETTINGS)
	check(_choice("size","1728x1728")>0 and _choice("size","1280x720")>0,"sizes the camera offers")
	var rows := panel._buttons.filter(func(b): return b.target>=Studio.SECTION).map(func(b): return b.target-Studio.SECTION)
	check(rows.slice(0,4)==[0,Studio.SIZE,Studio.RATE,Studio.SOUND],"grid, resolution, frame rate and sound")
	_tap(_choice("size","1280x720"))
	check(device.opened.size()==2 and device.opened[1].width==1280 and device.opened[1].height==720,"a new size reopens the camera")
	check(absf(panel.capture.frame_size.aspect()-16.0/9)<.01,"the frame shows the new shape")
	panel._activate(Studio.SECTION+Studio.RATE)
	_tap(_choice("fps",60))
	check(device.opened.size()==3 and device.opened[2].fps==60 and device.opened[2].width==1280,"frame rate keeps the size")
	_tap(_choice("fps",60))
	check(device.opened.size()==3,"choosing the same again does nothing")
	panel._activate(Studio.SECTION+Studio.SOUND)
	_tap(_choice("sound",false))
	check(device.opened.size()==3 and panel._camera.values.sound==0,"muting needs no new camera")
	check(kept=={"grid":0,"format":0,"size":"1280x720","fps":60,"sound":0},"choices are handed over for next time")

	# Recording
	panel.action("left_hand")
	check(device.requests.size()==1 and not device.requests[0].sound,"one press records, without sound when muted")
	check(device.requests[0].configs.size()==2 and device.requests[0].configs[1].width==1280,"both eyes are rectified alike")
	device.elapsed = 61000
	panel.tick(T,{})
	check(not panel._camera.expanded and panel._camera._timer.text=="01:01","settings fold away, the time runs")
	check(panel._buttons.size()==1 and _button(Studio.START).rect.get_center()==shutter,"only the stop button is left")
	for i in 5: panel.action("left_hand")
	panel.tick(T,{})
	check(device.recording,"a pinch in the air never ends a clip")
	check(panel._camera._status.text==I18n.t("Pinch the stop button"),"hands are told where to stop")
	panel.tick(null,{})
	panel.tick(T,{})
	check(device.recording,"losing tracking for a moment does not end a clip")
	_tap(Studio.START)
	check(not device.recording and device.saving,"the stop button ends it")
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Saving…"),"saving is shown: "+panel._camera._status.text)
	panel.action("left_hand")
	check(device.requests.size()==1,"no new clip before the last one is saved")
	panel._camera._busy_until = 0
	device.done()
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Saved")+" · 00:12" and _button(Studio.LATEST).enabled and panel._camera._thumb!=null,"saved with its length and a thumbnail")
	panel.camera_controller_hint = true
	panel.action("right_hand")
	panel.tick(T,{})
	check(device.recording and panel._camera._status.text==I18n.t("Trigger to stop"),"controllers may stop from anywhere")
	panel.action("right_hand")
	check(not device.recording,"a trigger press ends it")
	device.done("sound")
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Saved without sound"),"a failed microphone is reported")
	panel.camera_controller_hint = false
	panel.action("right_hand")
	panel.tick(T,{})
	panel.request_close()
	panel.tick(T,{})
	check(panel.visible and not device.recording and device.saving,"back ends the clip and stays in the camera")
	device.done("save")
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Could not save video"),"a lost clip is not called saved")
	device.note = "storage"
	panel.action("right_hand")
	panel.tick(T,{})
	check(not device.recording and panel._camera._status.text!="","no recording without space")
	panel._camera._busy_until = 0
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Not enough storage space"),"says why")
	device.note = ""

	# Microphone refused, asked again only when the user turns sound on
	device.microphone = false
	panel._activate(Studio.SETTINGS)
	panel._activate(Studio.SECTION+Studio.SOUND)
	device.hearing = "denied"
	panel.tick(T,{})
	_tap(_choice("sound",true))
	check(device.opened.size()==4 and device.opened[3].ask_sound and device.opened[3].sound,"turning sound on asks for the microphone")
	panel.tick(T,{})
	panel._camera._saved_until = 0
	panel.tick(T,{})
	check(panel._camera._status.text==I18n.t("Allow microphone access in system settings"),"a refusal points to the settings")
	check(_choice("sound",true)>0,"the switch shows that sound stays off")
	panel.action("right_hand")
	check(device.recording,"recording works without a microphone")
	panel._activate(Studio.START)
	device.done()
	panel.tick(T,{})

	# Review and return
	var result := {}
	panel.completed.connect(func(value): result.merge(value),CONNECT_ONE_SHOT)
	panel._activate(Studio.LATEST)
	check(not panel.visible and result.video.path=="content://test/video/%d"%device.clips and result.camera_review,"the thumbnail opens the clip")
	check(result.entries.size()==device.clips and result.entries[0].uri==result.video.path,"earlier clips follow it")
	panel.begin("stereo",device,T,"",true,true)
	panel.tick(T,{})
	check(panel._phase=="finder" and panel._camera.video and device.opened.back().width==1280,"comes back ready to record with the same settings")
	panel.request_close()
	check(not panel.visible,"back leaves when nothing is recording")
	panel.begin("stereo",device,T)
	panel.tick(T,{})
	check(not panel._camera.video,"the tool itself always opens for stills")

	# A mode the camera cannot deliver must not take the camera away
	device.refuse = true
	_tap(_choice("video",true))
	panel.tick(T,{})
	panel.tick(T,{})
	check(panel._phase=="finder" and not panel._camera.video and not device.clip,"falls back to stills")
	check(panel._camera._status.text==I18n.t("Video unavailable · Photo mode"),"and says so")
	panel.action("right_hand")
	panel.tick(T,{})
	check(device.shots.size()==2,"stills still work")
	device.refuse = false

	# The headset was taken off
	device.pending = 0
	panel.tick(T,{})
	_tap(_choice("video",true))
	panel.tick(T,{})
	check(panel._camera.video,"video once the still is saved")
	device.asleep = true
	panel.tick(T,{})
	check(panel._phase=="error","the camera stops when the headset is taken off")
	device.asleep = false
	panel._activate(Session.PRIMARY)
	panel.tick(T,{})
	check(panel._phase=="finder" and panel._camera.video,"and carries on in video")
	device.refuse = true
	panel.begin("stereo",device,T,"",true,true)
	panel.tick(T,{})
	check(panel._phase=="error","a video camera that never starts is reported")
	device.refuse = false
	panel._activate(Session.PRIMARY)
	panel.tick(T,{})
	check(panel._phase=="finder" and not panel._camera.video,"trying again returns to stills")

	# Fewer abilities: nothing on show that cannot be used
	var plain := Recorder.new()
	plain.direct = true
	plain.rates = [30]
	plain.hearing = "none"
	plain.measured = 11.6
	panel.begin("stereo",plain,T,"",true,true)
	panel.tick(T,{})
	panel._activate(Studio.SETTINGS)
	rows = panel._buttons.filter(func(b): return b.target>=Studio.SECTION and b.target<Studio.SECTION+Studio.KEYS.size()).map(func(b): return b.target-Studio.SECTION)
	check(rows==[0,Studio.SIZE],"one rate and no microphone leave size and grid")
	check(panel._camera._rate(panel.capture.photo)==12,"a camera without a fixed rate shows the real one")
	panel.action("right_hand")
	check(plain.requests.size()==1 and not plain.requests[0].has("configs"),"rectified eyes need no calibration")
	panel.leave()
	var restored := Studio.new()
	restored.restore({"grid":7,"format":-2,"size":"1280x720","fps":"fast","sound":0,"blur":3})
	check(restored.values.grid==1 and restored.values.format==0 and restored.values.size=="1280x720" and restored.values.fps==30 and restored.values.sound==0 and restored.values.blur==0,"damaged settings fall back")
	check(Studio.clock(3723000)=="1:02:03" and Studio.clock(59999)=="00:59","clock")

	if render:
		camera.position = Vector3.ZERO
		camera.look_at(Vector3(0,-.29,-1))
		camera.fov = 30
		for modern in [false,true]:
			for locale in ["zh","en","zh_Hant","ja"]:
				I18n.use(locale)
				var model := Recorder.new()
				panel.modern = modern
				panel.restore_camera({"size":"","fps":30,"sound":1})
				panel.begin("stereo",model,T)
				panel.tick(T,{})
				await _shot("photo")
				panel._activate(Studio.SETTINGS)
				await _shot("photo-settings")
				panel._activate(Studio.SETTINGS)
				_tap(_choice("video",true))
				panel.tick(T,{})
				await _states(model)
				if locale=="zh":
					# The whole view: red corners while recording.
					panel.action("right_hand")
					model.elapsed = 5000
					panel.tick(T,{})
					camera.look_at(Vector3(0,-.02,-1))
					camera.fov = 75
					await _shot("view")
					camera.look_at(Vector3(0,-.29,-1))
					camera.fov = 30
				panel.leave()
	viewport.free()
	print("Camera video: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

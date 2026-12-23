extends SceneTree

const Session := preload("res://scripts/toolbox/tool_session.gd")
const Studio := preload("res://scripts/toolbox/camera_panel.gd")
const I18n := preload("res://scripts/i18n.gd")
const T := Transform3D.IDENTITY
const Layers := preload("res://scripts/menu_composition.gd")
const Device := preload("res://tests/test_toolbox.gd").Device
var failures := 0
var checks := 0
var render := false
var viewport: SubViewport
var camera: Camera3D
var panel: Session
var output := ProjectSettings.globalize_path("res://../../build/toolbox/space-photo-no-xr")

class Camera extends Device:
	var shots := []
	var edits := []
	var direct := true
	var revision := 0
	var pending := 0
	var editing := false
	var thumbs := 0
	func toolbox_camera_start_photo() -> void:
		toolbox_camera_start(true)
		phase = "ready"
	func toolbox_camera_status() -> String:
		var status: Dictionary = JSON.parse_string(super.toolbox_camera_status())
		var n := 2048 if direct else 1728
		status.merge({"direct_photo":direct,"studio":true,"eye_width":n,"eye_height":n,"accepted":shots.size(),
			"exposing":false,"saved_count":shots.size()-pending,"pending":pending,"limit":4,"failed":0,
			"notice":"","recent":shots.size()-pending,"rendering":false,"issue":"","revision":revision})
		if status.recent>0:
			status.latest={"path":"content://test/photo/%d"%status.recent,"name":"test_Flat_FullSBS.jpg","layout":1}
			if shots[status.recent-1].format=="both":
				status.latest.heic={"path":"content://test/heic","name":"test.heic","layout":1}
			if editing: status.view=status.latest
		return JSON.stringify(status)
	func toolbox_photo_shoot(json: String) -> bool:
		shots.append(JSON.parse_string(json))
		pending += 1
		return true
	func toolbox_photo_files() -> String:
		var entries := []
		for i in shots.size()-pending:
			entries.append({"title":"test_Flat_FullSBS.jpg","uri":"content://test/photo/%d"%(i+1),"kind":"image"})
			if shots[i].format=="both":
				entries.append({"title":"test.heic","uri":"content://test/heic","kind":"image"})
		return JSON.stringify(entries)
	func toolbox_photo_edit(index: int, json: String) -> bool:
		editing=index>=0
		if index>=0:
			edits.append(JSON.parse_string(json))
			if edits.back().export: editing=false
			revision += 1
		return true
	func toolbox_photo_preview() -> PackedByteArray:
		var img := Image.create(512,512,false,Image.FORMAT_RGB8)
		img.fill(Color("577e93"))
		img.fill_rect(Rect2i(0,310,512,202),Color("304949"))
		img.fill_rect(Rect2i(110,140,153,252),Color("eab471"))
		img.fill_rect(Rect2i(270,196,127,133),Color("96cabc"))
		if not editing:
			thumbs+=1
			img.resize(128,128)
		return img.get_data()

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(what)

func _shot(name: String) -> void:
	if not render: return
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var path := output.path_join(name+"-"+I18n.language+".png")
	check(viewport.get_texture().get_image().save_png(path)==OK,path)
	for button in panel._buttons:
		for caption in button.node.get_children():
			if caption is Label3D: check(caption.get_aabb().size.x<button.rect.size.x,"Button overflow "+caption.text)

func _button(target: int) -> Dictionary:
	return panel._buttons.filter(func(b): return b.target==target)[0]

func _run() -> void:
	render = "--render" in OS.get_cmdline_user_args()
	viewport = SubViewport.new()
	viewport.size = Vector2i(1500,1120)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var origin := Node3D.new()
	viewport.add_child(origin)
	camera = Camera3D.new()
	origin.add_child(camera)
	panel = Session.new()
	viewport.add_child(panel)
	for locale in ["zh","en","zh_Hant","ja"] if render else ["zh"]:
		I18n.use(locale)
		var device := Camera.new()
		panel.begin("stereo",device,T)
		panel.tick(T,{})
		camera.look_at(panel.global_position)
		camera.fov = 36
		check(panel._phase=="finder" and device.shots.is_empty(),"direct to finder without firing")
		check(panel._camera.values.blur==0 and panel._camera.values.light==0 and panel._camera.values.format==0,"default stereo JPG")
		var shutter: Vector2 = _button(Studio.START).rect.get_center()
		panel._activate(Studio.SETTINGS)
		check(_button(Studio.START).rect.get_center()==shutter,"settings never move the shutter")
		panel._activate(Studio.SECTION)
		var control: Vector3 = _button(panel._camera.fields.BASE).node.global_position.normalized()
		panel.press_pointer("right_hand",Vector3.ZERO,control,true)
		panel.release_pointer("right_hand",Vector3.ZERO,control,false)
		check(panel._camera.values.grid==0,"lost tracking cancels setting")
		panel.press_pointer("right_hand",Vector3.ZERO,control,true)
		panel.release_pointer("right_hand",Vector3.ZERO,control,true)
		check(panel._camera.values.grid==1,"release commits grid")
		panel._activate(Studio.SECTION+4)
		panel._activate(panel._camera.fields.BASE+2)
		camera.look_at(Vector3(0,-.32,-1))
		camera.fov=41
		await _shot("settings")
		panel.request_close()
		panel.tick(T,{})
		camera.rotation=Vector3.ZERO
		camera.fov=87
		check(panel._phase=="finder" and device.shots.is_empty(),"enter without a shutter press")
		check(panel.ray_hit(Vector3.ZERO,Vector3.FORWARD).is_empty(),"centre free of controls")
		check(panel._buttons.size()>=5 and not _button(Studio.LATEST).enabled,"no latest shot before saving")
		for b in panel._buttons:
			var p: Vector2 = b.rect.get_center()
			check(absf(p.x)<.45 and p.y<-.10 and p.y>-.30,"all targets are just below centre")
			if not b.enabled: continue
			var direct_hit := panel.ray_hit(Vector3.ZERO,b.node.global_position.normalized())
			check(direct_hit.get("target")==b.target,"each control is reachable by gaze")
		await _shot("finder")
		camera.fov=45
		await _shot("controls")
		panel.action("left_hand")
		panel.tick(T,{})
		check(device.shots.size()==1 and device.shots[0].format=="both","single shot with both outputs")
		check(not device.shots[0].has("best") and not device.shots[0].has("keep"),"no legacy flags")
		check(panel._camera._status.text==I18n.t("Saving · Ready to shoot"),"background saving does not block shutter")
		# Three distinct taps before the next camera poll. Repeated ticks
		# alone must never request extra pictures.
		for i in 3: panel.action("right_hand")
		for i in 6: panel.tick(T,{})
		check(panel._phase=="finder" and device.shots.size()==4 and device.pending==4,"rapid taps while saving")
		panel.action("right_hand")
		panel.tick(T,{})
		check(device.shots.size()==4 and panel._camera._presses.is_empty(),"full queue does not schedule late shots")
		panel._camera._busy_until=0
		device.pending=0
		panel.tick(T,{})
		check(panel._camera._status.text==I18n.t("Saved")+" · JPG + HEIC","show actual saved formats")
		check(_button(Studio.LATEST).enabled and panel._camera._thumb!=null,"latest saved thumbnail in the finder")
		await _shot("saved")
		panel._camera._saved_until=0
		panel.tick(T,{})
		check(device.thumbs==1,"no per-frame thumbnail redownload")
		check(panel._camera._status.text==I18n.t("Pinch or trigger to shoot"),"shutter hint returns")
		panel.action("right_hand")
		panel.action("left_hand")
		panel.tick(null,{})
		panel.tick(T,{})
		check(device.shots.size()==5 and panel._camera._presses.is_empty(),"tracking loss cancels waiting taps")
		panel._activate(Studio.SETTINGS)
		check(panel._camera.expanded,"settings during save")
		device.pending=0
		panel.tick(T,{})
		panel._activate(Studio.ROLL)
		panel.tick(T,{})
		panel.tick(T,{})
		check(panel._phase=="album" and panel._camera._image!=null,"recent shots are optional")
		check(_button(Studio.VIEW_HEIC).enabled,"separate HEIC viewer for a dual save")
		panel.request_close()
		panel.tick(T,{})
		check(panel._phase=="finder","back from the album returns to shooting")
		panel._activate(Studio.ROLL)
		panel.tick(T,{})
		panel.tick(T,{})
		var focus: Dictionary = panel._buttons.filter(func(b): return b.target==Studio.FOCUS)[0]
		panel.press_pointer("right_hand",Vector3.ZERO,focus.node.global_position.normalized(),true)
		panel.tick(T,{})
		check(absf(device.edits.back().x-.5)<.01 and device.edits.back().blur==2,"tap to focus")
		camera.look_at(panel.global_position)
		camera.fov = 43
		await _shot("album")
		panel._activate(Studio.COPY)
		check(device.edits.back().export and panel._phase=="finder","copy returns to shooting")
		panel.tick(T,{})
		panel.eye_rays["left_hand"]=[Vector3.ZERO,Vector3.FORWARD]
		var hit := {"target":Studio.EXIT,"hand":"left_hand"}
		panel._activate_hit(hit)
		check(panel.visible and panel._camera.exit_until>0,"one stray gaze pinch cannot exit")
		panel._activate_hit(hit)
		check(not panel.visible and device.stops==1,"explicit confirmation exits")
		panel.eye_rays.erase("left_hand")
		var heic := {}
		panel.completed.connect(func(result):heic.merge(result),CONNECT_ONE_SHOT)
		panel.begin("stereo",device,T)
		panel._activate(Studio.ROLL)
		panel.tick(T,{})
		panel._activate(Studio.VIEW_HEIC)
		check(heic.photo.name=="test.heic" and heic.camera_review,"HEIC opens the actual HEIC file")
		check(heic.entries.size()==10 and heic.entries[1].retained_source.layout==1,"all JPG and HEIC files reach the 3D viewer")
		panel._camera.values.grid=0
		panel._camera.values.format=0

	var quest := Camera.new()
	quest.direct = false
	quest.finder={"fx":1171,"fy":1171,"cx":864,"cy":864,"q":[0,0,0,1],"t":[-.032,0,0],
		"right_fx":1171,"right_fy":1171,"right_cx":864,"right_cy":864,"right_q":[0,0,0,1],"right_t":[.032,0,0]}
	panel.begin("stereo",quest,T)
	panel.action("left_hand")
	check(quest.shots[0].format=="jpg","default is a stereo JPG")
	check(quest.shots[0].configs[1].width==1728 and absf(quest.shots[0].baseline-.064)<.001,"Quest calibration")
	quest.pending=0
	panel.tick(T,{})
	var layers := Layers.new()
	viewport.add_child(layers)
	layers.configure(origin,camera,null,[],false,true)
	layers.set_process(false)
	layers.register_menu(panel)
	layers.keepalive_ms=0
	layers.update()
	check(layers.active==panel and layers.snapshot().layers==1,"finder controls fit the compositor")
	check(panel._reticle.layers & camera.cull_mask != 0,"reticle stays in eye buffer")
	var quick := {}
	panel.completed.connect(func(result):quick.merge(result),CONNECT_ONE_SHOT)
	panel.press_pointer("right_hand",Vector3.ZERO,_button(Studio.LATEST).node.global_position.normalized(),true)
	check(not panel.visible and quick.photo.path=="content://test/photo/1" and quick.camera_review,"one tap opens last photo in 3D")
	check(quick.entries.size()==1 and quick.entries[0].uri==quick.photo.path,"single-format shot has one file")
	panel.begin("stereo",quest,T,"",true)
	panel.tick(T,{})
	check(panel._phase=="finder" and quest.shots.size()==1 and panel._camera._thumb!=null,"resume directly without firing")
	panel.tick(T,{})
	panel._activate(Studio.ROLL)
	panel.tick(T,{})
	layers.update()
	var view := {}
	panel.completed.connect(func(result):view.merge(result))
	panel._activate(Studio.VIEW)
	check(not panel.visible and view.get("photo",{}).get("layout")==1 and view.camera_review,"3D viewing returns to camera")
	layers.free()
	viewport.free()
	print("Camera controls: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

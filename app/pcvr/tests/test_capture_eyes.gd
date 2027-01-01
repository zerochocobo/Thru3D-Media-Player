extends "res://pcvr_tests/test_capture_names.gd"
## What pictures and clips keep of a film on this computer: one eye, or the view ahead. The left eye of the films is red,
## the right one blue, so each saved file is told by its colours. The rows and their rules are for the shared
## test_capture_view.gd. THRU3D_TWO_VIEWS=<films, ; between> adds films with the eyes in two streams, layers or turns.
const View := preload("res://scripts/capture_view.gd")
const CUT_NOTICE := "This film cannot be cut this way. Its own picture was saved."

func choose(pictures: String, clips: String) -> void:
	app._on_setting_changed(View.KEY,pictures)
	app._on_setting_changed(View.CLIPS,clips)

func film(name: String) -> void:
	var uri := video_uri(name if name.is_absolute_path() else samples.path_join(name))
	check(video.open_local(uri,name.get_file()),"Open "+name.get_file())
	check(await until(func(): return video.local_uri==uri and video._has_desktop_video() and not video.captures.frame().is_empty(),12),name.get_file()+" is on")
	video.pause_playback()
	await create_timer(0.4).timeout

func place(result: Dictionary) -> String:
	return str(result.get("directory","")).path_join(str(result.get("name","")))

func at(image: Image, x: float, y := 0.5) -> String:
	if not image or image.is_empty(): return "nothing"
	var c := image.get_pixel(int((image.get_width()-1)*x),int((image.get_height()-1)*y))
	if c.r>0.7 and c.g>0.7 and c.b<0.35: return "yellow"
	if c.r>0.6 and c.g<0.35 and c.b<0.35: return "red"
	if c.b>0.6 and c.r<0.35 and c.g<0.35: return "blue"
	return str(c)

## Colours from left to right, in the middle of the picture.
func colours(image: Image) -> Array: return [at(image,0.05),at(image,0.45),at(image,0.55),at(image,0.95)]

func shot_is(name: String, size: Vector2i, wanted: Array, ending: String) -> void:
	var saved := await shoot()
	var image := Image.load_from_file(place(saved)) if saved.get("state")=="saved" else null
	check(image!=null and image.get_size()==size,name+": size "+str(image.get_size() if image else saved))
	check(colours(image)==wanted,name+": colours "+str(colours(image)))
	var called := RegEx.create_from_string("_\\d$").sub(str(saved.get("name","")).get_basename(),"") # numbered where it is taken
	check(called.ends_with(ending) and (called.contains("_LR") or not ending.is_empty()),name+": name "+str(saved.get("name")))
	var mark := Capture.read_layout(place(saved))
	check(mark.get("stereo_sbs")==(ending.is_empty()),name+": mark "+str(mark))
	check(not video.captures.notice.contains(I18n.t(CUT_NOTICE)),name+": nothing to explain")

## What a saved clip shows once it is opened: the picture itself, and whether it is taken for a pair.
func clip_is(name: String, saved: Dictionary, wanted: Array, ending: String, pair := false, shape := 0.0) -> void:
	check(saved.get("state")=="saved" and str(saved.get("name","")).get_basename().ends_with(ending),name+": name "+str(saved))
	if saved.get("state")!="saved": return
	var source: String = video.local_uri
	var title: String = video.display_name
	await film(place(saved))
	await create_timer(0.3).timeout
	var image: Image = video._desktop_texture.get_image()
	check(colours(image)==wanted,name+": colours "+str(colours(image))+" "+str(image.get_size()))
	check(video.stereo_sbs==pair,name+": shown as "+("a pair" if pair else "one picture"))
	if shape>0.0: check(absf(video._screen_base.x/video._screen_base.y-shape)<0.02,name+": shape "+str(video._screen_base))
	print("PCVR_EYES ",name," ",saved.name," ",image.get_size())
	video.open_local(source,title)
	check(await until(func(): return video.local_uri==source and not video.captures.frame().is_empty(),12),"Back")
	video.pause_playback()
	await create_timer(0.4).timeout

func rows_in(layout: String) -> void:
	app.ui_prefs.layout = layout
	menu.show()
	menu._activate(menu.NAV_BASE+menu.Section.SETTINGS)
	menu.tab = menu.VIDEO_TAB
	menu.refresh()
	var rows: Array = menu.rows.filter(func(row): return row.get("key") in View.TITLES)
	check(rows.size()==2 and rows[0].key==View.KEY and rows[1].key==View.CLIPS and menu.rows.find(rows[1])==menu.rows.find(rows[0])+1,layout+": pictures and recordings each have a row")
	if rows.size()==2: check(rows[0].choices.size()==4 and rows[1].choices.size()==3,layout+": the view ahead is for pictures")
	await picture("eyes-"+layout)
	menu.hide()

func one_eye() -> void:
	const BOTH := ["red","red","blue","blue"]
	const LEFT := ["red","red","red","red"]
	const RIGHT := ["blue","blue","blue","blue"]
	await film("pcvr-eyes_LR.mp4")
	check(video.stereo_sbs and video.geometry==0,"A flat pair")
	choose("stereo","stereo")
	await shot_is("both eyes",Vector2i(1280,360),BOTH,"")
	choose("left","right")
	await shot_is("left eye",Vector2i(640,360),LEFT,"_left")
	var right := await loop()
	await clip_is("right eye",right,RIGHT,"_right")
	check((await loop()).get("state")=="exists","The same loop of the same eye is there already")
	choose("right","left")
	await shot_is("right eye",Vector2i(640,360),RIGHT,"_right")
	await clip_is("left eye",await loop(),LEFT,"_left")
	# Pictures keep one eye, recordings both, and the other way round.
	choose("left","stereo")
	await clip_is("both eyes",await loop(),BOTH,".900",true)
	choose("stereo","left")
	await shot_is("both eyes again",Vector2i(1280,360),BOTH,"")
	check(video.captures.start(),"Recording")
	video.toggle_play()
	await create_timer(0.8).timeout
	video.pause_playback()
	video.captures.stop()
	await clip_is("recording",await result("clip"),LEFT,"_left")
	# The left picture belongs to the other eye.
	video.swap_eyes = true
	choose("left","left")
	await shot_is("swapped",Vector2i(640,360),RIGHT,"_left")
	video.swap_eyes = false
	# As from a server: there is no file to read, and the picture is the one on show.
	video.pc_exports.stamp = ""
	await shot_is("left eye on show",Vector2i(640,360),LEFT,"_left")
	await large()
	video.pc_exports.bind(video)
	# Squeezed one above the other: each eye gets its own shape back.
	await film("pcvr-eyes-stacked_HTB.mp4")
	check(video.stereo_sbs and video.top_bottom and video.stereo_half,"Squeezed, one above the other")
	choose("right","right")
	await shot_is("squeezed",Vector2i(1280,720),RIGHT,"_right")
	await clip_is("squeezed",await loop(),RIGHT,"_right",false,16.0/9.0)
	await film("pcvr-eyes-squeezed_HSBS.mp4")
	check(video.stereo_sbs and not video.top_bottom and video.stereo_half,"Squeezed side by side")
	await shot_is("half width",Vector2i(1280,720),RIGHT,"_right")
	await clip_is("half width",await loop(),RIGHT,"_right",false,16.0/9.0)

## The largest picture on show goes to the other program without holding up the headset's own pictures.
func large() -> void:
	var image := Image.create(8192,4096,false,Image.FORMAT_RGBA8)
	image.fill_rect(Rect2i(0,0,4096,4096),Color.RED)
	image.fill_rect(Rect2i(4096,0,4096,4096),Color.BLUE)
	var id: int = video.pc_exports.original_capture_request(JSON.stringify({"kind":"screenshot","uri":video.local_uri,"position_us":1000000,
		"source_name":"pcvr-eyes-large.mp4","mode":video.captures.mode(),"view":{"eye":1,"apart":false}}))
	check(id>0 and video.pc_exports.jobs.has(id),"A picture on show is taken")
	if id<=0: return
	video.pc_exports.jobs[id].image = image
	video.pc_exports.jobs[id].size = Vector2(image.get_size())
	var slowest := 0
	var told := {}
	var end := Time.get_ticks_msec()+30000
	while Time.get_ticks_msec()<end:
		var at := Time.get_ticks_usec()
		told = JSON.parse_string(video.pc_exports.original_capture_status(id))
		slowest = maxi(slowest,Time.get_ticks_usec()-at)
		if told.get("state")!="saving": break
		await process_frame
	var saved := Image.load_from_file(place(told)) if told.get("state")=="saved" else null
	print("PCVR_EYES 8K on show, longest step ms=",slowest/1000.0," ",told.get("name"))
	check(saved!=null and saved.get_size()==Vector2i(4096,4096) and colours(saved)==["blue","blue","blue","blue"],"8K: "+str(told))
	check(slowest<60000,"No step holds the picture up: %d us"%slowest)

## A codec that states nothing to narrow: the clip is kept whole and the viewer is told, and nothing is left behind.
func whole_instead() -> void:
	await film("pcvr-eyes-vp9_LR.mkv")
	choose("right","right")
	await shot_is("vp9 picture",Vector2i(640,360),["blue","blue","blue","blue"],"_right")
	var before := DirAccess.get_files_at(Capture.folder()).size()
	var saved := await loop()
	check(saved.get("both_eyes")==true and video.captures.notice.contains(I18n.t(CUT_NOTICE)),"The viewer is told: "+video.captures.notice)
	check(DirAccess.get_files_at(Capture.folder()).size()==before+1,"One file, no half made one")
	await clip_is("vp9",saved,["red","red","blue","blue"],".900",true)
	var again := await loop()
	check(again.get("state")=="exists" and again.name==saved.name and again.get("both_eyes")==true,"Known again, and told again: "+str(again))

func view_ahead() -> void:
	await film("pcvr-eyes-sphere_180_LR.mp4")
	check(video.stereo_sbs and video.geometry==1,"Half a sphere")
	choose("view","stereo")
	check(video.captures.wants_frame(),"The camera first shows the edges")
	app._on_menu_action("capture_screenshot")
	check(app.capture_frame.visible and not video.captures.busy("screenshot"),"They are shown, nothing is taken yet")
	check(app._capture_frame_press("trigger_click") and not app.capture_frame.visible,"The trigger takes it")
	var saved := await result("screenshot")
	var image := Image.load_from_file(place(saved)) if saved.get("state")=="saved" else null
	check(image!=null and image.get_size()==Vector2i(1920,1080),"An ordinary picture: "+str(image.get_size() if image else saved))
	check(colours(image)==["red","red","yellow","yellow"],"Straight ahead: "+str(colours(image)))
	check(int(Capture.read_layout(place(saved)).get("geometry",-1))==0,"and marked flat")
	var camera: Camera3D = video.view_camera
	var pose := camera.transform
	camera.rotate_y(deg_to_rad(-50))
	await process_frame
	saved = await shoot()
	image = Image.load_from_file(place(saved))
	check(colours(image)==["yellow","yellow","yellow","yellow"],"To the right: "+str(colours(image)))
	camera.transform = pose
	video.pc_exports.stamp = ""
	saved = await shoot()
	image = Image.load_from_file(place(saved))
	check(image!=null and colours(image)==["red","red","yellow","yellow"],"From the picture on show: "+str(colours(image)))
	video.pc_exports.bind(video)
	choose("left","right")
	await clip_is("half sphere",await loop(),["blue","blue","blue","blue"],"_right")

## Eyes in two streams, layers or turns: a picture of either eye comes from what is on show. A file holds one of them.
func apart(path: String) -> void:
	choose("stereo","stereo")
	await film(path)
	await create_timer(0.6).timeout
	var kind := str(preload("res://pcvr/two_views.gd").found(video).get("kind",""))
	var shown: Image = video._desktop_texture.get_image()
	var half := shown.get_width()/2
	for eye in 2:
		choose(["left","right"][eye],["left","right"][eye])
		var saved := await shoot()
		var image := Image.load_from_file(place(saved)) if saved.get("state")=="saved" else null
		var wanted := shown.get_region(Rect2i(eye*half,0,half,shown.get_height()))
		check(image!=null and image.get_size()==wanted.get_size(),kind+": one eye of the pair: "+str(saved))
		if not image: continue
		image.convert(Image.FORMAT_RGB8)
		wanted.convert(Image.FORMAT_RGB8)
		var other := shown.get_region(Rect2i((1-eye)*half,0,half,shown.get_height()))
		other.convert(Image.FORMAT_RGB8)
		check(image.compute_image_metrics(wanted,false).mean<0.6,kind+": it is the eye asked for")
		check(image.compute_image_metrics(other,false).mean>image.compute_image_metrics(wanted,false).mean,kind+": and not the other")
		if kind=="mvc": continue # Its clips cannot be written yet, whatever is chosen.
		var clip := await loop()
		var told: bool = video.captures.notice.contains(I18n.t(CUT_NOTICE))
		print("PCVR_EYES ",kind," ",["left","right"][eye]," picture=",saved.name," clip=",clip.get("name")," told=",told)
		check(clip.get("state") in ["saved","exists"] and told==(kind=="fs3d" or eye==1),kind+": the clip, and what is said of it: "+str(clip))

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://pcvr-eyes-test.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	menu = app.recent_menu
	page = menu.name_page
	video = app.video
	video.audio_muted = true
	clean()
	for layout in ["classic","modern"]: await rows_in(layout) # before any film is open
	await one_eye()
	if OS.has_environment("THRU3D_SHOTS"): for layout in ["classic","modern"]: await rows_in(layout) # the scene is there by now
	await whole_instead()
	await view_ahead()
	await marks()
	for path in OS.get_environment("THRU3D_TWO_VIEWS").split(";",false): await apart(path)
	choose("stereo","stereo")
	video.close_video()
	clean()
	print("PCVR_EYES checks=",checks," ok=",not failed)
	app.queue_free()
	await process_frame
	quit(1 if failed else 0)

## What a clip tells other players: st3d 2 is side by side, sv3d the half or the whole sphere. Nothing of one eye.
func marks() -> void:
	var found := func(saved: Dictionary) -> Array:
		var bytes := FileAccess.get_file_as_bytes(place(saved)).hex_encode()
		var eyes := bytes.find("st3d".to_ascii_buffer().hex_encode())
		var sphere := bytes.find("equi".to_ascii_buffer().hex_encode())
		return [int(bytes.substr(eyes+16,2)) if eyes>=0 else -1,bytes.substr(sphere+32,16) if sphere>=0 else ""]
	choose("stereo","stereo")
	await film("pcvr-eyes_LR.mp4")
	var flat: Array = found.call(await loop())
	check(flat==[2,""],"A flat pair is marked "+str(flat))
	choose("stereo","left")
	var one: Array = found.call(await loop())
	check(one==[-1,""],"One eye is not "+str(one))
	choose("stereo","stereo")
	await film("pcvr-lines_180_LR.mp4")
	var half: Array = found.call(await loop())
	check(half==[2,"4000000040000000"],"The half sphere is marked "+str(half))

func clean() -> void:
	super()
	if not home.contains("/build/pcvr/") or not DirAccess.dir_exists_absolute(Capture.folder()): return
	for name in DirAccess.get_files_at(Capture.folder()):
		if name.begins_with("pcvr-eyes") and name.get_extension() in ["png","mp4","mkv"]: DirAccess.remove_absolute(Capture.folder().path_join(name))
	DirAccess.remove_absolute(Capture.folder()) # only when nothing else is in it

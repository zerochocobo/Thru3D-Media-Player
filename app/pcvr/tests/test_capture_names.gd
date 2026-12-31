extends "res://pcvr_tests/test_player.gd"
## What saved pictures and clips are called on this computer: the page under Settings > Video with the real names behind it,
## then files saved by the usual name and by a rule, numbered where a name is taken, and loops known again. How the page is
## used in every detail is for the shared test_capture_names.gd. THRU3D_SHOTS=<folder> keeps pictures of it.
## THRU3D_TWO_VIEWS=<films, ; between> adds films with the eyes in two streams, layers or turns.
const Capture := preload("res://pcvr/capture.gd")
const I18n := preload("res://scripts/i18n.gd")
const FILM := "synthetic-audio"
const TITLE := "Naming rule for screenshots and recordings"
var app: Node
var menu: Node
var page: RefCounted
var video: Node
var home: String = preload("res://pcvr/inference.gd").data_dir()

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func key(code: Key, letter := 0) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.unicode = letter
	for down in [true,false]:
		event.pressed = down
		root.push_input(event)

func example(kind: String) -> String:
	for label in menu.find_children("*","Label3D",true,false):
		if label.has_meta("example") and label.get_meta("example")==kind and not label.is_queued_for_deletion(): return label.text
	return ""

func press(value: Variant) -> void:
	page.choose(page.KEY,value)
	await process_frame

func picture(name: String) -> void:
	if not OS.has_environment("THRU3D_SHOTS"): return
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.fov = 58
	camera.global_transform = menu.global_transform*Transform3D(Basis.IDENTITY,Vector3(0,0,1.6))
	camera.make_current()
	for i in 8: await process_frame
	root.get_texture().get_image().save_png(OS.get_environment("THRU3D_SHOTS").path_join("names-%s.png"%name))
	camera.queue_free()
	app.xr_camera.make_current()

func page_in(layout: String) -> void:
	app.ui_prefs.layout = layout
	menu.show()
	menu._activate(menu.NAV_BASE+menu.Section.SETTINGS)
	menu.tab = menu.VIDEO_TAB
	menu.refresh()
	check(menu.rows.any(func(row): return str(row.get("title",""))==I18n.t(TITLE)),layout+": the row is among the video settings")
	await picture(layout+"-row")
	menu.open_settings_page(page.PAGE)
	check(page.shown() and menu.SETTING_PAGES[page.PAGE][1]==TITLE,layout+": the page has the row's name")
	var began := Time.get_ticks_msec()
	check(await until(func(): return not example("screenshot").is_empty(),5),layout+": names appear")
	var waited := Time.get_ticks_msec()-began
	check(example("screenshot").begins_with(FILM+"_00-00-0") and example("screenshot").ends_with(".png"),layout+": picture "+example("screenshot"))
	check(example("recording").begins_with(FILM+"_00-00-0") and example("recording").contains("--") and example("recording").ends_with(".mp4"),layout+": clip "+example("recording"))
	await picture(layout+"-usual")
	var slowest := 0
	for part in ["kind","layout"]:
		var at := Time.get_ticks_usec()
		await press(part)
		slowest = maxi(slowest,Time.get_ticks_usec()-at)
		check(example("screenshot").contains("_screenshot"),layout+": a pressed part is in the name at once: "+example("screenshot"))
	check(example("screenshot").ends_with("_screenshot_2D.png"),layout+": in the order pressed: "+example("screenshot"))
	print("PCVR_NAMES ",layout," first_ms=",waited," press_ms=",slowest/1000.0)
	var asked := Time.get_ticks_usec()
	video.captures.name_examples(page._rule())
	asked = Time.get_ticks_usec()-asked
	check(asked<8000,layout+": an answer takes no picture's time: %d us"%asked)
	print("PCVR_NAMES ",layout," ask_ms=",asked/1000.0)
	# Windows' own input window is not seen in a headset: the player's keyboard is shown, and the keys on the desk reach it.
	await press("edit")
	var keyboard: RefCounted = menu.system_text_input
	check(page.writing and keyboard.active(page.TAG) and keyboard.custom,layout+": a place to write")
	key(KEY_A,97)
	key(KEY_SPACE,32)
	await until(func(): return not page.typed.is_empty(),1)
	for i in 3: await process_frame
	var words: String = page.typed
	check(not words.is_empty(),layout+": typed "+words)
	await picture(layout+"-words")
	menu._activate(page.TAKE)
	check(not page.writing and page.text==words and example("screenshot").ends_with("_2D_%s.png"%words),layout+": own words end the name: "+example("screenshot"))
	await picture(layout+"-all")
	check(video.captures.name_rule.is_empty(),layout+": nothing counts before Save")
	menu.close_settings_page()
	await until(func(): return video.pc_exports._namer==null,1)
	check(video.pc_exports._namer==null,layout+": the naming program ends with the page")

## The file a finished job made, or found.
func result(kind: String) -> Dictionary:
	await until(func(): return not video.captures.busy(kind),12)
	return video.captures.last_result.duplicate()

## What this test saves, also what a run that broke off left behind. The folder is the test project's own.
func clean() -> void:
	if not home.contains("/build/pcvr/"): return
	for folder in [home,Capture.folder()].filter(DirAccess.dir_exists_absolute):
		for name in DirAccess.get_files_at(folder):
			if name=="saved_clips.json" or (name.get_extension() in ["png","mp4","mkv"] and ["screenshot-","clip-",FILM,"pcvr-clip-"+FILM].any(func(mark): return name.begins_with(mark))):
				DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(Capture.folder()) # only when nothing else is in it

func shoot() -> Dictionary:
	await until(func(): return video.captures.ready(),3)
	check(video.captures.screenshot(),"Picture asked for")
	return await result("screenshot")

func loop(a := 200, b := 900) -> Dictionary:
	check(video.captures.export_loop({"id":"loop","a_ms":a,"b_ms":b}),"Loop asked for")
	return await result("clip")

func files() -> void:
	video.captures.name_rule = {}
	video.pause_playback()
	await create_timer(0.3).timeout
	var first := await shoot()
	check(first.get("directory")==home.path_join("Captures") and FileAccess.file_exists(home.path_join("Captures").path_join(str(first.name))),"A folder of their own: "+str(first))
	check(first.get("state")=="saved" and str(first.name).begins_with(FILM+"_00-00-0") and str(first.name).ends_with(".png"),"Picture named by the film: "+str(first))
	var second := await shoot()
	check(str(second.get("name"))==str(first.name).get_basename()+"_2.png","The same moment again is numbered: "+str(second.get("name")))
	check(video.captures.start(),"Recording")
	video.toggle_play()
	await create_timer(0.7).timeout
	video.pause_playback()
	video.captures.stop()
	var clip := await result("clip")
	check(FileAccess.file_exists(home.path_join("Captures").path_join(str(clip.get("name")))),"The recording lies there too")
	check(clip.get("state")=="saved" and str(clip.name).begins_with(FILM+"_00-00-0") and str(clip.name).contains("--"),"Recording named by the film: "+str(clip))
	var once := await loop()
	check(once.get("state")=="saved" and once.name==FILM+"_00-00-00.200--00-00-00.900.mp4","Loop named by the film: "+str(once))
	check((await loop()).get("state")=="exists","The same loop is there already")
	# As saved by an earlier version, among the player's data.
	var folder := str(once.directory)
	check(folder==home.path_join("Captures"),"and the loop")
	var older := home.path_join("pcvr-clip-"+str(once.name))
	check(DirAccess.rename_absolute(folder.path_join(str(once.name)),older)==OK,"Older clip")
	var known := await loop()
	check(known.get("state")=="exists" and known.name==older.get_file() and known.directory==home,"An older clip is known: "+str(known))
	check(video.captures.notice.contains(older.get_file()) and video.captures.notice.contains(home+"\n"),"and told where it lies")
	check(FileAccess.file_exists(older) and Capture.saved_here(video_uri(older)),"It stays there, still a piece of a film")
	# A rule of the viewer's own.
	menu.setting_changed.emit("capture_name",{"parts":["title","kind","layout"],"gap":"-","text":""})
	check(video.captures.name_rule.get("gap")=="-","The rule counts once saved")
	var ruled := await shoot()
	check(ruled.get("name")==FILM+"-screenshot-2D.png","Picture by the rule: "+str(ruled))
	check((await shoot()).get("name")==FILM+"-screenshot-2D_2.png","Numbered under a rule")
	var kept := await loop()
	check(kept.get("state")=="saved" and kept.name==FILM+"-clip-2D.mp4","Loop by the rule: "+str(kept))
	var again := await loop()
	check(again.get("state")=="exists" and again.name==kept.name and again.directory==folder,"Known by the record: "+str(again))
	check(FileAccess.file_exists(home.path_join("saved_clips.json")) and not FileAccess.file_exists(folder.path_join("saved_clips.json")),"The record is not among the clips")
	check((await loop(100,900)).get("name")==FILM+"-clip-2D_2.mp4","Another range is another clip")
	DirAccess.remove_absolute(folder.path_join(str(kept.name)))
	var anew := await loop()
	check(anew.get("state")=="saved" and anew.name==kept.name,"A deleted clip can be saved again: "+str(anew))
	check(Capture.saved_here("file://"+folder.path_join(str(anew.name)).uri_encode()) and not Capture.saved_here(video.local_uri),"A clip is told by its folder")
	# A film from a server has no file to read: the picture is the one on show. The folder may be gone meanwhile.
	var aside := folder+"-aside"
	check(DirAccess.rename_absolute(folder,aside)==OK and not DirAccess.dir_exists_absolute(folder),"The folder is gone")
	video.pc_exports.stamp = ""
	video.captures.name_rule = {}
	var shown := await shoot()
	check(shown.get("state")=="saved" and shown.get("directory")==folder and str(shown.name).begins_with(FILM+"_00-00-0") and str(shown.name).ends_with(".png"),"Picture on show, named by the film: "+str(shown))
	check(Image.load_from_file(folder.path_join(str(shown.name)))!=null and int(Capture.read_layout(folder.path_join(str(shown.name))).get("geometry",-1))==0,"and marked")
	video.pc_exports.bind(video)
	# The layout is read from the picture, whatever it is called and wherever it lies.
	var moved := OS.get_user_data_dir().path_join("renamed.png")
	DirAccess.copy_absolute(aside.path_join(str(ruled.name)),moved)
	check(int(Capture.read_layout(moved).get("geometry",-1))==0 and Capture.read_layout(moved).get("stereo_sbs",true)==false,"A renamed picture keeps its layout")
	var plain := OS.get_user_data_dir().path_join("plain.png")
	Image.create(8,8,false,Image.FORMAT_RGB8).save_png(plain)
	check(Capture.read_layout(plain).is_empty(),"Any other picture says nothing")
	# A clip makes the folder anew as well.
	DirAccess.remove_absolute(folder.path_join(str(shown.name)))
	check(DirAccess.remove_absolute(folder)==OK,"Gone again")
	var alone := await loop(300,900)
	check(alone.get("state")=="saved" and alone.directory==folder,"A clip makes the folder: "+str(alone))
	DirAccess.remove_absolute(folder.path_join(str(alone.name)))
	DirAccess.remove_absolute(folder)
	check(DirAccess.rename_absolute(aside,folder)==OK,"Put back")

## Only one eye of such a film reaches a picture, and one a clip unless the eyes take turns: the name and the mark say so.
func two_views(path: String) -> void:
	check(video.open_local(video_uri(path),path.get_file()),"Open "+path.get_file())
	check(await until(func(): return video.local_uri==video_uri(path) and not video.captures.frame().is_empty(),12),"It is on")
	video.pause_playback()
	await create_timer(0.8).timeout
	var kind := str(preload("res://pcvr/two_views.gd").found(video).get("kind",""))
	menu.setting_changed.emit("capture_name",{"parts":["kind","layout"],"gap":"-","text":""})
	var shot := await shoot()
	var image := Image.load_from_file(str(shot.get("directory","")).path_join(str(shot.get("name",""))))
	var mark := Capture.read_layout(str(shot.get("directory","")).path_join(str(shot.get("name",""))))
	video.pc_exports.stamp = ""
	var shown := await shoot()
	var pair := Capture.read_layout(str(shown.get("directory","")).path_join(str(shown.get("name",""))))
	check(str(shown.get("name")).begins_with("screenshot-Full-SBS") and pair.get("stereo_sbs")==true,kind+": both eyes in the picture on show: "+str(shown.get("name")))
	video.pc_exports.bind(video)
	# The clip of an MVC film cannot be written yet, whatever its name.
	var clip := await loop() if kind!="mvc" else {}
	print("PCVR_NAMES ",kind," stereo=",video.stereo_sbs," picture=",shot.get("name")," ",image.get_size() if image else Vector2i.ZERO," mark=",mark.get("stereo_sbs")," clip=",clip.get("name"))
	check(not kind.is_empty() and str(shot.get("name")).begins_with("screenshot-2D") and mark.get("stereo_sbs")==false,kind+": one eye in the picture")
	if clip.is_empty(): return
	check(str(clip.get("name")).begins_with("clip-FS3D" if kind=="fs3d" else "clip-2D"),kind+": the clip")
	var saved := str(clip.get("directory","")).path_join(str(clip.get("name","")))
	video.open_local(video_uri(saved),str(clip.get("name")))
	check(await until(func(): return video.local_uri==video_uri(saved) and not video.captures.frame().is_empty(),12),kind+": the clip opens")
	await create_timer(0.8).timeout
	check(video.stereo_sbs==(kind=="fs3d"),kind+": the clip is shown as it is, stereo=%s"%video.stereo_sbs)
	video.close_video()
	await create_timer(0.3).timeout

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://pcvr-names-test.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	menu = app.recent_menu
	page = menu.name_page
	video = app.video
	video.audio_muted = true
	check(video.open_local(video_uri(samples.path_join(FILM+".mp4")),FILM+".mp4"),"Open a film")
	check(await until(func(): return video._has_desktop_video() and not video.captures.frame().is_empty(),8),"The film is on")
	video.pause_playback()
	clean()
	for layout in ["classic","modern"]: await page_in(layout)
	menu.hide()
	await files()
	for path in OS.get_environment("THRU3D_TWO_VIEWS").split(";",false): await two_views(path)
	clean()
	print("PCVR_NAMES checks=",checks," ok=",not failed)
	app.queue_free()
	await process_frame
	quit(1 if failed else 0)

func video_uri(path: String) -> String: return "file://"+path.replace("\\","/").uri_encode()

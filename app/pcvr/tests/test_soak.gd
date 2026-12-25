extends SceneTree
## Long mixed use: films, jumps, effects, pictures, scenes and menus in a repeatable random order.
## Args: minutes, seed, then films and pictures. run_soak.py starts it and watches the process.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const PICTURES := ["jpg","jpeg","png","webp","heic","avif"]
var app: Node
var v: Node
var dice := RandomNumberGenerator.new()
var films: Array[String] = []
var pictures: Array[String] = []
var failures := 0
var done := {"films":0,"jumps":0,"effects":0,"pictures":0,"scenes":0}

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,seconds := 20.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not rule.call():
		if Time.get_ticks_msec()>=end: return false
		await process_frame
	return true

func check(ok: bool,label: String) -> bool:
	if not ok:
		failures += 1
		push_error("PCVR_SOAK "+label)
	return ok

func rest(low := 0.2,high := 1.5) -> void: await create_timer(dice.randf_range(low,high)).timeout

func film(path: String) -> void:
	app.photo_active = false
	if app.photo.panel.visible: app.photo.close_image()
	var uri: String = preload("res://scripts/environments/cinema_desktop_files.gd").video_uri(path)
	check(v.open_library(uri,path.get_file()),"open "+path.get_file())
	# Now and then the next one is asked for before this one shows.
	if dice.randf()<0.15:
		await rest(0.0,0.4)
		return
	if not check(await until(func(): return v._drawn_pts>=0 and not v._opening and not v._candidate),"shows "+path.get_file()): return
	done.films += 1
	for step in dice.randi_range(2,5):
		match dice.randi_range(0,6):
			0,1:
				var length: int = v.control.duration_ms
				if length<4000: continue
				var old: int = v._drawn_pts
				if v.seek_absolute(dice.randi_range(0,length-2000)):
					check(await until(func(): return v._drawn_pts!=old and not v.control.in_flight),"jump "+path.get_file())
					done.jumps += 1
			2:
				v.toggle_depth()
				done.effects += 1
			3:
				v.set_alpha(not v.alpha_requested)
				done.effects += 1
			4:
				v.toggle_play()
				await rest(0.1,0.6)
				if not v.requested_play: v.toggle_play()
			5: v.set_playback_speed([0.5,1.0,1.5,2.0][dice.randi_range(0,3)],false)
			6:
				app._show_recent_menu()
				await rest(0.2,0.8)
				app.recent_menu.dismiss()
		await rest()

func picture(path: String) -> void:
	v.close_video()
	app.photo_active = true
	var row := {"uri":path,"title":path.get_file(),"kind":"image"}
	app.photo.open_image(row.uri,row.title,[row])
	if not check(await until(func(): return not app.photo.loading and app.photo._texture!=null),"picture "+path.get_file()): return
	done.pictures += 1
	await rest()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var minutes := float(args[0])
	dice.seed = int(args[1])
	for path in args.slice(2):
		(pictures if path.get_extension().to_lower() in PICTURES else films).append(path.replace("\\","/"))
	app = Harness.new()
	app.settings_path = "user://pcvr-soak.cfg"
	root.add_child(app)
	current_scene = app
	v = app.video
	v.audio_muted = true
	v.default_auto_depth = false
	var end := Time.get_ticks_msec()+int(minutes*60000)
	var round := 0
	var scenes := ["cinema","magic_cottage","dark","christmas_cabin","private_beach"]
	while Time.get_ticks_msec()<end:
		round += 1
		app.background.select(scenes[round%scenes.size()])
		done.scenes += 1
		await rest(1.0,3.0)
		for i in 5: await film(films[dice.randi_range(0,films.size()-1)])
		if not pictures.is_empty(): await picture(pictures[dice.randi_range(0,pictures.size()-1)])
		app._close_current_media(false)
		app.photo_active = false
		app.background.select("dark")
		await create_timer(3.0).timeout
		print("PCVR_SOAK round=",round," failures=",failures," ",done," objects=",Performance.get_monitor(Performance.OBJECT_COUNT)," nodes=",Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			" orphans=",Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)," resources=",Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
			" static_mb=",int(Performance.get_monitor(Performance.MEMORY_STATIC)/1048576)," texture_mb=",int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)/1048576),
			" buffer_mb=",int(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)/1048576))
	print("PCVR_SOAK done rounds=",round," failures=",failures)
	app.queue_free()
	for i in 4: await process_frame
	quit(1 if failures else 0)

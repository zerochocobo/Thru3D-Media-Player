extends SceneTree
## Presses the buttons of every menu in a repeatable random order and looks for script errors.
## Args: minutes, seed, a folder of samples to copy, then "modern" for that layout. run_clicks.py starts it. Nothing outside the copy is
## listed, written or deleted, nothing is sent or received, and the PC's own volume stays as it is.
class Guard extends "res://pcvr/network.gd":
	var place := ""
	func _volumes() -> Array:
		return [{"id":place,"title":"Samples","container":true,"volume":true,"removable":false,"can_delete":false,"can_rename":false}]
	func media_dlna_discover() -> int: return 0
	func media_smb_discover() -> int: return 0
	func media_smb_connect(_raw: String) -> int: return 0
	func set_system_media_volume(_value: float,_show: bool) -> int: return 1
	func web_browser_navigate(_url: String) -> void: pass
	func web_browser_action(_command: String) -> void: pass

class Harness extends "res://pcvr/main.gd":
	var place := ""
	var asked_to_leave := 0
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	func _create_files() -> Node:
		var guard := Guard.new()
		guard.place = place
		return guard
	func _send_log(_origin: String,_report: Dictionary) -> void: pass
	func _finish_app(_restart: bool,_trial := false) -> bool:
		asked_to_leave += 1
		return false

## What reaches the network, other programs, the microphone or the headset is left out by its words.
const LEFT_OUT := "upload|download|report|send|restart|exit|quit|cast|receiv|record|microphone|web|browser|website|speed test|scan|discover|search network|add server|sign in|log ?in|connect|pc stream|moonlight|gallery|update|clone|headset"
var app: Node
var dice := RandomNumberGenerator.new()
var skip := RegEx.new()
var place := ""
var samples: Array[String] = []
var presses := 0
var seen := {}

func _initialize() -> void: run.call_deferred()

func said(menu: Node,button: Dictionary) -> String:
	var words := str(menu._tips.get(button.target,""))
	if is_instance_valid(button.node):
		for label in button.node.find_children("*","Label3D",true,false): words += " "+label.text
	return words.replace("\n"," ").strip_edges()

func menus() -> Array:
	return [app.recent_menu,app.video_menu,app.photo_menu,app.music_menu,app.scenery_menu,app.player_menu].filter(
		func(menu): return is_instance_valid(menu) and menu.visible and not menu._buttons.is_empty())

func press(menu: Node) -> void:
	var choices: Array = menu._buttons.filter(func(b): return b.enabled)
	if choices.is_empty(): return
	# What was pressed least comes first, so that rare pages are reached.
	choices.shuffle()
	var kind := str(menu.get_script().resource_path.get_file())
	choices.sort_custom(func(a,b): return seen.get(kind+said(menu,a)+str(a.target),0)<seen.get(kind+said(menu,b)+str(b.target),0))
	var button: Dictionary = choices[0 if dice.randf()<0.6 else dice.randi_range(0,choices.size()-1)]
	var words := said(menu,button)
	var key := kind+words+str(button.target)
	seen[key] = seen.get(key,0)+1
	if skip.search(words.to_lower()): return
	presses += 1
	print("PRESS ",presses," ",kind," ",button.target," ",words.left(70))
	menu._activate(button.target)

func start_something() -> void:
	match dice.randi_range(0,5):
		0,1: app._show_recent_menu()
		2: app._show_player_menu()
		_:
			var path := samples[dice.randi_range(0,samples.size()-1)]
			print("OPEN ",path.get_file())
			app._show_recent_menu()
			app.recent_menu.chosen.emit("file://"+path.uri_encode(),path.get_file())

func run() -> void:
	var args := OS.get_cmdline_user_args()
	dice.seed = int(args[1])
	seed(int(args[1]))
	skip.compile(LEFT_OUT)
	place = args[2].replace("\\","/")
	for file in DirAccess.get_files_at(place): samples.append(place.path_join(file))
	app = Harness.new()
	app.place = place
	app.settings_path = "user://pcvr-clicks.cfg"
	var settings := ConfigFile.new()
	settings.set_value("ui","language","en")
	if args.size()>3: settings.set_value("ui","layout",args[3])
	settings.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	for link in app.recent_menu.cast_requested.get_connections(): app.recent_menu.cast_requested.disconnect(link.callable)
	for link in app.player_menu.cast_requested.get_connections(): app.player_menu.cast_requested.disconnect(link.callable)
	app.video.audio_muted = true
	var end := Time.get_ticks_msec()+int(float(args[0])*60000)
	while Time.get_ticks_msec()<end:
		var open := menus()
		if open.is_empty() or dice.randf()<0.03: start_something()
		else: press(open[dice.randi_range(0,open.size()-1)])
		for i in dice.randi_range(1,4): await process_frame
		if dice.randf()<0.05: await create_timer(dice.randf_range(0.2,1.2)).timeout
	print("PCVR_CLICKS presses=",presses," different=",seen.size()," asked_to_leave=",app.asked_to_leave," language=",preload("res://scripts/i18n.gd").language)
	app.queue_free()
	for i in 4: await process_frame
	quit()

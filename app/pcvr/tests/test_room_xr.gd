extends SceneTree
## The key colour in the images an OpenXR runtime really receives. Needs a runtime with no camera:
## tests/pcvr/openxr_stand_in.py builds one without a headset and counts the pixels it is handed.
class Player extends "res://pcvr/main.gd":
	func _head_pose() -> Variant: return xr_camera.global_transform if xr_camera else null
	func _pc_present() -> bool: return true

var failed := false
var checks := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

# The last line of the runtime's own count: [green left, green right, clear left, clear right].
func handed() -> Array:
	var text := FileAccess.get_file_as_string(OS.get_environment("THRU3D_XR_LOG")).strip_edges()
	if text.is_empty(): return []
	var line := text.get_slice("\n",text.count("\n"))
	print("PCVR_ROOM handed ",line)
	return Array((line.get_slice("green=",1).get_slice(" ",0)+","+line.get_slice("clear=",1).get_slice(" ",0)).split(",")).map(func(part): return float(part))

func frames(count: int) -> void:
	for i in count: await process_frame

func run() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if not xr or not xr.is_initialized():
		print("PCVR_TEST no runtime"); quit(2); return
	var blends := OS.get_environment("THRU3D_XR_BLEND")=="alpha"
	var app := Player.new()
	app.settings_path = "user://pcvr-room-xr.cfg"
	# As an earlier version left it, where it only meant a dark surround.
	var before := ConfigFile.new()
	before.set_value("alpha","keep_background",false)
	before.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	for i in 600:
		await process_frame
		if app.display.session_state=="session_focussed" and i>=120: break
	check(root.use_xr and app.display.session_state=="session_focussed","The session runs, not "+str(app.display.session_state))
	check((app.key_room==null)==blends,"The key room stands in only where the runtime cannot blend")
	check(app.display.supports_passthrough(),"Passthrough is offered")
	var seen := handed()
	check(seen.size()==4 and seen[0]<0.01 and seen[1]<0.01 and seen[2]<0.01,"The scene is handed over as it is")
	app._on_session_control("temporary_passthrough")
	await frames(20)
	var room: Node = app.key_room
	if room: check(room.hint==null,"No word before pictures are taken")
	await frames(60)
	seen = handed()
	if blends:
		check(app.display.applied_passthrough and seen[0]<0.01 and seen[2]>0.2,"A runtime that blends gets the clear picture itself")
	else:
		check(app.display.applied_passthrough and room.shown and room._painted>30,"The painter is asked every frame")
		check(seen[0]>0.2 and seen[1]>0.2 and seen[2]<0.001 and seen[3]<0.001,"Both eyes are handed over with the room in the key colour")
		check(room.hint!=null,"The key colour says what to do")
		check(app._alpha_keep_background(),"An earlier version's choice of no background is asked for anew")
	app._on_session_control("temporary_passthrough")
	await frames(40)
	seen = handed()
	check(not app.display.applied_passthrough and seen[0]<0.01 and seen[2]<0.01,"The scene comes back")
	if room:
		app._on_session_control("temporary_passthrough")
		await frames(10)
		room._lose("test")
		await frames(40)
		seen = handed()
		check(not app.temporary_passthrough and not app.display.supports_passthrough() and seen[0]<0.01 and seen[2]<0.01,"A painter that gives up leaves the scene, not an empty world")
	print("PCVR_TEST checks=",checks," failed=",failed)
	app.queue_free()
	await frames(5)
	quit(1 if failed else 0)

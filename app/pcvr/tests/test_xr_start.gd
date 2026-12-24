extends SceneTree
## Why no headset picture came up: the reason, the words for it in every language, and another try.
const XrStart := preload("res://pcvr/xr_start.gd")
const Text := preload("res://scripts/i18n.gd")
var checks := 0
var failed := false

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_XR_START "+label)

func _initialize() -> void: run.call_deferred()

func manifest(file: String,body: String) -> String:
	var path := ProjectSettings.globalize_path("user://"+file)
	var out := FileAccess.open(path,FileAccess.WRITE)
	out.store_string(body)
	out.close()
	return path

func run() -> void:
	# As installed on real PCs.
	check(XrStart.runtime_name(manifest("steamxr_win64.json",'{"runtime":{"library_path":"bin\\\\vrclient_x64.dll","name":"SteamVR"}}'))=="SteamVR","SteamVR")
	check(XrStart.runtime_name(manifest("oculus_openxr_64.json",'{"runtime":{"name":"Oculus OpenXR"}}'))=="Meta Horizon Link","Meta")
	check(XrStart.runtime_name(manifest("virtualdesktop-openxr.json",'{"runtime":{"name":"VirtualDesktopXR (Bundled)"}}'))=="Virtual Desktop","Virtual Desktop")
	check(XrStart.runtime_name(manifest("other.json",'{"runtime":{"name":"Varjo"}}'))=="Varjo","Any other by its own name")
	check(XrStart.runtime_name(manifest("nameless.json",'{"runtime":[]}'))=="nameless" and XrStart.runtime_name(manifest("list.json","[1]"))=="list","A manifest without a name")
	check(XrStart.runtime_name("")=="" and XrStart.runtime_name("C:/no/such/runtime.json")=="","No runtime")
	# Lines of Godot 4.7.2 with SteamVR, Virtual Desktop and a manifest that is gone.
	check(XrStart.cause("OpenXR: Failed to get system for our form factor [ XR_ERROR_FORM_FACTOR_UNAVAILABLE ]","Virtual Desktop")=="no_headset","No headset")
	check(XrStart.cause("ERROR: Failed to create XR instance [Error code -2].","SteamVR")=="not_ready","No instance")
	check(XrStart.cause("ERROR: OpenXR: Failed to enumerate number of extension properties","SteamVR")=="no_runtime","Runtime cannot be loaded")
	check(XrStart.cause("","")=="no_runtime" and XrStart.cause("","SteamVR")=="not_ready","Nothing in the log")
	check(XrStart.cause("OpenXR: Failed to create session [ XR_ERROR_GRAPHICS_DEVICE_INVALID ]","SteamVR")=="no_picture","No session")

	check(not XrStart.tried("Godot Engine v4.7.2\nOpenGL API 3.3.0") and not XrStart.tried(""),"OpenXR turned off")
	check(XrStart.tried("WARNING: OpenXR was requested but failed to start."),"OpenXR failed")

	var previous: String = Text.choice
	var cases := [["no_headset","Meta Horizon Link",""],["not_ready","SteamVR","used"],["no_picture","SteamVR",""],["no_runtime","",""],["no_headset","Virtual Desktop","blocked"],["ended","SteamVR",""]]
	for language in Text.ids():
		Text.use(language)
		for item in cases:
			var words := XrStart.message(item[0],item[1],item[2])
			check(words.size()==2 and not words[0].contains("%") and not words[1].contains("%"),"Words %s %s"%[language,item])
			check(item[1].is_empty() or item[0] in ["ended"] or item[2]=="blocked" or words[0].contains(item[1]),"Names the software %s %s"%[language,item])
			var page := XrStart.new()
			root.add_child(page)
			page.show_failure("XR_INITIALIZATION_FAILED",item[0],item[1],item[2],false)
			await process_frame
			await process_frame
			var column: Control = page.get_child(1).get_child(0)
			check(column.size.x<=680 and column.size.y<=385,"Fits %s %s %s"%[language,item,column.size])
			check(page.button.has_focus(),"Enter tries again")
			if OS.get_environment("THRU3D_XR_START_SHOTS")!="":
				RenderingServer.force_draw() # nothing moves here, so no frame would come by itself
				root.get_texture().get_image().save_png(OS.get_environment("THRU3D_XR_START_SHOTS").path_join("%s-%s-%s.png"%[language,item[0],item[2]]))
			page.free()
	Text.use(previous)
	check(not FileAccess.file_exists(XrStart.WAITING),"Nothing waits after a session that closes by itself")

	var tries := [0,0]
	var page := XrStart.new()
	page.retry.connect(func(): tries[0] += 1)
	page.leave.connect(func(): tries[1] += 1)
	root.add_child(page)
	page.show_failure("XR_INITIALIZATION_FAILED","no_headset","SteamVR","",true)
	check(FileAccess.file_exists(XrStart.WAITING),"Waits for an answer")
	await create_timer(1.2).timeout
	check(tries==[0,0],"Stays")
	page.button.pressed.emit()
	check(tries==[1,0],"Retry button")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(XrStart.WAITING))
	await create_timer(1.6).timeout
	check(tries==[2,0],"Started a second time: tries once more")
	page.free()
	page = XrStart.new()
	root.add_child(page)
	page.show_failure("XR_INITIALIZATION_FAILED","no_headset","SteamVR","",true)
	page.free()
	check(not FileAccess.file_exists(XrStart.WAITING),"Leaves nothing behind")
	print("PCVR_TEST checks=%d failed=%s"%[checks,failed])
	quit(1 if failed else 0)

extends SceneTree
## Several files at once, with the menu's own buttons and real files: Delete has to be held and can be stopped between
## two files. This computer's files go to the Recycle Bin, a share's into its folder of deleted ones.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Press := preload("res://tests/hold_press.gd")
const Store := preload("res://pcvr/move_store.gd")
const FILES := 8
var checks := 0
var failures := 0
var app: Node
var menu: Node

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SELECT "+label)

func until(rule: Callable,limit := 20000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func fill(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder.path_join("Season"))
	FileAccess.open(folder.path_join("Season/kept.mp4"),FileAccess.WRITE).store_string("kept")
	for i in FILES: FileAccess.open(folder.path_join("%d 片.mp4"%i),FileAccess.WRITE).store_string("film %d"%i)

func left(folder: String) -> int: return DirAccess.get_files_at(folder).size()

## Ticks everything and opens the question.
func ask(where: String) -> void:
	var actions: RefCounted = menu.file_actions
	menu.refresh()
	for row in menu.rows:
		if row.has("container") or row.get("folder",false): continue
		actions.toggle(row)
		break
	actions.action(actions.SELECT_ALL)
	var files: int = menu.rows.filter(func(row): return not row.has("container")).size()
	check(actions.selection.size()==files and files>1,where+": every file is ticked and the folder is not, "+str(actions.selection.size()))
	actions.action(actions.DELETE_FILE)
	await until(func(): return actions.plan_ready)
	check(actions.modal=="delete" and actions.several(),where+": asked first")

func batch(folder: String,where: String,share: bool) -> void:
	var actions: RefCounted = menu.file_actions
	actions.set_enabled(true)
	await ask(where)
	var target: int = actions.TRASH if share else actions.CONFIRM
	check(menu._buttons.any(func(button): return button.target==actions.TRASH)==share,where+": only a share offers its folder of deleted files")
	check(Press.on(menu,target,0.8) and not actions.batch_running and left(folder)==FILES,where+": a short press deletes nothing")
	check(Press.on(menu,target) and actions.batch_running,where+": two seconds start it")
	# Stopped as soon as the first one is gone.
	await until(func(): return actions.batch_done>=1 or not actions.batch_running)
	actions.action(actions.CANCEL)
	check(await until(func(): return not actions.batch_running),where+": it stops")
	var kept := left(folder)
	check(kept>0 and kept<FILES,where+": stopped on the way, kept %d"%kept)
	check(await until(func(): return menu.rows.size()==kept+1),where+": the list shows what is left, %d"%menu.rows.size())
	actions.reset()
	actions.set_enabled(true)
	await ask(where+", the rest")
	check(Press.on(menu,target),where+": held again")
	check(await until(func(): return left(folder)==0),where+": the rest goes, kept %d %s"%[left(folder),menu.status])
	await until(func(): return not actions.batch_running)
	check(FileAccess.get_file_as_string(folder.path_join("Season/kept.mp4"))=="kept",where+": the folder is untouched")
	actions.reset()

func powershell(script: String) -> String:
	var out := []
	OS.execute("powershell.exe",["-NoProfile","-EncodedCommand",Marshalls.raw_to_base64(("$ProgressPreference='SilentlyContinue';"+script).to_utf16_buffer())],out)
	return str(out[0]).strip_edges() if out else ""

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var base := ProjectSettings.globalize_path("user://select-%d"%Time.get_ticks_usec())
	var here := base.path_join("disk")
	var there := base.path_join("share")
	fill(here)
	fill(there)
	await create_timer(1.1).timeout
	app = Harness.new()
	app.settings_path = "user://select.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	menu = app.recent_menu
	menu.visible = true
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":here,"title":"disk"}])
	menu._load_section()
	if await until(func(): return menu.rows.size()==FILES+1): await batch(here,"This PC",false)
	else: check(false,"This PC is listed: %d"%menu.rows.size())
	# Only this test's own files, by where they came from; they are then taken out of the bin.
	var binned := powershell("$bin=(New-Object -ComObject Shell.Application).Namespace(10);$mine=@($bin.Items()|?{$_.ExtendedProperty('System.Recycle.DeletedFrom') -eq '%s'});$mine.Count;$mine|%%{$i=[IO.Path]::GetDirectoryName($_.Path)+'\\$I'+[IO.Path]::GetFileName($_.Path).Substring(2);Remove-Item -LiteralPath $_.Path -Force;Remove-Item -LiteralPath $i -Force}"%here.replace("/","\\"))
	check(binned==str(FILES),"All of them can be restored from the Recycle Bin: "+binned)
	var share := "localhost/"+base.left(1)+"$"
	if DirAccess.dir_exists_absolute("//"+share+base.substr(2)):
		app.video.sources._saved["near"] = {"id":"near","kind":"smb","name":"near","host":share,"user":"","password":""}
		menu.section = menu.Section.SMB
		menu._smb_server = "near"
		menu._smb_path = there.substr(3)
		menu._smb_entries = []
		menu._request("smb_browse",menu._browse_smb("near",menu._smb_path))
		menu.refresh()
		if await until(func(): return menu.rows.size()==FILES+1): await batch(there,"A share",true)
		else: check(false,"A share is listed: %d %s"%[menu.rows.size(),menu.status])
		var bin := there.path_join(Store.BIN)
		var moved := []
		for name in DirAccess.get_directories_at(bin): for file in DirAccess.get_files_at(bin.path_join(name)): moved.append(file)
		moved.append_array(DirAccess.get_files_at(bin))
		check(moved.filter(func(name): return name.ends_with(".mp4")).size()==FILES,"All of them lie in the share's own folder: "+str(moved))
	else: print("PCVR_SELECT SKIP a share: this computer shares nothing")
	app.queue_free()
	for i in 4: await process_frame
	clear(base)
	print("PCVR_SELECT checks=",checks," failures=",failures)
	quit(1 if failures else 0)

## This run's own folder, made above.
func clear(path: String) -> void:
	var folder := DirAccess.open(path)
	if folder==null: return
	folder.include_hidden = true
	for name in folder.get_files(): DirAccess.remove_absolute(path.path_join(name))
	for name in folder.get_directories():
		if not folder.is_link(name): clear(path.path_join(name))
	DirAccess.remove_absolute(path)

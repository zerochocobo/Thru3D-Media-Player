extends SceneTree
## A folder mounted as a drive, such as CloudDrive2's: Windows has no number and no path for its files, so they go by
## date and size, and only to be read. THRU3D_PCVR_TEST_MOUNTED names a film on one. That film is read, never changed.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Tasks := preload("res://pcvr/film_tasks.gd")
const Thumbnail := preload("res://pcvr/local_thumbnail.gd")
var count := 0
var failed := 0

func check(ok: bool,label: String) -> void:
	count += 1
	if not ok:
		failed += 1
		push_error("PCVR_MOUNTED "+label)

func _initialize() -> void: run.call_deferred()

func wait_for(test: Callable,ms := 15000) -> bool:
	var end := Time.get_ticks_msec()+ms
	while not test.call() and Time.get_ticks_msec()<end: await process_frame
	return test.call()

func uri_of(path: String) -> String: return "file://"+path.replace("\\","/").uri_encode()

func picture(path: String) -> Dictionary:
	var maker := Thumbnail.new()
	var began := Time.get_ticks_msec()
	var id := maker.start(JSON.stringify({"uri":uri_of(path),"kind":"video","sample_limit":1}))
	var state := {}
	while id>0 and Time.get_ticks_msec()-began<9000:
		state = JSON.parse_string(maker.poll(id))
		if state.get("state")!="reading": break
		await process_frame
	state.ms = Time.get_ticks_msec()-began
	state.bytes = maker.take(id).size()
	maker.shutdown()
	return state

func logged(event: String) -> Array:
	var found := []
	var file := FileAccess.open(preload("res://scripts/diagnostic_log.gd").path,FileAccess.READ)
	while file and not file.eof_reached():
		var line := file.get_line()
		var row: Variant = null if line.is_empty() else JSON.parse_string(line)
		if row is Dictionary and row.get("event")==event: found.append(row.details)
	return found

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var client: Object = ClassDB.instantiate("PcvrStorage")
	var folder := OS.get_user_data_dir().path_join("mounted-"+Crypto.new().generate_random_bytes(8).hex_encode())
	DirAccess.make_dir_recursive_absolute(folder.path_join("other"))
	var film := folder.path_join("secret-name.mp4")
	check(DirAccess.copy_absolute(args[0],film)==OK,"Prepare a film")
	var strict: String = client.file_stamp(film)
	var told: Dictionary = client.read_identity(film)
	check(strict.length()==56 and told.get("stamp")==strict and not told.has("mounted"),"A film on a disk is known as before "+str(told))
	var none: Dictionary = client.read_identity(folder.path_join("none.mp4"))
	check(not none.has("stamp") and none.get("why")=="open" and none.get("code")==2,"A film that is not there "+str(none))
	check(not client.read_identity(folder).has("stamp"),"A folder is no film")

	# What a mounted drive's film goes by opens nothing that writes.
	var loose := Tasks.MOUNTED+strict.substr(24)
	var sha := FileAccess.get_sha256(film)
	check(loose.length()==56 and loose!=strict,"The two differ")
	check(not client.rename_file(film,loose,"renamed.mp4"),"No renaming")
	check(not client.move_file(film,loose,folder.path_join("other"),"secret-name.mp4"),"No moving")
	check(client.recycle_file(film,loose)=="changed","No recycling")
	check(client.save_subtitle(film,loose,"en","1".to_utf8_buffer())=="export_changed","No file beside it")
	for stamp in [loose,strict]: check(client.add_subtitle(film,stamp,"en","1".to_utf8_buffer()).error=="export_changed","A disk's film has its own way of saving")
	check(FileAccess.get_sha256(film)==sha and DirAccess.get_files_at(folder).size()==1 and DirAccess.get_files_at(folder.path_join("other")).is_empty(),"Nothing was touched")

	var app := Harness.new()
	app.settings_path = "user://mounted.cfg"
	root.add_child(app)
	current_scene = app
	for i in 3: await process_frame
	var tasks: RefCounted = app.subtitle_tasks
	tasks.mode = "original"
	var output := []
	OS.execute("cmd.exe",["/c","mklink","/H",folder.path_join("twice.mp4").replace("/","\\"),film.replace("/","\\")],output,true)
	var twice := folder.path_join("twice.mp4")
	var linked: Dictionary = client.read_identity(twice)
	check(not linked.has("stamp") and linked.get("why")=="links" and linked.get("code")==2,"A file with two names stays refused "+str(linked))
	check(not tasks.enqueue_file(uri_of(twice),"secret-name") and tasks.report.get("add_error")=="source_unavailable","It is not added")
	var refused: Array = logged("pcvr_film_refused")
	check(refused.size()==1 and refused[0].why=="links" and refused[0].file_type=="mp4" and refused[0].source_type=="file","The log says why "+str(refused))
	# A share that is not there is not asked again: that would hold the picture up.
	app.video.sources._saved["far"] = {"id":"far","kind":"smb","provider":"smb","name":"Far","host":"203.0.113.9/films","user":"","password":""}
	var asked := Time.get_ticks_msec()
	check(not tasks.enqueue_file("smb://far/secret-name.mp4","secret-name"),"A film of an unlisted share is not added")
	refused = logged("pcvr_film_refused")
	check(refused.size()==2 and refused[1].why=="share" and refused[1].source_type=="smb" and Time.get_ticks_msec()-asked<500,"Said at once "+str([refused,Time.get_ticks_msec()-asked]))
	app.video.sources._saved.erase("far")
	check((await picture(twice)).get("state")=="failed" and logged("pcvr_thumbnail_failed").any(func(row): return row.why=="links"),"And why there is no picture")
	check((await picture(twice)).get("state")=="failed" and logged("pcvr_thumbnail_failed").filter(func(row): return row.why=="links").size()==1,"Once")
	DirAccess.remove_absolute(twice)
	var usual := await picture(film)
	check(usual.get("state")=="ready" and not usual.has("patience"),"A disk's film keeps its picture and its time")

	# A finished job that goes by such a stamp, on a disk.
	var job := {"uri":uri_of(film),"stamp":loose,"state":"complete","language":"en","target":"","backend":"moonshine","id":"0",
		"media":"","title":"Film","persistent":false,"progress":100,"savable":true}
	app.video.sources.media_file_management_enabled(true)
	tasks.jobs.append(job)
	tasks.transient["0"] = [{"a":0.0,"b":1.5,"text":"hello there"}]
	check(await save(tasks,job)=="export_changed" and DirAccess.get_files_at(folder).size()==1,"Nothing is saved beside it "+str(job.save_error))
	var unsaved := logged("pcvr_film_not_saved")
	check(unsaved.size()==1 and unsaved[0].reason=="export_changed" and unsaved[0].mounted and unsaved[0].has("code"),"And that is logged once "+str(unsaved))
	tasks.transient.erase("0")
	tasks.jobs.erase(job)
	app.video.sources.media_file_management_enabled(false)

	var mounted := OS.get_environment("THRU3D_PCVR_TEST_MOUNTED").replace("\\","/")
	if not mounted.is_empty(): await check_drive(app,tasks,client,mounted)
	var writable := OS.get_environment("THRU3D_PCVR_TEST_WRITABLE").replace("\\","/")
	if not writable.is_empty(): await check_saving(app,tasks,client,writable)
	var log_text := FileAccess.get_file_as_string(preload("res://scripts/diagnostic_log.gd").path)
	check(not log_text.contains("secret-name") and not log_text.contains("twice") and (mounted.is_empty() or not log_text.contains(mounted.get_file())),"No name is logged")
	for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder.path_join("other"))
	DirAccess.remove_absolute(folder)
	app.queue_free()
	for i in 3: await process_frame
	print("PCVR_MOUNTED checks=",count," failures=",failed," drive=",not mounted.is_empty()," writable=",not writable.is_empty())
	quit(1 if failed else 0)

func save(tasks: RefCounted,job: Dictionary) -> String:
	tasks.command({"operation":"save","id":job.id})
	return str(job.save_error) if await wait_for(func(): return not job.get("saving",false),15000) else "timeout"

## Writes. Only for a drive that the test itself mounted, see tools/pcvr/test_mounted_drive.py: its folder holds the file MARK.
const MARK := "thru3d-test-drive.txt"
func check_saving(app: Node,tasks: RefCounted,client: Object,film: String) -> void:
	var folder := film.get_base_dir()
	check(FileAccess.file_exists(folder.path_join(MARK)),"A drive made for this test")
	if not FileAccess.file_exists(folder.path_join(MARK)): return
	var stamp: String = client.read_identity(film).get("stamp","")
	check(stamp.begins_with(Tasks.MOUNTED) and stamp.length()==56 and client.file_stamp(film).is_empty(),"It counts as mounted")
	var list := func() -> PackedStringArray: return DirAccess.get_files_at(folder)
	var text := func(name: String) -> String: return FileAccess.get_file_as_string(folder.path_join(name))
	var before: PackedStringArray = list.call()
	var stem := film.get_file().get_basename()
	var sha := FileAccess.get_sha256(film)
	var job := {"uri":uri_of(film),"stamp":stamp,"state":"complete","language":"en","target":"zh","backend":"moonshine","id":"w",
		"media":"","title":"Film","persistent":false,"progress":100,"savable":true}
	tasks.jobs.append(job)
	tasks.transient["w"] = [{"a":0.0,"b":1.5,"text":"hello there","translation":"你好"}]
	app.video.sources.media_file_management_enabled(false)
	check(await save(tasks,job)=="export_disabled" and list.call()==before,"Not while files may not be changed")
	app.video.sources.media_file_management_enabled(true)
	if OS.get_environment("THRU3D_PCVR_TEST_PROTECTED")=="1":
		check(await save(tasks,job)=="export_denied" and list.call()==before,"A drive that takes no files says so "+str(job.save_error))
		var last: Dictionary = logged("pcvr_film_not_saved").back()
		check(last.reason=="export_denied" and last.mounted and last.code>0,"With what Windows said "+str(last))
	else:
		check(await save(tasks,job)=="" and list.call().size()==before.size()+2,"Two new files "+str([job.save_error,list.call()]))
		check("hello there" in text.call(stem+".en.srt") and "你好" in text.call(stem+".zh.srt") and job.saved==stem+".en.srt, "+stem+".zh.srt","With the words, and named "+str(job.get("saved","")))
		check(await save(tasks,job)=="" and list.call().size()==before.size()+2,"The same text is not saved twice")
		job.exports = {}
		check(await save(tasks,job)=="" and list.call().size()==before.size()+2,"Nor when it was not noted down")
		# Another file has the name by now.
		var other := FileAccess.open(folder.path_join(stem+".en.srt"),FileAccess.WRITE)
		other.store_string("someone else's")
		other.close()
		check(await save(tasks,job)=="" and list.call().size()==before.size()+3 and text.call(stem+".en.srt")=="someone else's","A file that is there is left alone "+str(list.call()))
		var dated := RegEx.create_from_string("^"+stem+"\\.\\d{8}-\\d{6}\\.en\\.srt$")
		check(Array(list.call()).any(func(name): return dated.search(name)!=null and "hello there" in text.call(name)) and dated.search(job.saved.get_slice(", ",0))!=null,"The new one has the time in its name "+str(job.saved))
		var data := "1".to_utf8_buffer()
		var now: PackedStringArray = list.call()
		check(client.add_subtitle(film,stamp,"en",data).error=="export_exists" and text.call(stem+".en.srt")=="someone else's","A taken name is refused")
		for bad in ["","../en","a/b","en:x","e.n","2026123x-101010.en","20261231-101010.","averylonglanguagename-x"]:
			check(client.add_subtitle(film,stamp,bad,data).error=="export_source","No such name: "+bad)
		check(client.add_subtitle(film,Tasks.MOUNTED+"0".repeat(32),"fr",data).error=="export_changed","Nor beside another film")
		check(client.add_subtitle(folder.path_join("none.mp4"),stamp,"fr",data).error=="export_changed","Nor beside none")
		check(client.add_subtitle(film,stamp,"fr",PackedByteArray()).error=="export_source","Nor an empty one")
		for name in [film.get_file(),stem+".en.srt"]:
			var path := folder.path_join(name)
			var known: String = client.read_identity(path).get("stamp","")
			check(client.save_subtitle(path,known,"fr",data)=="export_changed" and not client.rename_file(path,known,"renamed.srt") \
				and not client.move_file(path,known,folder.get_base_dir(),name) and client.recycle_file(path,known)=="changed","Still not to be replaced, renamed, moved or recycled: "+name.get_extension())
		check(list.call()==now and FileAccess.get_sha256(film)==sha,"Nothing else changed")
	var menu: Node = app.recent_menu
	menu.visible = true
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":folder,"title":"Drive"}])
	menu._load_section()
	check(await wait_for(func(): return menu.rows.any(func(row): return row.get("kind")=="video"),15000),"The folder is listed")
	check(menu.rows.all(func(row): return not row.get("can_delete",false) and not row.get("can_rename",false)),"No row there can be deleted or renamed")
	menu.visible = false
	tasks.jobs.erase(job)
	tasks.transient.erase("w")
	app.video.sources.media_file_management_enabled(false)

## Reading only. Prints no name and none of the words that are heard.
func check_drive(app: Node,tasks: RefCounted,client: Object,film: String) -> void:
	check(client.file_stamp(film).is_empty(),"The drive gives no strict stamp")
	var told: Dictionary = client.read_identity(film)
	check(told.get("mounted",false) and str(told.get("stamp","")).begins_with(Tasks.MOUNTED) and str(told.stamp).length()==56,"It is known by date and size, code "+str(told.get("code")))
	check(client.read_identity(film).get("stamp")==told.get("stamp"),"And stays the same")
	var shown := await picture(film)
	print("PCVR_MOUNTED picture ",shown.get("state")," ms=",shown.ms," bytes=",shown.bytes," reason=",shown.get("reason",""))
	check(shown.get("state")=="ready" and shown.bytes>0 and shown.get("patience")==Thumbnail.MOUNTED_PATIENCE,"Its picture")
	await check_list(app,film)
	check(tasks.enqueue_file(uri_of(film),"Film"),"Its film is added")
	if tasks.jobs.is_empty(): return
	var job: Dictionary = tasks.jobs.back()
	var began := Time.get_ticks_msec()
	await wait_for(func(): return job.state in ["complete","error"] or int(job.progress)>=2,55000)
	print("PCVR_MOUNTED film ",job.state," progress=",job.progress," cues=",tasks.cues.size()," ms=",Time.get_ticks_msec()-began," reason=",job.get("reason",""))
	check(job.state=="complete" or int(job.progress)>=2 or job.get("reason","")=="source_incomplete","It is listened to")
	tasks.command({"operation":"cancel","id":job.id})
	tasks.command({"operation":"remove","id":job.id})

## The way a viewer sees it: the folder in the library, with its pictures and without any means to change a file.
func check_list(app: Node,film: String) -> void:
	var menu: Node = app.recent_menu
	var thumbs := preload("res://scripts/thumbnail_cache.gd")
	app.video.sources.media_file_management_enabled(true)
	menu.visible = true
	menu.section = menu.Section.LOCAL
	menu.thumbnail_prefetch.configure(true,12,false,false,false)
	menu._local_stack.assign([{"id":film.get_base_dir(),"title":"Drive"}])
	menu._load_section()
	var films := func() -> Array: return menu.rows.filter(func(row): return row.get("kind")=="video")
	check(await wait_for(func(): return not films.call().is_empty(),20000),"The folder is listed")
	var began := Time.get_ticks_msec()
	var pictured := func() -> int: return films.call().filter(func(row): return thumbs.texture(str(row.get("uri","")))!=null).size()
	await wait_for(func(): return pictured.call()>=mini(films.call().size(),4),25000)
	print("PCVR_MOUNTED list films=",films.call().size()," pictures=",pictured.call()," ms=",Time.get_ticks_msec()-began)
	check(pictured.call()>0,"Pictures in the list "+str(menu.thumbnail_prefetch._blocked_reason()))
	check(films.call().all(func(row): return not row.get("can_delete",false) and not row.get("can_rename",false)),"Nothing there can be deleted or renamed, even with file management on")
	menu.visible = false
	app.video.sources.media_file_management_enabled(false)

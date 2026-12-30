extends SceneTree
# The flat media library: first folders, background loading, live progress,
# covers, changes on disk, deleting and renaming. Uses new files only.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Index := preload("res://pcvr/local_index.gd")
class TestIndex extends "res://pcvr/local_index.gd":
	var folder := ""
	func _init() -> void: path = "user://pcvr-library-test.json" # never the real index
	func usual_folder(_kind: int) -> String: return folder

const SAVED := "user://pcvr-library-test.json"

var checks := 0
var failures := 0
var menu: Node
var files: Node
var events := []
var where := ""

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_LIBRARY "+label)

func _initialize() -> void:
	run.call_deferred()

func until(rule: Callable,limit := 8000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func store(rows: Array,built: int,automatic: bool) -> void:
	var file := FileAccess.open(SAVED,FileAccess.WRITE)
	file.store_string(JSON.stringify({"roots":[{"path":where,"name":"Library"}],"entries":rows,"built":built,"automatic":automatic}))
	file.close()

func names() -> Array: return menu._local_entries.map(func(row): return row.title)

func answer(id: int) -> Dictionary:
	var found := [{}]
	var take := func(ticket: int,payload: String):
		if ticket==id: found[0] = JSON.parse_string(payload)
	files.media_list.connect(take)
	await until(func(): return not found[0].is_empty())
	files.media_list.disconnect(take)
	return found[0]

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-library-test.cfg"
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	menu = app.recent_menu
	files = menu.platform
	var formats := preload("res://pcvr/local_shelf.gd").kinds()
	for name in ["Vol 2.CBZ", "Vol 10.cbr"]:
		check(files.library_kind(name) == "book" and formats.get(name.get_extension().to_lower()) == "archive", "Local comic book and scanner input: " + name)
	for name in ["notes.zip", "stuff.rar", "files.7z"]:
		check(files.library_kind(name) == files.media_kind(name) and not formats.has(name.get_extension()), "Ordinary archives keep their original handling: " + name)
	files.set_playback_privacy("local",false)
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var folder := samples.get_base_dir().path_join("library-%d"%OS.get_process_id())
	where = folder
	DirAccess.make_dir_recursive_absolute(folder.path_join("sub"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),folder.path_join("Movie one.mp4"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),folder.path_join("sub/第二部 [4K].mp4"))
	DirAccess.copy_absolute(samples.path_join("pcvr-photo.png"),folder.path_join("sub/photo.png"))
	files.media_list.connect(func(_id: int,payload: String):
		var event: Variant = JSON.parse_string(payload)
		if event is Dictionary and str(event.get("state","")).begins_with("local_scan"): events.append(event))

	files._index.shutdown()
	var index := TestIndex.new()
	index.folder = folder
	files._index = index
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVED))
	index.setup(files)
	menu._activate(menu.NAV_BASE+menu.Section.LOCAL)
	menu.local_library.open()
	check(await until(func(): return menu._local_entries.size()==3),"First visit scans the usual folders "+str(names()))
	check(index.roots.size()==1 and events.any(func(e): return e.state=="local_scan_end" and e.outcome=="done" and not e.quiet),"First scan is visible")
	var movie: Array = menu._local_entries.filter(func(row): return row.title=="Movie one.mp4")
	check(movie.size()==1 and movie[0].can_delete and movie[0].can_rename and not movie[0].has("_stamp"),"Rows can be managed")
	var thumbs := preload("res://scripts/thumbnail_cache.gd")
	menu.thumbnail_prefetch.configure(true,12,false,false,false) # a desktop window has no headset frame rate
	var pictured := await until(func(): return menu.rows.any(func(row): return thumbs.texture(str(row.get("uri","")))!=null),20000)
	check(pictured,"Covers appear in the library "+str([menu.thumbnail_prefetch._blocked_reason(),menu.thumbnail_prefetch._visible_choices().size(),menu.thumbnail_prefetch.budget.reason]))

	# A file copied in and one removed, both outside the player.
	events.clear()
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),folder.path_join("added.mp4"))
	DirAccess.remove_absolute(folder.path_join("sub/photo.png"))
	index.checked = -Index.CHECK_MS
	menu.local_library.open()
	check(await until(func(): return "added.mp4" in names() and not "photo.png" in names()),"Opening notices changes on disk "+str(names()))
	check(events.all(func(e): return e.state=="local_scan_end" and e.quiet),"A quiet comparison shows no progress")
	events.clear()
	index.checked = -Index.CHECK_MS
	menu.local_library.open()
	await until(func(): return index.worker!=null,500)
	await until(func(): return index.worker==null)
	await create_timer(0.2).timeout
	check(events.is_empty(),"No change, no event")

	# Rename and delete through the same requests as the shared file menu.
	files.media_file_management_enabled(true)
	var row: Dictionary = menu._local_entries.filter(func(r): return r.title=="第二部 [4K].mp4")[0]
	var q := {"uri":row.uri,"title":row.title,"size":int(row.size),"modified":int(row.modified),"new_name":"改名后","include_same_name":false,"folder":false}
	var plan := await answer(files.media_file_rename_prepare(JSON.stringify(q)))
	q.plan = plan.get("plan","")
	var renamed := await answer(files.media_file_rename(JSON.stringify(q)))
	check(renamed.get("renamed",false) and FileAccess.file_exists(folder.path_join("sub/改名后.mp4")),"Rename from the library "+str(renamed))
	check(index.entries.any(func(r): return r.title=="改名后.mp4" and r.id==folder.path_join("sub/改名后.mp4")) and index.entries.size()==3,"Index follows the rename")
	var extra: Dictionary = menu._local_entries.filter(func(r): return r.title=="added.mp4")[0]
	var removed := await answer(files.media_file_delete(JSON.stringify({"uri":extra.uri,"title":extra.title,"size":int(extra.size),"modified":int(extra.modified),"folder":false})))
	check(removed.get("deleted",false) and not FileAccess.file_exists(folder.path_join("added.mp4")) and index.entries.size()==2,"Delete from the library "+str(removed))
	menu.local_library.open()
	check(await until(func(): return names().size()==2 and "改名后.mp4" in names()),"List shows both changes "+str(names()))

	# A folder goes the same way, from the page that shows it, with all it holds.
	var season := folder.path_join("第一季 [folder]")
	DirAccess.make_dir_recursive_absolute(season.path_join("extras"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),season.path_join("e1.mp4"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),season.path_join("extras/e2.mp4"))
	index.checked = -Index.CHECK_MS
	menu.local_library.open()
	check(await until(func(): return index.entries.size()==4),"The library knows the season")
	var video: Node = app.video
	var opened := [false]
	await until(func():
		opened[0] = opened[0] or video.open_library(files.video_uri(season.path_join("extras/e2.mp4")),"e2.mp4",{},true)
		return opened[0])
	check(await until(func(): return video.local_uri.contains("e2.mp4") and video._frame_ready,20000),"One of them plays: %s"%[[opened,video.local_uri,video._frame_ready]])
	app._show_recent_menu()
	menu._activate(menu.NAV_BASE+menu.Section.LOCAL)
	menu._local_stack.append({"id":folder,"title":"Library","container":true})
	menu._load_section()
	check(await until(func(): return menu.rows.any(func(r): return r.title==season.get_file())),"The folder is listed "+str(menu.rows.map(func(r): return r.title)))
	var actions = menu.file_actions
	actions.set_enabled(true)
	actions.editing = true
	var holder: Dictionary = menu.rows.filter(func(r): return r.title==season.get_file())[0]
	check(actions.delete_supported(holder) and not holder.has("_stamp") and not holder.can_rename,"It can be deleted, not renamed")
	actions.toggle(holder)
	actions.action(actions.DELETE_FILE)
	check(await until(func(): return actions.plan_ready),"Its contents are counted: %s"%[menu.status])
	var said: Array = menu.find_children("*","Label3D",true,false).map(func(label): return label.text)
	check(said.any(func(t): return t.contains("2") and t.contains("1")) and menu.I18n.t("Moves to the Recycle Bin") in said and menu.I18n.t("Playback will stop before deletion") in said,"The question says what will happen: %s"%[said.slice(-14)])
	check(not menu._buttons.any(func(item): return item.target==actions.TRASH),"Windows keeps deleted files itself")
	preload("res://tests/hold_press.gd").on(menu,actions.CONFIRM)
	check(await until(func(): return not DirAccess.dir_exists_absolute(season) and actions.pending==0),"It goes: %s"%[[menu.status,actions.failed,actions.uncertain,video.local_uri]])
	check(video.local_uri.is_empty() and not menu.rows.any(func(r): return r.title==season.get_file()),"What played is closed and the row is gone")
	check(index.entries.size()==2,"The library forgets both films")
	menu._local_stack.clear()
	menu.local_library.open()
	await until(func(): return names().size()==2)

	# A row whose file is gone says so instead of opening the player.
	DirAccess.remove_absolute(folder.path_join("Movie one.mp4"))
	check(files.media_local_library_gone(movie[0].uri) and not files.media_local_library_gone(files.video_uri(folder.path_join("sub/改名后.mp4"))),"Missing file is recognized")
	check(menu.local_library.gone(movie[0].uri) and await until(func(): return index.entries.size()==1),"Missing file leaves the index")
	check(await until(func(): return not index._unsaved),"Index saved")

	# Closing the player right after a delete, even while the disk is read.
	index._start(false)
	index.changed(files.video_uri(folder.path_join("sub/改名后.mp4")),{"deleted":true})
	index.shutdown()
	var stored = JSON.parse_string(FileAccess.get_file_as_string(SAVED))
	check(stored is Dictionary and stored.entries.is_empty(),"A delete survives closing at once")

	# Older versions stored rows without an identity. Opening the list adds it.
	var plain := {"id":folder.path_join("sub/改名后.mp4"),"title":"改名后.mp4","kind":"video","container":false,"uri":files.video_uri(folder.path_join("sub/改名后.mp4")),
		"size":FileAccess.get_size(folder.path_join("sub/改名后.mp4")),"modified":FileAccess.get_modified_time(folder.path_join("sub/改名后.mp4"))*1000,"can_delete":false,"can_rename":false}
	store([plain],1,false)
	var old := TestIndex.new()
	files._index = old
	old.setup(files)
	await until(func(): return old.loading==null)
	menu.local_library.open()
	check(await until(func(): return menu._local_entries.size()==1 and menu._local_entries[0].can_delete),"An older index becomes editable")

	# A first scan cut short by closing the player runs again.
	old.shutdown()
	store([],0,true)
	var cut := TestIndex.new()
	files._index = cut
	cut.setup(files)
	await until(func(): return cut.loading==null)
	menu.local_library.open()
	check(await until(func(): return names().size()==1 and cut.built>0 and not cut._automatic),"An interrupted first scan resumes")
	check(not files.media_local_library_gone("file:///unknown"),"Unknown address is not gone")
	await until(func(): return not cut._unsaved and cut.worker==null)
	# A whole folder removed below a library folder also counts as gone.
	DirAccess.make_dir_recursive_absolute(folder.path_join("album"))
	var song := folder.path_join("album/one.mp4")
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),song)
	cut._start(false)
	check(await until(func(): return cut.worker==null and cut.entries.size()==2),"Album indexed")
	DirAccess.remove_absolute(song)
	DirAccess.remove_absolute(folder.path_join("album"))
	check(files.media_local_library_gone(files.video_uri(song)),"A file of a removed folder is gone")
	# The library folder itself is missing: an unplugged drive.
	var root_was: String = cut.roots[0].path
	cut.roots[0].path = folder.path_join("album")
	check(not files.media_local_library_gone(files.video_uri(song)),"A missing drive is not a deleted file")
	cut.roots[0].path = root_was
	await until(func(): return not cut._unsaved)
	index = cut

	# A large index: opening must not stop the picture.
	index.shutdown()
	var many := []
	for i in 20000: many.append({"id":folder.path_join("m%05d.mp4"%i),"title":"m%05d.mp4"%i,"kind":"video","container":false,"uri":files.video_uri(folder.path_join("m%05d.mp4"%i)),"size":1000+i,"modified":1700000000000,"can_delete":false,"can_rename":false})
	var file := FileAccess.open(SAVED,FileAccess.WRITE)
	file.store_string("")
	file.close()
	store(many,1,false)
	var big := TestIndex.new()
	files._index = big
	var began := Time.get_ticks_usec()
	big.setup(files)
	var blocked := Time.get_ticks_usec()-began
	check(blocked<30000 and big.loading!=null,"Index loads off the main thread")
	var reply := await answer(files.media_server_request(JSON.stringify({"action":"local_status","server_id":"local"})))
	check(int(reply.get("local",{}).get("files",0))==20000,"Requests wait for the index")
	# Listing all of it: only the shared list itself may take main thread time.
	many.clear()
	await create_timer(1.0).timeout # freeing the fixture itself takes a frame
	# The best of three, since other programs may hold the processor.
	var listed := 1<<30
	var longest := 1<<30
	var answers := 0
	for attempt in 3:
		big.checked = Time.get_ticks_msec()
		var answered := [0,0]
		began = Time.get_ticks_usec()
		big.list_all(func(text: String,known: Dictionary):
			answered[0] = text.length()
			answered[1] = known.size())
		listed = mini(listed,Time.get_ticks_usec()-began)
		var slowest := 0
		while answered[0]==0 and Time.get_ticks_usec()-began<10000000:
			var at := Time.get_ticks_usec()
			await process_frame
			slowest = maxi(slowest,Time.get_ticks_usec()-at)
		longest = mini(longest,slowest)
		if answered[0]>0: answers += 1
	check(answers==3 and listed<30000 and longest<100000,"Listing 20000 files leaves the main thread free %d %d"%[listed,longest])
	print("PCVR_LIBRARY list_us=",listed," longest_frame_us=",longest)
	print("PCVR_LIBRARY setup_us=",blocked," events=",events.size())
	# The deleted copy went to the real Recycle Bin. Take back only that one.
	var script := "$bin=(New-Object -ComObject Shell.Application).Namespace(10);@($bin.Items()|?{$_.ExtendedProperty('System.Recycle.DeletedFrom') -eq '%s'})|%%{$i=[IO.Path]::GetDirectoryName($_.Path)+'\\$I'+[IO.Path]::GetFileName($_.Path).Substring(2);Remove-Item -LiteralPath $_.Path -Recurse -Force;Remove-Item -LiteralPath $i -Force}"%folder.replace("/","\\")
	OS.execute("powershell.exe",["-NoProfile","-EncodedCommand",Marshalls.raw_to_base64(script.to_utf16_buffer())])
	app.queue_free()
	await process_frame
	for name in DirAccess.get_files_at(folder.path_join("sub")): DirAccess.remove_absolute(folder.path_join("sub").path_join(name))
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder.path_join("sub"))
	DirAccess.remove_absolute(folder)
	print("PCVR_LIBRARY checks=",checks," failures=",failures)
	quit(mini(1,failures))

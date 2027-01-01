extends SceneTree
## Discs kept as folders on a drive. Arguments: the address of tools/pcvr/disc_server.py, then for each film
## its name there and "3d", "2d" or "dvd". Without them, what lists show and what is said when one does not open.
## With PCVR_FIXTURE_CLOUD, the drive helper's own fixture, the same films from a mounted drive.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Sources := preload("res://pcvr/sources.gd")
const Failure := preload("res://pcvr/open_failure.gd")
var checks := 0
var failures := 0
var app: Node
var video: Node

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_DISC_FOLDER "+label)

func until(done: Callable,ms := 60000) -> bool:
	var deadline := Time.get_ticks_msec()+ms
	while not done.call() and Time.get_ticks_msec()<deadline: await process_frame
	return done.call()

func run() -> void:
	lists()
	app = Harness.new()
	app.settings_path = "user://disc-folder-%d.cfg"%Time.get_ticks_usec()
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000)
	var net: Node = video.sources
	var args := OS.get_cmdline_user_args()
	var id: String = net._id()
	net._saved[id] = {"id":id,"kind":"cloud","provider":"webdav","name":"Drive","url":args[0] if args else "http://127.0.0.1:9",
		"username":"viewer","password":"fixture-token"}
	check(video.open_library("cloud://"+id+"/Film/VIDEO_TS/VIDEO_TS.IFO","Film"),"Asked for")
	check(await until(func(): return not video._opening) and not video._dvd and not video._next_dvd and not str(video.picker_error).is_empty(),
		"A folder that is not there "+str(video.picker_error))
	if not OS.get_environment("PCVR_FIXTURE_CLOUD").is_empty(): id = await mounted(net)
	if args: await given_up(net,id if not net._saved[id].has("mount") else net._saved.keys().filter(func(k): return net._saved[k].provider=="webdav")[0])
	for i in range(1,args.size(),2): await film(net,id,args[i],args[i+1])
	video.close_video()
	app.queue_free()
	for i in 5: await process_frame
	print("PCVR_DISC_FOLDER checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func lists() -> void:
	var at := "cloud://a/Film/VIDEO_TS/VIDEO_TS.IFO"
	check(Sources.is_disc_folder(at) and Sources.is_disc_folder("cloud://a/Film/bdmv") and not Sources.is_disc_folder("cloud://a/Film/VTS_01_1.VOB")
		and not Sources.is_disc_folder("smb://a/Film/BDMV"),"Which addresses are discs")
	var drive := preload("res://pcvr/cloud.gd").new()
	var items: Array = [["VIDEO_TS.IFO",false],["VTS_01_1.VOB",false],["VTS_01_0.IFO",false],["BDMV",true],["Extras",true]].map(func(r):
		return {"name":r[0],"id":"id-"+r[0],"folder":r[1],"size":9,"modified":1,"created":1,"can_delete":true,"can_rename":true})
	var q := {"path":"/a/Film/VIDEO_TS","subtitle":false,"folder_id":"7","order":"","orders":[],"fallback":false}
	var rows: Array = drive.page(q,{"items":items,"total":5,"offset":0,"page_size":100,"next_offset":-1}).entries
	var named := {}
	for row in rows: named[row.title] = row
	check(named.keys()==["Film","VTS_01_1.VOB","BDMV","Extras"],"What a drive lists "+str(named.keys()))
	check(named.has("Film") and named.Film.uri==at and named.Film.kind=="video" and not named.Film.can_delete and not named.Film.can_rename,"The DVD's row")
	check(named.BDMV.get("disc_uri","")=="cloud://a/Film/VIDEO_TS/BDMV" and not named.Extras.has("disc_uri"),"The Blu-ray's row")
	check(drive.known(at).get("folder_id")=="7" and drive.known(str(named.BDMV.disc_uri)).get("folder_id")=="id-BDMV","Each folder's own ID")
	q.subtitle = true
	check(drive.page(q,{"items":items,"total":5,"offset":0,"page_size":100,"next_offset":-1}).entries.all(func(r): return r.container and not r.has("disc_uri")),"Not among subtitles")
	# Two films of one name have one address: the row that was pressed is the one that opens.
	var twin := func(id: String,size: int) -> Dictionary: return {"id":id,"name":"Same.mp4","folder":false,"size":size,"modified":size,"created":0}
	q.subtitle = false
	var same: Array = drive.page(q,{"items":[twin.call("first",10),twin.call("second",20)],"total":2,"offset":0,"page_size":100,"next_offset":-1}).entries
	check(same.size()==2 and same[0].uri==same[1].uri,"Two rows, one address")
	for row in [same[0],same[1],same[0]]:
		drive.choose(row.uri,row.cloud_id)
		check(drive.known(row.uri).object_id==row.cloud_id and drive.known(row.uri).size==row.size,"The pressed one "+str(drive.known(row.uri)))
	for other in ["","gone"]:
		drive.choose(same[0].uri,other)
		check(drive.known(same[0].uri).object_id=="first","An unknown one changes nothing")
	for reason in ["disc_incomplete","bluray_incomplete"]:
		var told := Failure.report({"kind":"source","reason":reason},"cloud")
		check(told.reason==reason and Failure.message(told).contains("folder is incomplete"),"What is said: "+reason)

func mounted(net: Node) -> String:
	net._cloud.program = OS.get_environment("PCVR_FIXTURE_CLOUD")
	var session: int = net.account_open("cloud","baidu","","{}")
	net.account_action(session,"web","{}")
	check(await until(func(): return JSON.parse_string(net.account_snapshot(session)).state=="done"),"The drive is added")
	net.account_cancel(session)
	for account in JSON.parse_string(net.account_list("cloud")):
		if net._saved[account.id].has("mount"): return account.id
	return ""

## A film that is closed while its server still lists the disc's folders: the work ends with the list under way.
func given_up(net: Node,id: String) -> void:
	check(video.open_library("cloud://"+id+"/slow/BDMV","Slow") and await until(func(): return net._layouts.size()==1 and not net._workers.is_empty(),3000),"A slow server")
	var service: RefCounted = net._layouts.values()[0]
	await create_timer(0.5).timeout
	var from := Time.get_ticks_msec()
	video.close_video()
	check(await until(func(): return net._layouts.is_empty() and net._workers.is_empty(),4000) and service.child.is_empty(),"Closing the film ends the work, ms=%d"%(Time.get_ticks_msec()-from))
	service = null
	check(video.open_library("cloud://"+id+"/slow/BDMV","Slow") and await until(func(): return net._layouts.size()==1,3000),"Again")
	net._store(id,net._saved[id].merged({"name":"Renamed"},true))
	check(await until(func(): return not video._opening,3000) and not str(video.picker_error).is_empty(),"A changed account ends the wait: "+str(video.picker_error))
	video.close_video()

func listing(net: Node,id: String,folder: String) -> Dictionary:
	if not net._saved[id].has("mount"): return Sources.dav(net._saved[id],folder,false)
	var answers := []
	var asked := [0]
	var take := func(got: int,text: String): if got==asked[0]: answers.append(JSON.parse_string(text))
	net.media_list.connect(take)
	asked[0] = net.media_cloud_page_options(folder,0,true,"source","",200,false)
	await until(func(): return not answers.is_empty())
	net.media_list.disconnect(take)
	return answers[0] if answers else {}

func film(net: Node,id: String,name: String,kind: String) -> void:
	var dvd := kind=="dvd"
	var folder := "/"+id+"/"+name+("/VIDEO_TS" if dvd else "")
	var page := await listing(net,id,folder)
	var row := {}
	for entry in page.get("entries",[]):
		if entry.has("disc_uri") or dvd and str(entry.get("uri","")).ends_with("/VIDEO_TS.IFO"): row = entry
	check(not row.is_empty() and (not dvd or row.title==name),"Listed as a disc: "+str(row.get("title","")))
	if row.is_empty(): return
	var uri: String = row.uri if dvd else row.disc_uri
	var session: int = video._desktop_session
	var from := Time.get_ticks_msec()
	check(video.open_library(uri,name),"Accepted")
	var playing := func(): return video._desktop_session>session and video._dvd!=null and video.local_uri==uri and video._drawn_pts>=0 and not video._waiting_audio
	if not await until(playing,100000):
		check(false,"Plays "+name+" "+str(video.picker_error))
		return
	print("PCVR_DISC_FOLDER ",name," open_ms=",Time.get_ticks_msec()-from," size=",video._desktop_texture.get_size()," duration=",video.control.duration_ms,
		" titles=",video.disc.titles.size()," sound=",video._audio_tracks.size()," kind=",preload("res://pcvr/two_views.gd").found(video).get("kind","2d"))
	check(video.control.duration_ms>10000 and not video.disc.titles.is_empty(),"The main title")
	if kind=="3d": check(preload("res://pcvr/two_views.gd").found(video).get("kind","")=="mvc" and video._desktop_texture.get_width()==3840,"In 3D")
	for part: float in [0.5,0.05,0.6]:
		from = Time.get_ticks_msec()
		var target := int(video.control.duration_ms*part)
		check(video.seek_absolute(target,"exact") and await until(func(): return video.control.in_flight==0) and absi(video._drawn_pts-target)<12000,"Jump to %d"%target)
		print("PCVR_DISC_FOLDER jump to=",target," shown=",video._drawn_pts," ms=",Time.get_ticks_msec()-from)
	var other: Array = video.disc.titles.filter(func(t): return int(t.playlist)!=int(video._dvd.report.playlist))
	if other.is_empty(): return
	var before: String = net._laid_out.url
	session = video._desktop_session
	from = Time.get_ticks_msec()
	check(video.select_disc_title(int(other[0].playlist)) and await until(func(): return video._desktop_session>session and video._drawn_pts>=0),"Another title")
	print("PCVR_DISC_FOLDER other title ms=",Time.get_ticks_msec()-from)
	check(net._laid_out.url==before,"From the same image")
	var service: RefCounted = net._laid_out.service.get_ref()
	check(service!=null and service.running(),"Which is kept")
	var pid := int(service.child.pid)
	service = null
	video.close_video()
	check(await until(func(): return not OS.is_process_running(pid),8000),"And let go with the film")

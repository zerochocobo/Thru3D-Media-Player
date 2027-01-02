extends SceneTree
## What the shared pages ask the platform for, on Windows: pictures of a share on the photo wall, in a window
## and as a background, the further pages of a folder, a film's chapters and stills, and a DLNA server found again.
## Args: a folder with the samples and, for the panorama, a 2:1 picture.
class Sources extends "res://pcvr/network.gd":
	var place := ""
	var asked := []
	var sent := []
	var there := true
	func fetch_photo(uri: String,callback: Callable,_limit := 0) -> int:
		if not uri.begins_with("smb://fake/"): return super(uri,callback)
		asked.append(uri.get_file())
		callback.call_deferred({"bytes":FileAccess.get_file_as_bytes(place.path_join(uri.get_file()))})
		return 1
	func media_cloud_sorted_page(path: String,offset: int,_refresh: bool,order: String) -> int:
		var rows := []
		for i in 48 if offset<96 else 4: rows.append({"uri":"smb://fake/%d.png"%(offset+i),"title":"%d.png"%(offset+i),"kind":"image"})
		if not offset: rows[7] = {"uri":"smb://fake/wide.jpg","title":"wide.jpg","kind":"image"} # the one on view
		return _reply({"state":"ready","path":path,"offset":offset,"order":order,"entries":rows,"next_offset":offset+48 if offset<96 else -1})
	func media_server_request(raw: String) -> int:
		var q: Dictionary = JSON.parse_string(raw)
		var picture := Image.create(32,18,false,Image.FORMAT_RGB8)
		if q.action=="detail": return _reply({"state":"ready","generation":q.generation,"detail":{"id":q.scene_id,"type":"Episode","title":"Pilot","series_title":"Show","season_number":1,"episode_number":12,"markers":[{"title":"One","position_ms":0},{"title":"Two","position_ms":5000}]}})
		if q.action=="preview": return _reply({"state":"ready","generation":q.generation,"available":true,"start_ms":0,"end_ms":9000,"image":Marshalls.raw_to_base64(picture.save_jpg_to_buffer())})
		return super(raw)
	func _dlna(q: Dictionary,callback := Callable()) -> int:
		if q.action!="discover": return super(q,callback)
		sent.append(q)
		_serial += 1
		_pending[_serial] = {"op":"dlna","owner":"","args":q}
		_dlna_result.call_deferred(_serial,q,{"servers":[{"id":"again","name":"Box","location":"http://box","control_url":"http://box/c","service_type":"t"}] if there else []})
		return _serial
	func _dispatch(op: String,account: Dictionary,query: Dictionary,callback := Callable(),ticket := 0) -> int:
		if account.get("kind")!="dlna": return super(op,account,query,callback,ticket)
		sent.append([op,account.id,ticket])
		query.dlna = true
		_pending[ticket] = {"op":op,"args":query,"callback":callback,"owner":account.id,"begin_ms":0}
		_finish.call_deferred(ticket,{"bytes":PackedByteArray([1])})
		return ticket

class Harness extends "res://pcvr/main.gd":
	var place := ""
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	func _create_files() -> Node:
		var files := Sources.new()
		files.place = place
		return files

var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_PICTURES "+label)

func until(rule: Callable,limit := 20000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func left() -> int:
	return Array(DirAccess.get_files_at("user://")).filter(func(n): return n.begins_with("pcvr-picture-")).size()

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var place := "user://pictures"
	DirAccess.make_dir_recursive_absolute(place)
	place = ProjectSettings.globalize_path(place)
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	for name in ["pcvr-photo.png","poster.gif","pcvr-moving.webp"]: DirAccess.copy_absolute(samples.path_join(name),place.path_join(name))
	var wide := Image.create(4096,2048,false,Image.FORMAT_RGB8)
	wide.fill(Color.STEEL_BLUE)
	wide.fill_rect(Rect2i(1000,900,300,300),Color.ORANGE)
	wide.save_jpg(place.path_join("wide.jpg"))
	var large := Image.create(9000,4000,false,Image.FORMAT_RGB8)
	large.fill(Color.DARK_GREEN)
	large.save_jpg(place.path_join("large.jpg"))
	FileAccess.open("user://pcvr-picture-1.t3di",FileAccess.WRITE).store_8(1) # of a run that ended early
	var app := Harness.new()
	app.place = place
	app.settings_path = "user://pictures.cfg"
	root.add_child(app)
	current_scene = app
	var photo: Node = app.photo
	var files: Node = app.video.sources
	var album: Array[Dictionary] = []
	for name in ["pcvr-photo.png","poster.gif","pcvr-moving.webp","large.jpg","wide.jpg"]: album.append({"uri":"smb://fake/"+name,"title":name,"kind":"image"})
	for name in ["poster.gif","large.jpg"]: album.append({"uri":files.video_uri(place.path_join(name)),"title":name,"kind":"image"})
	album.append({"uri":"smb://fake/gone.png","title":"gone.png","kind":"image"})
	app.photo_active = true
	check(photo.open_image(album[0].uri,album[0].title,album) and await until(func(): return not photo.loading),"Share picture opens")
	photo.set_layout_mode(photo.Gallery.Layout.WALL)
	var previews: Node = photo.gallery.previews
	for row in album.slice(0,7): check(await until(func(): return previews.texture(row.uri)!=null),"On the wall: "+str(row.uri).get_slice("://",0)+" "+row.title)
	await until(func(): return previews._failed.has(album[7].uri))
	check(previews.texture(album[7].uri)==null and previews._failed.has(album[7].uri),"A missing one leaves the queue going")
	var info: Dictionary = previews.metadata(album[3].uri)
	var small: Texture2D = previews.texture(album[3].uri)
	check(int(info.get("width",0))==9000 and small and small.get_width()==384,"Real size known, small picture kept")
	photo.set_layout_mode(photo.Gallery.Layout.SINGLE)

	var pip := []
	files.pip_image_ready.connect(func(id,payload): pip.append([id,JSON.parse_string(payload)]))
	var id: int = files.open_pip_image("smb://fake/large.jpg")
	check(id>0 and await until(func(): return not pip.is_empty()) and pip[0][0]==id,"Window picture")
	var shown := preload("res://scripts/video_pip_images.gd")._decode(pip[0][1])
	check(shown and shown.get_width()==2048,"Window picture is shown at its size")
	files.release_pip_image(id)
	files.release_pip_image(files.open_pip_image("smb://fake/large.jpg")) # given up at once
	await until(func(): return files.pictures._jobs.is_empty())
	check(pip.size()==1,"One given up does not answer")

	check(photo.select_image(4)!=false and await until(func(): return photo.index==4 and not photo.loading),"Panorama of a share opens")
	photo.set_projection(photo.Geometry.Geometry.EQUIRECT_360)
	check(photo.can_background(),"It may become the background: "+photo.background_issue())
	var asked: int = files.asked.size()
	var library: Node = app.scenery.library
	app.scenery.import_current(photo.background_source(),photo.display_name)
	check(await until(func(): return not library.busy) and int(library.import_progress.failed)==0,"Background taken over: "+str(library.error))
	check(not files.asked.slice(asked).any(func(one): return str(one).contains("wide.jpg")),"The picture on view is not fetched again") # Its neighbours may be.
	check(library.assets.values().any(func(a): return int(a.recipe[1])==photo.Geometry.Geometry.EQUIRECT_360 and int(a.bytes)==FileAccess.get_size(place.path_join("wide.jpg"))),"Same file, same projection")
	library.import_source({"uri":files.video_uri(place.path_join("wide.jpg"))},"Wide.jpg")
	check(await until(func(): return not library.busy) and int(library.import_progress.failed)==0,"A file of this PC still imports")

	photo.start_directory({"path":"/a/b","order":"name_asc"})
	check(await until(func(): return photo.queue_complete),"All pages of the folder")
	check(photo.directory_error.is_empty() and photo.queue.size()>=100,"100 pictures, not one page: %d %s"%[photo.queue.size(),photo.directory_error])
	photo.close_image()

	app.video.local_uri = "medialib://srv/scene/7"
	app.video._bookmark_metadata = {}
	app.video._request_timeline_points(app.video.local_uri)
	check(await until(func(): return app.video._timeline_points.size()==2,3000),"Chapters of a film opened from its card")
	app.video.display_name = "Pilot"
	check(app.video.shown_title()=="Show S01E12 Pilot","The same answer says which episode it is: "+app.video.shown_title())
	app.video._bookmark_metadata = {"type":"Episode","series_title":"Show","search_season":2,"search_episode":3,"markers":[]}
	app.video._request_timeline_points(app.video.local_uri)
	check(app.video.shown_title()=="Show S02E03 Pilot","Opened from its page it says so at once: "+app.video.shown_title())
	app.video.display_name = ""; app.video._episode = {}
	var stills: RefCounted = app.video_menu.point_pictures
	stills.preview(app.video.local_uri,4000)
	check(await until(func(): return stills.preview(app.video.local_uri,4000)!=null,3000),"Still along the timeline")
	app.video.local_uri = ""

	var got := []
	check(files.fetch_photo("dlna://again/book",func(reply): got.append(reply))>0,"A server of an earlier run is looked for")
	files.fetch_photo("dlna://again/other",func(reply): got.append(reply))
	check(await until(func(): return got.size()==2,3000) and not got[0].is_empty(),"And used")
	check(files.sent.filter(func(s): return s is Dictionary).size()==1,"Looked for once")
	files._found.clear()
	files.there = false
	got.clear()
	files.fetch_photo("dlna://lost/book",func(reply): got.append(reply))
	check(await until(func(): return got.size()==1,3000) and not got[0].has("bytes"),"One that is off is reported")
	await until(func(): return files.pictures._jobs.is_empty() and left()==0,4000)
	check(left()==0,"No picture file is left behind")
	app.queue_free()
	for i in 4: await process_frame
	print("PCVR_PICTURES checks=",checks," failures=",failures)
	quit(1 if failures else 0)

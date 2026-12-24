extends SceneTree
const Network := preload("res://pcvr/network.gd")
const Sources := preload("res://pcvr/sources.gd")
var net := Network.new()
var player := preload("res://pcvr/video.gd").new()
var responses := {}
var failures := 0
var port := ""

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, reason: String) -> void:
	if ok: return
	failures += 1
	push_error(reason)

func receive(id: int, raw: String) -> void:
	check(not raw.contains("demo-only") and not raw.contains("fixture-token") and not raw.contains("127.0.0.1"),"Credential disclosure")
	responses[id] = JSON.parse_string(raw)

func wait_result(id: int) -> Dictionary:
	var until := Time.get_ticks_msec() + 8000
	while not responses.has(id) and Time.get_ticks_msec() < until: await process_frame
	var data: Dictionary = responses.get(id,{})
	check(data.get("state") == "ready","Missing or failed response")
	return data

func login(provider: String, password: String) -> String:
	var kind := "cloud" if provider == "webdav" else "server"
	var session := net.account_open(kind,provider,"","{}")
	if provider=="fnos": check(JSON.parse_string(net.account_snapshot(session)).fields.port=="8005","fnOS default port")
	for pair in [["name",provider],["host","127.0.0.1"],["port",port],["base","http://127.0.0.1:" + port + "/dav"],
			["username","fixture"],["password",password]]:
		net.account_input(session,pair[0],"replace",pair[1])
	check(not net.account_snapshot(session).contains(password),"Masked snapshot")
	net.account_action(session,"save_webdav" if kind == "cloud" else "save_server","{}")
	var until := Time.get_ticks_msec() + 8000
	var state: Dictionary = JSON.parse_string(net.account_snapshot(session))
	while state.busy and Time.get_ticks_msec() < until:
		await process_frame
		state = JSON.parse_string(net.account_snapshot(session))
	net.account_cancel(session)
	if password != "demo-only":
		check(not str(state.get("error","")).is_empty() and net.account_list(kind) == "[]","Rejected login must not persist")
		return ""
	check(state.state == "done","Test before saving " + provider)
	for row in JSON.parse_string(net.account_list(kind)):
		if row.provider == provider: return row.id
	return ""

func play(uri: String) -> void:
	check(player.open_library(uri,"Sample",{},true),"Open network clip")
	var until := Time.get_ticks_msec() + 8000
	while (player._opening or player._candidate) and Time.get_ticks_msec() < until: await process_frame
	check(player.local_uri == uri and player._desktop_texture != null, "Commit logical identity")
	if not player._desktop_texture: return
	check(player.seek_absolute(4300),"Network seek")
	while player.control.in_flight and Time.get_ticks_msec() < until: await process_frame
	check(not player.control.in_flight and absf(player._desktop_texture.get_meta("pcvr_pts_ms",-1) - 4300) < 150,"Seek range PTS")
	player.close_video()
	await process_frame

func search(cloud: String,folder: Dictionary) -> void:
	var path := "/"+cloud+"/sub"
	check(folder.get("search_scopes")==["current"] and net._public("cloud")[0].search_scopes==["current"],"WebDAV offers a search")
	var found := await wait_result(net.media_cloud_search(path,"CLIP","current","all","",false))
	check(found.get("source")=="cloud_search" and found.get("query")=="CLIP" and found.get("entries",[]).size()==1 and found.next_cursor=="","Search one folder")
	if found.get("entries",[]).size()==1:
		var row: Dictionary = found.entries[0]
		check(row.relative_path=="/sub/"+row.title and row.search_path==path,"Where it is")
		var opened := await wait_result(net.media_cloud_search_resolve(path,row.search_token))
		check(opened.get("source")=="cloud_search_resolve" and opened.token==row.search_token and opened.entry.uri==folder.entries[0].uri and opened.entry.has("sort_orders"),"Open what was found")
	found = await wait_result(net.media_cloud_search(path,"o","current","image","",false))
	check(found.get("entries",[]).size()==1 and found.entries[0].kind=="image","Pictures only")
	check(net.media_cloud_search(path,"o","tree","all","",false)==0 and net.media_cloud_search(path," ","current","all","",false)==0,"Nothing else to search")
	var stale := net.media_cloud_search_resolve(path,"gone:0")
	while not responses.has(stale): await process_frame
	check(responses[stale].state=="error" and responses[stale].token=="gone:0","An old result")
	var many := []
	for i in 60: many.append({"id":path+"/Part %d.mp4"%i,"title":"Part %d.mp4"%i,"container":false,"kind":"video","uri":"cloud://x"})
	var q := {"path":path,"scope":"current","kind":"video","cursor":"","query":"part"}
	var rows := net.Cloud.dav_matches(many,"part","video")
	var first := net.Cloud.dav_search_page(q,rows,"k",0)
	check(first.entries.size()==48 and first.next_cursor=="k:48" and first.entries[2].title=="Part 2.mp4","First 48")
	check(net.Cloud.dav_search_page(q,rows,"k",48).entries.size()==12 and net.Cloud.dav_search_page(q,rows,"k",48).next_cursor=="","The rest")

func moves() -> void:
	var sandbox := ProjectSettings.globalize_path("user://move-"+net._id()).replace("\\","/").simplify_path()
	var destination := sandbox+"/target"
	check(DirAccess.make_dir_recursive_absolute(destination)==OK,"Create private test volume")
	var path := sandbox+"/clip.mp4"
	var sample := FileAccess.open(path,FileAccess.WRITE)
	sample.store_string("fixture")
	sample.close()
	var listing := await wait_result(net.media_local_browse(sandbox))
	var request := {}
	for row in listing.get("entries",[]):
		if row.title=="clip.mp4": request = row.duplicate()
	check(not request.is_empty() and request.get("can_delete",false),"Identity for selected file")
	if request.is_empty(): return
	request.operation = "move"
	request.destination = destination
	check(net.media_file_move(JSON.stringify(request))==0,"Reject move while editing disabled")
	net.media_file_management_enabled(true)
	var previous_key: String = request.move_key
	request.move_key = "changed"
	check(net.media_file_move(JSON.stringify(request))==0,"Refuse selection with stale identity")
	request.move_key = previous_key
	await wait_result(net.media_local_browse(destination))
	var id := net.media_file_move(JSON.stringify(request))
	check(id>0,"Retain original selection while browsing destination")
	if id<=0: return
	var result := await wait_result(id)
	check(result.get("source")=="file_move" and FileAccess.get_file_as_string(destination+"/clip.mp4")=="fixture" and not FileAccess.file_exists(path),"Same-volume move")
	if not result.has("new_uri"): return
	request.uri = result.new_uri
	request.operation = "trash"
	var trashed := await wait_result(net.media_file_move(JSON.stringify(request)))
	if not trashed.has("new_uri"): return
	request.uri = trashed.new_uri
	request.operation = "restore"
	request.move_key = trashed.move_key
	var restored := await wait_result(net.media_file_move(JSON.stringify(request)))
	check(restored.get("new_uri")==result.new_uri and FileAccess.file_exists(destination+"/clip.mp4"),"Restore without overwrite")
	request.uri = result.new_uri
	request.operation = "move"
	request.destination = sandbox
	sample = FileAccess.open(path,FileAccess.WRITE)
	sample.store_string("existing")
	sample.close()
	var conflict := net.media_file_move(JSON.stringify(request))
	var until := Time.get_ticks_msec()+5000
	while not responses.has(conflict) and Time.get_ticks_msec()<until: await process_frame
	check(responses.get(conflict,{}).get("state")=="error" and FileAccess.get_file_as_string(path)=="existing","Refuse duplicate name")
	net.media_file_management_enabled(false)

func check_proxy() -> void:
	var cfg: Dictionary = JSON.parse_string(net.network_proxy_settings())
	check(cfg.get("browser_mode")=="default" and not cfg.get("restart_required",true),"Default route")
	check(JSON.parse_string(net.network_link()).has("transport"),"Windows network snapshot")
	cfg.merge({"browser_mode":"manual","browser_host":"127.0.0.1","browser_port":9090,
		"playback_mode":"manual","playback_host":"127.0.0.1","playback_port":int(port),
		"bypass_hosts":"example.invalid,100.64.0.0/10"},true)
	var rejected: Dictionary = JSON.parse_string(net.network_proxy_save(JSON.stringify(cfg.merged({"browser_port":70000},true))))
	check(rejected.get("error")=="port","Invalid settings rejected")
	var test_id: int = net.network_proxy_test(JSON.stringify({"host":"127.0.0.1","port":int(port)}))
	var state := {"state":"pending"}
	var deadline := Time.get_ticks_msec()+5000
	while state.get("state")=="pending" and Time.get_ticks_msec()<deadline:
		await process_frame
		state = JSON.parse_string(net.network_proxy_test_result(test_id))
	check(state.get("error")=="auth","Proxy CONNECT 407")
	var saved: Dictionary = JSON.parse_string(net.network_proxy_save(JSON.stringify(cfg)))
	check(saved.get("restart_required",false),"Proxy pending restart")
	var target := "http://pcvr-route.invalid/cast.mp4"
	check(net.translation_proxy_for("playback",target)=="","No partial live switch")
	net._load_policy()
	check(not JSON.parse_string(net.network_proxy_settings()).get("restart_required",true),"Restored policy")
	check(net.translation_proxy_for("playback",target)=="127.0.0.1:"+port,"Playback proxy")
	check(net.translation_proxy_for("browser",target)=="127.0.0.1:9090","Browser proxy")
	for site in ["127.0.0.1","[::1]","a.example.invalid","192.168.1.10","100.65.0.1"]:
		check(net.translation_proxy_for("playback","http://"+site+"/test")=="","Excluded host")

func check_cast() -> void:
	# The service test covers UPnP confirmation. Here only the accepted stream
	# is injected. The pure DLNA policy deliberately excludes loopback senders.
	net._cast_token = 99
	net._cast_address = "http://pcvr-route.invalid/cast.mp4"
	var identity := "pcvr-cast://99"
	check(player.open_cast(identity,"Synthetic",99,0,false),"Accept cast identity")
	var until := Time.get_ticks_msec()+7000
	while (player._opening or player._candidate) and Time.get_ticks_msec()<until: await process_frame
	check(player.local_uri==identity and player._desktop_texture!=null and not player.requested_play,"Preserve paused cast on first frame")
	player.close_video()
	check(player.recent_files.lookup(identity).is_empty(),"Never persist temporary cast")
	var photo := preload("res://pcvr/photo.gd").new()
	root.add_child(photo)
	photo.cast_source = weakref(net)
	net._cast_address = "http://pcvr-route.invalid/cast.png"
	photo.ephemeral_uri = identity
	check(photo.open_image(identity,"Sample.png",[],{"cast":true}),"Accept cast photo")
	until = Time.get_ticks_msec()+6000
	while photo.loading and Time.get_ticks_msec()<until: await process_frame
	check(photo._texture!=null and photo.error.is_empty(),"In-memory cast photo")
	photo.close_image()
	photo.queue_free()
	net.dlna_receiver_detach()
	player.cast_token = 0

## A film of a season is followed by the next number, however the server lists them.
func season(id: String) -> void:
	var rows := []
	var next := 0
	while next>=0 and rows.size()<8:
		var part := await wait_result(net.media_server_request(JSON.stringify({"server_id":id,"generation":4,"action":"browse",
			"mode":"episode_queue","series_id":"series","season_id":"season","start_index":next,"page":1})))
		check(int(part.get("next_offset",-2)) in [2,-1] and int(part.get("total",0))==4,"Season page")
		if not part.has("next_offset") or int(part.next_offset)==next: return
		rows.append_array(part.entries)
		next = int(part.next_offset)
	var Episodes := load("res://scripts/media_server_episodes.gd")
	var picked: Array = rows.filter(func(row): return row.id=="e2")
	check(rows.size()==3 and picked.size()==1,"Playable episodes of the season")
	if picked.is_empty(): return
	check(Episodes.ordered(picked[0],rows,true).map(func(row): return row.id)==["e1","e2","e10"],"Season order")

func run() -> void:
	port = OS.get_cmdline_user_args()[0]
	net.catalog = "user://test-" + net._id() + ".bin"
	root.add_child(net)
	net.media_list.connect(receive)
	net.cover_ready.connect(func(id,picture): responses[id] = {"state":"ready","picture":picture})
	root.add_child(player)
	player.sources = net
	player.audio_muted = true
	check(player._load_decoder(),"PC extension")
	await moves()
	await check_proxy()
	await check_cast()
	check(not Sources.safe_path("../escape") and not Sources.safe_path("x/../b") and not Sources.safe_path("x\\b"),"Invalid directory")
	var smb := await wait_result(net.media_smb_save(JSON.stringify({"name":"Fixture","host":"nas/video","user":"demo","password":"demo-only"})))
	check(smb.servers.size() == 1 and not smb.servers[0].has("password"),"SMB account")
	check(Sources.smb_root({"kind":"smb","host":"nas/video","user":""},"dir/a.mp4") == "//nas/video/dir/a.mp4","Share path")
	await wait_result(net.media_smb_remove(smb.saved_id))
	var edit := net.account_open("server","emby","","{}")
	net.account_input(edit,"host","replace","http://media.test:8080/emby")
	net.account_action(edit,"scheme",'{"https":true}')
	var display: Dictionary = JSON.parse_string(net.account_snapshot(edit))
	var form: Dictionary = display.fields.merged({"provider":"emby","https":display.https})
	check(Sources.endpoint(form) == "https://media.test:8080/emby","Honor displayed scheme after paste")
	net.account_cancel(edit)
	await login("emby","bad-password")
	for candidate in ["https://box.lan/v","http://media.invalid:8200/v","https://host.internal/v","https://127.0.0.1/v"]:
		check(Sources.direct_media({"url":"http://media.invalid:8096/stream","direct":candidate}).is_empty(),"STRM keeps local aliases and alternate ports on server")
	for provider in ["emby","jellyfin","fnos"]:
		var id := await login(provider,"demo-only")
		check(not id.is_empty(),"Missing saved account " + provider)
		if id.is_empty(): break
		var body := {"server_id":id,"generation":3,"action":"home"}
		var home := await wait_result(net.media_server_request(JSON.stringify(body)))
		check(home.get("libraries",[]).size() == 1 and home.generation == 3,"Home generation")
		body.merge({"action":"browse","q":"A+B","all_libraries":true,"library_id":"lib"},true)
		var result := await wait_result(net.media_server_request(JSON.stringify(body)))
		check(not result.get("entries",[]).is_empty(),"No browse results " + provider)
		if result.get("entries",[]).is_empty(): break
		var uri: String = result.entries[0].uri
		check(uri == "medialib://" + id + "/scene/movie","Library identity")
		var selection := Sources.resolve(net._saved[id],uri+"?source=other")
		check("MediaSourceId=other" in selection.get("url",""),"Respect selected version")
		if provider=="fnos": check(not selection.has("report"),"Never report to fnOS")
		else: check(selection.get("report",{}).get("source")=="other","Report selected version")
		if provider=="emby":
			await season(id)
			for version in ["direct","fallback"]:
				var opened := []
				var selected: String = uri+"?source="+version
				check(net.prepare(selected,-1,func(stream): opened.append(stream))>0,"Prepare STRM")
				var expires := Time.get_ticks_msec()+12000
				while opened.is_empty() and Time.get_ticks_msec()<expires: await process_frame
				check(opened.size()==1 and opened[0]!=null and opened[0].get_meta("pcvr_report",{}).get("source")==version,"Selected STRM route")
				opened.clear()
		check(Sources.resolve(net._saved[id],uri+"?source=missing").is_empty(),"No silent fallback to a different version")
		body.merge({"action":"detail","scene_id":"movie"},true)
		var detail := await wait_result(net.media_server_request(JSON.stringify(body)))
		check(detail.get("detail",{}).get("uri") == uri,"Details")
		check(detail.detail.has_cover,"Advertise available poster")
		body.action = "cover"
		var poster := await wait_result(net.media_server_request(JSON.stringify(body)))
		check(poster.get("picture") is Image and poster.picture.get_width() == 320,"In-memory cover")
		for enabled in [true,false]:
			var star := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"favorite","favorite":enabled},true))))
			check(star.get("favorite")==enabled,"Server favorite")
		var stars := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"browse","favorites":true},true))))
		check(stars.get("entries",[]).size()==1 and stars.entries[0].container,"Series favorites across libraries")
		await play(uri)
		var deadline := Time.get_ticks_msec()+3000
		while net._sending and Time.get_ticks_msec()<deadline: await process_frame
		check(player.open_library(uri,"Cancel",{},true),"Pending network open")
		player.close_video()
		var until := Time.get_ticks_msec() + 4000
		while not net._workers.is_empty() and Time.get_ticks_msec() < until: await process_frame
		check(not player._opening and not player._candidate and player.local_uri.is_empty() and net._workers.is_empty(),"Cancelled result cannot reopen")
		body.action = "remove"
		await wait_result(net.media_server_request(JSON.stringify(body)))
	var cloud := await login("webdav","demo-only")
	check(not cloud.is_empty(),"Missing saved WebDAV account")
	if not cloud.is_empty():
		var base := await wait_result(net.media_cloud_browse("",false))
		check(base.entries[0].id == "/" + cloud,"Cloud root")
		var listing := await wait_result(net.media_cloud_browse("/" + cloud,false))
		check(listing.get("entries",[]).size() == 1 and listing.entries[0].container,"Depth and origin")
		var folder := await wait_result(net.media_cloud_browse("/" + cloud + "/sub",false))
		await search(cloud,folder)
		if not folder.get("entries",[]).is_empty():
			var uri: String = folder.entries[0].uri
			check(uri.ends_with("clip%20%2B%20%2520.mp4"),"WebDAV name encoding")
			await play(uri)
			var photos: Array = folder.entries.filter(func(row): return row.get("kind")=="image")
			check(photos.size()==1,"List WebDAV photo")
			if photos.size()==1:
				var viewer := preload("res://pcvr/photo.gd").new()
				root.add_child(viewer)
				viewer.cast_source = weakref(net)
				check(viewer.open_image(photos[0].uri,photos[0].title),"Open WebDAV photo")
				var deadline := Time.get_ticks_msec()+6000
				while viewer.loading and Time.get_ticks_msec()<deadline: await process_frame
				check(viewer._texture!=null and viewer._texture.get_width()==320 and viewer.error.is_empty(),"WebDAV decoded texture")
				viewer.close_image()
				viewer.queue_free()
		else: check(false,"No DAV media")
		var other := Network.new()
		other.catalog = net.catalog
		root.add_child(other)
		check(other.account_list("cloud") == net.account_list("cloud"),"DPAPI reopen")
		other.queue_free()
		await wait_result(net.media_cloud_remove(cloud))
	check(net.account_list("cloud") == "[]" and net.account_list("server") == "[]","Remove accounts")
	net.queue_free()
	player.queue_free()
	await process_frame
	await process_frame
	if failures == 0: print("PCVR_NETWORK_OK")
	quit(1 if failures else 0)

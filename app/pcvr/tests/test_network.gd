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
	check(not raw.contains("demo-only") and not raw.contains("fixture-token") and (not raw.contains("127.0.0.1") or raw.contains("\"source\":\"dlna\"")),"Credential disclosure")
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
	# Six seconds long: a slow drive hands over the files beside it only when it would be over.
	player.loop_enabled = true
	check(player.open_library(uri,"Sample",{},true),"Open network clip")
	var until := Time.get_ticks_msec() + 8000
	while (player._opening or player._candidate) and Time.get_ticks_msec() < until: await process_frame
	check(player.local_uri == uri and player._desktop_texture != null, "Commit logical identity")
	if not player._desktop_texture: return
	var due := Time.get_ticks_msec()+6000
	var beside := func(): return player._captions.tracks.filter(func(t): return t.get("external",false))
	while (beside.call().is_empty() or player.subtitles.requested_track<=0) and Time.get_ticks_msec()<due: await process_frame
	var titles: Array = beside.call().map(func(t): return t.title)
	var film := uri.get_file().uri_decode().get_basename()
	check(titles==([film+".zh.srt",film+".fr.ass"] if uri.begins_with("cloud://") else ["zh · SRT"] if uri.begins_with("dlna://") else ["Chinese","English"] if net._saved[uri.get_slice("/",2)].provider=="fnos" else ["Chinese","English","Sample.chi.sup"]),"Subtitles beside the film "+str(titles))
	check(player.subtitles.requested_track>0 and player._captions.loaded(player.subtitles.requested_track),"The first one is on")
	if titles.size()>=2:
		var second: int = beside.call()[1].id
		check(player.set_subtitle_track(second),"Another one can be chosen")
		while not player._captions.loaded(second) and Time.get_ticks_msec()<due and (uri.begins_with("medialib://")): await process_frame
		check(not uri.begins_with("medialib://") or player.subtitles.requested_track==second and player._captions.loaded(second),"The other one is on")
	if titles.size()==3:
		var drawn: int = beside.call()[2].id
		check(not player._captions.loaded(drawn) and player.set_subtitle_track(drawn),"Pictures are fetched once they are wanted")
		while not player._captions.loaded(drawn) and Time.get_ticks_msec()<due+6000: await process_frame
		check(player.subtitles.requested_track==drawn and player._captions.bitmap(drawn,2000,0xffffff,100).get("width")==64,"The server's SUP is on "+str(player.subtitle_file_error))
	if uri.begins_with("cloud://"):
		# The second time the remembered sound file takes over while these are being read.
		due = Time.get_ticks_msec()+12000
		while net._segments.is_empty() and Time.get_ticks_msec()<due: await process_frame
		check(not net._segments.is_empty(),"Comments beside the film")
	if not uri.begins_with("dlna://") and not uri.contains("@"): await sound()
	if uri.begins_with("cloud://"): check(net.mpv_danmaku_segment(player.media.session_id,1)!='{"items":[]}',"Comments go on with the other sound")
	until = maxi(until,Time.get_ticks_msec()+6000)
	check(player.seek_absolute(4300,"exact"),"Network seek")
	while player.control.in_flight and Time.get_ticks_msec() < until: await process_frame
	check(not player.control.in_flight and absf(player._desktop_texture.get_meta("pcvr_pts_ms",-1) - 4300) < 150,"Seek range PTS")
	player.close_video()
	await process_frame

## A film of a drive with nothing but an IDX and its SUB, two languages in them.
func drawn(uri: String) -> void:
	check(player.open_library(uri,"reel.mp4",{},true),"Open the film with pictures")
	var beside := func() -> Array: return player._captions.tracks.filter(func(t): return t.get("external",false))
	var on := func() -> bool: return player.subtitles.requested_track>0 and player._captions.loaded(player.subtitles.requested_track)
	var due := Time.get_ticks_msec()+15000
	while not (beside.call().size()==2 and on.call()) and Time.get_ticks_msec()<due: await process_frame
	check(beside.call().map(func(t): return t.get("language"))==["en","zh"] and on.call(),"Its languages are listed and one is on "+str(beside.call()))
	if beside.call().size()==2:
		for row in beside.call():
			if row.id!=player.subtitles.requested_track: check(player.set_subtitle_track(row.id),"The other language")
			while not player._captions.loaded(row.id) and Time.get_ticks_msec()<due: await process_frame
			check(player.subtitles.requested_track==row.id and [2000,6000].map(func(ms): return not player._captions.bitmap(row.id,ms,0xffffff,100).is_empty())==[row.language=="en",row.language=="zh"],"Pictures of "+row.language)
	check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://picture-subtitles")),"No copy is left")
	player.close_video()

## The sound file a server keeps beside the film takes the place of the film's own.
func sound() -> void:
	var others: Array = player._audio_tracks.filter(func(t): return t.get("external",false))
	check(others.size()==1 and others[0].title.ends_with(".si.mix.m4a"),"Sound beside the film "+str(others))
	if others.is_empty(): return
	var due := Time.get_ticks_msec()+8000
	# The second time the film is opened, the player puts it on by itself.
	while (player._opening or player._candidate or player._waiting_audio) and Time.get_ticks_msec()<due: await process_frame
	if player.audio_track_id!=others[0].id:
		check(player.select_audio_track(others[0].id),"Accepts it "+str([player.media.state,player.control.in_flight,player._opening]))
	while player._waiting_audio and Time.get_ticks_msec()<due: await process_frame
	check(int(player.media.playback.details.audio_track_id)==others[0].id,"Changes over "+str(player.picker_error))

## The picture of one row of a list, asked for as the prefetcher asks.
func small(uri: String,kind: String) -> Array:
	var id: int = net.local_thumbnail_request(JSON.stringify({"uri":uri,"kind":kind,"sample_limit":8}))
	var due := Time.get_ticks_msec()+8000
	var state: Dictionary = JSON.parse_string(net.local_thumbnail_state(id))
	while state.state=="reading" and Time.get_ticks_msec()<due:
		await process_frame
		state = JSON.parse_string(net.local_thumbnail_state(id))
	var image := Image.new()
	var bytes: PackedByteArray = net.local_thumbnail_take(id)
	return [state,not bytes.is_empty() and image.load_jpg_from_buffer(bytes)==OK]

func house() -> void:
	var saved := await wait_result(net.media_dlna_save(JSON.stringify({"host":"127.0.0.1","port":port})))
	var id: String = saved.servers[0].id if saved.get("servers",[]).size()==1 else ""
	check(not id.is_empty(),"DLNA server")
	if id.is_empty(): return
	var list := await wait_result(net.media_dlna_browse(id,"0"))
	var rows := {}
	for row in list.get("entries",[]): rows[row.id] = row
	check(rows.size()==7,"DLNA list "+str(rows.keys()))
	if rows.size()!=7: return
	check(str(rows.shown.get("cover","")).ends_with("/cast.png") and not rows.inner.has("cover") and str(rows.clip.get("cover","")).ends_with("/cast.png"),"DLNA covers")
	check(str(rows.photo.get("thumbnail_uri","")).ends_with("?small") and not rows.plain.has("thumbnail_uri"),"DLNA small pictures")
	check(rows.book.kind=="book" and rows.book.title=="A story.epub" and rows.song.get("audio_import_title")=="A song.flac","DLNA book and song")
	check(rows.values().all(func(r): return r.container or r.uri=="dlna://"+id+"/"+r.id),"DLNA identities")
	var got := await small(rows.plain.uri,"image")
	check(got[0].state=="ready" and got[1] and got[0].uri==rows.plain.uri,"A picture without a small one")
	got = await small("dlna://"+id+"/inner","folder")
	check(got[0].state=="ready" and got[1] and got[0].get("entry",{}).get("id")=="plain","The picture of a DLNA folder")
	var address := []
	net.book_source(rows.book.uri,func(reply): address.append(reply.get("source",{}).get("url","")))
	net.book_source(rows.photo.uri,func(reply): address.append(reply.get("source",{}).get("url","")))
	var due := Time.get_ticks_msec()+8000
	while address.size()<2 and Time.get_ticks_msec()<due: await process_frame
	check(address.any(func(u): return u.ends_with("/house/story.epub")),"A DLNA book opens "+str(address.size()))
	check(address.any(func(u): return u.ends_with("/cast.png")),"A file told of only in its folder")
	await play(rows.clip.uri)
	var pictures := ProjectSettings.globalize_path("user://folder of pictures")
	DirAccess.make_dir_recursive_absolute(pictures)
	for name in ["a.png","Poster.png"]: Image.create(320,180,false,Image.FORMAT_RGB8).save_png(pictures.path_join(name))
	got = await small("file://"+pictures.uri_encode().replace("%2F","/"),"folder")
	check(got[0].state=="ready" and got[1] and Sources.MediaUri.decode_path(str(got[0].uri).trim_prefix("file://"))==pictures.path_join("Poster.png"),"The picture of a folder of this PC")
	await wait_result(net.media_dlna_remove(id))
	# A film of a server that is on this network no more: named, after the one search for it, which is left out here.
	var told := []
	net._serial += 1
	net._pending[net._serial] = {"begin_ms":Time.get_ticks_msec(),"op":"stream","args":{"uri":"dlna://gone/film"},"callback":func(stream): told.append(stream),"owner":"gone"}
	net._seeking = [[net._serial,"stream","gone",{},Callable()]]
	net._dlna_sought()
	await process_frame
	var Failure := preload("res://pcvr/open_failure.gd")
	var reason: String = Failure.report(net.open_facts,"dlna").reason
	check(told==[null] and reason=="dlna_server_missing" and preload("res://scripts/i18n.gd").texts("zh").get(Failure.message({"reason":reason}),"").contains("这台电脑"),"A missing DLNA server: %s"%[net.open_facts])

## What the log says about progress that does not arrive (MediaServerPlayback.kt).
func refused(id: String) -> void:
	net._report_outcomes.erase(id)
	var lines: Array[int] = []
	var tell := func(answer: Dictionary) -> void:
		net._note_report(id,"progress",answer)
		lines.append(net._report_outcomes[id].lines)
	for i in 3: tell.call({})
	check(lines==[1,1,1],"Once while it works")
	for i in 12: tell.call({"state":"error","http_status":500})
	check(net._report_outcomes[id]=={"last":"http_500","failed":12,"lines":3},"When it starts to fail and at the tenth: %s"%[net._report_outcomes[id]])
	tell.call({"state":"error","http_status":0})
	tell.call({})
	check(net._report_outcomes[id]=={"last":"ok","failed":0,"lines":5},"When the reason changes and when it ends: %s"%[net._report_outcomes[id]])

func search(cloud: String,folder: Dictionary) -> void:
	var path := "/"+cloud+"/sub"
	check(folder.get("search_scopes")==["current"] and net._public("cloud")[0].search_scopes==["current"],"WebDAV offers a search")
	var found := await wait_result(net.media_cloud_search(path,"CLIP","current","all","",false))
	check(found.get("source")=="cloud_search" and found.get("query")=="CLIP" and found.get("entries",[]).size()==2 and found.next_cursor=="","Search one folder")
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
	var beside: Array = ["a.mkv","._a.mkv","._b.mkv"].map(func(n): return {"title":n,"container":false,"kind":"video"})
	var kept: Array = net.Cloud.dav_matches(beside,"mkv","all").map(func(r): return r.title)
	kept.sort()
	check(kept==["._b.mkv","a.mkv"],"What macOS leaves is not found "+str(kept))
	var hits: Array = ["/x/a.mkv","/x/._a.mkv","/y/._a.mkv"].map(func(at): return {"path":at,"name":at.get_file(),"is_dir":false,"size":5,"id":at,"token":at})
	var got := net.Cloud.search_page({"path":"/1/x","scope":"all","kind":"all","cursor":"","query":"a"},{"content":hits})
	check(got.entries.map(func(r): return r.relative_path)==["/x/a.mkv","/y/._a.mkv"],"Nor by a drive's own search "+str(got.entries.map(func(r): return r.relative_path)))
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

## What the funnel of a server offers, and the films that carry what was ticked in it.
func funnel(body: Dictionary,capabilities: Dictionary) -> void:
	check("genres" in capabilities.get("facets",[]) and "tags" in capabilities.get("facets",[]),"The server's filters are known")
	for pair in [["genres","Drama"],["tags","Sea"]]:
		var offered := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"candidates","kind":pair[0],"q":"","page":1},true))))
		check(offered.get("entries",[]).map(func(row): return [row.id,row.name])==[[pair[1],pair[1]]],"Offered "+str(pair[0]))
	for tag in ["Sea","Night"]:
		var found := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"browse","mode":"scenes","page":1,"q":"","library_id":"","genres":["Drama"],"tags":[tag]},true))))
		check(found.get("entries",[]).size()==int(tag=="Sea") and int(found.get("total",-1))==int(tag=="Sea"),"Films of both: "+tag)

## A film of a season is followed by the next number, however the server lists them.
## The performers starred on the server: read, starred, listed, and the star taken off again.
func performers(body: Dictionary,capabilities: Dictionary,kept: bool) -> void:
	check(capabilities.get("favorite_people",false)==kept,"Who keeps stars on performers")
	var listed := body.merged({"action":"browse","mode":"people","favorites":true,"q":"","library_id":""},true)
	if not kept: return
	for starred in [true,false]:
		var one := {"scene_id":"actor","action":"person"}
		var before := await wait_result(net.media_server_request(JSON.stringify(body.merged(one,true))))
		check(before.get("person",{}).get("name")=="Performer" and before.person.favorite!=starred,"A performer's own star")
		var star := await wait_result(net.media_server_request(JSON.stringify(body.merged(one.merged({"action":"favorite","favorite":starred},true),true))))
		check(star.get("favorite")==starred,"A star on a performer")
		var found := await wait_result(net.media_server_request(JSON.stringify(listed)))
		check(found.get("entries",[]).map(func(row): return [row.id,row.kind,row.has_cover])==([["actor","person",true]] if starred else []),"The starred performers")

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

## Original pictures of a media server: every press turns one, and the neighbour was fetched before it.
func pictures(id: String) -> void:
	var viewer := preload("res://pcvr/photo.gd").new()
	root.add_child(viewer)
	viewer.cast_source = weakref(net)
	var album: Array[Dictionary] = []
	for i in 3: album.append({"uri":"medialib://%s/photo/picture%d"%[id,i+1],"title":"Pair","kind":"image"})
	var settled := func(at: int) -> bool:
		var end := Time.get_ticks_msec()+8000
		while (viewer.loading or viewer.index!=at) and viewer.error.is_empty() and Time.get_ticks_msec()<end: await process_frame
		return viewer.index==at and viewer.error.is_empty() and viewer._texture!=null and viewer._texture.get_width()==320
	check(viewer.open_image(album[0].uri,album[0].title,album) and await settled.call(0),"Server photo opens "+viewer.error)
	var end := Time.get_ticks_msec()+8000
	while not viewer._prefetched.get(1,{}).get("decoded",false) and Time.get_ticks_msec()<end: await process_frame
	check(viewer._prefetched.get(1,{}).get("result",{}).has("image"),"The next one is prepared")
	for at in [1,2,1]: check(viewer.navigate(at-viewer.index) and await settled.call(at),"One press turns to photo %d %s"%[at,viewer.error])
	viewer.close_image()
	check(viewer._pc_kept.is_empty() and viewer._pc_ahead.is_empty(),"Nothing fetched is left")
	viewer.queue_free()

class Kept extends "res://pcvr/photo_originals.gd":
	var taken := 0
	func take(uri: String) -> Dictionary:
		var found := super(uri)
		if not found.is_empty(): taken += 1
		return found

## A picture seen once opens from this PC the next time, unless it changed there or may not be remembered.
func kept(row: Dictionary,label: String) -> void:
	var store := Kept.new()
	store.place = "user://kept-"+net._id()
	net.originals = store
	net.set_photo_originals_limit(64)
	var look := func(item: Dictionary,private := false) -> bool:
		var viewer := preload("res://pcvr/photo.gd").new()
		root.add_child(viewer)
		viewer.cast_source = weakref(net)
		if private: viewer.ephemeral_uri = item.uri
		viewer.open_image(item.uri,item.title,[item])
		var end := Time.get_ticks_msec()+8000
		while (viewer.loading or not viewer._texture) and viewer.error.is_empty() and Time.get_ticks_msec()<end: await process_frame
		var shown: bool = viewer._texture!=null and viewer._texture.get_width()==320
		viewer.close_image()
		viewer.queue_free()
		store.shutdown()
		return shown
	check(await look.call(row,true) and store.bytes_kept()==0,label+": a private picture leaves nothing")
	check(await look.call(row) and store.bytes_kept()>0 and store.taken==0,label+": viewed, then kept")
	var size := store.bytes_kept()
	check(JSON.parse_string(net.photo_cache_usage()).original_bytes==size,label+": counted in the settings")
	check(await look.call(row) and store.taken==1,label+": opens from this PC")
	var names := DirAccess.get_files_at(store.place)
	check(names.size()==1 and not names[0].contains("photo") and not names[0].contains("picture"),label+": its name says nothing "+str(names))
	var again := Kept.new() # the next start
	again.place = store.place
	again.set_limit(1<<26)
	again.shutdown()
	check(again.bytes_kept()==size,label+": found again after a restart")
	var changed := row.merged({"size":int(row.get("size",0))+1},true) if int(row.get("size",0))>0 else row.merged({"modified":5000,"size":size+1},true)
	check(await look.call(changed) and store.taken==1,label+": changed there, so fetched")
	await look.call(row)
	net.clear_photo_cache() # "Clear all caches"
	check(store.bytes_kept()==0 and DirAccess.get_files_at(store.place).is_empty(),label+": cleared")
	await look.call(row)
	net.set_photo_originals_limit(0)
	store.shutdown()
	check(DirAccess.get_files_at(store.place).is_empty(),label+": off keeps nothing")
	net.originals = preload("res://pcvr/photo_originals.gd").new()

const SMALL := "UklGRsoAAABXRUJQVlA4IL4AAADwBQCdASooABgAP5m+0GA5MKklqqwDIDMJbGd7S13GHHPinWQsOAk2SBQ/oz0IQgbBc3/f6yF6rgD+ubtIhY25HcwxzKd8M+Ee5xJ/KOlGmDAeuMBoGsCAWgrHTNoX5H8oRv3C7vtvAfKEfYqkAMv7ubz00utlkX1nThCQMtDLS7kpYxbszTlHLwFsV++o39B9u9M1JFhb06ouhOsQJY9zB1zhrHAu9bPoYEYWips+R3z4cRIoivKVG1IWAAAA" # a WebP, as Quark's are

## The small picture a drive already has of a film stands for it in the list.
func drive_pictures(cloud: String) -> void:
	var found: Dictionary = net._cloud.page({"path":"/"+cloud,"subtitle":false,"folder_id":"","order":"source","orders":["source"],"fallback":false,"offset":0,"page_size":48},{"offset":0,"next_offset":-1,"total":2,"page_size":48,"items":[
		{"name":"a.mp4","id":"7","folder":false,"size":9,"modified":5000,"created":0,"thumb":true},
		{"name":"b.mp4","id":"8","folder":false,"size":9,"modified":5000,"created":0}]})
	check(found.entries.map(func(r): return r.get("thumb",false))==[true,false],"Only a film with one says so")
	var item := {"uri":found.entries[0].uri,"kind":"video","thumb":true,"cloud_id":"7","size":9,"modified":5000}
	var settle := func(wanted: Dictionary) -> Array:
		var ticket := net.local_thumbnail_request(JSON.stringify(wanted))
		var end := Time.get_ticks_msec()+12000
		var reply: Dictionary = JSON.parse_string(net.local_thumbnail_state(ticket))
		while reply.state=="reading" and Time.get_ticks_msec()<end:
			await process_frame
			reply = JSON.parse_string(net.local_thumbnail_state(ticket))
		return [reply,net.local_thumbnail_take(ticket)]
	var account: Dictionary = net._saved[cloud]
	net._saved[cloud] = account.merged({"provider":"quark_open","mount":"/"+"0".repeat(36)},true)
	var asked: Array = await settle.call(item)
	net._saved[cloud] = account
	check(asked[0].state=="temporary","One that is not listed any more is asked for again later "+str(asked[0]))
	var real: Callable = net._apart.fetch_small
	net._apart.fetch_small = func(_item: Dictionary,callback: Callable) -> int:
		callback.call_deferred({"result":"ready","picture":SMALL})
		return 1
	var shown: Array = await settle.call(item)
	check(shown[0].state=="ready" and int(shown[0].size)==9 and int(shown[0].modified)==5000 and not shown[0].has("facts") and shown[1].size()>100,"Drawn "+str(shown[0]))
	net._apart.fetch_small = func(_item: Dictionary,callback: Callable) -> int:
		callback.call_deferred({"result":"none"})
		return 1
	check((await settle.call(item))[0].state=="missing","The drive has none")
	net._apart.fetch_small = real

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
		await pictures(id)
		if provider=="emby": await kept({"uri":"medialib://%s/photo/picture1"%id,"title":"Pair","kind":"image"},"Server")
		for enabled in [true,false]:
			var star := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"favorite","favorite":enabled},true))))
			check(star.get("favorite")==enabled,"Server favorite")
		var stars := await wait_result(net.media_server_request(JSON.stringify(body.merged({"action":"browse","favorites":true},true))))
		check(stars.get("entries",[]).size()==1 and stars.entries[0].container,"Series favorites across libraries")
		if provider=="emby": await funnel(body,home.capabilities)
		await performers(body,home.capabilities,provider!="fnos")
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
	net._cloud.program = preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Cloud.exe")
	await house()
	var cloud := await login("webdav","demo-only")
	check(not cloud.is_empty(),"Missing saved WebDAV account")
	if not cloud.is_empty():
		var base := await wait_result(net.media_cloud_browse("",false))
		check(base.entries[0].id == "/" + cloud,"Cloud root")
		var listing := await wait_result(net.media_cloud_browse("/" + cloud,false))
		check(listing.get("entries",[]).size() == 1 and listing.entries[0].container,"Depth and origin")
		var folder := await wait_result(net.media_cloud_browse("/" + cloud + "/sub",false))
		await search(cloud,folder)
		await drive_pictures(cloud)
		refused(cloud)
		if not folder.get("entries",[]).is_empty():
			var uri: String = folder.entries[0].uri
			check(uri.ends_with("clip%20%2B%20%2520.mp4"),"WebDAV name encoding")
			await play(uri)
			await drawn("cloud://"+cloud+"/pictures/reel.mp4")
			var odd: Array = folder.entries.filter(func(row): return row.title=='Who? "Me": 1*2.strm')
			check(odd.size()==1 and player.open_library(odd[0].uri,odd[0].title,{},true),"A name Windows would not allow")
			var opened := Time.get_ticks_msec()+8000
			while (player._opening or player._candidate) and Time.get_ticks_msec()<opened: await process_frame
			check(odd.size()==1 and player.local_uri==odd[0].uri and player._desktop_texture!=null,"The film a .strm of a drive names")
			player.close_video()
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
				await kept(photos[0],"Drive")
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

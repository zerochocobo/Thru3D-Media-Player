extends SceneTree
## A server's moving covers, played by the page's own code, and the cover a film carries.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

class Page extends Node:
	signal composition_nodes_changed(nodes: Array)
	var platform: Node

class Browser extends RefCounted:
	var menu: Node
	var server := {"id":"home"}
	var generation := 3
	func _image_request(row: Dictionary) -> Dictionary:
		return {"scene_id":row.cover_image.id,"image_type":row.cover_image.image_type,"image_index":row.cover_image.image_index,"image_tag":"","max_width":512}
	func _request_image_key(req: Dictionary) -> String: return "%s/%s"%[req.scene_id,req.image_type]

const Track := preload("res://scripts/media_artwork_track.gd")
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
var http := TCPServer.new()
var peers := {}
var asked := []
var pictures := {} # route part: bytes
var checks := 0
var failed := false
var answers := {}

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _process(_delta: float) -> bool:
	while http.is_connection_available(): peers[http.take_connection()] = PackedByteArray()
	for peer: StreamPeerTCP in peers.keys():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()>0: peers[peer] += peer.get_data(peer.get_available_bytes())[1]
		var text: String = peers[peer].get_string_from_utf8()
		if text.find("\r\n\r\n")<0: continue
		var route := text.get_slice(" ",1)
		asked.append(route)
		var body := PackedByteArray()
		for part: String in pictures:
			if route.contains(part): body = pictures[part]
		peer.put_data(("HTTP/1.1 %s\r\nContent-Type: image/webp\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%["404 X" if body.is_empty() else "200 OK",body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func wait(condition: Callable,ms := 12000) -> bool:
	var until := Time.get_ticks_msec()+ms
	while Time.get_ticks_msec()<until:
		if condition.call(): return true
		await process_frame
	return false

func card(poster: Texture2D,item: String) -> Dictionary:
	var surface := MeshInstance3D.new()
	surface.mesh = QuadMesh.new()
	surface.material_override = StandardMaterial3D.new()
	surface.material_override.albedo_texture = poster
	root.add_child(surface)
	return {"surface":surface,"poster":poster,"footprint":Vector2(0.32,0.18),"edge":160,"lookup":"","key":item,
		"candidates":[{"key":item,"req":{"scene_id":item,"image_type":"Primary","image_index":0,"image_tag":"t","max_width":512}}]}

func covers() -> void:
	var samples := OS.get_cmdline_user_args()[0].get_base_dir()
	pictures = {"/moving/":FileAccess.get_file_as_bytes(samples.path_join("pcvr-moving.webp")),"/still/":FileAccess.get_file_as_bytes(samples.path_join("cover.png")),
		"/broken/":FileAccess.get_file_as_bytes(samples.path_join("pcvr-moving.webp")).slice(0,400)}
	check(pictures["/moving/"].size()>1000,"Moving sample")
	check(http.listen(0,"127.0.0.1")==OK,"Fixture listener")
	var files: Node = preload("res://pcvr/network.gd").new()
	root.add_child(files)
	files._saved["home"] = {"id":"home","kind":"server","name":"Films","provider":"emby","url":"http://127.0.0.1:%d"%http.get_local_port(),"username":"demo","token":"demo","user":"u1"}
	files.media_list.connect(func(id,raw): answers[id] = JSON.parse_string(raw))
	var page := Page.new()
	page.platform = files
	root.add_child(page)
	var browser := Browser.new()
	browser.menu = page
	var poster := ImageTexture.create_from_image(Image.create(32,18,false,Image.FORMAT_RGB8))
	var stills := {}
	var play := func(item: String,until: Callable) -> RefCounted:
		var track := Track.new(card(poster,item),0)
		var end := Time.get_ticks_msec()+40000
		while Time.get_ticks_msec()<end and not until.call(track):
			var now := Time.get_ticks_msec()
			track.tick(browser,stills,{},now)
			if track.request>0 and answers.has(track.request): track.receive(browser,stills,{},answers[track.request],now)
			await process_frame
		return track
	var seen := {}
	var moving: RefCounted = await play.call("moving",func(track):
		if track.texture: seen[track._token] = true
		return seen.size()>=12 or track.finished)
	check(seen.size()>=12 and moving.session>0,"Frames follow one another, and start again after the last: %d"%seen.size())
	check(moving.texture and moving.texture.get_size()==Vector2(160,90),"At the size of the card: %s"%[moving.texture.get_size() if moving.texture else null])
	check(moving.slot.surface.material_override.albedo_texture==moving.texture,"On the card")
	check(asked.size()==1 and asked[0].contains("Images/Primary") and not asked[0].contains("maxWidth"),"The original was asked for, once: %s"%[asked])
	moving.close(page)
	check(files._artwork._sessions.is_empty() and moving.slot.surface.material_override.albedo_texture==poster,"Left, the poster is back and nothing runs")
	var still: RefCounted = await play.call("still",func(track): return track.finished)
	check(still.finished and still.texture==null and stills.has("still"),"A still picture stays as it is and is remembered")
	var broken: RefCounted = await play.call("broken",func(track): return track.finished)
	check(broken.finished and broken.texture==null and not stills.has("broken"),"A damaged one keeps its poster")
	check(files._artwork._sessions.is_empty() and files._artwork._files.is_empty() and files._artwork._held==0,"Nothing is kept")
	var none: RefCounted = await play.call("none",func(track): return track.finished)
	check(none.finished and not stills.has("none"),"A picture that is not there")
	# Leaving the page with one playing.
	await play.call("moving",func(track): return track.texture!=null or track.finished)
	check(files._artwork._sessions.size()==1,"One plays")
	files._saved.erase("home")
	page.queue_free()
	files.queue_free()
	for i in 3: await process_frame
	check(files==null or not is_instance_valid(files),"Closed while one plays")
	http.stop()

func films() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-cover-tests.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	var source := OS.get_cmdline_user_args()[0].get_base_dir()
	var stored := func(name: String) -> Image:
		var opened := [false]
		await wait(func():
			opened[0] = opened[0] or video.open_library(video.sources.video_uri(source.path_join(name)),name,{},true)
			return opened[0],3000)
		if not await wait(func(): return video.local_uri.ends_with(name) and Thumbnails.has_played_picture(video.local_uri),9000):
			print("PCVR_COVERS none for ",name," drawn=",video._drawn_pts," history=",video.history_enabled," session=",[video._desktop_session,video._pc_cover_session])
			return null
		await wait(func(): return FileAccess.file_exists(Thumbnails.path_for(video.local_uri)),4000)
		return Image.load_from_file(Thumbnails.path_for(video.local_uri))
	var own: Image = await stored.call("pcvr-cover.mkv")
	var color := own.get_pixel(own.get_width()/2,own.get_height()/2) if own else Color.BLACK
	print("PCVR_COVERS film=",color," size=",own.get_size() if own else null)
	check(own!=null and absf(color.r-0.125)<0.06 and absf(color.g-0.627)<0.06 and absf(color.b-0.25)<0.06,"The film's own cover is its picture in the lists")
	var shot: Image = await stored.call("synthetic-audio.mp4")
	var plain := shot.get_pixel(shot.get_width()/2,shot.get_height()/2) if shot else color
	print("PCVR_COVERS shot=",plain," size=",shot.get_size() if shot else null)
	check(shot!=null and not plain.is_equal_approx(color),"A film without one shows a moment of it")
	# The user's own choice, paused on another moment: it stands before the automatic one, here and after a clean-up.
	var uri: String = video.local_uri
	video.pause_playback()
	video.seek_absolute(int(video.control.duration_ms*0.8),"exact")
	await wait(func(): return not video.control.in_flight and video.preview_ready(),6000)
	check(video.preview_needs().is_empty() and video.preview_ready(),"The picture on show can be taken "+video.preview_needs())
	app._execute_shortcut("set_preview")
	check(await wait(func(): return Thumbnails.Chosen.has(uri),4000),"It is kept")
	var mine := Image.load_from_file(Thumbnails.Chosen.path_of(uri.sha1_text())) if Thumbnails.Chosen.has(uri) else null
	print("PCVR_COVERS chosen=",mine.get_size() if mine else null," automatic=",Thumbnails.has_played_picture(uri))
	check(mine!=null and mine.get_size()==shot.get_size() and mine.get_data()!=shot.get_data(),"And is the moment on show")
	check(video.restore_preview()=="Automatic preview restored" and not Thumbnails.Chosen.has(uri),"The automatic one comes back")
	video.close_video()
	app.queue_free()
	for i in 3: await process_frame

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	await covers()
	await films()
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

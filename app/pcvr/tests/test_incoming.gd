extends SceneTree
## Scenes, models, pictures and songs that are on a share or a cloud drive, brought into the player's collections.
const Share := preload("res://scripts/co_watch/media_share.gd")
class Served extends Share.Client:
	var file: FileAccess
	var slow := false
	var asked := 0
	func read(_stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
		asked += 1
		if slow and offset>0: return asked # nothing more comes
		file.seek(offset)
		on_data.call(offset,file.get_buffer(length))
		on_end.call(true)
		return asked
	func cancel(_id: int) -> void: pass

var failed := false
var checks := 0
var files: Node
var served := {} # name -> [Served, Proxy]
func _initialize() -> void: run.call_deferred()
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(seconds: float,done: Callable) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if done.call(): return true
		await process_frame
	return done.call()

## [path] as one drive has it. Each has its own address, so each is its own drive.
func drive(path: String,slow := false) -> String:
	var client := Served.new()
	client.file = FileAccess.open(path,FileAccess.READ)
	client.slow = slow
	var proxy := Share.Proxy.new(client)
	proxy.sizes[7] = client.file.get_length()
	process_frame.connect(proxy.poll)
	var id := "dav%d"%served.size()
	served[id] = [client,proxy]
	files._saved[id] = {"id":id,"kind":"cloud","name":"Drive","provider":"webdav","url":"http://127.0.0.1:%d/7"%proxy.port,"username":"demo","password":"demo"}
	return "cloud://"+id+"/"+path.get_file().uri_encode()

func share(path: String) -> String:
	files._saved["nas"] = {"id":"nas","kind":"smb","name":"Share","host":"127.0.0.1/"+path.substr(0,1)+"$","user":"","password":""}
	return "smb://nas/"+path.substr(3)

func leftovers() -> int:
	return Array(DirAccess.get_files_at("user://")).filter(func(name): return name.begins_with("pcvr-incoming-")).size()

func added(library: Object,uri: String,title: String,size: int) -> String:
	var got := []
	var hear := func(id: String,_fresh: bool): got.append(id)
	library.added.connect(hear)
	var begun: bool = library.add(uri,title,size)
	if begun: await until(20,func(): return not library.busy)
	library.added.disconnect(hear)
	return str(got[0]) if got else ""

func run() -> void:
	var base := ProjectSettings.globalize_path("user://incoming-%d"%Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(base)
	var stale := FileAccess.open("user://pcvr-incoming-0123456789abcdef.glb",FileAccess.WRITE)
	stale.store_string("left")
	stale.close()
	files = preload("res://pcvr/network.gd").new()
	root.add_child(files)
	check(leftovers()==0,"What an ended run left is gone")
	var made := {}
	for sort in ["scene","prop"]:
		var node := Node3D.new()
		var solid := MeshInstance3D.new()
		solid.mesh = BoxMesh.new()
		solid.mesh.size = Vector3(1,2 if sort=="scene" else 3,1)
		node.add_child(solid)
		solid.owner = node
		var state := GLTFState.new()
		var document := GLTFDocument.new()
		document.append_from_scene(node,state)
		made[sort] = base.path_join("模型 "+sort+".glb")
		check(document.write_to_filesystem(state,made[sort])==OK,"Made a model")
		node.free()
	var scenes := preload("res://scripts/scene_import/scene_import_library.gd").new()
	var props := preload("res://scripts/scene_import/scene_props_library.gd").new()
	for library in [scenes,props]:
		root.add_child(library)
		library.platform = files
		library.load_catalog()
		library.remove((scenes.entries if library==scenes else props.items).keys())
	var size: int = FileAccess.get_size(made.scene)
	var id := await added(scenes,drive(made.scene),"模型 scene.glb",size)
	check(not id.is_empty() and FileAccess.get_sha256(scenes.source_path(id))==FileAccess.get_sha256(made.scene),"A scene of a drive: "+scenes.error)
	check(leftovers()==0,"No second copy")
	var again := await added(scenes,drive(made.scene),"other.glb",size)
	check(again==id and scenes.entries.size()==1,"The same one is kept once")
	var held := await added(props,drive(made.prop),"模型 prop.glb",FileAccess.get_size(made.prop))
	check(not held.is_empty() and FileAccess.file_exists(props.source_path(held)),"A model to place: "+props.error)
	var picture := Image.create(320,200,false,Image.FORMAT_RGB8)
	picture.fill(Color.ORANGE)
	picture.save_png(base.path_join("画.png"))
	check(not (await added(props,drive(base.path_join("画.png")),"画.png",-1)).is_empty(),"A picture to place: "+props.error)
	check(not (await added(scenes,files.video_uri(made.prop),"本机.glb",-1)).is_empty(),"A file of this PC: "+scenes.error)
	if DirAccess.dir_exists_absolute("//127.0.0.1/"+base.substr(0,1)+"$/"):
		scenes.remove(scenes.entries.keys())
		check(not (await added(scenes,share(made.scene),"模型 scene.glb",-1)).is_empty(),"A scene of a share: "+scenes.error)
	# A drive that stops sending, and the viewer who gives up.
	var large := FileAccess.open(base.path_join("large.glb"),FileAccess.WRITE)
	large.store_buffer(FileAccess.get_file_as_bytes(made.scene))
	for i in 12: large.store_buffer(Crypto.new().generate_random_bytes(1024*1024))
	large.close()
	check(scenes.add(drive(base.path_join("large.glb"),true),"large.glb",-1) and scenes.busy,"Begun")
	await until(6,func(): return leftovers()==1)
	check(leftovers()==1 and scenes.progress()>=-1.0,"On its way")
	var began := Time.get_ticks_msec()
	scenes.cancel()
	check(not scenes.busy and scenes.error.is_empty(),"Cancelled at once")
	check(await until(10,func(): return leftovers()==0 and files._incoming._ending.is_empty()),"Its part goes too, in %d ms"%(Time.get_ticks_msec()-began))
	check(scenes.add("cloud://gone/a.glb","a.glb",-1)==false and not scenes.busy,"No such drive")
	var gone := drive(made.scene)
	served[gone.get_slice("/",2)][1].sizes.clear()
	check((await added(scenes,gone,"new.glb",-1)).is_empty() and not scenes.error.is_empty() and leftovers()==0,"A file that is not there: "+scenes.error)
	# A song.
	var importer := preload("res://scripts/background_audio_import.gd").new()
	root.add_child(importer)
	importer.platform = files
	var tone := AudioStreamWAV.new()
	tone.format = AudioStreamWAV.FORMAT_16_BITS
	tone.mix_rate = 22050
	var pcm := PackedByteArray()
	pcm.resize(22050*2)
	for i in 22050: pcm.encode_s16(i*2,int(9000*sin(i*0.12+Time.get_ticks_usec()%7)))
	tone.data = pcm
	tone.save_to_wav(base.path_join("歌曲.wav"))
	var songs := []
	importer.completed.connect(func(entry,_where): songs.append(entry))
	check(importer.start(drive(base.path_join("歌曲.wav")),"歌曲.wav"),"A song is asked for")
	await until(20,func(): return not importer.busy)
	check(songs.size()==1 and importer.owned(songs[0].path,true) and leftovers()==0,"A song of a drive: %s %s"%[importer.error,songs])
	if songs:
		check(importer.start(files.video_uri(base.path_join("歌曲.wav")),"歌曲.wav"),"Again, from this PC")
		await until(20,func(): return not importer.busy)
		check(songs.size()==2 and songs[1].id==songs[0].id and not songs[1].created,"It is the same song")
		importer.remove_copy(songs[0].path)
	FileAccess.open(base.path_join("bad.m4a"),FileAccess.WRITE).store_string("not a song at all")
	check(importer.start(drive(base.path_join("bad.m4a")),"bad.m4a") and await until(20,func(): return not importer.busy) and songs.size()<=2 and not importer.error.is_empty() and leftovers()==0,"What is no song: "+importer.error)
	scenes.remove(scenes.entries.keys())
	props.remove(props.items.keys())
	for node in [importer,scenes,props]: node.queue_free()
	files.queue_free()
	for frame in 3: await process_frame
	for name in DirAccess.get_files_at(base): DirAccess.remove_absolute(base.path_join(name))
	DirAccess.remove_absolute(base)
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

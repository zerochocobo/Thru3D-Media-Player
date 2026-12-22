extends SceneTree
## Synthetic GLB through the production library, source copy, loader and cache.
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const Props := preload("res://scripts/scene_import/scene_props_library.gd")
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Files := preload("res://pcvr/files.gd")
var failed := false
var checks := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_SCENE "+what)

func run() -> void:
	var home := ProjectSettings.globalize_path("user://")
	if OS.has_feature("template") or Array(DirAccess.get_files_at(home)).any(func(name): return name=="index.json" or name.begins_with("pcvr-")):
		push_error("PCVR_SCENE requires a clean isolated Test profile")
		quit(1)
		return
	var host := Files.new()
	root.add_child(host)
	var marker := Crypto.new().generate_random_bytes(10).hex_encode()
	var plain := ProjectSettings.globalize_path("user://fixture %20 "+marker+".glb")
	var source := Node3D.new()
	source.name = "Specimen"
	var box := MeshInstance3D.new()
	box.name = "Model"
	box.mesh = BoxMesh.new()
	source.add_child(box)
	box.owner = source
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	check(document.append_from_scene(source,state)==OK and document.write_to_filesystem(state,plain)==OK,"Create synthetic model")
	source.free()
	var uri := Files.video_uri(plain)
	var catalog := Library.new()
	var props := Props.new()
	root.add_child(catalog)
	root.add_child(props)
	catalog.load_catalog()
	props.load_catalog()
	var fresh_scenes := []
	var fresh_props := []
	catalog.added.connect(func(key,fresh): if fresh: fresh_scenes.append(key))
	props.added.connect(func(key,fresh): if fresh: fresh_props.append(key))
	var guard := FileAccess.open("user://index.json",FileAccess.WRITE)
	guard.store_string(marker)
	guard.close()
	var target := FileAccess.open("user://"+marker+".part",FileAccess.WRITE)
	target.store_string(marker)
	target.close()
	var rows := []
	host.media_list.connect(func(_id,json): rows.append_array(JSON.parse_string(json).entries))
	host.media_local_browse(plain.get_base_dir())
	var deadline := Time.get_ticks_msec()+6000
	while rows.is_empty() and Time.get_ticks_msec()<deadline: await process_frame
	check(rows.any(func(row): return row.get("kind")=="scene" and row.uri==uri),"Scene in real file picker")
	check(catalog.add(uri,plain.get_file(),FileAccess.get_size(plain)),"Begin scene import")
	check(props.add(uri,plain.get_file(),FileAccess.get_size(plain)),"Begin prop import")
	while (catalog.busy or props.busy) and Time.get_ticks_msec()<deadline: await process_frame
	check(fresh_scenes.size()==1 and fresh_props.size()==1,"Both libraries committed")
	if fresh_scenes.size()==1 and fresh_props.size()==1:
		var id := str(fresh_scenes.front())
		var prop := str(fresh_props.front())
		var scene_path := catalog.source_path(id)
		var model_path := props.source_path(prop)
		check(scene_path!=model_path and scene_path.get_base_dir()==plain.get_base_dir() and model_path.get_base_dir()==plain.get_base_dir(),"Distinct flat names")
		check(FileAccess.get_sha256(plain)==FileAccess.get_sha256(scene_path) and FileAccess.get_sha256(plain)==FileAccess.get_sha256(model_path),"Original data preserved")
		var loader := Loader.new()
		var loaded := loader.load_scene(scene_path,"low")
		check(loaded.has("root") and loaded.root.get_child_count()>0 and not loaded.cached,"Actual GLB load")
		if loaded.has("root"): loaded.root.free()
		var restored := loader.load_scene(scene_path,"low")
		check(restored.has("root") and restored.cached and not Cache.entries().is_empty(),"Packed model restored")
		if restored.has("root"): restored.root.free()
		check(catalog.remove([id]) and FileAccess.file_exists(model_path),"Remove scene while prop survives")
		check(props.remove([prop]) and FileAccess.file_exists(plain),"Remove prop while original survives")
	check(FileAccess.get_file_as_string("user://index.json")==marker and FileAccess.get_file_as_string("user://"+marker+".part")==marker,"No collateral cleanup")
	var occupied := "user://pcvr-prop-source-"+Cache.key(plain,"prop-source")+".glb"
	check(DirAccess.copy_absolute(plain,ProjectSettings.globalize_path(occupied))==OK,"Unregistered copy fixture")
	check(props.add(uri,plain.get_file(),FileAccess.get_size(plain)),"Try second import")
	deadline = Time.get_ticks_msec()+5000
	while props.busy and Time.get_ticks_msec()<deadline: await process_frame
	check(props.items.is_empty() and FileAccess.get_sha256(occupied)==FileAccess.get_sha256(plain),"Never adopt or delete unregistered duplicate")
	var collision := Crypto.new().generate_random_bytes(16).hex_encode()
	for suffix in [".scn",".json",".partial.scn"]:
		var foreign := FileAccess.open("user://pcvr-model-"+collision+suffix,FileAccess.WRITE)
		foreign.store_string(marker)
		foreign.close()
	var dummy := Node3D.new()
	check(not Cache.has(collision) and Cache.store(collision,dummy,{})!=OK,"Unowned cache rejected")
	dummy.free()
	Cache.remove(collision)
	for suffix in [".scn",".json",".partial.scn"]:
		check(FileAccess.get_file_as_string("user://pcvr-model-"+collision+suffix)==marker,"Preserve collision "+suffix)
	for folder in ["scene_import","scene_props","sources","thumbs","poses"]:
		check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://"+folder)),"No data directory "+folder)
	var canvas := preload("res://scripts/toolbox/doodle_canvas.gd").new()
	root.add_child(canvas)
	canvas.begin_stroke(Vector3.ZERO)
	canvas.extend_stroke(Vector3.RIGHT)
	canvas.end_stroke()
	var store := preload("res://scripts/toolbox/doodle_store.gd").new()
	for suffix in [".part",".bak",""]:
		var draft := store._path()+str(suffix)
		guard = FileAccess.open(draft,FileAccess.WRITE)
		guard.store_string(marker)
		guard.close()
		check(not store._write(store._path(),{"version":1,"empty":true}) and FileAccess.get_file_as_string(draft)==marker,"Protect unrelated draft "+suffix)
		DirAccess.remove_absolute(draft)
	var paper := preload("res://scripts/book_paper_picture.gd")
	guard = FileAccess.open(paper.PATH,FileAccess.WRITE)
	guard.store_string(marker)
	guard.close()
	check(not preload("res://pcvr/scene_cache.gd").write_paper(paper.PATH,plain,Image.create(16,16,false,Image.FORMAT_RGB8)) and FileAccess.get_file_as_string(paper.PATH)==marker,"Never replace unowned paper")
	var staging := store.staging(store.directory)
	var drawing := preload("res://scripts/toolbox/doodle_output.gd")._generate(canvas.snapshot(),staging,false,true,store,null)
	var public_path := staging.get_base_dir().path_join(staging.get_file().trim_prefix("pcvr-"))
	check(drawing.has("center") and not FileAccess.file_exists(staging) and FileAccess.get_size(public_path)>128,"Export drawing beside executable")
	var model := Loader.new().load_scene(public_path,"low",{"use_cache":false})
	check(model.has("root"),"Reimport exported drawing")
	if model.has("root"): model.root.free()
	check(props.adopt_generated_glb(public_path,"Other").is_empty() and FileAccess.file_exists(public_path),"Refuse to adopt arbitrary drawing")
	var source_copy := store.staging(props._sources())
	var again := preload("res://scripts/toolbox/doodle_output.gd")._generate(canvas.snapshot(),source_copy,false,false,store,null)
	var new_item := props.adopt_generated_glb(source_copy,"Drawing")
	check(again.has("center") and not new_item.is_empty() and FileAccess.file_exists(props.source_path(new_item)),"Place new drawing in props library")
	print("PCVR_SCENE checks=",checks," failed=",failed)
	quit(1 if failed else 0)

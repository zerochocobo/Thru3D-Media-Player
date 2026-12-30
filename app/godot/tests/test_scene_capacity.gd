extends SceneTree
## Run in the source project and the staged Windows Test project. Never use
## the viewer's catalogue or their models. A tiny stand-in per ID suffices.
const Library := preload("res://scripts/scene_import/scene_import_library.gd")

func _initialize() -> void:
	var expected := int(OS.get_environment("TEST_SCENE_SLOTS"))
	if expected <= 0: expected = 1000
	var home := ProjectSettings.globalize_path("res://../../build/output/scene-import/slots-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(home): quit(1); return
	var ok := _exercise(home, expected)
	# This unique folder was created above. Only this fixture's files are here.
	for sub in DirAccess.get_directories_at(home):
		var folder := home.path_join(sub)
		for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(file))
		DirAccess.remove_absolute(folder)
	for file in DirAccess.get_files_at(home): DirAccess.remove_absolute(home.path_join(file))
	DirAccess.remove_absolute(home)
	print("Scene slots: %d %s" % [expected, "passed" if ok else "failed"])
	quit(0 if ok else 1)

func _exercise(home: String, expected: int) -> bool:
	if Library.MAX_ENTRIES != expected: return false
	var books := Library.new()
	books.directory = home
	var model := home.path_join("last.glb")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(books._sources()))
	for index in range(expected - 1):
		var id := "%032x" % (index + 1)
		books.entries[id] = {"file":id+".glb","name":"scene.glb","title":"Room "+str(index),"added":index,"summary":{"high":{"detail":"x".repeat(1250)}}}
		var file := FileAccess.open(books.source_path(id), FileAccess.WRITE)
		if not file: return false
		file.store_32(index)
		file.close()
		if index == 255:
			if not books.save_catalog(): return false
			books.load_catalog()
			if books.entries.size() != 256: return false
	var sample := FileAccess.open(model, FileAccess.WRITE)
	if not sample: return false
	sample.store_string("slot at the boundary")
	sample.close()
	var first := "%032x" % 1
	if not books.set_direction(first,"right") or not books.set_lighting(first,"moon",125): return false
	if not books.adopt(model,"Last.glb","test") or books.entries.size()!=expected: return false
	if books.add("extra.glb","extra.glb") or books.error!="Scene library is full": return false
	books.free()
	var again := Library.new()
	again.directory = home
	var start := Time.get_ticks_msec()
	again.load_catalog()
	var loaded := Time.get_ticks_msec()
	var rows := again.rows()
	var listed := Time.get_ticks_msec()
	print("Catalog %d ms, cards %d ms, loaded %d" % [loaded-start,listed-loaded,rows.size()])
	var ok := rows.size()==expected and again.direction(first)=="right" and again.lighting(first)=="moon" and again.light_percent(first)==125
	again.free()
	return ok

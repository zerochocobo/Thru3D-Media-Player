extends SceneTree
const Memory := preload("res://scripts/file_mode_memory.gd")
const Thumbs := preload("res://scripts/thumbnail_cache.gd")
const Photos := preload("res://scripts/photo_preview_cache.gd")
var failed := false

func check(ok: bool, what: String) -> void:
	if not ok:
		push_error(what)
		failed = true

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var dir := DirAccess.open(OS.get_user_data_dir())
	# This test writes sentinel files and clears a cache. It must run in its own fresh test profile.
	if not OS.get_environment("PCVR_TEST_ROOT").is_absolute_path() or \
			not OS.get_user_data_dir().simplify_path().begins_with(OS.get_environment("PCVR_TEST_ROOT").replace("\\","/") + "/") \
			or not dir.get_files().is_empty():
		push_error("Fresh test profile required")
		quit(1)
		return
	var layout := preload("res://pcvr/portable.gd")
	var install := "C:/Player 中文"
	check(layout.data_dir(install+"/runtime/Thru3D-Cloud.exe") == install+"/user_data", "portable cloud home")
	check(layout.data_dir(install+"/RUNTIME/Thru3D-Favorites.exe") == install+"/user_data", "portable vault home")
	check(layout.data_dir(install+"/inference/test.exe") == install+"/inference", "isolated editor fixture")
	check(not layout.valid_launch(install+"/runtime/Thru3D-Engine.exe",install+"/runtime"), "reject direct engine")
	var dirs := dir.get_directories()
	var mode := {"geometry":0,"stereo_sbs":false,"swap_eyes":false,"alpha_requested":false,"profile":"512x288"}
	var memory := Memory.new()
	memory.load_saved()
	for n in 300:
		check(memory.remember("file:///unit/" + str(n) + ".mp4",mode),"remember")
	check(memory.save(),"write banks")
	var fresh := Memory.new()
	fresh.load_saved()
	for n in 300:
		check(not fresh.lookup("file:///unit/" + str(n) + ".mp4").is_empty(),"lost bank")
	check(fresh.purge_scope(false),"purge pages")
	var files := ["a".repeat(40) + ".jpg","b".repeat(64) + ".t3di","index.bin","index.bin.tmp","references.bin","config.json","data.db","photo.jpg","pcvr-thumb-wrong.jpg"]
	for name in files:
		var f := FileAccess.open("user://" + name,FileAccess.WRITE)
		f.store_string("keep")
		f.close()
	var own := Thumbs.path_for("file:///unit/test.mp4")
	var image := Image.create(32,32,false,Image.FORMAT_RGB8)
	check(image.save_jpg(own) == OK,"owned thumbnail")
	Thumbs.clear()
	Photos.clear_disk()
	check(not FileAccess.file_exists(own),"cache entry still present")
	for name in files:
		check(FileAccess.get_file_as_string("user://" + name) == "keep","changed neighbor " + name)
	var experience := preload("res://scripts/builtin_experience.gd").new()
	var entries := experience.entries("en",true)
	check(not entries.is_empty(),"missing demo catalog")
	for sample in entries:
		check(sample.enabled and experience.owns(sample.uri),"missing demo entry")
	check(not experience.owns(experience.file_uri(OS.get_user_data_dir().path_join("photo.jpg"))),"unrelated asset claimed")
	var library := preload("res://scripts/background_library.gd").new()
	check(library.save_catalog(),"write background settings")
	library.free()
	check(dir.get_directories() == dirs,"unexpected data folder")
	if not failed: print("PCVR_PORTABLE_OK 300 entries, 9 neighbors")
	quit(1 if failed else 0)

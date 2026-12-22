extends Node
## Included only in the disposable PCK built by run_package_job.py.
var children := []

func quit(code: int) -> void:
	get_tree().quit(code)

func create_timer(seconds: float) -> SceneTreeTimer:
	return get_tree().create_timer(seconds)

func _ready() -> void:
	run.call_deferred()

func run() -> void:
	var folder := OS.get_executable_path().get_base_dir()
	var home := folder.get_base_dir()
	if OS.get_environment("PCVR_JOB_FIXTURE").replace("\\","/") != home or not home.contains("/build/pcvr/job-package-"):
		quit(30)
		return
	if not load("res://pcvr/portable.gd").valid_launch(OS.get_executable_path(), OS.get_user_data_dir()):
		quit(31)
		return
	home = home.path_join("user_data")
	var store = load("res://pcvr/vault.gd").new()
	var location := home.path_join("pcvr-favorites.vault")
	var operation := "open" if FileAccess.file_exists(location) else "create"
	var result = JSON.parse_string(store.sync(operation, location, "0193", "{}"))
	if not result is Dictionary or not result.get("ok", false) or not FileAccess.file_exists(location):
		quit(32)
		return
	children.append(store)
	var pids := {"Engine": OS.get_process_id(), "Favorites": store.child.pid}
	for name in ["Services", "Cloud", "Film", "Inference", "DVD", "Speech", "Login"]:
		var args := PackedStringArray()
		if name == "Film": args.append("thumbnail")
		if name == "Speech": args = PackedStringArray(["moss", "cpu"])
		if name == "Login": args.append("--vr-page")
		if name == "Inference": args = PackedStringArray(["matte", "cpu"])
		var proc := OS.execute_with_pipe(folder.path_join("Thru3D-" + name + ".exe"), args, true)
		if proc.is_empty():
			quit(33)
			return
		children.append(proc)
		pids[name] = proc.pid
		if name == "Login":
			var packet := JSON.stringify({"commands":[]}).to_utf8_buffer()
			var pipe: FileAccess = proc.stdio
			pipe.store_32(packet.size())
			pipe.store_buffer(packet)
			var size := pipe.get_32()
			if size <= 0 or size > 1048576 or not pipe.get_buffer(size).get_string_from_utf8().contains("about:blank"):
				quit(37)
				return
	for i in 150:
		if FileAccess.file_exists(home.path_join("pcvr-cloud.db")): break
		await create_timer(0.05).timeout
	if not FileAccess.file_exists(home.path_join("pcvr-cloud.db")) or not FileAccess.file_exists(home.path_join("pcvr-cloud.key")):
		quit(34)
		return
	await create_timer(0.4).timeout
	for id in pids.values():
		if not OS.is_process_running(id):
			quit(35)
			return
	var ready := FileAccess.open("user://fixture-" + OS.get_environment("PCVR_JOB_CASE") + ".json", FileAccess.WRITE)
	ready.store_string(JSON.stringify(pids))
	ready.close()
	await create_timer(45).timeout
	quit(36)

extends SceneTree
const Store := preload("res://scripts/favorite_store.gd")
const Network := preload("res://pcvr/network.gd")
var failures := 0
var checks := 0

func check(ok: bool, step: String) -> void:
	checks += 1
	if not ok:
		push_error("PCVR vault "+step)
		failures += 1

func _initialize() -> void:
	run.call_deferred()

func attempt(store: RefCounted, mode: String, pin: String) -> bool:
	var id: int = store.begin_password(mode,pin)
	if id<=0: return false
	while true:
		var reply: Dictionary = store.password_result(id)
		if not reply.get("pending",false):
			return store.finish_password(mode,reply)
		await process_frame
	return false

func run() -> void:
	var dir := ProjectSettings.globalize_path("res://../../inference").simplify_path()
	if not OS.has_feature("editor") or not "Thru3D-PCVR-Test" in OS.get_user_data_dir() or not FileAccess.file_exists(dir.path_join("Thru3D-Favorites.exe")):
		quit(2)
		return
	# Only use an empty isolated test directory, no interaction with production favorites.
	for file in ["pcvr-favorites.json","pcvr-favorites.vault","pcvr-favorites.json.tmp"]:
		if FileAccess.file_exists(dir.path_join(file)):
			quit(3)
			return
	var network := Network.new()
	network.vault.program = dir.path_join("Thru3D-Favorites.exe")
	var store := Store.new(dir)
	store.platform = network
	var movie := "file://G%3A%2Fsynthetic%2Fexample.mp4"
	check(store.toggle(movie,"PRIVATE_TEST_MARKER","video"),"initial favorite")
	check(await attempt(store,"enable","0193"),"enable")
	check(store.protected and not store.locked and not FileAccess.file_exists(store._plain()),"remove plaintext on opt in")
	check(not FileAccess.get_file_as_bytes(store._secure()).hex_encode().contains("PRIVATE_TEST_MARKER".to_utf8_buffer().hex_encode()),"no plaintext")
	store.lock()
	check(store.locked and store.entries.is_empty(),"lock")
	var reopened := Store.new(dir)
	reopened.platform = network
	check(reopened.locked and reopened.entries.is_empty(),"protected on restart")
	check(not await attempt(reopened,"unlock","1093") and reopened.locked,"reject invalid pin")
	check(await attempt(reopened,"unlock","0193") and reopened.contains(movie),"recover")
	check(reopened.toggle("file://G%3A%2Fsynthetic%2F2.mkv","SECOND","video"),"save")
	check(await attempt(reopened,"change","0542"),"change")
	reopened.lock_level = "strict"
	reopened.focus_changed(false,100)
	check(reopened.locked,"strict lock")
	check(not await attempt(reopened,"unlock","0193"),"reject previous pin")
	check(await attempt(reopened,"unlock","0542") and reopened.entries.size()==2,"changed pin")
	check(not network.favorites_vault_save(dir.path_join("other.vault"),"{}"),"reject other path")
	check(reopened.disable_password() and not reopened.protected and not FileAccess.file_exists(reopened._secure()),"disable protection")
	check(Store.new(dir).entries.size()==2,"plain restore")
	network.favorites_vault_lock()
	network.free()
	print("PCVR_VAULT checks=",checks," failures=",failures)
	quit(1 if failures else 0)

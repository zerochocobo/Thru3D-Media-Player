extends SceneTree
## Optional live smoke test. Caller selects a shared file. Do not print host, title or path.
class Reader extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

var net := preload("res://pcvr/network.gd").new()
var responses := {}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var root_name := OS.get_environment("PCVR_TEST_SHARE")
	var relative := OS.get_environment("PCVR_TEST_RELATIVE").replace("\\","/")
	if not preload("res://pcvr/sources.gd").valid_part(root_name) or not preload("res://pcvr/sources.gd").safe_path(relative):
		quit(2)
		return
	net.catalog = "user://pcvr-read-only-smoke-" + net._id() + ".dat"
	net._saved["fixture"] = {"id":"fixture","kind":"smb","provider":"smb","name":"Test","host":"localhost/" + root_name,"user":"","password":""}
	root.add_child(net)
	net.media_list.connect(func(id,body): responses[id] = JSON.parse_string(body))
	var id := net.media_smb_browse("fixture",relative.get_base_dir())
	var until := Time.get_ticks_msec() + 30000
	while not responses.has(id) and Time.get_ticks_msec() < until: await process_frame
	var rows: Array = responses.get(id,{}).get("entries",[])
	var uri := ""
	for row in rows:
		if row.id == relative and not row.container: uri = row.uri
	print("PCVR_SMB listed=",not uri.is_empty()," ready=",responses.get(id,{}).get("state") == "ready")
	if uri.is_empty():
		quit(3)
		return
	var player := Reader.new()
	root.add_child(player)
	player.sources = net
	player.audio_muted = true
	root.add_child(Camera3D.new())
	var start := Time.get_ticks_msec()
	if not player.open_library(uri,"Sample",{},true):
		quit(4)
		return
	while (player._opening or player._candidate) and Time.get_ticks_msec() - start < 30000: await process_frame
	if not player._desktop_texture:
		quit(5)
		return
	var first := Time.get_ticks_msec() - start
	var target := int(player.control.duration_ms * 0.31)
	var surface: Texture2D = player._desktop_texture
	start = Time.get_ticks_msec()
	if not player.seek_absolute(target,"exact"):
		quit(6)
		return
	while player.control.in_flight and Time.get_ticks_msec() - start < 12000: await process_frame
	var ready := Time.get_ticks_msec()
	var diff := absf(float(surface.get_meta("pcvr_pts_ms",-1)) - target)
	var points := {}
	while Time.get_ticks_msec() - ready < 8000:
		await RenderingServer.frame_post_draw
		points[surface.get_meta("pcvr_pts_ms",-1)] = true
	print("PCVR_SMB first_ms=",first," gpu=",surface.get_meta("pcvr_gpu",false)," size=",surface.get_size(),
		" seek_ms=",ready - start," delta_ms=",roundi(diff)," frames=",points.size()," wall_ms=",Time.get_ticks_msec() - ready)
	player.close_video()
	player.queue_free()
	net.queue_free()
	await process_frame
	await process_frame
	quit(0 if diff < 250 and points.size() > 100 else 7)

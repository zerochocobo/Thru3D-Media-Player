extends SceneTree
const Host:=preload("res://pcvr/services.gd")
class LocalReceiver extends "res://pcvr/services.gd":
	func send(packet: Dictionary) -> Dictionary:
		if packet.get("op")=="listen": packet.loopback=true
		return super.send(packet)
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var folder:=Host.program().get_base_dir()+"/"
	if FileAccess.get_sha256(folder+"Thru3D-AirPlay.dll")!=FileAccess.get_file_as_string(folder+"airplay-loopback-only.sha256") or not FileAccess.file_exists(folder+"sample.bin"):
		quit(1)
		return
	var app:=Harness.new()
	app.settings_path="user://pcvr-test-airflow.cfg"
	root.add_child(app)
	current_scene=app
	var source:Node=app.video.sources
	var mirror:Node=source.mirror
	var view:Node=app.airplay_session
	var cast:RefCounted=app.cast_session
	source._receiver=LocalReceiver.new()
	await process_frame
	app._on_setting_changed("airplay_require_password",true)
	cast.command("toggle")
	var start:=Time.get_ticks_msec()
	var frames:=0
	var first:=0
	var sink:=false
	var last:=0
	var restored:=false
	var expanded:=false
	var finished:=false
	var toggled:bool=cast.enabled and mirror._wanted and mirror._password
	while Time.get_ticks_msec()-start<15000:
		await process_frame
		if mirror.texture and view.epoch:
			frames=mirror._frames
			last=int(mirror.texture.get_meta("pcvr_pts_ms"))
			if not first and view.pip.windows.has(1) and is_instance_valid(mirror._pip):
				first=Time.get_ticks_msec()-start
				sink=mirror._pip.is_playing() and view.pip.windows[1].frame.visible
			if not expanded and first>0 and last>1800:
				view._open_player()
				expanded=view.player_mode and mirror.player and not mirror._pip
			elif expanded and not restored and last>5000:
				app._close_current_media()
				view.tick()
				restored=not view.player_mode and not mirror.player and is_instance_valid(mirror._pip)
		elif frames>0 and not view.epoch:
			finished=not mirror.texture and view.pip.windows.is_empty() and not mirror._pip
			break
	if cast.enabled: cast.command("toggle")
	var deadline:=Time.get_ticks_msec()+3500
	while mirror._worker and Time.get_ticks_msec()<deadline: await process_frame
	var off:bool=not cast.enabled and not mirror._wanted and not mirror._worker and source._receiver.child.is_empty()
	var ok:bool=toggled and off and frames>=120 and last>=7800 and sink and expanded and restored and finished
	print("PCVR_AIR_FLOW on=",toggled," frames=",frames," ms=",last," first_ms=",first," pip=",sink," player=",expanded," return=",restored," disconnect=",finished," off=",off," pass=",ok)
	app.queue_free()
	await process_frame
	quit(0 if ok else 1)

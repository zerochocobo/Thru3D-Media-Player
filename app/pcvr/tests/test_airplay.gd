extends SceneTree
## Test package only. No LAN advertisements and no real sender or microphone.
const Mirror := preload("res://pcvr/airplay.gd")
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failed := false
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void:
	run.call_deferred()

func inject(receiver: Node,source: VideoStream,packet: PackedByteArray,id: int,ms: int) -> void:
	var info := Mirror._decode(source,[[264,ms,"",Marshalls.raw_to_base64(packet)]])
	check(not info.picture.is_empty(),"Decoded H.264 access unit")
	if info.picture.is_empty(): return
	var rgba: PackedByteArray = info.picture.rgba
	check(rgba[0]>200 if info.picture.width>info.picture.height else rgba[2]>200,"Expected actual decoded color")
	info.merge({"state":"ready","active":id,"stream":source})
	receiver._publish(receiver._generation,true,info)

func tone(source: VideoStream,path: String) -> PackedFloat32Array:
	var data := FileAccess.get_file_as_bytes(path)
	var packets := []
	var n := 0
	while n+7<=data.size():
		var length := ((data[n+3]&3)<<11) | (data[n+4]<<3) | (data[n+5]>>5)
		if length<=7 or n+length>data.size(): break
		packets.append([4,0,Marshalls.raw_to_base64(PackedByteArray([0x12,0x10])),Marshalls.raw_to_base64(data.slice(n+7,n+length))])
		n += length
	return Mirror._decode(source,packets).audio

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-receiver-tests.cfg"
	root.add_child(app)
	current_scene = app
	var receiver: Node = app.video.sources.mirror
	var view: Node3D = app.airplay_session
	var dir := OS.get_cmdline_user_args()[0].get_base_dir()
	var wide := FileAccess.get_file_as_bytes(dir.path_join("air-wide.h264"))
	var tall := FileAccess.get_file_as_bytes(dir.path_join("air-tall.h264"))
	check(view.platform==receiver and view.supported(),"Receiver bridge bound once")
	check(not receiver._wanted and receiver._worker==null,"Disabled at startup")
	app._on_setting_changed("airplay_require_password",true)
	check(receiver._password,"Shared setting forwarded")
	var dll := preload("res://pcvr/services.gd").program().get_base_dir().path_join("Thru3D-AirPlay.dll")
	var marker := dll.get_base_dir().path_join("airplay-loopback-only.sha256")
	if not FileAccess.file_exists(marker) or FileAccess.get_sha256(dll)!=FileAccess.get_file_as_string(marker):
		push_error("Only the test receiver may be run here")
		quit(1)
		return
	receiver.enable(true)
	var deadline := Time.get_ticks_msec()+6500
	while view.status.get("state")!="ready" and Time.get_ticks_msec()<deadline: await process_frame
	check(app.cast_session.snapshot().airplay_state=="ready","Loopback receiver ready in original panel")
	var previous_pid: int = receiver._pid
	check(previous_pid>0,"Receiver process alive")
	receiver.airplay_receiver_require_password(false)
	check(receiver._restart and receiver.epoch==0,"Password policy retires old connection")
	receiver._lock.lock()
	receiver._heartbeat = Time.get_ticks_msec()-19000
	receiver._lock.unlock()
	receiver._process(0)
	deadline = Time.get_ticks_msec()+8500
	while view.status.get("state")!="ready" or receiver._pid==previous_pid:
		if Time.get_ticks_msec()>deadline: break
		await process_frame
	check(receiver._pid>0 and receiver._pid!=previous_pid and not receiver._restart,"Restart survives a stalled worker")
	receiver.enable(false)
	while receiver._worker and Time.get_ticks_msec()<deadline+2000: await process_frame
	check(not receiver._worker,"Listener joined after disable")
	receiver._publish(receiver._generation-1,true,{"active":71,"pin":"0000"})
	view.tick()
	check(not view.epoch and view.pairing_code.is_empty(),"Retired generation ignored")
	receiver._publish(receiver._generation,true,{"active":0,"pin":"0123","state":"ready"})
	view.tick()
	check(app.cast_session.snapshot().airplay_pin=="0123","Original PIN prompt preserves leading zero")
	receiver.focus(false)
	view.tick()
	check(app.cast_session.snapshot().airplay_pin=="","No stale PIN after loss of focus")
	receiver.focus(true)
	var source := ClassDB.instantiate("PcvrLiveStream") as VideoStream
	var pcm := tone(source,dir.path_join("air-tone.aac"))
	var peak := 0.0
	for value in pcm: peak = maxf(peak,absf(value))
	check(peak>0.01 and pcm.size()>44100,"AAC tone decoded to nonzero stereo")
	var raw: Dictionary = source.decode_unit(0,0,PackedByteArray(),PackedByteArray([0,64,0,192]))
	check(raw.pcm.size()==2 and raw.pcm[0]==0.5 and raw.pcm[1]==-0.5,"PCM 16-bit channel order")
	inject(receiver,source,wide,42,0)
	view.tick()
	check(view.epoch==42 and view.pip.windows.has(1) and view.pairing_code.is_empty(),"Shared mirror opens after decoded video")
	if failed:
		app.queue_free()
		await process_frame
		quit(1)
		return
	var window: Node3D = view.pip.windows[1]
	check(window.frame.visible and window.source_aspect>1 and receiver._pip.is_playing(),"Visible landscape and playing audio sink")
	view._live_action(1,"mute",1)
	check(receiver._pip.volume_db<=-79,"PiP muted")
	view._live_action(1,"mute",0)
	check(receiver._pip.volume_db==0,"PiP unmuted")
	inject(receiver,source,tall,42,35)
	view.tick()
	check(window.source_aspect<1 and receiver.texture.get_height()==320,"Portrait rotation changes the actual texture")
	check(not receiver.airplay_receiver_open_player(41),"Stale owner rejected")
	view._open_player()
	await process_frame
	check(view.player_mode and app.video.local_uri=="airplayvideo://42" and not receiver._pip,"Expand transfers audio ownership")
	check(app.video._has_desktop_video() and app.video._desktop_texture==receiver.texture,"Live texture passed to player")
	if view.player_mode:
		for i in 18:
			inject(receiver,source,wide,42,70+i*33)
			await process_frame
		check(app.video.media.frame_counter>0 and app.video.media.format.width==320,"Presented frames and rotation in main player")
		check(not app.video.seek_absolute(200,"exact") and not app.video.set_playback_speed(2.0),"Live seek and speed unavailable")
		check(app.video.set_audio_options(1,65.0,true) and app.video._desktop_player.volume_db<=-79,"Shared player mute")
		check(app.video.set_audio_options(1,100.0,false),"Shared player unmute")
		var live: RefCounted = app.video.listening
		live.set_option("listening_target","")
		check(live.is_mirror() and live.available() and live.set_option("listening_enabled",true),"AirPlay interpretation enabled in player")
		deadline = Time.get_ticks_msec()+3500
		var ts := 800
		while live.samples==0 and Time.get_ticks_msec()<deadline:
			var slice: Dictionary = Mirror._decode(source,[[264,ts,"",Marshalls.raw_to_base64(wide)]])
			slice.merge({"state":"ready","active":42,"stream":source})
			slice.audio = pcm.slice(0,2940)
			receiver._publish(receiver._generation,true,slice)
			ts+=33
			await process_frame
		check(live.samples>0 and live.attached==app.video._desktop_player,"Mirror audio reaches PC speech worker")
		receiver.epoch += 1
		check(not live.available(),"Another sender cannot use existing speech capture")
		receiver.epoch -= 1
		receiver.player = false
		check(not live.available(),"PiP cannot keep player speech capture")
		receiver.player = true
		app._close_current_media()
		check(not live.capture and not live.attached,"Mirror speech capture released on close")
		view.tick()
		check(not view.player_mode and is_instance_valid(receiver._pip) and app.video.local_uri.is_empty(),"Close restores PiP")
	var clip := OS.get_cmdline_user_args()[0]
	var uri := str(app.video.sources.video_uri(clip))
	app.cast_session.previous = {"uri":uri,"photo":false,"title":"Sample","queue":[],"queue_context":{},
		"playback_mode":"single","position":0,"metadata":{},"mode":app.video.capture_cast_view(),"playing":true}
	view._open_player()
	check(view.player_mode,"Re-expand to test return")
	app.cast_session.restore()
	deadline = Time.get_ticks_msec()+8000
	while Time.get_ticks_msec()<deadline and app.video.local_uri!=uri: await process_frame
	check(app.video.local_uri==uri and app.video.cast_token==0 and not view.player_mode,"Return restores ordinary movie ownership")
	check(receiver._pip and receiver._pip.is_playing(),"Single PiP sink after restore")
	app.video.close_video()
	view._open_player()
	app.cast_session.previous = {"uri":"file:///absent.invalid","photo":false,"title":"Missing","queue":[],"queue_context":{},
		"playback_mode":"single","position":0,"metadata":{},"mode":app.video.capture_cast_view(),"playing":true}
	app.cast_session.restore()
	view.tick()
	check(not app.video._has_desktop_video() and app.video.cast_token==0 and receiver._pip,"Missing restore source releases main player")
	receiver.focus(false)
	view.tick()
	check(not receiver._pip and not window.frame.visible,"Headset absence suppresses picture and sound")
	receiver.focus(true)
	inject(receiver,source,tall,42,900)
	view.tick()
	check(window.frame.visible and is_instance_valid(receiver._pip),"Reattach on resume")
	app.pc_desktop.active = true
	app._sync_xr()
	check(not receiver._pip and not window.frame.visible,"Desktop parks AirPlay picture and audio")
	receiver._publish(receiver._generation,false,{"state":"ready","active":0})
	app._sync_xr()
	check(not view.epoch and view.pip.windows.is_empty(),"Sender leaving during desktop clears its window")
	app.pc_desktop.active = false
	app._sync_xr()
	view.tick()
	check(not view.epoch and view.pip.windows.is_empty() and not receiver.stream and not receiver.texture,"Disconnect clears media")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

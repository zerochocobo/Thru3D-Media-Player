extends "res://pcvr_tests/test_player.gd"
## Plays films backwards. Every picture of the clips carries its own number in a row of black and white squares, so each
## one shown is known, and so is every one left out.
const Reverse := preload("res://scripts/reverse_playback.gd")
const CLIPS := {"pcvr-reverse-h264.mp4": 30.0, "pcvr-reverse-hevc.mkv": 24.0, "pcvr-reverse-soft.avi": 25.0}
var video: Node3D
var app: Node
var seen: Array[Vector2i] = [] # time in ms, number
var frames: Array[int] = [] # how long each picture of the player took, in us
var offset := 0 # an AVI counts its first time from another picture

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func number() -> int:
	var image: Image = video._desktop_texture.get_image()
	if image.is_compressed(): image.decompress()
	var found := 0
	for bit in 12:
		if image.get_pixel(int(image.get_width()*(bit+0.5)/16.0),32).r>0.5: found |= 1<<bit
	return found

func shown_ms() -> int: return roundi(float(video._desktop_texture.get_meta("pcvr_pts_ms",-1.0)))

## Every new picture for a while.
func watch(seconds: float, done := Callable()) -> void:
	seen.clear()
	frames.clear()
	var last := -1
	var before := Time.get_ticks_usec()
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end and not (done.is_valid() and done.call()):
		var at := shown_ms()
		if at!=last:
			last = at
			seen.append(Vector2i(at,number()))
		await process_frame
		frames.append(Time.get_ticks_usec()-before)
		before = Time.get_ticks_usec()

## Nothing shown is anything but the picture of its time.
func right(fps: float) -> bool:
	for row in seen:
		if roundi(row.x*fps/1000.0)+offset!=row.y: return false
	return not seen.is_empty()

## One after the other. Only what this PC drew too slowly for may be passed over.
func falling(fps: float) -> bool:
	var passed := 0
	for i in range(1,seen.size()):
		var step := seen[i-1].y-seen[i].y
		if step<1: return false
		if i>1: passed += step-1 # the turn itself takes a moment that nothing here has measured
	var excused := 0
	for took in frames: excused += maxi(0,ceili(took*fps/1000000.0)-1)
	print("PCVR_REVERSE drawn=",frames.size()," passed over=",passed," excused=",excused)
	return seen.size()>1 and passed<=excused

func open(name: String) -> bool:
	var path := samples.path_join(name)
	if not FileAccess.file_exists(path):
		check(false,"Clip "+name)
		return false
	check(video.open_local(video.sources.video_uri(path),name,0,true),"Open "+name)
	return await until(func(): return video._frame_ready and video.local_uri.ends_with(name) and video.media.state=="playing",15)

func jump(ms: int) -> bool:
	return video.seek_absolute(ms,"exact") and await until(func(): return video.control.in_flight==0 and absi(shown_ms()-ms)<60,15)

func state() -> PackedInt32Array: return video.reverse_source.mpv_reverse_state(0)

func film(name: String, fps: float) -> void:
	check(await open(name),"Playing "+name)
	check(await jump(6000),name+": at six seconds")
	offset = number()-roundi(shown_ms()*fps/1000.0)
	check(absi(offset)<=1,name+": the clip is numbered")
	check(await until(func(): return video.reverse.available(),3),name+": offered, "+video.reverse.reason())
	check(app._shortcut_unavailable("reverse").is_empty() and app._shortcut_unavailable("reverse_hold").is_empty(),name+": the button and the key work")
	var began := Time.get_ticks_msec()
	check(video.reverse.toggle() and video.reverse.active and video._desktop_player.paused,name+": begins")
	check(await until(func(): return video.reverse.phase==Reverse.Phase.SHOWING,8),name+": the first picture")
	print("PCVR_REVERSE first ",name," ms=",Time.get_ticks_msec()-began," native=",state()[8])
	await watch(2.0)
	var span := (seen[0].x-seen[-1].x)/1000.0 if seen.size()>1 else 0.0
	print("PCVR_REVERSE ",name," pictures=",seen.size()," film=",span," state=",Array(state())," from=",seen.slice(0,3)," to=",seen.slice(-3))
	check(right(fps),name+": every picture at its own time")
	check(falling(fps),name+": one after the other, none left out")
	check(span>1.6 and span<2.4,name+": at the film's own speed")
	check(video._desktop_player.volume_db<=0 and video._desktop_player.paused,name+": silent")
	check(absi(video.control.display_position_ms()-shown_ms())<150,name+": the timeline goes along")
	# Standing still, and on.
	video.toggle_play()
	check(video.reverse.active and not video.requested_play,name+": paused")
	for i in 20: await process_frame
	var still := shown_ms()
	await create_timer(0.5).timeout
	check(shown_ms()==still and video.media.state=="paused",name+": stands still")
	video.toggle_play()
	check(await until(func(): return shown_ms()<still-200,3),name+": goes on")
	# Another place.
	check(video.seek_absolute(3000) and video.reverse.active,name+": another place")
	check(await until(func(): return video.control.in_flight==0 and shown_ms()<=3001 and shown_ms()>2400,6),name+": lands there, still backwards")
	await watch(0.6)
	check(right(fps) and falling(fps),name+": and is right there too")
	# Forward again from the picture on show.
	var at := shown_ms()
	check(video.reverse.toggle() and not video.reverse.active,name+": forward again")
	check(await until(func(): return video.control.in_flight==0 and not video._desktop_player.paused and absi(shown_ms()-at)<700,8),name+": from there")
	await watch(0.8)
	check(right(fps) and seen[-1].y>seen[0].y and seen[0].x>=at-60,name+": plays on forward")
	check(state()[0]==0 and state()[9]==1,name+": nothing of it is left")

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-reverse-tests.cfg"
	DirAccess.remove_absolute(app.settings_path)
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	# --only=h264,rest
	var wanted: PackedStringArray = []
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--only="): wanted = argument.trim_prefix("--only=").split(",")
	check(not video.reverse.available() and not video.reverse.reason().is_empty(),"Nothing to play backwards yet")
	for name in CLIPS:
		if wanted.is_empty() or Array(wanted).any(func(each): return name.contains(each)): await film(name,CLIPS[name])
	if wanted.is_empty() or wanted.has("rest"): await rest()
	video.close_video()
	for i in 5: await process_frame
	check(state().is_empty(),"Closed")
	print("PCVR_REVERSE checks=%d failed=%s"%[checks,failed])
	quit(1 if failed else 0)

func rest() -> void:
	var name := "pcvr-reverse-h264.mp4"
	check(await open(name) and await jump(1200),"Near the beginning")
	check(video.reverse.toggle(),"Backwards to the beginning")
	check(await until(func(): return not video.reverse.active,8),"Ends by itself")
	check(await until(func(): return video.control.in_flight==0,5) and shown_ms()<120 and not video.requested_play,"On the first picture, standing still")
	# The held key goes back to what the film was doing.
	video.toggle_play()
	check(await jump(5000) and await until(func(): return video.reverse.available(),3),"Playing again")
	check(video.reverse.start(true) and video.reverse.held,"Held")
	await until(func(): return shown_ms()<4700,5)
	video.reverse.release()
	check(not video.reverse.active and video.requested_play and await until(func(): return video.control.in_flight==0,5),"Let go")
	check(shown_ms()>4000 and shown_ms()<5200,"Goes on from there")
	# What cannot go along.
	video.depth_requested = true
	check(video.reverse.reason()==Reverse.EFFECTS,"Not together with 3D")
	video.depth_requested = false
	var uri: String = video.local_uri
	video.local_uri = "webdav://somewhere/film.mp4"
	check(video.reverse.reason()==Reverse.ELSEWHERE and ["PC","电脑","電腦"].any(func(word): return preload("res://scripts/i18n.gd").t(Reverse.ELSEWHERE).contains(word)),"Only files here and on a share")
	video.local_uri = uri
	# Another film, and closing, in the middle of it.
	check(video.reverse.toggle() and await until(func(): return video.reverse.phase==Reverse.Phase.SHOWING,5),"Once more")
	check(await open("pcvr-reverse-soft.avi") and not video.reverse.active,"Another film ends it")
	await jump(4000)
	check(video.reverse.toggle() and await until(func(): return video.reverse.phase==Reverse.Phase.SHOWING,5),"The other one")
	# A frame back counts from the picture on show.
	var at := shown_ms()
	check(video.step_frame(-1) and not video.reverse.active,"One picture back ends it")
	check(await until(func(): return video.control.in_flight==0 and shown_ms()<=at,5) and not video.requested_play,"And stands there")
	# From the very end.
	video.toggle_play()
	check(video.seek_absolute(video.control.duration_ms-300,"exact") and await until(func(): return video.media.state=="ended",6),"To the end")
	check(video.reverse.toggle() and await until(func(): return shown_ms()<video.control.duration_ms-900,5),"Backwards from the end")
	video.reverse.toggle()
	check(await until(func(): return video.control.in_flight==0 and video.media.state=="playing",5),"And forward again")
	# The entries.
	var keys: RefCounted = app.controller_bindings
	check(keys.definition("reverse_hold").get("defaults",[]).size()==2 or not keys.bindings("reverse_hold").is_empty(),"The held key is there from the start")
	var actions := preload("res://scripts/modern_ui/quick_actions.gd")
	check(actions.ALWAYS.has("video.reverse"),"The button rests where it was put")
	check(video.reverse.toggle(),"Left running when the film is closed")

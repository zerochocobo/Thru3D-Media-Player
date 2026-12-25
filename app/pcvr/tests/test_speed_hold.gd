extends SceneTree
## Holding a key to play faster, with a real film: the stand-in player of the headset's test has no decoder.
const SpeedHold := preload("res://scripts/speed_hold.gd")
const UP := Vector2(0,1)
class Player extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

var checks := 0
var failed := false
var video: Node

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func at() -> int: return video.control.observed_position_ms

## Film seconds that go by in one second of the clock.
func pace(each: Callable = Callable(),seconds := 2.0) -> float:
	var film := at(); var began := Time.get_ticks_msec()
	while Time.get_ticks_msec()-began<seconds*1000:
		if each.is_valid(): each.call()
		await process_frame
	return float(at()-film)/(Time.get_ticks_msec()-began)

func run() -> void:
	video = Player.new()
	root.add_child(video)
	root.add_child(Camera3D.new())
	video.audio_volume = 0.01
	var path: String = OS.get_cmdline_user_args()[0].get_base_dir().path_join("pcvr-keys.mp4")
	check(video.open_local(path,"Film"),"Open")
	var end := Time.get_ticks_msec()+30000
	while (not video._frame_ready or video._opening or at()<300) and Time.get_ticks_msec()<end: await process_frame
	check(video.set_playback_speed(1.25),"The viewer's own speed")
	var own := await pace()
	check(own>1.0 and own<1.5,"Plays at the viewer's own speed: "+str(own))
	var hold := SpeedHold.new()
	var down := {"grip_click":true,"trigger_click":true}
	for rate in SpeedHold.RATES:
		check(not hold.pushed("right_hand",Vector2.ZERO,true),"At rest nothing happens")
		check(hold.pushed("right_hand",UP,true) and hold.begin(video,"right_hand",["grip_click","trigger_click","stick_up"],rate,Time.get_ticks_msec()),"Starts")
		await create_timer(0.4).timeout
		var fast := await pace(func():
			hold.refresh("right_hand",Time.get_ticks_msec())
			hold.tick(video,down,Time.get_ticks_msec()))
		check(hold.active() and fast>rate*0.85 and fast<rate*1.15,"Plays %.1f times as fast: %.2f" % [rate,fast])
		check(is_equal_approx(video.preferred_playback_speed,1.25),"Not kept as the viewer's own")
		hold.tick(video,{},Time.get_ticks_msec())
		check(not hold.active() and is_equal_approx(video.playback_speed,1.25),"Letting go returns to the viewer's own")
		await create_timer(0.4).timeout
		var back := await pace()
		check(back>1.0 and back<1.5,"And the film does too: "+str(back))
	check(hold.begin(video,"left_hand",["ax_button"],2.0,Time.get_ticks_msec()),"A key of one's own")
	video.toggle_play()
	hold.tick(video,{"ax_button":true},Time.get_ticks_msec())
	check(not hold.active() and is_equal_approx(video.playback_speed,1.25),"Pausing ends it")
	check(not hold.begin(video,"left_hand",["ax_button"],2.0,Time.get_ticks_msec()),"Nothing to speed up while paused")
	video.close_video()
	await process_frame
	video.queue_free()
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

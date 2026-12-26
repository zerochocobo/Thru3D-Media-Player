extends SceneTree
## Several players at once, each on a source with one fault (tools/pcvr/test_buffering.py serves them).
var failed := false
var checks := 0
var base := ""
var folder := ""

func _initialize() -> void:
	_run.call_deferred()

func check(value: bool, reason: String) -> void:
	checks += 1
	if not value:
		failed = true
		push_error("PCVR_BUFFERING " + reason)

func begin(url: String, delay := 0.0) -> VideoStreamPlayer:
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	var opened := false
	if url.begins_with("http"): opened = stream.prepare_source("", url, "", -1, false, "")
	else: opened = stream.prepare_source(url, "", "", -1, false, "")
	check(opened, "Opened " + url.get_file())
	var player := VideoStreamPlayer.new()
	root.add_child(player)
	player.stream = stream
	player.play()
	player.get_video_texture().set_meta("pcvr_gl", 0)
	player.get_video_texture().set_meta("pcvr_delay_ms", delay)
	return player

func at(player: VideoStreamPlayer, key: String, other: Variant = 0) -> Variant:
	return player.get_video_texture().get_meta("pcvr_" + key, other)

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not condition.call():
		if Time.get_ticks_msec() > end: return false
		await process_frame
	return true

var pending := 0
func part(job: Callable) -> void:
	pending += 1
	await job.call()
	pending -= 1

func _run() -> void:
	base = OS.get_cmdline_user_args()[0]
	folder = OS.get_cmdline_user_args()[1]
	for job in [slow, drop, gone, dead, seek_away, early, late, gap, splice, reported, languages, ahead]: part(job)
	await until(func(): return pending == 0, 80)
	check(pending == 0, "Everything finished")
	print("PCVR_BUFFERING checks=", checks, " failed=", failed)
	if not failed: print("PCVR_BUFFERING_OK")
	quit(1 if failed else 0)

## Half the needed speed: stops and starts, never jumps, never leaves the picture behind.
func slow() -> void:
	var p := begin(base + "slow")
	await until(func(): return int(at(p, "seek_id", -1)) >= 0, 10)
	var request := int(at(p, "request_id", -1))
	var holds := 0
	var held := false
	var worst := 0.0
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 30000:
		await process_frame
		if bool(at(p, "holding", false)) != held:
			held = not held
			if held: holds += 1
		worst = maxf(worst, absf(p.stream_position * 1000.0 - float(at(p, "pts_ms"))))
	print("PCVR_BUFFERING slow position=", p.stream_position, " holds=", holds, " worst_ms=", worst)
	check(holds >= 2, "Waited for a slow source")
	check(worst < 260, "The clock stayed with the picture")
	check(int(at(p, "request_id", -1)) == request, "Did not read again")
	check(p.stream_position > 12.0 and p.stream_position < 26.0, "Went on at the speed of the source")
	check(bool(at(p, "distant", false)), "Known as a network source")
	p.queue_free()

## The connection breaks and the server refuses for twelve seconds.
func drop() -> void:
	var p := begin(base + "drop")
	var held := [false]
	check(await until(func():
		held[0] = held[0] or bool(at(p, "holding", false))
		return p.stream_position > 9.0, 40), "Went on after the server came back")
	print("PCVR_BUFFERING drop position=", p.stream_position, " held=", held[0], " status=", at(p, "read_status"))
	check(held[0], "Waited while it was gone")
	check(int(at(p, "read_error")) == 0, "Nothing to report")
	p.queue_free()

func gone() -> void:
	var p := begin(base + "gone")
	check(await until(func(): return int(at(p, "read_error")) != 0, 40), "A refusal is reported")
	check(int(at(p, "read_status")) == 403 and at(p, "read_refusal", "?") == "", "With the answer of the server")
	check(await until(func(): return bool(at(p, "holding", false)), 10), "After playing what had been read")
	print("PCVR_BUFFERING gone position=", p.stream_position, " error=", at(p, "read_error"))
	check(p.stream_position > 4.0, "The buffer was used up first")
	p.queue_free()

## Nothing more arrives and the connection stays open: closing must not wait for it.
func dead() -> void:
	var p := begin(base + "dead")
	check(await until(func(): return bool(at(p, "holding", false)), 40), "Ran dry")
	var before := Time.get_ticks_msec()
	p.stop()
	p.stream = null
	p.free()
	var took := Time.get_ticks_msec() - before
	print("PCVR_BUFFERING close_ms=", took)
	check(took < 1500, "Closed at once")

func seek_away() -> void:
	var p := begin(base + "seek")
	check(await until(func(): return bool(at(p, "holding", false)), 40), "Ran dry before the jump")
	var before := Time.get_ticks_msec()
	p.stream_position = 20.0
	var wanted := int(at(p, "request_id", -1))
	check(await until(func(): return int(at(p, "seek_id", -1)) == wanted, 10), "Jumped away from a dead read")
	print("PCVR_BUFFERING seek_ms=", Time.get_ticks_msec() - before, " pts=", at(p, "pts_ms"))
	check(absf(float(at(p, "pts_ms")) - 20000.0) < 100, "To the right picture")
	p.queue_free()

func sound(delay: float) -> void:
	var p := begin(folder + "/clip.mp4", delay)
	check(await until(func(): return p.stream_position > 5.0, 25), "Played")
	var gap := float(at(p, "mixed_ms")) - p.stream_position * 1000.0
	print("PCVR_BUFFERING delay=", delay, " heard=", gap)
	check(absf(gap + delay) < 120, "Sound at its own time")
	p.stream_position = 15.0
	check(await until(func(): return p.stream_position > 18.0, 25), "Played after a jump")
	gap = float(at(p, "mixed_ms")) - p.stream_position * 1000.0
	check(absf(gap + delay) < 120, "Sound at its own time after a jump")
	p.queue_free()

func early() -> void: await sound(-2000.0)
func late() -> void: await sound(1500.0)

## The line of this moment in one language, as the player looks it up.
func line(p: VideoStreamPlayer, track: int, ms: float) -> String:
	for row in at(p, "cues", []):
		if row[0] == track and row[1] <= ms and row[2] > ms: return row[3]
	return ""

## Far ahead in forty languages: what is said now has to survive.
func languages() -> void:
	var p := begin(base + "many")
	var missed := []
	for second in [3, 7, 11]:
		check(await until(func(): return p.stream_position > second + 0.5, 25), "Played")
		var ms := p.stream_position * 1000.0
		if line(p, 21, ms) != "line %d" % (int(p.stream_position) / 2 * 2): missed.append([p.stream_position, line(p, 21, ms)])
	print("PCVR_BUFFERING languages missed=", missed, " rows=", at(p, "cues", []).size())
	check(missed.is_empty(), "Every line of one of many languages")
	p.queue_free()

## A line wanted 45 seconds early.
func ahead() -> void:
	var p := begin(base + "early")
	p.get_video_texture().set_meta("pcvr_cue_lead", 45000.0)
	check(await until(func(): return line(p, 21, p.stream_position * 1000.0 + 45000.0).begins_with("line"), 20), "Known 45 seconds early")
	p.stream_position = 60.0
	check(await until(func(): return p.stream_position > 60.5 and line(p, 21, p.stream_position * 1000.0 + 45000.0) == "line %d" % (int(p.stream_position + 45.0) / 2 * 2), 20), "And after a jump")
	print("PCVR_BUFFERING early rows=", at(p, "cues", []).size(), " position=", p.stream_position)
	p.queue_free()

## A picture that stays for five seconds is not a fault.
func gap() -> void:
	var p := begin(folder + "/gap.mkv")
	check(await until(func(): return float(at(p, "pts_ms", -1.0)) > 1900.0, 25), "Reached the still")
	var before := Time.get_ticks_msec()
	check(await until(func(): return float(at(p, "pts_ms")) > 2100.0, 9), "Left the still")
	var took := Time.get_ticks_msec() - before
	print("PCVR_BUFFERING still_ms=", took, " pts=", at(p, "pts_ms"), " clock=", p.stream_position)
	check(took > 4400 and took < 7000, "The still kept its length")
	check(await until(func(): return not p.is_playing(), 20), "Reached the end")
	p.queue_free()

## The whole player: what the viewer is told, and play asking again.
func reported() -> void:
	# Loading the player takes a while; the source would have sent all it has by then.
	var Player := load("res://pcvr/video.gd")
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	check(stream.prepare_source("", base + "refused", "", -1, false, ""), "Opened for the player")
	var v: Node = Player.new()
	v.panel = MeshInstance3D.new()
	root.add_child(v)
	v.requested_play = true
	v._network_ready(stream, {"uri": "pcvr-cast://9", "title": "refused", "start_ms": 0, "cast_play": true,
		"metadata": {"external_temporary": true}, "finished": false})
	check(await until(func(): return v.network.active(), 10), "Counted as a network film")
	check(await until(func(): return str(v.media.playback.get("details", {}).get("paused_for_cache", "")) == "yes", 25), "Shows that it waits")
	check(not v.loading_caption().is_empty(), "Says so")
	check(await until(func(): return not v.media.error.is_empty(), 25), "Reports the refusal")
	print("PCVR_BUFFERING error=", v.media.error, " ", v.media.error_report, " speed=", v.network.snapshot())
	check(v.media.error_report.get("http_status") == 403 and not v.requested_play, "Paused with the cause")
	check(v.media.error_report.get("reason") == "connections_limited", "In the source's own word")
	check(v.network.stalls >= 1 and v.network.peak > 0, "Rates were taken")
	v.toggle_play()
	check(v.requested_play and v.media.error.is_empty() and v.control.in_flight > 0, "Play asks again")
	v.close_video()
	v.queue_free()

func splice() -> void:
	var p := begin(folder + "/splice.ts")
	var seen := [0, -1]
	check(await until(func():
		if int(at(p, "pts_ms", -1)) != seen[1]:
			seen[0] += 1
			seen[1] = int(at(p, "pts_ms", -1))
		return not p.is_playing(), 40), "Played through a splice")
	print("PCVR_BUFFERING splice pictures=", seen[0])
	check(seen[0] > 200, "Both halves")
	p.queue_free()

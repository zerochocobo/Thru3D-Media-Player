extends SceneTree
## One frame that took far too long is named with its page and where its time went (JGD275KN).
const Hitches := preload("res://scripts/frame_hitches.gd")
var checks := 0
var failures: Array[String] = []
var asked := 0

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text); push_error(text)

func page() -> Dictionary:
	asked += 1
	return {"menu": "library:3:0", "playing": false}

## A frame of [parts] = own work after the last look, drawing, waiting, own work before this one, in ms.
func frame(watch: RefCounted, now: int, parts: Array, watched := true, repaints := 0) -> Array:
	watch._draw_at = now + int(parts[0]) * 1000
	watch._drawn_at = watch._draw_at + int(parts[1]) * 1000
	watch._frame_at = watch._drawn_at + int(parts[2]) * 1000
	return [watch._frame_at + int(parts[3]) * 1000, watch.tick(watch._frame_at + int(parts[3]) * 1000, watched, repaints, page)]

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	Hitches.work = {}
	var watch := Hitches.new()
	var now := 5000000
	check(watch.tick(now, true, 10, page).is_empty(), "The first look only starts the clock")
	var step: Array
	for index in 300:
		step = frame(watch, now, [2, 4, 7, 1], true, 10); now = step[0]
		if not step[1].is_empty(): break
	check(step[1].is_empty() and asked == 0, "Frames in time say nothing and ask for no page: %s" % [step[1]])
	Hitches.work = {"library": 61500}
	step = frame(watch, now, [3, 12, 5, 70], true, 13); now = step[0]
	check(step[1] == [["frame_hitch", {"ms": 90, "process_ms": 73, "draw_ms": 12, "wait_ms": 5, "library_ms": 61, "repaints": 3, "menu": "library:3:0", "playing": false}]],
		"A long one says where it fell and on what: %s" % [step[1]])
	check(Hitches.work.is_empty(), "The next frame starts its own account")
	step = frame(watch, now, [3, 12, 5, 0], true, 13); now = step[0]
	check(step[1].is_empty(), "The frame after it is an ordinary one")
	step = frame(watch, now, [3, 130, 5, 0], false, 13); now = step[0]
	check(step[1].is_empty(), "Nobody is looking, or the start is still loading")
	step = frame(watch, now, [3, 30, 1500, 0], true, 13); now = step[0]
	check(step[1].is_empty(), "A pause of the app is no frame")
	# A frame nothing was drawn in: only its length is known.
	watch._drawn_at = now - 20000
	step = [now + 60000, watch.tick(now + 60000, true, 13, page)]; now = step[0]
	check(step[1].size() == 1 and step[1][0][1].ms == 60 and not step[1][0][1].has("draw_ms"), "Without a drawing the parts are left out: %s" % [step[1]])
	var single := 2
	var sums := []
	for index in 500:
		step = frame(watch, now, [3, 130, 5, 0], true, 13); now = step[0]
		for event in step[1]:
			if event[0] == "frame_hitch": single += 1
			else: sums.append(event[1])
		if not sums.is_empty(): break
	check(single == Hitches.PER_MINUTE, "At most %d a minute are told one by one: %d" % [Hitches.PER_MINUTE, single])
	check(sums.size() == 1 and sums[0].worst_ms == 138 and sums[0].count > 300 and sums[0].over_100_ms == sums[0].count - 2
		and sums[0].pages == {"library:3:0": sums[0].count}, "and the minute is summed up: %s" % [sums])
	var quiet := []
	for index in 6000:
		step = frame(watch, now, [2, 4, 7, 1], true, 13); now = step[0]
		quiet.append_array(step[1])
	check(quiet.is_empty(), "A minute without one says nothing: %s" % [quiet])

	# The engine's own marks come in the order the account needs.
	var live := Hitches.new()
	live.listen(self)
	for index in 3: await process_frame
	var looked := Time.get_ticks_usec()
	live.tick(looked, true, 0, page)
	OS.delay_msec(60)
	RenderingServer.frame_pre_draw.emit(); RenderingServer.frame_post_draw.emit() # no window to draw here
	await process_frame
	var told := live.tick(Time.get_ticks_usec(), true, 0, page)
	check(told.size() == 1 and told[0][1].ms >= 60 and told[0][1].get("process_ms", -1) >= 59, "A real frame's work is found: %s" % [told])
	print("Frame hitches: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)

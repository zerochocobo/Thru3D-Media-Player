extends SceneTree
## Frame interpolation in picture quality mode: the per-video setting, what blocks it and its menu row.
const Grade := preload("res://scripts/color_grade.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const I18n := preload("res://scripts/i18n.gd")
const PairInterpolation := preload("res://scripts/pair_interpolation.gd")
## A runtime that gives display times, and a plugin with what 2D->3D's interpolation calls.
class TimedLayer extends VideoLayer:
	func frame_timed() -> bool: return true
class PairPlatform extends RefCounted:
	var retries := 0
	func retry_layer_interpolation() -> void: retries += 1
	func set_layer_picture_quality(_on: bool) -> void: pass
	func enhance_frame_texture() -> void: pass
	func enhance_layer_texture() -> void: pass
	func interpolate_pair_draw() -> void: pass
var failures: Array[String] = []
func check(value: bool, message: String) -> void:
	if not value: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	_feedback()
	_memory()
	_blockers()
	_pair_blockers()
	_output_cadence()
	_timeline()
	_menu(Menu.new())
	_menu(preload("res://scripts/modern_ui/player.gd").new())
	print("picture interpolation tests: %d failures" % failures.size())
	for failure in failures: print("  " + failure)
	quit(1 if not failures.is_empty() else 0)

func _feedback() -> void:
	I18n.use("en")
	var hud := preload("res://scripts/interpolation_feedback.gd").new()
	var sample := {"open": 4, "epoch": [8, 1, 0, false], "state": "playing", "source": 23.976,
		"time": 2000, "total": 100, "between": 60}
	hud.update(sample, 0)
	check(hud.caption().begins_with("Waiting") and hud.preview(0, true, false).is_empty(), "Wait for measured intermediate frames")
	sample.merge({"time": 3000, "total": 171, "between": 107}, true)
	hud.update(sample, 1000)
	var measured := "Interpolation · Source 24 → Output 71 FPS"
	check(hud.caption() == measured, "The readout uses the video submissions and source metadata")
	check(hud.preview(1000, false, false).is_empty() and hud.preview(16000, true, false) == measured, "Time in settings leaves all ten seconds")
	check(hud.preview(19000, false, false).is_empty() and hud.preview(29000, true, false) == measured, "Opening a menu suspends the visible countdown")
	check(hud.preview(35999, true, false) == measured and hud.preview(36000, true, false).is_empty(), "Exactly ten visible seconds, once")
	sample.epoch = [8, 1, 1, false]
	hud.update(sample, 36000)
	check(hud.caption().begins_with("Waiting"), "Seeking discards the old result")
	sample.merge({"time": 4000, "total": 250, "between": 107}, true)
	hud.update(sample, 37000)
	check(hud.caption().begins_with("Waiting"), "Source-only output never claims interpolation")
	sample.merge({"time": 5000, "total": 310, "between": 135, "source": 0.0}, true)
	hud.update(sample, 38000)
	check(hud.caption() == "Interpolation · Output 60 FPS" and hud.preview(38000, true, false).is_empty(), "Missing metadata and seeking do not retrigger the preview")
	hud.update(sample, 39200)
	check(hud.caption().begins_with("Waiting"), "A frozen Android status cannot keep an old FPS alive")
	var stopped := {"open": 4, "epoch": sample.epoch, "state": "stopped"}
	hud.update(stopped, 40000)
	check(hud.preview(40000, true, false) == "Frame interpolation stopped" and hud.preview(43000, true, false).is_empty(), "Automatic stop replaces FPS for three seconds")
	hud.update(sample, 44000)
	sample.merge({"time": 6000, "total": 382, "between": 183}, true)
	hud.update(sample, 45000)
	check(hud.preview(45000, true, false).contains("72 FPS"), "Explicit retry earns a fresh preview")
	check(hud.preview(45100, true, true).is_empty() and hud.preview(45200, true, false).is_empty(), "Permanent FPS owns its readout without a second popup")
	hud.update({"open": 4, "state": "paused"}, 46000)
	check(hud.caption() == "Paused", "Paused film shows no stale FPS")
	hud.update({}, 47000)
	check(hud.caption().is_empty(), "Leaving the film clears feedback")
	sample.open = 5
	hud.update(sample, 48000)
	sample.merge({"time": 7000, "total": 451, "between": 224}, true)
	hud.update(sample, 49000)
	check(hud.preview(49000, true, false).contains("69 FPS"), "A different film with a remembered setting earns its own preview")
	var notice := preload("res://scripts/interpolation_feedback.gd").StopNotice.new()
	check(not notice.due(false, 1, 0, true), "Nothing stopped, nothing to say")
	check(notice.due(true, 1, 1000, true) and notice.due(true, 1, 3999, true) and not notice.due(true, 1, 4000, true), "A stop shows for three seconds, once")
	check(not notice.due(true, 1, 9000, true), "and not again while it stays stopped")
	check(not notice.due(false, 1, 10000, true) and notice.due(true, 1, 11000, true), "A retry that stops again says so again")
	check(not notice.due(true, 1, 12000, false) and not notice.due(true, 1, 30000, false) and notice.due(true, 1, 31000, true), "A menu in front suspends it")
	check(notice.due(true, 1, 32999, true) and not notice.due(true, 1, 33000, true), "with the rest of its three seconds left")
	check(notice.due(true, 2, 40000, true), "Another film stopped from the start names itself")
	check(not notice.due(false, 2, 41000, true) and not notice.due(false, 2, 41100, true), "Turning the function off clears it at once")

func _memory() -> void:
	var memory := Video.PictureMemory.new(ProjectSettings.globalize_path("res://../../build/interpolation-test-%s" % Time.get_ticks_usec()))
	var grade := Grade.new()
	var before := {"picture_quality": true, "picture_sharpness": 0.5, "picture_upscale": 0, "picture_denoise": 0, "color_grade": grade.snapshot()}
	check(memory._valid_value(before), "What an earlier version saved for a video still reads")
	check(memory._normalize_value(before).picture_interpolation == false, "and leaves interpolation off")
	var edited := memory.edited(memory._normalize_value(before), "picture_interpolation", 1)
	check(edited.picture_interpolation == true and memory._valid_value(edited), "The choice is saved as a switch")
	check(edited.picture_interpolation_limit and memory.load_defaults(ConfigFile.new()).picture_interpolation_limit,
		"New and pre-limit pictures both default to 60 fps")
	edited.erase("picture_interpolation_limit")
	check(memory.clean(edited).picture_interpolation_limit and memory.clean(edited).picture_interpolation, "Keep an older film's enabled switch")
	edited = memory.edited(edited, "picture_interpolation_limit", false)
	edited = memory.edited(edited, "picture_interpolation", false)
	check(not memory.clean(edited).picture_interpolation_limit and Video.PictureMemory.is_adjustment("picture_interpolation_limit"),
		"Turning off interpolation leaves the separate per-video limit choice alone")
	edited.picture_interpolation_limit = "no"
	check(memory.clean(edited).is_empty(), "Malformed limits are rejected")
	before["picture_interpolation"] = "yes"
	check(not memory._valid_value(before), "A value that is no switch is refused")
	check(memory.load_defaults(ConfigFile.new()).picture_interpolation == false, "A new video starts without it")
	check(Video.PictureMemory.is_adjustment("picture_interpolation"), "The player takes it as a picture adjustment")

func _blockers() -> void:
	var video := Video.new()
	check(video.picture_interpolation_blocker() == "runtime", "Without a layer there is no refresh timing to pace by")
	video.video_layer = VideoLayer.new(null)
	check(video.picture_interpolation_blocker() == "runtime", "Nor on a runtime that gives no display times")
	video.video_layer.copy_cadence = true
	video.media.playback = {"details": {"container_fps": "23.976"}}
	check(video.picture_interpolation_blocker() == "", "A runtime whose latches are guessed (PICO) gets it as a Beta")
	video.video_layer.copy_cadence = false
	video.video_layer.cadence_supported = true
	video.media.begin(1)
	video.media.playback = {"details": {"container_fps": "23.976"}}
	check(video.picture_interpolation_blocker() == "", "A film on the decoder's surface can be interpolated")
	video.picture_quality = true; video.picture_interpolation = true
	check(not video.picture_interpolating(), "It runs only in a session opened with the layer copy")
	video._quality_requested = true
	check(video.picture_interpolating() and video._picture_values()[19] == 1.0, "and is then asked of the copy")
	var epoch := video._output_epoch()
	video.preview_picture("picture_interpolation_limit", false)
	check(video.picture_interpolating() and video._picture_values()[19] == 2.0 and not video.picture_snapshot().picture_interpolation_limit,
		"Without a limit the copy draws on every refresh")
	check(epoch != video._output_epoch(), "Changing the limit starts a fresh FPS measurement")
	video.preview_picture("picture_interpolation_limit", true)
	video.media.playback = {"details": {"container_fps": "59.94"}}
	check(video.picture_interpolation_blocker() == "fps" and video._picture_values()[19] == 0.0, "60 fps video is left as it is")
	video.media.playback = {"details": {"container_fps": "29.97"}}
	check(video.picture_interpolation_blocker() == "", "30 fps video can be interpolated")
	video.playback_speed = 1.5
	check(video.picture_interpolating() and video._picture_values()[19] == 1.0, "and still is played faster")
	video.playback_speed = 3.0
	video.local_uri = "file:///film.mkv"; video.media.state = "playing"; video.requested_play = true
	check(not video.picture_interpolating() and video.picture_interpolation_blocker() == "", "A frame for every refresh leaves nothing to add, and the switch stays on")
	var feedback := preload("res://scripts/interpolation_feedback.gd").new()
	feedback.update(video.interpolation_sample(1000), 1000)
	check(feedback.caption() == "No frame interpolation at this speed", "The readout says the speed is why, not that it is waiting")
	video.playback_speed = 1.0; video.local_uri = ""; video.media.state = "closed"; video.requested_play = false
	video.alpha_requested = true
	check(video.picture_interpolation_blocker() == "mode", "A cut-out is off the decoder's surface")
	video.alpha_requested = false
	video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": {"quality": true, "scaled_down": true}}
	check(video.picture_interpolation_blocker() == "mode", "A copy that gave the mode up does not interpolate")
	video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": {"quality": true}}
	check(video.picture_interpolation_blocker() == "", "A copy carrying the mode does")
	check("fi" in video.picture_diagnostic(), "The exported settings name it")
	video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": {"quality": true, "interpolation_overloaded": true}}
	check(video.picture_interpolation_blocker() == "load" and video._picture_values()[19] == 0.0, "A copy that could not keep pace is not asked again for this video")
	var plugin := PairPlatform.new()
	video.platform = plugin
	video.retry_interpolation()
	check(plugin.retries == 1 and video.picture_interpolation_blocker() == "", "until the user turns it on again: the copy is told to try again")
	video.retry_interpolation()
	check(plugin.retries == 1, "Turning it on where nothing stopped it asks nothing of the copy")
	var stopped := func(): video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": {"quality": true, "interpolation_overloaded": true}}
	video.follow_menu(true, 10_000)
	stopped.call()
	video.follow_menu(true, 12_000); video.follow_menu(true, 40_000)
	check(plugin.retries == 1, "Stopped beside an open menu, it stays stopped while the menu is up")
	video.follow_menu(false, 40_100)
	check(plugin.retries == 1, "nor in the moment the menu goes")
	video.follow_menu(false, 40_500)
	check(plugin.retries == 2 and video.picture_interpolation_blocker() == "", "and runs again once it is gone")
	stopped.call(); video.follow_menu(false, 43_000)
	check(plugin.retries == 3, "A window that reaches back into the menu counts as the menu's")
	video.follow_menu(false, 43_010); stopped.call()
	video.follow_menu(false, 46_000); video.follow_menu(false, 60_000)
	check(plugin.retries == 3 and video.picture_interpolation_blocker() == "load", "A stop with no menu about stays")
	video.follow_menu(true, 61_000); video.follow_menu(false, 63_000)
	check(plugin.retries == 3, "and opening a menu later does not lift it")
	video.media.playback = {"details": {"container_fps": "24"}}
	video.follow_menu(true, 70_000)
	video.media.playback = {"details": {"container_fps": "24"}, "layer_copy": {"quality": true, "interpolation_unsupported": true}}
	video.follow_menu(true, 70_100); video.follow_menu(false, 72_000)
	check(plugin.retries == 3, "A GPU that refused is not asked again for a menu")
	video.free()

## 2D to 3D: the stereo pairs on the picture layer, by Godot's own frames.
func _pair_blockers() -> void:
	var video := Video.new()
	video.depth_requested = true
	video.video_layer = VideoLayer.new(null)
	video.video_layer.cadence_supported = true
	check(video.picture_interpolation_blocker() == "runtime", "2D to 3D needs the runtime's display times, whatever its latches")
	var layer := TimedLayer.new(null)
	video.video_layer = layer
	check(video.picture_interpolation_blocker() == "mode", "and a plugin that draws between two pairs")
	var plugin := PairPlatform.new()
	video.platform = plugin
	video.media.session_id = 7
	layer.bound = true; layer._flip = true; layer.picture_quality = true
	video.media.playback = {"details": {"container_fps": "23.976"}}
	check(video.picture_interpolation_blocker() == "", "A film's stereo pairs can be interpolated: " + video.picture_interpolation_blocker())
	video.picture_quality = true; video.picture_interpolation = true
	check(video.picture_interpolating() and video._picture_values()[19] == 1.0, "with no layer copy in the session")
	video.media.playback = {"details": {"container_fps": "59.94"}}
	check(video.picture_interpolation_blocker() == "fps", "60 fps video is left as it is in 3D too")
	video.media.playback = {"details": {"container_fps": "25"}}
	video._pair_failed = video.media.session_id
	check(video.picture_interpolation_blocker() == "load" and not video.picture_interpolating(), "A GL that cannot draw them is not asked again in the session")
	video.retry_interpolation()
	check(video.picture_interpolation_blocker() == "" and video.picture_interpolating(), "until the user turns it on again")
	video._pair_failed = video.media.session_id - 1
	video._pair_timeline = PairInterpolation.new(); video._pair_session = video.media.session_id
	check(video.picture_interpolation_blocker() == "", "A timeline alone blocks nothing")
	video._pair_timeline.overloaded = true
	check(video.picture_interpolation_blocker() == "load", "Missed refreshes stop it for the session")
	video.retry_interpolation()
	check(video.picture_interpolation_blocker() == "" and video._pair_timeline == null, "Turned on again, it starts over with a new timeline")
	video._pair_timeline = PairInterpolation.new(); video._pair_timeline.overloaded = true
	video._pair_session = video.media.session_id
	video.follow_menu(true, 10_000); video.follow_menu(false, 11_000)
	check(video.picture_interpolation_blocker() == "" and video._pair_timeline == null, "2D to 3D too starts over after the menu that stopped it")
	video._pair_timeline = PairInterpolation.new(); video._pair_timeline.overloaded = true
	video._pair_session = video.media.session_id - 1
	check(video.picture_interpolation_blocker() == "", "Another session tries again")
	video.geometry = Video.Geometry.Geometry.FISHEYE
	check(video.picture_interpolation_blocker() == "mode", "2D to 3D is of flat pictures")
	video.free()

func _output_cadence() -> void:
	var start := 500_000_000_000_000
	for hz: int in [50, 60, 72, 80, 90, 120, 144]:
		var timeline := PairInterpolation.new()
		var count := 0
		var last := -1
		var even := true
		for i in hz * 10:
			var display := start + i * 1_000_000_000 / hz + (-200_000 if i % 3 == 2 else 0)
			timeline.paced(display, 1_000_000_000 / hz)
			if not timeline.output_due(display, true): continue
			if last >= 0: even = even and i - last >= maxi(1, hz / 60) and i - last <= (hz + 59) / 60
			last = i
			count += 1
		check(even and count == mini(60, hz) * 10 and not timeline.overloaded and timeline.missed_total == 0,
			"%d Hz: %d evenly spaced pictures in ten seconds without false overload" % [hz, count])
		check(timeline.output_due(start, false) and timeline.output_due(start + 1, true), "A new limit starts immediately")
		check(not timeline.output_due(start + 8_000_000, true), "Keep the picture within a slot")
		timeline.clear()
		check(timeline.output_due(start + 9_000_000, true), "The first picture after a reset is immediate")

func _timeline() -> void:
	var period := 13_888_889
	var step := 41_708
	var start := 500_000_000_000_000
	var timeline := PairInterpolation.new()
	check(timeline.pick(start, 1.0).is_empty(), "Without a pair there is nothing to show")
	check(timeline.push(1_000_000, start, period, 1.0) == Vector2i(0, -1), "The first pair follows none")
	var pick := timeline.pick(start, 1.0)
	check(pick.before == 0 and pick.after == -1 and pick.settled, "and shows as it is until another comes")
	check(timeline.push(1_000_000 + step, start + 3 * period, period, 1.0) == Vector2i(1, 0), "The next pair follows it")
	check(timeline.delay_ns == step * 1000 + 2 * period, "The picture then runs a source frame and two refreshes late")
	pick = timeline.pick(start + 3 * period, 1.0)
	check(pick.before == 0 and pick.after == 1 and pick.phase == 0.0 and not pick.settled, "The pair on show stays for that delay")
	pick = timeline.pick(start + timeline.delay_ns + step * 500, 1.0)
	check(pick.before == 0 and pick.after == 1 and absf(pick.phase - 0.5) < 0.01, "then the picture moves on from it: halfway half a frame later (%s)" % pick.phase)
	check(timeline.pick(start + timeline.delay_ns + step * 10, 1.0).phase == 0.0, "Next to a pair the picture is the pair")
	check(timeline.pick(start + timeline.delay_ns + step * 990, 1.0).phase == 1.0, "on either side")
	# Playing on: a pair every three refreshes, a picture every refresh.
	var phases := []
	var display := start + 3 * period
	for frame in range(2, 12):
		for refresh in 3:
			display += period
			if refresh == 2: timeline.push(1_000_000 + frame * step, display, period, 1.0)
			pick = timeline.pick(display, 1.0)
			if frame >= 6: phases.append(pick.phase)
			check(not pick.settled and timeline.frames.size() <= PairInterpolation.KEPT, "Playing never runs out of pairs or keeps more than the native side")
	var between := phases.filter(func(phase): return phase > 0.0 and phase < 1.0).size()
	check(between >= phases.size() * 2 / 3 - 1, "Two refreshes of three show a picture in between (%d of %d)" % [between, phases.size()])
	# A pause: no more pairs, and the picture ends in the newest.
	var newest: int = timeline.frames.back()[0]
	pick = timeline.pick(display + 20 * period, 1.0)
	check(pick.before == newest and pick.after == -1 and pick.settled, "A pause ends in the newest pair")
	# Playing again: the clocks are matched afresh, the picture goes on from that pair.
	display += 300 * period
	var ids := timeline.push(1_000_000 + 12 * step, display, period, 1.0)
	check(ids.y == newest, "The pair after a pause follows the one on show")
	pick = timeline.pick(display, 1.0)
	check(pick.before == newest and pick.after == ids.x and pick.phase == 0.0, "which stays until the delay has passed again")
	# A seek: the picture starts again from the new pair, the delay stays (the audio keeps its place).
	var delay := timeline.delay_ns
	ids = timeline.push(90_000_000, display + 5 * period, period, 1.0)
	check(ids.y == -1 and timeline.frames.size() == 1 and timeline.delay_ns == delay, "A seek starts again from its first pair")
	pick = timeline.pick(display + 5 * period, 1.0)
	check(pick.before == ids.x and not pick.settled, "which shows until the next one's time")
	# 60 fps pairs are not interpolated.
	check(timeline.push(90_016_683, display + 6 * period, period, 1.0).y == -1, "A source faster than 33 fps has no pictures in between")
	# Twice the speed: half the source time between pairs counts as a frame.
	timeline.clear()
	timeline.push(0, start, period, 2.0)
	check(timeline.push(2 * step, start + 3 * period, period, 2.0).y >= 0 and timeline.delay_ns == step * 1000 + 2 * period, "Speed scales the source's clock")
	# Played faster, film frames 42 ms apart follow each other sooner and still get pictures in between.
	for speed in [1.25, 1.5, 1.75, 2.0]:
		for source in [41_708, 40_000]:
			timeline.clear()
			var shown := 0
			var settled := 0
			var most := 0
			var next := 0
			for refresh in 400:
				var now: int = start + refresh * period
				while next * source * 1000.0 / speed <= refresh * period:
					timeline.push(next * source, now, period, speed); next += 1
				pick = timeline.pick(now, speed)
				most = maxi(most, timeline.frames.size())
				if refresh < 40: continue
				settled += int(pick.settled)
				shown += int(pick.phase > 0.0 and pick.phase < 1.0)
			check(settled == 0 and most <= PairInterpolation.KEPT and shown > 120, "%d us at %.2fx: pictures in between, never out of pairs (%d, %d, %d)" % [source, speed, settled, most, shown])
	check(not PairInterpolation.step_fits(33_367, 2.0) and not PairInterpolation.step_fits(41_708, 3.0) and not PairInterpolation.step_fits(41_708, 0.25),
		"Nearly a frame a refresh, or frames too far apart, are left as they are")
	# Slowed down while it plays: the delay is worked out again, the old one would run out of pairs.
	timeline.clear()
	timeline.push(0, start, period, 2.0); timeline.push(step, start + 2 * period, period, 2.0)
	check(timeline.delay_ns == step * 500 + 2 * period, "At twice the speed the picture runs half a source frame and two refreshes late")
	check(timeline.push(2 * step, start + 4 * period, period, 1.0).y == -1 and timeline.delay_ns == 0, "Another speed starts again from the pair that came")
	check(timeline.push(3 * step, start + 7 * period, period, 1.0).y >= 0 and timeline.delay_ns == step * 1000 + 2 * period, "with a delay of its own")
	# Missed refreshes.
	var at := start
	for refresh in PairInterpolation.OVERLOAD_WARMUP:
		at += period * 2
		timeline.paced(at, period)
	check(timeline.paced_total == 0, "The first three seconds are not counted: the start is always busy")
	for refresh in PairInterpolation.OVERLOAD_REFRESHES * 3:
		at += period
		timeline.paced(at, period)
	check(not timeline.overloaded and timeline.missed_total == 0, "Every refresh drawn is no overload")
	for refresh in PairInterpolation.OVERLOAD_REFRESHES:
		at += period * 2
		timeline.paced(at, period)
	check(not timeline.overloaded and timeline.last_window == PairInterpolation.OVERLOAD_REFRESHES, "One slow window may be a busy moment")
	for refresh in PairInterpolation.OVERLOAD_REFRESHES:
		at += period
		timeline.paced(at, period)
	for refresh in PairInterpolation.OVERLOAD_REFRESHES * 2:
		at += period * 2
		timeline.paced(at, period)
	check(timeline.overloaded, "Two slow windows running are an overload")
	timeline.clear()
	check(timeline.overloaded and timeline.frames.is_empty() and timeline.delay_ns == 0, "Stopping keeps that for the session")
	# The depth maps against the frames.
	var depth := PairInterpolation.new()
	var maps := 1000
	var taken := 1200
	depth.depth_counts(maps, taken)
	for window in 6: # a slow start, then a map for every frame
		taken += PairInterpolation.DEPTH_FRAMES; maps += 20 if window == 0 else PairInterpolation.DEPTH_FRAMES
		depth.depth_counts(maps, taken)
		depth.depth_counts(maps, taken)
	check(not depth.overloaded and is_equal_approx(depth.depth_share, 1.0), "A map for every frame is no overload, whatever the start was like")
	taken += PairInterpolation.DEPTH_FRAMES; maps += 30
	depth.depth_counts(maps, taken)
	taken += PairInterpolation.DEPTH_FRAMES; maps += PairInterpolation.DEPTH_FRAMES
	depth.depth_counts(maps, taken)
	check(not depth.overloaded, "One window short of maps may be a busy moment")
	depth.depth_counts(40, 60) # a seek: the bridge counts again
	for window in 2:
		taken = 60 + (window + 1) * PairInterpolation.DEPTH_FRAMES; maps = 40 + (window + 1) * 33
		depth.depth_counts(maps, taken)
	check(depth.overloaded and depth.depth_starved and depth.depth_share < 0.7, "Maps for two frames in three, two windows running, stop the pictures in between")

func _menu(menu: Menu) -> void:
	I18n.use("en")
	var state := {"has_video": true, "layer_available": true, "grade_on_layer": true,
		"picture_quality_supported": true, "picture_quality_available": true, "picture_quality": true, "picture_sharpness": 50.0,
		"grade_curves_locked": false, "grade_values": Grade.DEFAULTS.duplicate(), "color_grade": {"preset": "Custom"},
		"picture_interpolation": false, "picture_interpolation_blocker": ""}
	var asked := []
	menu.state_provider = func(): return state
	menu.setting_requested.connect(func(key: String, value: Variant): asked.append([key, value]))
	root.add_child(menu)
	menu.toggle()
	menu._open_picture_controls()
	var option := func(value: int) -> Dictionary:
		return menu._buttons.filter(func(button): var target: Dictionary = menu.choices.targets.get(button.target, {}); return target.get("key", "") == "picture_interpolation" and int(target.get("value", -1)) == value)[0]
	check("Frame interpolation" in menu.text_snapshot(), "The picture quality page has the row")
	check(option.call(1).enabled, "On is on offer for a video that can take it")
	var limits := func() -> Array: return menu._buttons.filter(func(button): return menu.choices.targets.get(button.target, {}).get("key", "") == "picture_interpolation_limit")
	check(limits.call().is_empty(), "The limit appears with interpolation")
	state.picture_interpolation = true
	menu.refresh_values()
	check(limits.call().size() == 1 and "Limit to 60 fps" in menu.text_snapshot(), "One limit switch")
	var limit: Dictionary = limits.call()[0]
	check(limit.enabled and menu._picture_panel_bounds.encloses(limit.rect) and not limit.rect.intersects(option.call(0).rect), "The limit has its own target")
	var ray: Vector3 = limit.node.global_position + menu.global_basis.z * 0.2
	menu.press_pointer("right_hand", ray, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", ray, -menu.global_basis.z, true)
	check(asked == [["picture_interpolation_limit", false]], "One ray click lifts only the default 60 fps limit")
	state.picture_interpolation_limit = false
	menu.refresh_values()
	check(menu.choices.targets[limits.call()[0].target].value == true, "The refreshed switch offers the limit again")
	var label := menu._interpolation_label
	check(is_instance_valid(label) and label.text == "Waiting for frame interpolation…", "The active row reserves one status line")
	state.interpolation_caption = "Interpolation · Source 24 → Output 71 FPS"
	menu.refresh_values()
	check(menu._interpolation_label == label and label.text == state.interpolation_caption, "FPS updates in place without rebuilding the popup")
	var inside := true
	var row: Rect2 = option.call(0).rect # one switch: running, it offers off
	inside = inside and menu._picture_panel_bounds.encloses(row)
	check(inside, "The row lies within the panel")
	# The one target the switch has now, whichever state it offers.
	var shown := func() -> Dictionary: return menu._buttons.filter(func(button): return menu.choices.targets.get(button.target, {}).get("key", "") == "picture_interpolation")[0]
	for blocker in Menu.PICTURE_INTERPOLATION_BLOCKERS:
		if blocker == "load": continue
		state.picture_interpolation_blocker = blocker
		state.picture_interpolation = true
		menu.refresh()
		check(not shown.call().enabled and menu._tips[shown.call().target] == Menu.PICTURE_INTERPOLATION_BLOCKERS[blocker], "A video blocked by " + blocker + " greys the row and says why")
	state.picture_interpolation_blocker = "load"
	menu.refresh()
	check(shown.call().enabled and not shown.call().get("selected", false) and menu._tips[shown.call().target] == Menu.PICTURE_INTERPOLATION_STOPPED,
		"Stopped for the load, the row shows off and stays open to try again")
	state.picture_interpolation_blocker = ""
	state.picture_quality = false
	menu.refresh()
	check(not shown.call().enabled and menu._tips[shown.call().target] == Menu.PICTURE_LOCKED_HINT, "The row waits for the mode")
	for language in I18n.translated_ids():
		I18n.use(language)
		for text in ["Frame interpolation (Beta)", "Limit to 60 fps", Menu.PICTURE_INTERPOLATION_LIMIT_HINT, Menu.PICTURE_INTERPOLATION_HINT, Menu.PICTURE_INTERPOLATION_STOPPED] + Menu.PICTURE_INTERPOLATION_BLOCKERS.values():
			check(I18n.t(text) != text, "%s has a translation for: %s" % [language, text.left(40)])
	I18n.use("en")
	menu.queue_free()

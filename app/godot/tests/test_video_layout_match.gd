extends SceneTree
const Detector := preload("res://scripts/video_layout_match.gd")
const Naming := preload("res://scripts/media_naming.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Host := preload("res://tests/test_file_mode_memory.gd").Host
const Layer := preload("res://tests/test_layer_thumbnail.gd")
const Main := preload("res://scripts/main.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const I18n := preload("res://scripts/i18n.gd")
const R := Detector.Result
const S := Detector.Shape
var checks := 0
var failures: Array[String] = []
var folder := ProjectSettings.globalize_path("res://../../build/video-match/test-" + str(Time.get_ticks_usec()))

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failures.append(reason)
		push_error(reason)

func _initialize() -> void:
	run.call_deferred()

static func frame(kind: int) -> Image:
	var data := PackedByteArray()
	for y in Detector.SIZE.y:
		for x in Detector.SIZE.x:
			var a := (x % 80 + (2 if x >= 80 else 0)) if kind == R.VR180_SBS else x
			var b := y % 48 if kind == R.VR360_TB else y
			var value := 125.0 + 48.0 * sin(a * 0.18 + b * 0.13) + 44.0 * cos(b * 0.31 - a * 0.27) + 27.0 * sin(a * 0.63 + b * 0.07)
			if kind == R.VR180_MONO: value = 125.0 + (value - 125.0) * sin(y * PI / 95.0)
			if kind == R.UNKNOWN: value = 3.0
			data.append(int(value))
	return Image.create_from_data(160, 96, false, Image.FORMAT_L8, data)

static func panorama() -> Image:
	var image := Image.create(160,96,false,Image.FORMAT_L8)
	for y in 96:
		for x in 160:
			var u := x * TAU / 160.0
			var detail := sin(u * 5 + y * 0.12) + sin(u * 11 - y * 0.31) + cos(u * 2 + y * 0.17)
			image.set_pixel(x,y,Color.from_hsv(0,0,0.5 + 0.16 * detail * sin(PI * y / 95.0)))
	return image

func picture_checks() -> void:
	var black := frame(R.UNKNOWN)
	black.fill_rect(Rect2i(132,4,26,19),Color.WHITE)
	check(Detector.classify(black,S.TWO) == R.UNKNOWN,"A logo alone never supplies a vote")
	var mono := panorama()
	check(Detector.classify(mono,S.TWO) == R.VR360_MONO,"A continuous single panorama remains 360 mono")
	var near := mono.duplicate() as Image
	# The foreground diverges, but the two strips of background agree in both eyes.
	near.blit_rect(mono,Rect2i(0,0,12,96),Vector2i(80,0))
	near.blit_rect(mono,Rect2i(68,0,12,96),Vector2i(148,0))
	near.blit_rect(mono,Rect2i(0,0,1,96),Vector2i(159,0))
	near.fill_rect(Rect2i(149,14,10,9),Color.WHITE)
	check(Detector._pair(near.get_data(),false) < 0.58 and Detector._wraps(near.get_data()),"Near subject defeats ordinary blocks and resembles a wrap")
	check(Detector.classify(near,S.TWO) == R.VR180_SBS,"Side textures outweigh the apparent seam and one-eye logo")
	var flat := frame(R.FLAT)
	flat.blit_rect(flat.duplicate(),Rect2i(0,0,12,96),Vector2i(80,0))
	check(Detector.classify(flat,S.TWO) == R.FLAT,"One matching edge alone cannot select VR")
	flat.fill_rect(Rect2i(0,0,160,9),Color.BLACK)
	flat.fill_rect(Rect2i(0,87,160,9),Color.BLACK)
	flat.fill_rect(Rect2i(147,3,11,6),Color.WHITE)
	check(Detector.classify(flat,S.TWO) == R.FLAT,"Letterbox bars and a logo do not make a panorama")
	var repeats := frame(R.FLAT)
	repeats.blit_rect(repeats.duplicate(),Rect2i(18,0,31,96),Vector2i(98,0))
	var score := Detector._pair(repeats.get_data(),false)
	check(score > 0.30 and score < 0.58 and Detector.classify(repeats,S.TWO) == R.FLAT,
		"A continuous middle vetoes a size guess even with repeated scenery, score " + str(score))
	var probe := Detector.new()
	probe.fallback = Detector.layout(R.VR180_SBS)
	for i in Detector.MAX_ATTEMPTS: probe.vote(R.UNKNOWN,false)
	check(probe.expired(false) and not probe.unresolved_layout().stereo,"No picture never locks in a size guess")
	probe = Detector.new()
	probe.fallback = Detector.layout(R.VR180_SBS)
	for i in 4: probe.vote(R.AMBIGUOUS,false)
	check(probe.unresolved_layout().stereo,"An inconclusive visible picture can use the size fallback")
	probe.vote(R.FLAT,false)
	check(probe.expired(false) and not probe.unresolved_layout().stereo,"A flat vote vetoes fallback even without consensus")
	probe = Detector.new()
	for i in Detector.MAX_ATTEMPTS-1: probe.vote(R.UNKNOWN,false)
	probe.vote(R.VR180_SBS,false)
	probe.vote(R.UNKNOWN,false)
	check(not probe.expired(false) and probe.vote(R.VR180_SBS,false) == R.VR180_SBS,"Long dark intros leave a full voting window")

static func detail_frame(stereo: bool) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 82317
	var pixels := PackedByteArray()
	pixels.resize(640 * 320)
	for y in 320:
		for x in 640:
			var offset := 48 if x < 480 else -36
			var index := 640 * y + x
			pixels[index] = pixels[index - 320 + offset] if stereo and x >= 320 else rng.randi_range(20, 235)
	var image := Image.create_from_data(640,320,false,Image.FORMAT_L8,pixels)
	image.fill_rect(Rect2i(560,8,70,28),Color.WHITE)
	return image

func review_checks() -> void:
	var detail := detail_frame(true)
	check(Detector.classify_detail(detail,true) == R.VR180_SBS, "Fine matches allow different large disparities across the two eyes")
	check(Detector.classify_detail(detail_frame(false),true) == R.FLAT, "Independent flat detail stays on screen")
	var bars := detail_frame(false)
	bars.blit_rect(bars.duplicate(),Rect2i(0,0,105,320),Vector2i(330,0))
	bars.fill_rect(Rect2i(0,0,640,26),Color.BLACK)
	bars.fill_rect(Rect2i(0,294,640,26),Color.BLACK)
	check(Detector.classify_detail(bars,true) == R.FLAT, "Do not promote letterboxed repeats during a review")
	bars = detail_frame(true)
	bars.fill_rect(Rect2i(0,0,640,20),Color.BLACK)
	bars.fill_rect(Rect2i(0,300,640,20),Color.BLACK)
	check(Detector.classify_detail(bars,true) == R.VR180_SBS, "Padded stereo has shifted fine matches in all four quadrants")
	var black := Image.create(640,320,false,Image.FORMAT_L8)
	black.fill_rect(Rect2i(570,6,64,26),Color.WHITE)
	check(Detector.classify_detail(black,true) == R.UNKNOWN,"High resolution ignores an isolated logo")
	var probe := Detector.new()
	probe.shape = S.TWO
	check(probe.ready(200000000,false) and not probe.wants_detail(), "Begin at the resume point with a small sample")
	probe.last_pts = 200000000
	probe.vote(R.FLAT,false)
	check(probe.wants_detail(),"Use the decoder surface to verify a visible first frame")
	check(probe.defer_result(probe.vote(R.FLAT,false),false) and not probe.ready(209000000,false), "A flat title waits for advancing playback")
	check(not probe.ready(210000000,true) and probe.ready(210000000,false) and probe.votes.is_empty(), "Paused playback cannot consume a retry or mix windows")
	check(probe.vote(R.VR180_SBS,false) == R.UNKNOWN and probe.vote(R.VR180_SBS,false) == R.VR180_SBS and not probe.defer_result(R.VR180_SBS,false),"Confirmed stereo ends the review early")
	probe = Detector.new()
	probe.shape = S.TWO
	probe.ready(0,false)
	for t in [0,10000000,30000000]:
		check(probe.ready(t,false), "Flat review at %d" % t)
		probe.last_pts = t
		probe.vote(R.FLAT,false)
		check(probe.defer_result(probe.vote(R.FLAT,false),false) == (t < 30000000), "Bound the number of flat checks")
	check(probe.confirmed(R.VR360_MONO) == R.UNKNOWN,"A wrap-like shot cannot override a flat film")
	probe = Detector.new()
	probe.shape = S.TWO
	probe.extended_review = true
	probe.origin_us = 0
	probe.samples = 2
	probe.last_pts = 50000000
	check(probe.defer_result(R.UNKNOWN,false) and probe.review_at == 60000000, "Do not replay spent windows after a long fade")
	check(probe.ready(124000000,false) and probe.reviews == 3, "A seek skips earlier checks without a burst")
	probe.last_pts = 124000000
	probe.vote(R.FLAT,false)
	check(not probe.defer_result(probe.vote(R.FLAT,false),false), "No further reviews after the one-minute check")
	probe = Detector.new()
	probe.shape = S.TWO
	probe.fallback = Detector.layout(R.FLAT)
	probe.origin_us = 0
	probe.samples = 2
	probe.extended_review = true
	probe.last_pts = 60000000
	check(not probe.defer_result(R.UNKNOWN,false) and probe.unresolved_layout().geometry == 0, "Even a very long intro ends flat without clear evidence")
	probe.reviews = 1
	check(probe.confirmed(probe.vote(R.VR180_SBS,true)) == R.UNKNOWN,"Pausing during a deferred copy cannot promote one frame")
	probe.manual = true
	check(not probe.defer_result(R.UNKNOWN,false),"Manual recheck cannot schedule an automatic review")

class Bridge extends Layer.BridgeProbe:
	var image: Image
	func take_mpv_layer_thumbnail(request: int) -> PackedByteArray:
		var copy := image.duplicate() as Image
		var size: Vector2i = requests[request - 1].size
		if copy.get_size() != size: copy.resize(size.x,size.y,Image.INTERPOLATE_BILINEAR)
		copy.convert(Image.FORMAT_RGBA8)
		return copy.get_data()
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _position: int, _depth := false, _top_bottom := false, _exact := false, _forward := false) -> int: return -1

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	picture_checks()
	review_checks()
	for pair in [[R.VR180_MONO,S.SQUARE], [R.VR180_SBS,S.TWO], [R.VR360_TB,S.SQUARE], [R.FLAT,S.TWO], [R.FLAT,S.SQUARE], [R.UNKNOWN,S.TWO]]:
		var image := frame(pair[0])
		var result := Detector.classify(image, pair[1])
		check(result == pair[0], "Classification %s got %s" % [pair, R.keys()[result]])
	check(Detector.classify(frame(R.VR180_SBS), S.WIDE) == R.FLAT_SBS, "Ultrawide stereo remains on a screen")
	var probe := Detector.new()
	for i in 6: check(probe.vote(R.UNKNOWN,false) == R.UNKNOWN and probe.votes.is_empty(), "Black intro never casts a vote")
	check(probe.next_ms > Time.get_ticks_msec() and probe.vote(R.FLAT,false) == R.UNKNOWN and probe.vote(R.FLAT,false) == R.FLAT, "Opening fade can end after five samples")
	for item in [{"stereo":false},{"geometry":1},{"last_mode":{}},{"alpha":true}]:
		check(Detector.candidate(item,3840,1920,{}) == S.OTHER, "Protect " + str(item))
	for item in [{"spatial_video":true},{"stereo_mode":"abl"},{"insv":true},{"pixel_aspect":2.0}]:
		check(Detector.candidate({},3840,1920,item) == S.OTHER, "Preserve metadata " + str(item))
	check(Naming.from_metadata("clip_180_SBS.mp4",{},false).is_empty(), "Filename switch")
	check(Naming.from_metadata("clip_180_SBS.mp4",{"video_3d_format":"FullTopAndBottom"},false).top_bottom, "Server wins with names off")
	check(Naming.from_metadata("clip.insv",{},false).geometry == 3, "Camera format is independent")
	check(not Naming.complete(Naming.from_name("clip_180.mp4"),3840,3840).stereo, "Named 180 square is mono")
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	video.platform = Host.new()
	video.mode_memory = Video.ModeMemory.new(folder)
	video.history_enabled = false
	video.load_last_mode_preferences(ConfigFile.new())
	check(not video.match_ratio and video.match_filename and video.match_frames,"Unconfigured profiles only use names and frames")
	var series := "example.invalid@abvr00123_8k_part2.mp4"
	video.open_local("file:///default.mp4",series)
	video.media.format = {"width":8192,"height":4096}
	video._complete_layout()
	check(not video.stereo_sbs and video._layout_match.extended_review and not video._layout_match.series_hint, "Series numbers allow late checks without guessing by size")
	var enabled := ConfigFile.new()
	enabled.set_value("video","match_ratio",true)
	video.load_last_mode_preferences(enabled)
	check(video.match_ratio, "An explicit size preference survives restart")
	check(Naming.vr_series_hint(series,8192,4096) and not Naming.vr_series_hint(series,8192,4320) \
		and not Naming.vr_series_hint("film_8K_part1.mp4",8192,4096),"Series hint requires a VR code and decoded size")
	video.open_local("file:///series.mp4",series)
	video.media.format = {"width":8192,"height":4096}
	video._complete_layout()
	check(video.geometry == 1 and video.stereo_sbs and video._layout_match != null and video._layout_match.series_hint \
		and video._pending_revision.get("stereo",false),"Numbered VR film starts in stereo during black intro and still verifies")
	video._remember_mode(false)
	check(video.mode_memory.lookup(video.local_uri).is_empty(),"Provisional series mode is not saved")
	video._finish_layout_match(video._layout_match,R.FLAT)
	check(video.geometry == 0 and not video.stereo_sbs,"Flat frames override an incorrect series hint")
	video.match_filename = false
	video.open_local("file:///unmarked.mp4",series)
	video.media.format = {"width":8192,"height":4096}
	video._complete_layout()
	check(not video.stereo_sbs and video._layout_match != null and not video._layout_match.series_hint,"Disabling names also disables provisional series hints")
	video.match_filename = true
	video.open_local("file:///explicit.mp4","ABVR-123_8K_flat_2D.mp4")
	video.media.format = {"width":8192,"height":4096}
	video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and video._layout_match == null,"Explicit flat markers override series and size")
	check(video._matching_memory({"geometry":3,"auto_match":"2:111"}).is_empty() and not video._matching_memory({"geometry":3}).is_empty(),"Old automatic 360 results expire but manual choices survive")
	var uri := "file:///test.mp4"
	check(video.open_local(uri,"test.mp4"), "Unmarked film opens")
	video.media.format = {"width":3840,"height":1920}
	video._complete_layout()
	video._remember_mode(false)
	check(video._layout_match != null and not video.stereo_sbs and video.mode_memory.lookup(uri).is_empty(), "Provisional flat frame not saved")
	probe = video._layout_match
	video.set_projection(2)
	video._finish_layout_match(probe,R.VR180_SBS)
	check(video.geometry == 2 and not video.mode_memory.lookup(uri).has("auto_match"), "Manual action cancels a late match")
	video.open_local(uri,"clip_180_SBS.mp4")
	video.media.format = {"width":3840,"height":1920}
	video._complete_layout()
	check(video.geometry == 2 and video._layout_match == null, "Saved manual choice skips detection and filename")
	video.open_local("file:///next.mp4","next.mp4")
	video.media.format = {"width":3840,"height":3840}
	video._complete_layout()
	video._finish_layout_match(video._layout_match, R.VR180_MONO)
	check(video.geometry == 1 and not video.stereo_sbs and video.mode_memory.lookup(video.local_uri).has("auto_match"), "Automatic result tagged and remembered")
	video.match_frames = false
	video.match_ratio = false
	video.open_local("file:///next.mp4","next.mp4")
	video.media.format = {"width":3840,"height":3840}
	video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and video._layout_match == null,"Disabling recognition drops automatic result")
	video.match_ratio = true
	video.open_local("file:///anamorphic.mp4","anamorphic.mp4")
	video.media.format = {"width":3840,"height":1920,"pixel_aspect":0.889}
	video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and video._layout_match == null, "Unsupported pixel shapes cannot bypass the ratio switch")
	check(Naming.complete({},3840,3840,{"stereo_mode":"abl"},"",false).top_bottom, "Source packing still resolves with the ratio switch off")
	video.open_local("file:///fallback.mp4","fallback.mp4")
	video.media.format = {"width":3840,"height":3840}
	video._complete_layout()
	check(video.geometry == 3 and video.top_bottom, "Optional square fallback")
	video.close_video()
	video.free()
	await layer_test()
	await delayed_layer_test()
	await ui_test()
	print("Video layout detection: %d checks, %d failures" % [checks,failures.size()])
	quit(int(not failures.is_empty()))

func layer_test() -> void:
	var bridge := Bridge.new()
	bridge.image = frame(R.UNKNOWN)
	var video := Video.new()
	video.platform = bridge
	root.add_child(video)
	video.set_process(false)
	video._binding = Layer.BindingProbe.new()
	video.media.begin(3)
	video.media.state = "playing"
	video.requested_play = true
	video.local_uri = "file:///layer.mp4"
	video.media.format = {"width":3840, "height":3840}
	video.media.last_pair = {"width":3840,"height":3840,"session_id":3,"slot_token":8,"color_target":"layer","pts_us":100}
	video._binding.bind(ShaderMaterial.new(), video.media.last_pair)
	video._layout_pending = {}
	video._complete_layout()
	for i in 8:
		if video._layout_match == null: break
		video._layout_match.next_ms = 0
		video.media.last_pair.pts_us += 500000
		if i == 6: bridge.image = frame(R.VR180_MONO)
		await video._tick_layout_match()
	check(video.geometry == 1 and not video.stereo_sbs and video._layout_match == null, "Delayed real image resolves to mono 180")
	check(bridge.requests.size() == 8 and bridge.requests[0].background and bridge.requests[0].size == Detector.SIZE and bridge.requests[0].crop == PackedFloat32Array([0,0,1,1]), "Background layer probe inspects full packed image")
	video.retry_layout_match()
	video.requested_play = false
	bridge.image = frame(R.UNKNOWN)
	await video._tick_layout_match()
	check(video.geometry == 1 and video.layout_match_control() == "No clear match","Black paused recheck keeps previous mode")
	video.retry_layout_match()
	bridge.image = frame(R.FLAT)
	await video._tick_layout_match()
	check(video.geometry == 0 and video._layout_match == null,"Explicit recheck can replace earlier choice")
	bridge.pending = 3
	video.retry_layout_match()
	video._tick_layout_match()
	video.close_video()
	for i in 6: await process_frame
	check(video._layout_match == null and not video.media.accepts(3) and video._match_status.is_empty(),"No stale completion after close")
	video.free()

func delayed_layer_test() -> void:
	var bridge := Bridge.new()
	bridge.pending = 0
	bridge.image = detail_frame(false)
	var video := Video.new()
	video.platform = bridge
	root.add_child(video)
	video.set_process(false)
	video._binding = Layer.BindingProbe.new()
	video.mode_memory = Video.ModeMemory.new(folder)
	video.media.begin(7)
	video.media.state = "playing"
	video.requested_play = true
	video.local_uri = "file:///review.mp4"
	video.media.format = {"width":3840,"height":1920}
	video.media.last_pair = {"width":3840,"height":1920,"session_id":7,"slot_token":9,"color_target":"layer","pts_us":0}
	video._binding.bind(ShaderMaterial.new(),video.media.last_pair)
	video._layout_pending = {}
	video._complete_layout()
	for t in [0,250000,4000000]:
		video._layout_match.next_ms = 0
		video.media.last_pair.pts_us = t
		await video._tick_layout_match()
	check(bridge.requests.size() == 2 and bridge.requests[0].size == Detector.SIZE and bridge.requests[1].size == Detector.DETAIL_SIZE, "No copies while waiting and a full-resolution second request")
	check(video.geometry == 0 and video.layout_match_control() == "Recheck current video" and video.mode_memory.lookup(video.local_uri).is_empty(),"Waiting is flat, unsaved, and permits a manual recheck")
	bridge.image = detail_frame(true)
	for t in [10100000,10400000]:
		video._layout_match.next_ms = 0
		video.media.last_pair.pts_us = t
		await video._tick_layout_match()
	check(video._layout_match == null and video.geometry == 1 and video.stereo_sbs and bridge.requests.size() == 4,"Mixed opening changes to stereo only after two later matches")
	video._start_layout_match(S.TWO,{},false)
	var old := video._layout_match
	old.review_at = 10000000
	video.retry_layout_match()
	check(video._layout_match != old and video._layout_match.manual,"Manual retry replaces a pending review")
	video.set_projection(0)
	video._finish_layout_match(old,R.VR180_SBS)
	check(video.geometry == 0 and video._layout_match == null,"A manual mode wins over an outstanding review")
	video.close_video()
	video.free()

func ui_test() -> void:
	var main := Main.new()
	main.settings_path = folder.path_join("settings.cfg")
	main.video = Video.new()
	var menu := Library.new()
	root.add_child(menu)
	menu.set_process(false)
	menu.visible = true
	menu.settings_provider = func(): return {"video_matching":main.video.layout_match_settings()}
	menu.setting_changed.connect(main._on_setting_changed)
	menu.section = Library.Section.SETTINGS
	menu.tab = Library.VIDEO_TAB
	var player := Player.new()
	root.add_child(player)
	player.set_process(false)
	player.visible = true
	var state := {"has_video":true,"geometry":0,"mode_match":"Recheck current video"}
	player.state_provider = func(): return state
	var actions := []
	player.action_requested.connect(func(action): actions.append(action))
	for layout in ["classic","modern"]:
		menu.ui_prefs.layout = layout
		player.ui_prefs.layout = layout
		menu.settings_page = ""
		menu.refresh()
		check(menu.rows.any(func(row): return row.get("settings_page") == "matching"),layout+" settings link")
		menu.open_settings_page("matching")
		check(menu.rows.size() == 3 and menu.rows[0].value and menu.rows[1].value and not menu.rows[2].value,layout+" ratio off by default")
		for key in ["match_filename","match_frames","match_ratio"]:
			var before: bool = main.video.get(key)
			var target := -1
			for id in menu.choices.targets:
				if menu.choices.targets[id].get("key") == key and menu.choices.targets[id].get("value") == (not before): target = id
			check(target != -1,layout+" switch "+key)
			if target != -1:
				menu._activate(target)
				check(main.video.get(key) != before,layout+" saved "+key)
				main._on_setting_changed(key,before)
				menu.refresh()
		for language in I18n.ids():
			I18n.use(language)
			player._mode_open = true
			player.refresh()
			var controls := player._buttons.filter(func(b): return b.target in [player.MODE_RECHECK,player.MODE_REUSE])
			check(controls.size() == 2 and not controls[0].rect.intersects(controls[1].rect),layout+" split footer "+language)
			if controls.size() == 2:
				var point: Vector3 = controls[0].node.global_position + player.global_basis.z
				actions.clear()
				player.press_pointer("right",point,-player.global_basis.z,true)
				player.release_pointer("right",point,-player.global_basis.z,true)
				check(actions == ["match_retry"] and player._mode_open,layout+" ray rechecks without changing reuse "+language)
	var config := ConfigFile.new()
	check(config.load(main.settings_path)==OK and config.get_value("video","match_filename",false) and config.get_value("video","match_frames",false) and not config.get_value("video","match_ratio",true), "Preferences written")
	player.free()
	menu.free()
	main.video.free()
	main.free()
	await process_frame

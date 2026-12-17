extends SceneTree
const Bars := preload("res://scripts/video_black_bars.gd")
const TrimPanel := preload("res://scripts/video_trim_panel.gd")
const AspectTest := preload("res://tests/test_video_aspect.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Layer := preload("res://scripts/video_layer.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Lamp := preload("res://scripts/passthrough_relight.gd")
var failures: Array[String] = []
var checks := 0

class ProbeLamp extends Lamp:
	var sample: Image
	var requests := 0
	func _layer_image(_video: Node, _pair: Dictionary, probe := false) -> Image:
		if probe: requests += 1
		return sample

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: failures.append(what)

func _initialize() -> void:
	run.call_deferred()

func frame(x: int, y: int) -> Image:
	var im := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	im.fill(Color.BLACK)
	im.fill_rect(Rect2i(x,y,320-2*x,180-2*y),Color.WHITE)
	return im

func observe(state: RefCounted, picture: Image, times := 1) -> void:
	var observation := Bars.measure(picture)
	for i in times: state.accept(observation, state.epoch, 0, Vector2i.ZERO)

func detection() -> void:
	var bars := Bars.new()
	var wide := frame(0,23)
	var expected := Vector4(0,23.0/180,0,23.0/180)
	check(not bars.due(0,true,1,true), "Off requests nothing")
	bars.automatic = true
	check(bars.due(0,true,1,false) and not bars.due(499,true,2,false), "Detection capped at two per second")
	check(not bars.due(500,false,2,true) and not bars.due(500,true,1,false), "Pause and repeated frames don't confirm")
	observe(bars,wide,2)
	check(bars.margins() == Vector4.ZERO, "No early trim")
	observe(bars,wide)
	check(bars.margins().is_equal_approx(expected), "Three stable samples")
	var dark := frame(0,0)
	dark.fill(Color.BLACK)
	observe(bars,dark,4)
	check(bars.margins().is_equal_approx(expected), "Night scenes hold without widening")
	var caption := wide.duplicate() as Image
	caption.fill_rect(Rect2i(120,162,36,7),Color.YELLOW)
	observe(bars,caption)
	check(bars.margins().w == 0 and bars.margins().y > 0, "Hard subtitle releases the bottom only")
	observe(bars,wide,4)
	check(bars.margins().w == 0, "Hard subtitle protection remains between lines")
	var guarded := bars.margins()
	var before_seek := bars.epoch
	bars.seek()
	check(bars.margins() == guarded and guarded.y > 0 and guarded.w == 0, "Seek keeps crop and protected edge immediately")
	bars.accept(Bars.measure(frame(0,0)),before_seek,0,Vector2i.ZERO)
	check(bars.margins() == guarded, "Late pre-seek measurement ignored")
	check(bars.due(1500,false,1,false) and not bars.due(2000,false,1,false), "Paused eye buffer checked once even at repeated PTS")
	observe(bars,wide)
	check(bars.margins() == guarded, "Unchanged format stays cropped")
	bars.seek()
	observe(bars,frame(0,0))
	check(bars.margins() == Vector4.ZERO, "Format change releases immediately")
	observe(bars,wide,3)
	check(bars.margins() == guarded, "Protected edge survives format change")
	bars.restore()
	observe(bars,wide,2)
	bars.seek()
	observe(bars,wide)
	check(bars.margins() == Vector4.ZERO, "Unconfirmed candidates do not carry across seek")
	bars.restore()
	var small := wide.duplicate() as Image
	small.fill_rect(Rect2i(5,166,2,4),Color.RED)
	observe(bars,small)
	observe(bars,wide,4)
	check(bars.margins().w == 0 and bars.margins().y > 0, "Opening caption between sparse samples")
	bars.restore()
	observe(bars,wide,3)
	var long_line := wide.duplicate() as Image
	long_line.fill_rect(Rect2i(24,162,272,7),Color.WHITE)
	observe(bars,long_line)
	observe(bars,wide,4)
	check(bars.margins().w == 0 and bars.margins().y > 0, "Wide subtitle protected without repeated resizes")
	bars.restore()
	var one := frame(0,0)
	one.fill_rect(Rect2i(0,0,320,16),Color.BLACK)
	observe(bars,one,4)
	check(bars.margins() == Vector4.ZERO, "Asymmetric shadow ignored")
	bars.restore()
	one = wide.duplicate() as Image
	one.fill_rect(Rect2i(0,0,320,48), Color.BLACK)
	observe(bars,one)
	observe(bars,wide,3)
	check(bars.margins().is_equal_approx(expected), "Top shadow cannot disable bottom crop")
	bars.restore()
	observe(bars,frame(40,0),3)
	check(bars.margins() == Vector4(.125,0,.125,0), "Pillarbox")
	bars.begin_edit()
	check(bars.draft.x == .125 and bars.margins() == Vector4.ZERO, "Manual inherits detection and reveals complete source")
	bars.edit("estimate")
	check(bars.due(1,false,1,true), "Paused one-shot allowed")
	var old := bars.epoch
	bars.edit("x",Vector2(.1,.85))
	bars.accept(Bars.measure(wide),old,0,Vector2i.ZERO)
	check(bars.draft.is_equal_approx(Vector4(.1,0,.15,0)), "Late estimate cannot overwrite drag")
	bars.edit("estimate")
	observe(bars,wide)
	check(bars.draft.is_equal_approx(expected) and not bars.estimating, "One-shot estimate")
	bars.edit("estimate")
	observe(bars,dark)
	check(bars.draft.is_equal_approx(expected) and bars.estimate_failed, "Failed estimate preserves draft")
	bars.cancel()
	check(bars.margins().x == .125, "Cancel restores prior automatic frame")
	for invalid in [null, [0,0,0], [NAN,0,0,0], [0,-1,0,0], [0,0,.9,0], [0,"",0,0]]:
		bars.restore(invalid)
		check(not bars.manual, "Reject invalid saved trim")

func click(menu: Node, target: int, fraction := .5) -> bool:
	for b in menu._buttons:
		if b.target != target or not b.enabled: continue
		var x := 0.0
		if menu.choices.sliders.has(target):
			var slider: Dictionary = menu.choices.sliders[target]
			x = slider.left + slider.width * fraction
		var point: Vector3 = b.node.to_global(Vector3(x,0,1))
		var direction: Vector3 = -b.node.global_basis.z
		if menu.ray_hit(point,direction).get("target") != target: return false
		menu.press_pointer("right",point,direction,true)
		if menu.choices.sliders.has(target):
			check(menu._menu_hold().get("keep",[]) == [b.node], "Trim drag keeps only the captured rail")
		menu.release_pointer("right",point,direction,true)
		return true
	return false

func sampling(video: Node) -> void:
	var lamp := ProbeLamp.new()
	root.add_child(lamp)
	lamp.set_enabled(false)
	video._waiting_first = false
	video.media.state = "playing"
	video.media.format = {"width":1920,"height":1080,"pixel_aspect":1.0}
	video.media.last_pair = {"session_id":video.media.session_id, "pts_us":1000}
	video._binding.layer = true
	video._apply_geometry()
	var size: Vector2 = video._flat.size
	lamp.sample = frame(0,23)
	for i in 3:
		video.black_bars._next_ms = 0
		lamp.update(.016,video,true,0.0)
		while lamp._busy: await process_frame
	check(lamp.requests == 3 and video._flat.size.y < size.y, "Auto samples with ambient lighting disabled")
	var cropped: Vector2 = video._flat.size
	var pose: Transform3D = video.panel.transform
	video.media.state = "paused"
	video.requested_play = false
	check(video.seek_absolute(40000) and video._flat.size == cropped, "Paused timeline seek keeps the screen size")
	check(video.seek_relative(-3000) and video.seek_relative(3000) and video._flat.size == cropped and video.panel.transform == pose, "Repeated skips do not resize or shift the panel")
	video.black_bars._next_ms = 0
	lamp.update(.016,video,true,0.0)
	check(lamp.requests == 3 and video._waiting_first, "Held frame cannot spend the seek check")
	# The host leaves the request pending. Simulate presentation of its final target.
	video._pending_revision = {}
	video._waiting_first = false
	video.media.last_pair.pts_us = 40000000
	lamp.sample.fill_rect(Rect2i(120,162,36,7),Color.YELLOW)
	lamp.update(.016,video,true,0.0)
	while lamp._busy: await process_frame
	check(lamp.requests == 4 and video._trim.y > 0 and video._trim.w == 0 and video._flat.size.y > cropped.y, "Paused target with caption restores bottom on first sample")
	video.black_bars._next_ms = 0
	lamp.update(.016,video,true,0.0)
	check(lamp.requests == 4, "Paused target is not repeatedly analysed")
	lamp.sample = frame(0,23)
	video.trim_action("off")
	lamp.update(.016,video,true,0.0)
	check(lamp.requests == 4 and video._flat.size == size, "Off stops analysis and restores size")
	video.media.state = "paused"
	video.trim_action("manual")
	video.trim_action("estimate")
	lamp.update(.016,video,true,0.0)
	while lamp._busy: await process_frame
	check(lamp.requests == 5 and video.black_bars.draft.y > .12 and video._flat.size == size, "Paused estimate only previews")
	video.trim_action("estimate")
	video._trim_timeout(video.black_bars.epoch)
	check(video.black_bars.estimate_failed and video.black_bars.draft.y > .12, "Unavailable frame does not wipe draft")
	video.trim_action("done")
	lamp.update(.016,video,true,0.0)
	check(lamp.requests == 5, "Manual playback does not sample")
	video.set_trim_blocked(true)
	check(video._flat.size == size and not video.trim_available(), "Scene screens stay full")
	video.set_trim_blocked(false)
	check(video._flat.size.y < size.y and video.black_bars.manual, "Restore manual trim on standalone screen")
	video.media.last_pair = {}
	video._binding.layer = false
	lamp.queue_free()

func action(menu: Node, key: String) -> bool:
	return click(menu, TrimPanel.BASE + TrimPanel.ACTIONS.find(key))

func slider(menu: Node, key: String, x: float) -> bool:
	for id in menu.choices.targets:
		if menu.choices.targets[id].get("key") == key: return click(menu,id,x)
	return false

func run() -> void:
	detection()
	var output := ProjectSettings.globalize_path("res://../../build/flat-bars-1217/unit/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(output)
	Privacy.configure(Privacy.NONE); Privacy.configure_file_settings(Privacy.ALL)
	var video := Video.new(); root.add_child(video); video.set_process(false)
	var main := AspectTest.Main.new(); main.video = video; main.settings_path = output.path_join("settings.cfg")
	main.recent_menu = preload("res://scripts/library_menu.gd").new()
	main.cinema_environment = AspectTest.Cinema.new(); root.add_child(main.cinema_environment)
	var menu := Menu.new(); main.player_menu = menu
	menu.state_provider = main._menu_state
	menu.setting_requested.connect(main._on_player_setting)
	root.add_child(menu); menu.set_process(false); menu.visible = true
	video.platform = AspectTest.Host.new()
	video.mode_memory = Memory.new(output.path_join("modes"))
	var a := "file:///bars_a.mp4"
	var b := "file:///bars_b.mp4"
	check(video.open_local(a,"a.mp4"),"Open A")
	video.media.format = {"width":1920,"height":1080,"pixel_aspect":1.0}
	video._apply_geometry(); video.panel.visible = true
	var full := video._flat.size
	var pose := video.panel.transform
	menu.section = 1; menu._adjustment = "screen"; menu._expanded_screen_group = Menu.SCREEN_SHAPE_GROUP; menu.refresh()
	check(action(menu,"auto") and video.black_bars.automatic, "Controller selects global Auto")
	check(action(menu,"manual") and video.black_bars.editing, "Controller opens manual editor")
	var seq := video.mode_memory.sequence
	check(slider(menu,"trim_x",.1) and slider(menu,"trim_x",.8),"Two horizontal handles")
	check(slider(menu,"trim_y",.15) and slider(menu,"trim_y",.9),"Two vertical handles")
	check(video.black_bars.draft.is_equal_approx(Vector4(.1,.15,.2,.1)), "Independent edges %s" % str(video.black_bars.draft))
	check(video.mode_memory.sequence == seq and video._flat.size == full, "Preview only")
	check(action(menu,"bottom") and action(menu,"reset") and action(menu,"more") and is_equal_approx(video.black_bars.draft.w,.001), "Reset and nudge selected edge")
	check(action(menu,"less") and action(menu,"done") and video.black_bars.manual,"Manual committed")
	var chosen := Vector4(.1,.15,.2,0)
	check(video.black_bars.saved.is_equal_approx(chosen) and video.black_bars.automatic,"Global preference unchanged")
	check(video._flat.size.is_equal_approx(full * Vector2(.7,.85)), "Display dimensions")
	check(video.panel.position.is_equal_approx(pose.origin + Vector3(-.05*full.x,-.075*full.y,0)), "No movement of retained pixels")
	check(video.material.get_shader_parameter("video_trim") == video.black_bars.saved,"Eye buffer UV trim")
	var layer := Layer.new(null); var origin := Node3D.new(); root.add_child(origin)
	var values := layer.layer_values(video,origin,Layer.SURFACE,Vector2(1920,1080))
	check(values.slice(9,13) == PackedFloat32Array([192,162,1344,918]),"Layer rect %s" % str(values.slice(9,13)))
	video.layer_rotation = 90
	values = layer.layer_values(video,origin,Layer.SURFACE,Vector2(1080,1920))
	check(values.slice(9,13) == PackedFloat32Array([162,384,918,1344]),"Rotated layer")
	video.layer_rotation = 0
	video.set_picture_mirror(Vector2i(1,0))
	values = layer.layer_values(video,origin,Layer.SURFACE,Vector2(1920,1080))
	check(is_equal_approx(video.layer_trim(0).position.x,.2),"Mirrored layer")
	video.set_picture_mirror(Vector2i.ZERO)
	video.set_screen_curve(100)
	check(is_equal_approx(video._curve_radius(),full.x/deg_to_rad(100)),"Retain cylinder radius")
	var curve_origin := video.panel.transform
	video._apply_geometry(); video._apply_geometry()
	check(curve_origin.is_equal_approx(video.panel.transform),"No cumulative crop drift")
	video.set_screen_curve(0)
	check(action(menu,"manual") and action(menu,"original") and menu.navigate_back() and video.black_bars.saved.is_equal_approx(chosen) and not video.black_bars.editing, "Back cancels preview")
	var store := Memory.new(video.mode_memory.directory); store.load_saved()
	check(Bars.valid(store.lookup(a).get("manual_trim")),"Four margins saved on disk")
	var config := ConfigFile.new()
	check(config.load(main.settings_path) == OK and config.get_value("video","black_bars","") == "auto", "Global setting saved on disk")
	video.mode_memory = store
	video.open_local(b,"b.mp4")
	check(video.black_bars.mode() == "auto" and video.black_bars.margins() == Vector4.ZERO,"B inherits Auto")
	video.trim_action("off")
	video.open_local(a,"a.mp4")
	check(video.black_bars.mode() == "manual" and video.black_bars.saved.is_equal_approx(chosen),"A overrides global Off")
	video.load_last_mode_preferences(config)
	video.trim_action("manual"); video.trim_action("original"); video.trim_action("done")
	video.open_local(a,"a.mp4")
	check(video.black_bars.manual and video.black_bars.saved == Vector4.ZERO and not video.black_bars.wants_sample(), "Zero override survives reopening")
	video.trim_action("follow")
	check(video.black_bars.mode()=="auto" and not video.mode_memory.lookup(a).has("manual_trim"), "Return to global")
	await sampling(video)
	video.stereo_sbs = true
	check(not video.trim_available(),"Stereo does not use a single-eye estimate")
	video.stereo_sbs = false
	video.geometry = 1
	check(not video.trim_available(),"No panorama crop")
	var lamp := Lamp.new(); root.add_child(lamp)
	var before := await lamp._sample_light(frame(0,23),false)
	var after := await lamp._sample_light(frame(0,23),false,{},Vector4(0,23.0/180,0,23.0/180))
	check(before.bar[3].x < 0.01 and after.bar[3].x > .99, "Halo reaches the actual top edge")
	video.close_video(); video.queue_free(); origin.queue_free()
	menu.queue_free(); main.recent_menu.free(); main.cinema_environment.queue_free(); main.free(); lamp.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Video black bars: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

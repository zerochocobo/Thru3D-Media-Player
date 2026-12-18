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
	func _eye_buffer_image(_video: Node, pair: Dictionary, probe := false) -> Image:
		if probe and not sample_ticket(pair, true).has("warp_texture_id"): requests += 1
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

func packed(first: Image, second: Image, tb: bool) -> Image:
	var size := Bars.sample_size(true, tb)
	var im := Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8)
	im.blit_rect(first,Rect2i(Vector2i.ZERO,Bars.SAMPLE),Vector2i.ZERO)
	im.blit_rect(second,Rect2i(Vector2i.ZERO,Bars.SAMPLE),size-Bars.SAMPLE)
	return im

func observe(state: RefCounted, picture: Image, times := 1) -> void:
	var observation := Bars.measure(picture)
	for i in times: state.accept(observation, state.epoch, 0, Vector2i.ZERO)

func detection() -> void:
	var pair := {"color_texture_id": 1, "color_target":"external", "color_uv_scale":[.95,.99], "warp_texture_id":2, "stereo_sbs":false}
	var mono := Lamp.sample_ticket(pair, true)
	check(not mono.has("warp_texture_id") and mono.color_texture_id == 1 and mono.color_target == "external" and mono.color_uv_scale == [.95,.99], "Probe uses original padded mono decoder input")
	check(Lamp.sample_ticket(pair,false).warp_texture_id == 2, "Probe leaves display lease intact")
	check(Lamp.sample_ticket(pair.merged({"frozen_frame_id":1}),true).is_empty(), "Frozen stereo copies are not evidence of new bars")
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
	video.depth_requested = true
	video._binding.layer = false
	video._binding.warped = true
	video._apply_geometry()
	check(video.trim_available() and video._flat.size == cropped and video.panel.transform == pose, "Confirmed Auto survives switching to converted 3D")
	video._binding.layer = true
	video._binding.warped = false
	video.depth_requested = false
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
	video._binding.layer = false
	video._binding.warped = true
	video.depth_requested = true
	video.media.last_pair.warp_texture_id = 10
	video.media.state = "playing"
	video.trim_action("auto")
	lamp.sample = frame(32,23)
	for i in 3:
		video.media.last_pair.pts_us += 500000
		video.black_bars._next_ms = 0
		lamp.update(.016,video,true,0.0)
		while lamp._busy: await process_frame
	check(lamp.requests == 7 and video._trim.x > .09 and video._trim.z > .09 and video._trim.y > .12 and video._trim.w > .12,
		"Auto measures the four original edges while a stereo pair is displayed")
	video.media.state = "paused"
	video.trim_action("manual")
	video.trim_action("estimate")
	lamp.update(.016,video,true,0.0)
	while lamp._busy: await process_frame
	check(lamp.requests == 8 and video.black_bars.draft.y > .12 and video._flat.size == size, "Paused 3D estimate only previews")
	video.trim_action("estimate")
	video._trim_timeout(video.black_bars.epoch)
	check(video.black_bars.estimate_failed and video.black_bars.draft.y > .12, "Unavailable frame does not wipe draft")
	video.trim_action("done")
	lamp.update(.016,video,true,0.0)
	check(lamp.requests == 8, "Manual playback does not sample")
	video.set_trim_blocked(true)
	check(video._flat.size == size and not video.trim_available(), "Scene screens stay full")
	video.set_trim_blocked(false)
	check(video._flat.size.y < size.y and video.black_bars.manual, "Restore manual trim on standalone screen")
	video.depth_requested = false
	video._binding.warped = false
	video.media.last_pair.erase("warp_texture_id")
	video.media.last_pair.stereo_sbs = false # layout can change before the next ticket
	video.stereo_sbs = true
	video.media.state = "playing"
	video.trim_action("auto")
	for tb in [false,true]:
		video.top_bottom = tb
		video._binding.layer = tb
		video._apply_geometry()
		check(video._trim == Vector4.ZERO, "Changing the packing invalidates automatic observations")
		var second := frame(32,22)
		lamp.sample = packed(frame(30,23),second,tb)
		for i in 3:
			video.media.last_pair.pts_us += 500000
			video.black_bars._next_ms = 0
			lamp.update(.016,video,true,0.0)
			while lamp._busy: await process_frame
		var expected := Vector4(30.0/320,22.0/180,30.0/320,22.0/180)
		check(video._trim.is_equal_approx(expected), "Both eyes agree on the minimum per edge %s" % video._trim)
		second.fill_rect(Rect2i(120,162,36,7),Color.YELLOW)
		lamp.sample = packed(frame(30,23),second,tb)
		video.media.last_pair.pts_us += 500000
		video.black_bars._next_ms = 0
		lamp.update(.016,video,true,0.0)
		while lamp._busy: await process_frame
		check(video._trim.w == 0 and video._trim.y > 0, "A caption only in the second eye protects both eyes")
		check(Bars.measure_frame(packed(frame(0,0),frame(30,23),tb),true,tb).bars == Vector4.ZERO, "One eye alone cannot establish a crop")
	check(lamp.requests == 16, "One shared copy per stereo observation")
	lamp.set_enabled(true)
	var red := frame(0,0)
	var blue := frame(0,0)
	red.fill(Color.RED)
	blue.fill(Color.BLUE)
	lamp.sample = packed(red,blue,true)
	await lamp._sample(video,true,true)
	check(lamp._latest.r > .95 and lamp._latest.b < .05, "Sharing a stereo probe with the halo does not mix both eyes")
	check(Bars.measure_frame(red,true,false).is_empty(), "Incomplete packed thumbnail cannot establish an observation")
	video.stereo_sbs = false
	video.top_bottom = false
	video.media.last_pair = {}
	video._binding.layer = false
	lamp.queue_free()

func restrictions(video: Node, menu: Node, main: Node) -> void:
	video.set_trim_blocked(true)
	main.settings.set_value("screen","edit_locked",true)
	menu.refresh()
	check(menu.trim_panel.blocked() and "Remove black bars" in menu._flat_screen_groups()[Menu.SCREEN_SHAPE_GROUP].preview, "Scene screen retains the entry and collapsed preview")
	var count := 0
	for b in menu._buttons:
		if b.target < TrimPanel.BASE or b.target >= TrimPanel.BASE+3: continue
		count += 1
		check(not b.enabled and b.get("hover_disabled",false) and menu._tips[b.target] == Menu.I18n.t(TrimPanel.BLOCKED.scene[1]), "Scene reason takes priority over screen lock")
	check(count == 3 and not action(menu,"manual") and not video.trim_action("manual"), "Disabled choices reject input")
	video.set_trim_blocked(false)
	menu.refresh()
	check(not menu.trim_panel.blocked() and menu._tips[TrimPanel.BASE] == Menu.I18n.t("Unlock to adjust") and not action(menu,"off"), "Unlock hint on a supported screen")
	main.settings.set_value("screen","edit_locked",false)
	video.alpha_requested = true
	check(video.trim_menu_state().get("reason") == "alpha", "AI passthrough reason")
	video.alpha_requested = false
	video.chroma.requested = true
	check(video.trim_menu_state().get("reason") == "chroma", "Chroma passthrough reason")
	video.chroma.requested = false
	video.packed_file = true
	check(video.trim_menu_state().get("reason") == "packed", "Packed alpha reason")
	video.packed_file = false
	video.disc.menu_session = true
	check(video.trim_menu_state().get("reason") == "disc", "Disc menu reason")
	video.disc.menu_session = false
	for projection in [1,2,3]:
		video.geometry = projection
		menu.refresh()
		check(not video.trim_available() and menu.trim_panel.state().is_empty() and not menu._tips.has(TrimPanel.BASE), "No immersive crop entry %s" % projection)
	video.geometry = 0
	video._apply_geometry()
	menu._expanded_screen_group = Menu.SCREEN_SHAPE_GROUP
	menu.refresh()
	check(video.trim_available() and video._trim == video.black_bars.saved and menu.trim_panel.state().mode == "manual", "Return to flat video restores the saved mode")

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
	video.depth_requested = true
	video._binding.warped = true
	video._binding.ticket = {"width":1920,"height":1080,"warp_width":3840,"warp_height":1080}
	video._apply_geometry()
	menu.refresh()
	check(video.trim_available() and not menu.trim_panel.state().is_empty(), "Converted video keeps the trim controls")
	check(video._trim.is_equal_approx(chosen) and video._flat.size.is_equal_approx(full * Vector2(.7,.85)), "Generated pair keeps manual crop and dimensions")
	values = layer.layer_values(video,origin,Layer.PICTURE,Vector2(3840,1080),1)
	check(values.size() == 2 * Layer.STRIDE and values.slice(9,13) == PackedFloat32Array([192,162,1344,918])
		and values.slice(Layer.STRIDE+9,Layer.STRIDE+13) == PackedFloat32Array([2112,162,1344,918]), "Same trim inside each eye of a generated pair")
	check(action(menu,"manual") and video._trim == Vector4.ZERO and video._flat.size.is_equal_approx(full), "3D preview restores full frame")
	check(action(menu,"cancel") and video._trim.is_equal_approx(chosen), "Cancelling 3D trim restores all four margins")
	video._binding.warped = false
	video._binding.ticket = {}
	video._apply_geometry()
	check(video._trim.is_equal_approx(chosen), "Shader parallax fallback keeps trim")
	video.depth_requested = false
	video.stereo_sbs = true
	for tb in [false,true]:
		video.top_bottom = tb
		for half in [false,true]:
			video.stereo_half = half
			video._apply_geometry()
			menu.refresh()
			check(video.trim_available() and video._trim.is_equal_approx(chosen) and action(menu,"manual") and action(menu,"cancel"),"Native stereo trim editor")
			var image_size := Vector2(1920,1080) if half else (Vector2(1920,2160) if tb else Vector2(3840,1080))
			var eye_size := image_size * (Vector2(1,.5) if tb else Vector2(.5,1))
			values = layer.layer_values(video,origin,Layer.SURFACE,image_size)
			for eye in 2:
				var start := (image_size-eye_size)*eye + eye_size*Vector2(.1,.15)
				var span := eye_size*Vector2(.7,.85)
				var index := eye*Layer.STRIDE+9
				check(values.slice(index,index+4) == PackedFloat32Array([start.x,start.y,span.x,span.y]),"Manual margins inside each native eye")
	video.stereo_half = false
	video.top_bottom = false
	video.stereo_horizontal = 5
	video._apply_geometry()
	values = layer.layer_values(video,origin,Layer.SURFACE,Vector2(3840,1080))
	check(is_equal_approx(video.material.get_shader_parameter("stereo_offset").x,.05) and is_equal_approx(video.stereo_offset_uv().x,.05/.7)
		and absf(values[11] - (1344-48)) <= 1,"Alignment retains its original pixel displacement")
	video.stereo_horizontal = 0
	video.stereo_sbs = false
	video._apply_geometry()
	restrictions(video,menu,main)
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

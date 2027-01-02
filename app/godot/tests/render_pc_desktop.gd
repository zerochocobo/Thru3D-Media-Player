extends SceneTree
const Desktop := preload("res://scripts/toolbox/pc_desktop.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const Display := preload("res://scripts/xr_display.gd")
const Chinese := preload("res://scripts/chinese_input.gd")
class NoStream extends RefCounted:
	func pc_input(_epoch, _kind, _x, _y, _text) -> void: pass

var output := ProjectSettings.globalize_path("res://../../build/pc-stream")
class View extends Camera3D:
	var android_report := {"model":"Quest 3"}
	var settings := ConfigFile.new()
	var settings_path := ProjectSettings.globalize_path("res://../../build/pc-stream/keyboard-preview.cfg")
	var ray: Variant
	func _ray(hand: String) -> Variant: return ray if hand=="right_hand" else null
	func _gripless(_hand: String) -> bool: return false
	func _input_focused() -> bool: return true
	func _cinema_browser_screen() -> Dictionary: return {"width":4.0}
	func _head_pose() -> Variant: return null

func _initialize() -> void: _render.call_deferred()

# A synthetic, opaque-looking desktop in the same transparent pass as the
# Android texture. Keep it physically in front of the controls in this test.
func _sample(pc) -> void:
	var image := Image.new()
	image.load_svg_from_string("""<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="720">
	<defs><linearGradient id="sky" x2="0.8" y2="1"><stop stop-color="#1556b0"/><stop offset="1" stop-color="#5dbcf0"/></linearGradient></defs>
	<rect width="1280" height="720" fill="url(#sky)"/>
	<path d="M0 580L450 289L790 422L993 283L1280 460V720H0Z" fill="#3252b7"/>
	<path d="M0 610L408 472L696 550L1130 420L1280 520V720H0Z" fill="#203372"/>
	<rect x="210" y="102" width="860" height="510" rx="12" fill="#f1f5ff"/>
	<g fill="#bcc7d8"><circle cx="234" cy="121" r="6"/><circle cx="254" cy="121" r="6"/><circle cx="274" cy="121" r="6"/></g>
	<rect x="227" y="141" width="826" height="453" rx="6" fill="#84e0e8"/>
	<circle cx="822" cy="292" r="95" fill="#ffde84"/>
	<path d="M227 427L500 200L673 375L805 332L1053 460V594H227Z" fill="#4362b0"/>
	<path d="M227 508L470 401L646 478L876 349L1053 418V594H227Z" fill="#163d73"/>
	<path d="M227 490L514 546L1053 435V594H227Z" fill="#102752"/>
	<rect y="678" width="1280" height="42" fill="#141f40"/>
	</svg>""")
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = Desktop.Screen.VIDEO_PRIORITY
	mat.albedo_texture = ImageTexture.create_from_image(image)
	pc.screen.material_override = mat
	pc.screen.pixels = Vector2i(1280,720)
	pc.screen.reset_pose(null)
	pc.screen.position.z = -1.0
	pc.screen.show()

func _render() -> void:
	if OS.get_cmdline_user_args().has("modern"):
		var prefs := preload("res://scripts/modern_ui/preferences.gd").new()
		prefs.layout = "modern"
		prefs.apply_theme(ConfigFile.new())
		if OS.get_cmdline_user_args().has("ps5"): Desktop.layout_prefs = prefs # as main.gd does
		output = output.path_join("modern")
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(1280,884)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := View.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.11
	viewport.add_child(camera)
	var pc := Desktop.new()
	var keyboard := Chinese.ensure(viewport)
	Chinese.head_provider = func(): return Transform3D.IDENTITY
	Chinese.quest = true
	Chinese.configure(true)
	pc.session_controls_provider = func():
		return {"eye_switch":pc._input_mode in ["eye","hand"], "eye_pointing":pc._input_mode=="eye",
			"passthrough_visible":true, "cinema_visible":true, "cinema_seats":true, "seat_posture":"sit"}
	pc.move_handle = preload("res://scripts/eye_move_handle.gd").new()
	viewport.add_child(pc.move_handle)
	camera.add_child(pc)
	pc.position = Vector3(0,0,-1.5)
	pc.active = true
	await process_frame
	var path := output
	DirAccess.make_dir_recursive_absolute(path)
	# The PS5's own pages alone: -- ps5
	var ps5_only := OS.get_cmdline_user_args().has("ps5")
	# Who plays on a computer, on a headset: -- players
	var players_only := OS.get_cmdline_user_args().has("players")
	if players_only: ps5_only = true
	# Only some languages: -- lang=zh,de
	var wanted := ""
	# Some pages of those: -- ps5 only=ps5-settings,ps5-map
	var one_state := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("lang="): wanted = arg.trim_prefix("lang=")
		if arg.begins_with("only="): one_state = arg.trim_prefix("only=")
	if not ps5_only and not await _check_sbs(viewport,camera,pc):
		push_error("PC source SBS geometry / eye order / edge pixels failed")
		quit(1)
		return
	if not ps5_only and not await _check_alpha(viewport,pc):
		push_error("PC stream failed the empty / foreground mask check")
		quit(1)
		return
	for language in preload("res://scripts/i18n.gd").ids():
		if wanted and language not in wanted.split(","): continue
		Desktop.I18n.use(language)
		pc.screen.hide()
		pc.screen.preview(Rect2())
		pc.screen.pointer(Vector2.INF)
		pc.screen.crop = Desktop.Screen.FULL
		pc.screen.layout = 0
		pc.position = Vector3(0,0,-1.5)
		camera.position.y = 0
		camera.size = .94
		pc.dismiss()
		for state in ["empty","list","guide","confirm","pin","manual","apps","running","quit_apps","live","menu-window","eye-window","stats","controls","sbs","picture","sbs-controls","quit_stream","pad-local","pad-remote","eye","hand","general","general-ax","general-qiyu","window","projection","menu-cinema","depth","matte","info","keyboard","crop","select"] if not ps5_only else ["play-mouse","play-vr","play-pad","play-settings","play-pad-settings","play-map","play-map-pair","play-keys"] if players_only else ["ps5-none","ps5-hold","ps5-vr","ps5-pad","ps5-pair","ps5-settings","ps5-pad-settings","ps5-map","ps5-map-pair","ps5-keys","ps5-keys-pad","ps5-touchpad","ps5-rest","ps5-info"]:
			if one_state and state not in one_state.split(","): continue
			pc.ps5 = state.begins_with("ps5")
			pc._takes_vr = state.begins_with("play")
			pc.ps_player = Desktop.Player.VR if state=="ps5-vr" or pc._takes_vr and state not in ["play-mouse","play-pad","play-pad-settings"] else Desktop.Player.PAD if state in ["play-pad","play-pad-settings"] else Desktop.Player.PAD if state in ["ps5-pad","ps5-pad-settings","ps5-pair","ps5-keys-pad"] else Desktop.Player.NONE
			pc.profile = 4
			pc.playing_profile = 4
			pc.screen.sbs = Desktop.Screen.SBS.FULL if state in ["sbs","sbs-controls"] else Desktop.Screen.SBS.OFF
			pc._mouse_left = "ax_button" if state=="general-ax" else "trigger_click"
			pc._stick_y = "arrows" if state=="general-ax" else "wheel"
			pc._pad = Desktop.Pad.LOCAL if state=="pad-local" else Desktop.Pad.REMOTE if state in ["pad-remote","ps5-pad"] else Desktop.Pad.ABSENT
			pc.endpoint = {"ip":"192.168.1.10","port":47989}
			pc.data = {"hosts":[] if state == "empty" else [{"ip":"192.168.1.10","port":47989,"name":"Studio PC","paired":true},{"ip":"192.168.1.15","port":47989,"name":"Living Room","paired":false}],"pin":"1234","name":"Studio PC","apps":[{"id":1,"name":"Desktop"},{"id":2,"name":"Steam Big Picture"}],"running":0}
			if state in ["running","quit_apps","quit_stream"]:
				pc.data.running = 2
				pc._playing_app = "Steam Big Picture"
			if state == "live":
				_sample(pc)
				camera.size = 1.78
				pc._live()
			if state == "stats":
				pc.show_stats = true
				pc.info.overlay = "60 FPS    %s 4 ms    12.5 Mbps" % pc.I18n.t("Network latency")
				pc._live()
			if state in ["controls","pad-local","pad-remote","play-mouse","play-vr","play-pad"]:
				camera.size = 1.61
				pc._controls()
			if state == "crop":
				pc.screen.crop = Rect2(.2,.1,.6,.6)
				pc.screen.layout = 1
			if state in ["ps5-none","ps5-hold","ps5-vr","ps5-pad","ps5-pair"]:
				pc.data.name = "PS5"
				camera.size = 1.61
				pc._controls()
			if state == "ps5-hold":
				# The right side of the touchpad is kept pressed.
				var pad: Node3D = pc._buttons.filter(func(b): return b.target==Desktop.TOUCHPAD_BUTTON)[0].node
				var start := Vector3(.36,-.46,-.15)
				camera.ray = [start,(pad.to_global(Vector3(.06,.01,0))-start).normalized()]
				var before: Variant = pc.platform
				pc.platform = NoStream.new()
				pc.press_pointer("right_hand",camera.ray[0],camera.ray[1],true)
				pc._follow_keys(Time.get_ticks_msec()+1000)
				pc._follow_keys(Time.get_ticks_msec()+1000)
				pc.row_keys.held.clear() # as it looks now, for the picture
				pc.platform = before
			if state in ["menu-window","menu-cinema","ps5-keys","ps5-keys-pad","play-keys"]:
				if state.begins_with("p"): _sample(pc)
				pc._input_help("controller")
				pc._live()
				camera.size = 1.78
				var start := Vector3(.36,-.46,-.15)
				camera.ray = [start,(pc.screen.to_global(pc.screen.position_at(Vector2(.5,1.04)))-start).normalized()]
				pc._screen_hover(100,false)
				var button: Node3D = pc.screen.menu_shortcut
				assert(button.is_visible_in_tree())
				camera.ray = [start,(button.global_position-start).normalized()]
				pc._screen_hover(110,false)
				assert(button._hover.right_hand==1)
			elif state == "ps5-rest":
				pc._panel("quit_stream")
			elif state == "ps5-touchpad":
				# The ray on the touchpad: its tip, and the finger of a swipe over it.
				_sample(pc)
				pc._input_help("controller")
				pc._live()
				camera.size = 1.2
				camera.v_offset = -.42
				var start := Vector3(.36,-.46,-.15)
				var row: Node3D = pc.screen.menu_shortcut
				camera.ray = [start,(pc.screen.to_global(pc.screen.position_at(Vector2(.5,1.04)))-start).normalized()]
				pc._screen_hover(100,false)
				var pad: Node3D = row._buttons.filter(func(b): return b.target==row.TOUCHPAD)[0].node
				camera.ray = [start,(pad.to_global(Vector3(-.043,0,0))-start).normalized()]
				pc._screen_hover(110,false)
				row.show_finger(Vector2(.72,.4))
			elif state == "eye-window":
				pc._input_help("eye")
				pc.screen.legend(pc.I18n.t(pc._mouse_hint())+"\n"+pc._window_hint(),pc.ui_font())
				pc.move_handle.place(pc.screen,{},Vector3.ZERO,false)
				camera.size = 1.94
			elif state in ["eye","hand"]:
				pc._input_help(state)
				pc.move_handle.place(pc,{},Vector3.ZERO,false)
			elif state == "keyboard":
				pc._controls()
				pc._activate(66)
				assert(not pc.visible and not pc.screen.shade.visible and keyboard.visible)
				pc.move_handle.place(keyboard,{},Vector3.ZERO,false)
				assert(pc.move_handle.visible and pc.move_handle.local.y < -.51)
			elif state=="projection":
				pc.screen.project({"width":2.2,"height":1.24,"viewer":Vector3.ZERO,"anchor":Transform3D(Basis.IDENTITY,Vector3(0,0,-1)),
					"beach":true,"free":false,"arc":30.0,"limit":120.0,"reach":1.0},{})
				pc._panel("settings")
			elif state in ["general","general-ax","general-qiyu","window","depth","matte","info","ps5-info"]:
				Desktop.QiyuController.runtime = state=="general-qiyu"
				pc._input_help("controller")
				if not pc.screen.cinema.is_empty():
					pc.screen.cinema.clear()
					pc.screen.curve = 0.0
					pc.screen.resize()
				pc.screen.window_curve = 60.0 if state=="window" else 0.0
				pc.tab = 0 if state in ["general-ax","general-qiyu"] else ["general","depth","matte","info","window"].find(state.trim_prefix("ps5-"))
				var stream: Vector2i = Desktop.Screen.RESOLUTIONS[pc.playing_profile]
				pc.info.values = {"size":"%d × %d" % [stream.x,stream.y],"codec":"HEVC","fps":"60 fps","frames":"59.9 / 59.8 fps",
					"bitrate":"%.1f Mbps" % pc.bitrate(pc.playing_profile),"rate":"12.5 Mbps (1.6 MB/s)","peak":"18.1 Mbps (2.3 MB/s)","rtt":"4 ms","loss":"0.3 %",
					"link":Desktop.Info.Network.link_text({"transport":"wifi","band":"5","rx_mbps":1200,"rssi_dbm":-49})}
				pc._panel("settings")
			elif state == "select":
				pc.screen.layout = 0
				pc.screen.crop = Desktop.Screen.FULL
				pc._pick()
				pc._draft = Rect2(.177,.196,.646,.629)
				pc.screen.preview(pc._draft)
				pc.screen.pointer(pc._draft.end)
				pc.refresh()
				camera.size = 1.68
				pc.screen.position.y += .11
				pc.position.y += .11
			elif state == "picture":
				pc.screen.pixels = Vector2i(1920,1080)
				pc.tab = Desktop.PICTURE_TAB
				pc.picture.picture_quality = true
				pc.picture.picture_upscale = 1
				pc.picture.picture_denoise = 2
				pc._panel("settings")
				pc.picture.picture_quality = false
			elif state == "sbs":
				pc.tab = Desktop.SBS_TAB
				pc._panel("settings")
			elif state == "sbs-controls": pc._controls()
			elif state == "running": pc._panel("apps")
			elif state in ["ps5-map","ps5-map-pair","play-map","play-map-pair"]:
				pc.tab = Desktop.KEYS_TAB
				pc.ps_triggers.layout = 1 if state.ends_with("pair") else 0
				camera.size = 1.61
				pc._panel("settings")
			elif state in ["ps5-settings","ps5-pad-settings","play-settings","play-pad-settings"]:
				# Its own sensors play, and the console has vibration switched off.
				pc.ps_pad_motion = state=="ps5-pad-settings"
				pc._console_vibration = 0 if pc.ps_pad_motion else 1
				pc.tab = 0
				camera.size = 1.3
				pc._panel("settings")
			elif state not in ["live","stats","controls","pad-local","pad-remote","ps5-none","ps5-hold","ps5-vr","ps5-pad","ps5-pair","play-mouse","play-vr","play-pad","ps5-touchpad"]: pc._panel("list" if state=="empty" else "controls" if state=="crop" else state)
			if state == "stats":
				pc._input_help("controller")
				camera.size = 1.78
			if state == "general": pc._hide_move_handle()
			await process_frame
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if viewport.get_texture().get_image().save_png(path.path_join("pc-%s-%s.png" % [language,state])) != OK: quit(1); return
			camera.v_offset = 0
			if state in ["menu-window","menu-cinema","ps5-keys","ps5-keys-pad","play-keys"]:
				# A closer look at the same geometry, including its gap below the taskbar.
				var shortcut: Node3D = pc.screen.menu_shortcut
				camera.v_offset = shortcut.global_position.y - .025 * shortcut.scale.y
				camera.size = .32 * shortcut.scale.y
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if viewport.get_texture().get_image().save_png(path.path_join("pc-%s-%s-detail.png" % [language,state])) != OK: quit(1); return
				camera.v_offset = 0
				pc.press_action("right_hand","trigger_click")
				pc.release_action("right_hand","trigger_click")
				assert(pc.state=="controls" and not pc.screen.menu_shortcut.visible)
				camera.ray = null
				camera.size = 1.61
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if viewport.get_texture().get_image().save_png(path.path_join("pc-%s-%s-open.png" % [language,state])) != OK: quit(1); return
				pc._live()
			if state == "keyboard":
				var previous_size := camera.size
				camera.size = .69
				camera.position.y = keyboard.global_position.y - .03
				var layout = keyboard.key_layout
				for mode in ["windows","mac","shift"]:
					if mode == "mac": keyboard._activate(layout.MAC)
					if mode == "shift": keyboard._activate(2)
					await process_frame
					await RenderingServer.frame_post_draw
					await RenderingServer.frame_post_draw
					if viewport.get_texture().get_image().save_png(path.path_join("pc-%s-keyboard-%s.png" % [language,mode])) != OK: quit(1); return
				keyboard._activate(layout.WINDOWS)
				camera.position.y = 0
				camera.size = previous_size
			if language == "zh" and state == "keyboard":
				keyboard._activate(keyboard.key_layout.COMBINATIONS)
				keyboard._activate(keyboard.key_layout.COMMAND+2)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if viewport.get_texture().get_image().save_png(path.path_join("pc-zh-combinations.png")) != OK: quit(1); return
				keyboard._activate(keyboard.key_layout.PINYIN)
				await process_frame
				assert(keyboard.visible and not pc.visible and not pc.screen.shade.visible)
				pc.move_handle.place(keyboard,{},Vector3.ZERO,false)
				assert(pc.move_handle.visible and pc.move_handle.local.y < -.51)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if viewport.get_texture().get_image().save_png(path.path_join("pc-zh-pinyin.png")) != OK: quit(1); return
				keyboard._activate(keyboard.SYSTEM_KEYBOARD)
				pc._hide_move_handle()
				await process_frame
				assert(not keyboard.visible and not pc.visible and not pc.screen.shade.visible and pc.entry.active("pc"))
				await RenderingServer.frame_post_draw
				if viewport.get_texture().get_image().save_png(path.path_join("pc-zh-system.png")) != OK: quit(1); return
			if state == "keyboard":
				pc._live()
		pc.show_stats = false
	Chinese.configure(false)
	Chinese.quest = false
	Chinese.head_provider = Callable()
	var passed := ps5_only or await _check_layers(viewport,camera,pc)
	viewport.queue_free()
	await process_frame
	if passed: print("PC previews and menu composition checks passed")
	else: push_error("PC controls or selection captured below the desktop")
	quit(0 if passed else 1)

func _check_sbs(viewport: SubViewport, camera: Camera3D, pc: Node3D) -> bool:
	var old_size := viewport.size
	var height := camera.size
	viewport.size = Vector2i(1920,1080)
	var screen: Node3D = pc.screen
	var page := Desktop.Screen.Page.new()
	var shader := Shader.new()
	shader.code = Desktop.Screen.Page.SHADER.code.replace("samplerExternalOES","sampler2D").replace(
		"VIEW_INDEX == VIEW_RIGHT","probe_right").replace("void fragment()", "uniform bool probe_right;\nvoid fragment()")
	var mat := ShaderMaterial.new()
	mat.shader = shader
	page.material = mat
	screen.desktop = page
	screen.material_override = mat
	screen.show()
	var passed := true
	for half in [false,true]:
		var w := 1920 if half else 3840
		var side := 120 if half else 240
		var src := Image.create(w,1080,false,Image.FORMAT_RGBA8)
		src.fill(Color.RED)
		src.fill_rect(Rect2i(w/2,0,w/2,1080),Color.GREEN)
		for i in 2: src.fill_rect(Rect2i(w/4+i*w/2-side/2,420,side,240),Color.WHITE)
		mat.set_shader_parameter("page",ImageTexture.create_from_image(src))
		mat.set_shader_parameter("page_size",Vector2(w,1080))
		screen.pixels = src.get_size()
		screen.reset_pose(null)
		camera.size = screen.width*9.0/16
		for swap in [false,true]:
			screen.set_sbs(Desktop.Screen.SBS.HALF if half else Desktop.Screen.SBS.FULL,swap)
			if not is_equal_approx(screen.size.aspect(),16.0/9): passed = false
			for right in [false,true]:
				mat.set_shader_parameter("probe_right",right)
				for frame in 3: await RenderingServer.frame_post_draw
				var image := viewport.get_texture().get_image()
				var expected := Color.GREEN if right != swap else Color.RED
				for x in [0,180,1919]:
					if image.get_pixel(x,200) != expected: passed = false
				var width := 0
				var rows := 0
				for x in 1920:
					if image.get_pixel(x,540).b > .5: width += 1
				for y in 1080:
					if image.get_pixel(960,y).b > .5: rows += 1
				print("PC SBS ",w," swap=",swap," right=",right," patch=",width,"x",rows," passed=",passed)
				if absi(width-240)>2 or absi(rows-240)>2: passed = false
	screen.set_sbs(Desktop.Screen.SBS.OFF,false)
	if mat.get_shader_parameter("stereo") or mat.get_shader_parameter("swap_eyes"): passed = false
	screen.desktop = null
	screen.material_override = null
	screen.hide()
	viewport.size = old_size
	camera.size = height
	return passed

func _check_alpha(viewport: SubViewport, pc: Node3D) -> bool:
	# Use the real page shader with a desktop 2D sampler in place of Android OES.
	var shader := Shader.new()
	shader.code = Desktop.Screen.Page.SHADER.code.replace("samplerExternalOES","sampler2D")
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("stereo",true)
	mat.set_shader_parameter("matte",true)
	mat.set_shader_parameter("page_size",Vector2(128,36))
	var screen: MeshInstance3D = pc.screen
	screen.pixels = Vector2i(1920,1080)
	screen.reset_pose(null)
	screen.material_override = mat
	var middle := viewport.size / 2
	var behind := Color.BLACK
	for step in ["room","empty","subject","gone"]:
		var mask := Image.create(128,36,false,Image.FORMAT_RGBA8)
		mask.fill(Color(1,0,0,0))
		if step == "subject":
			for x in [24,88]: mask.fill_rect(Rect2i(x,10,16,16),Color.GREEN)
		mat.set_shader_parameter("page",ImageTexture.create_from_image(mask))
		screen.visible = step != "room"
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		var centre := image.get_pixelv(middle)
		if step == "room": behind = centre
		elif step == "subject":
			if centre.g < .9 or centre.r > .1 or image.get_pixelv(middle+Vector2i(360,0)) != behind: return false
		elif centre != behind: return false
	print("PC empty / subject / cleared masks passed")
	return true

func _check_layers(viewport: SubViewport, camera: Camera3D, pc: Node3D) -> bool:
	var origin := Node3D.new()
	viewport.add_child(origin)
	var display := Display.new()
	display.configure(viewport,Environment.new(),null,true)
	var capture := Capture.new()
	viewport.add_child(capture)
	capture.configure(origin,camera,display,[],false,true)
	capture.register_menu(pc)
	capture.register_companion(pc.screen.menu_shortcut)
	var passed := true
	for page in ["select","controls","quit_stream","settings"]:
		if page != "select":
			pc.screen.preview(Rect2())
			pc.screen.pointer(Vector2.INF)
			pc._panel(page)
		capture.update()
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		capture.update()
		var found := false
		for slot in capture.slots:
			if not slot.used or not slot.nodes.has(pc._backdrop): continue
			found = slot.hole.visible and slot.hole.material_override.render_priority > pc.screen.shade.material_override.render_priority
			found = found and not slot.nodes.has(pc.screen) and not slot.nodes.has(pc.screen.dot)
		passed = passed and found and capture.active==pc
		print("PC layer ",page," above desktop=",found)
	if not await _check_keyboard_layer(pc,capture): passed = false
	if not await _check_shortcut_layers(camera,pc,capture): passed = false
	capture.shutdown("test_complete")
	return passed

func _check_keyboard_layer(pc: Node3D, capture: Node) -> bool:
	var keyboard := Chinese.popup
	capture.register_companion(keyboard)
	pc._controls()
	pc._activate(66)
	var passed := true
	for mode in ["windows","mac"]:
		if mode == "mac": keyboard._activate(keyboard.key_layout.MAC)
		capture.update()
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		capture.update()
		var planes: Array = capture.slots.filter(func(s): return s.used and s.nodes.has(keyboard._backdrop))
		if planes.size() != 1 or capture.active != keyboard:
			passed = false
			break
		var plane = planes.front()
		if not plane.hole.visible or plane.nodes.has(pc.screen): passed = false
		for button in keyboard._buttons:
			if not plane.nodes.has(button.node): passed = false
		var image: Image = plane.raw.get_texture().get_image()
		var bounds := image.get_used_rect()
		print("PC keyboard ",mode," HD pixels ",bounds.size)
		if not bounds.has_area() or image.save_png(output.path_join("pc-keyboard-hd-%s.png" % mode)) != OK: passed = false
	pc._live()
	capture.update()
	return passed

# Exercise the actual layer allocator. A normal viewport preview can be readable
# while a headset still resamples the button or its caption with the whole scene.
func _check_shortcut_layers(camera: View, pc: Node3D, capture: Node) -> bool:
	var button: Node3D = pc.screen.menu_shortcut
	Desktop.I18n.use("zh")
	pc.screen.reset_pose(Transform3D.IDENTITY)
	pc._live()
	for mode in ["window","cinema"]:
		if mode == "cinema":
			pc.screen.project({"width":16.0,"height":9.0,"viewer":Vector3.ZERO,
				"anchor":Transform3D(Basis.IDENTITY,Vector3(0,0,-14)),
				"beach":false,"free":false,"arc":30.0,"limit":76.0,"reach":14.0},{})
		camera.ray = [Vector3.ZERO,pc.screen.to_global(pc.screen.position_at(Vector2(.5,1.04))).normalized()]
		pc._screen_hover(100,false)
		if not button.is_visible_in_tree(): return false
		camera.ray = [Vector3.ZERO,button.global_position.normalized()]
		pc._screen_hover(110,false)
		if button._buttons.size()!=2 or not button._tips.is_empty() or (button._tooltip and button._tooltip.visible): return false
		capture.update()
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var layers: Array = capture.slots.filter(func(s): return s.used and not s.empty)
		if capture.active != button or layers.size()!=1 or capture.layer_reservation()!=5: return false
		var face: Node = button._buttons.front().node
		var icon: Node = face.get_children().filter(func(n): return n is MeshInstance3D).front()
		var keyboard: Node = button._buttons[1].node
		# Both icon-only discs keep the original menu's generous ray target.
		var distance := camera.global_position.distance_to(button.global_position)
		var diameter: float = face.mesh.size.y * face.global_basis.y.length() / distance
		if diameter < .033 or diameter > .039: return false
		if not button._buttons.front().rect.size.is_equal_approx(Vector2(.08,.08)): return false
		if keyboard.mesh.size != face.mesh.size or button._buttons.front().rect.intersects(button._buttons[1].rect): return false
		for slot in layers:
			if not slot.companion or not slot.hole.visible or slot.nodes.has(pc.screen): return false
			if slot.tooltip or not slot.nodes.has(face) or not slot.nodes.has(icon) or not slot.nodes.has(keyboard): return false
			var image: Image = slot.raw.get_texture().get_image()
			var bounds := image.get_used_rect()
			if not bounds.has_area(): return false
			var part := "tip" if slot.tooltip else "button"
			print("PC shortcut ",mode," ",part," HD pixels ",bounds.size)
			if image.save_png(output.path_join("pc-%s-hd-%s.png" % [mode,part])) != OK: return false
		camera.ray = null
		pc._screen_hover(800,false)
		capture.update()
		if capture.active or capture.slots.any(func(s): return s.hole.visible): return false
	return true

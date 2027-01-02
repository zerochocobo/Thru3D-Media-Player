extends SceneTree

const PC := preload("res://scripts/toolbox/pc_desktop.gd")
const Cards := preload("res://scripts/toolbox/tool_cards.gd")
class TestDesktop extends PC:
	func _clipboard_text() -> String: return "test 中文"

class StreamPage extends RefCounted:
	var material := ShaderMaterial.new()
	var effect_state := "preparing"
	var effect_info := {"frames":0,"matte_frames":0}
	var available := false
	var calls := 0
	func configure_effect(_strength,_position,_identity,_fill,_depth,_foreground) -> String: return ""
	func input_surface() -> bool: return available
	func present(_pose,_size,_crop) -> bool:
		calls += 1
		return true
	func destroy() -> void: pass

class StreamingScreen extends "res://scripts/toolbox/pc_screen.gd":
	var returned_to_desktop := false
	func _target(stereo: bool) -> bool:
		returned_to_desktop = not stereo
		return true
	func _stop_picture_bridge() -> bool:
		assert(returned_to_desktop)
		return true
	func _create_effect(_matte: bool) -> RefCounted: return StreamPage.new()
	func _create_page(_matte: bool) -> RefCounted: return StreamPage.new()

class TestLayer extends "res://scripts/web_browser_layer.gd":
	var crop_sent := Rect2()
	var bend_sent := {}
	var submitted := false
	var fail := false
	func present(_pose: Transform3D, _size: Vector2, crop: Rect2, shape: Dictionary = {}) -> bool:
		crop_sent = crop
		bend_sent = shape
		submitted = not fail
		return submitted
	func hide() -> void: submitted = false
	func destroy(_asynchronous := false) -> bool:
		hide()
		return true

class TestFallback extends "res://scripts/web_browser_page.gd":
	var received := Rect2()
	func present(_pose: Transform3D, _size: Vector2, crop: Rect2, _shape: Dictionary = {}) -> bool:
		received = crop
		return true

class FakeSurface extends "res://scripts/toolbox/pc_screen.gd":
	var targets := []
	func set_mode(mode: int, with_matte := false) -> bool:
		targets.append([mode,crop])
		layout = mode
		matte = with_matte
		resize()
		return true

class Host extends Node3D:
	var settings := ConfigFile.new()
	var modern_gpu := false
	func _on_setting_changed(key: String, value: Variant) -> void:
		assert(key in [PC.DepthFullSize.KEY,PC.DepthModel.KEY,PC.QiyuController.SHADOW_LIFT_KEY])
		if key == PC.QiyuController.SHADOW_LIFT_KEY: PC.QiyuController.shadow_lift = value
		settings.set_value("video",key,value)
	var settings_path := ProjectSettings.globalize_path("res://../../build/pc-stream/pc-test.cfg")
	var command := ""
	var args: Dictionary
	var epoch := 0
	var data := {}
	var inputs := []
	var returned := false
	var left_controller: Node
	var right_controller: Node
	var rays := {}
	var mode := "controller"
	func pc_input_mode(_hand := "") -> String: return mode
	func _gripless(_hand: String) -> bool: return mode != "controller"
	var rumbles := 0
	func ps5_rumble(token: int) -> int:
		assert(token==epoch)
		rumbles += 1
		return 0
	var stick := Vector2.ZERO
	var focused := true
	func _input_focused() -> bool: return focused
	func _update_eye_move_handle() -> void: pass
	func _press_keyboard(hand: String, action: String) -> void:
		var ray: Variant = _ray(hand)
		if ray == null: return
		if action == "trigger_click": PC.ChineseInput.popup.press_pointer(hand,ray[0],ray[1],true)
		elif action == "grip_click": PC.ChineseInput.popup.begin_grip(hand,ray[0],ray[1])
	func _update_menu_pointer(_hand: String) -> void: pass
	func _stick(_controller) -> Vector2: return stick
	func _move_pose(_hand: String) -> Transform3D: return Transform3D.IDENTITY
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func aim(view, uv: Vector2, hand := "right_hand") -> void:
		var pos: Vector3 = view.position_at(uv)
		pos.z = 0
		rays[hand] = [Vector3.ZERO, (view.global_transform * pos).normalized()]
	func aim_local(view, point: Vector3, hand: String) -> void:
		rays[hand] = [Vector3.ZERO,view.to_global(point).normalized()]
	func _head_pose() -> Variant: return Transform3D.IDENTITY
	func _cinema_browser_screen() -> Dictionary: return {}
	func _clear_vr_passthrough_input() -> void: pass
	func _show_full_library() -> void: returned = true
	func pc_command(operation: String, value: String) -> int:
		command = operation
		args = JSON.parse_string(value)
		epoch += 1
		return epoch
	func pc_status() -> String: return JSON.stringify(data)
	func pc_input(id: int, kind: int, x: int, y: int, value: String) -> void:
		inputs.append([id,kind,x,y,value] if kind == 4 else [id,kind,x,y])

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var host := Host.new()
	if OS.get_cmdline_user_args().has("modern"):
		var prefs := preload("res://scripts/modern_ui/preferences.gd").new()
		prefs.layout = "modern"
		prefs.apply_theme(host.settings)
	DirAccess.make_dir_recursive_absolute(host.settings_path.get_base_dir())
	root.add_child(host)
	var pc := TestDesktop.new()
	host.add_child(pc)
	await process_frame
	assert(Cards.ITEMS.size()==7 and Cards.ITEMS[1].kind=="ps5" and Cards.ITEMS.front().kind=="pc" and Cards.ITEMS.front().beta)
	assert(Cards.ITEMS.front().title=="Connect to PC")
	PC.I18n.use("zh")
	assert(PC.I18n.t(Cards.ITEMS.front().title)=="连接电脑")
	assert(PC.I18n.t(Cards.ITEMS.front().detail)=="连接已安装 Sunshine 等串流软件的电脑")
	pc.begin(host,false)
	assert(host.command=="scan")
	host.data = {"epoch":host.epoch,"state":"list","hosts":[]}
	pc._poll(1)
	assert(pc.state=="list")
	host.data.hosts = [{"name":"PC","paired":true,"ip":"192.168.1.7","port":47989}]
	pc._poll(2)
	var more := pc._buttons.filter(func(b): return b.target == 300)
	assert(more.size() == 1)
	var origin := Vector3.ZERO
	var direction: Vector3 = more[0].node.global_position.normalized()
	assert(pc.press_pointer("right_hand",origin,direction,true))
	assert(pc.state=="forget")
	pc._back()
	pc._activate(4)
	# Moonlight is the receiving client. Only hosts belong in the PC setup guide.
	assert(pc.SITES.size()==4 and pc.SITES.front()[1]=="https://sunshine.lizardbyte.dev/")
	assert(pc.SITES.front()[0]=="Sunshine")
	for entry in pc.SITES: assert(entry[1].begins_with("https://") and not entry[1].contains("moonlight-stream"))
	assert(pc._buttons.filter(func(b): return b.target in range(80,80+pc.SITES.size())).size()==pc.SITES.size())
	pc._activate(3)
	for c in "192.168.0.4": pc._activate(30+"123456789.0⌫".find(c))
	pc._activate(24)
	assert(host.args.ip=="192.168.0.4" and int(host.args.port)==47989 and host.command=="probe")
	host.data = {"epoch":host.epoch,"state":"confirm","name":"Test"}
	pc._poll(2)
	assert(pc.state=="confirm")
	pc._activate(25)
	assert(host.command=="pair")
	pc._poll(3)
	assert(pc.state=="checking")
	host.data = {"epoch":host.epoch,"state":"apps","name":"Test","apps":[{"id":1,"name":"Desktop"}],"running":0}
	pc._poll(4)
	assert(pc.state=="apps")
	pc._activate(11)
	assert(pc.profile==1)
	pc._panel("controls")
	assert(pc._backdrop.mesh.size.x < 1.3 and pc.scene_overlay)
	assert(pc.device_status.is_visible_in_tree() and pc._footer_centre.y < -.5 * pc._backdrop.mesh.size.y)
	assert(pc._buttons.any(func(b): return b.target==pc.SCENERY and b.enabled))
	assert(pc._buttons.all(func(b): return b.target!=61))
	_check_gamepad(pc,host)
	_check_picture(pc,host)
	pc._activate(75)
	assert(pc.state=="settings")
	for i in 4:
		pc._activate(90+i)
		assert(pc.tab==i and pc.state=="settings")
		if i==0:
			var quality = pc._buttons.filter(func(b): return b.target==12).front()
			assert(quality.node.get_children().any(func(n): return n is Label3D and n.text=="2K"))
			pc._activate(12)
			assert(pc.profile==2 and PC.Screen.RESOLUTIONS[pc.profile]==Vector2i(2560,1440) and PC.RATES[pc.profile]==40)
			pc._activate(14)
			assert(pc.profile==4 and PC.Screen.RESOLUTIONS[4]==Vector2i(3840,1080) and PC.RATES[4]==44)
			assert(host.settings.get_value("pc","profile")==4 and pc.playing_profile==0)
			pc._activate(12)
	_check_shadow_lift(pc,host)
	_check_meter(pc)
	_toggle_stats(pc)
	assert(pc.show_stats and host.settings.get_value("pc","show_stats"))
	pc._live()
	assert(pc.screen.stats_label.visible and pc.screen.stats_label.text.contains("FPS"))
	pc._controls()
	pc._activate(75)
	pc._activate(93)
	_toggle_stats(pc)
	assert(not pc.show_stats and not pc.screen.stats_label.visible)
	pc._back()
	assert(pc.state=="controls")
	var view: MeshInstance3D = pc.screen
	view.pixels = Vector2i(1920,1080)
	view.reset_pose(Transform3D.IDENTITY)
	view.show()
	pc._live(true)
	pc._tick_legend(100)
	assert(view.help.text.is_empty())
	view.ready_for_input = true
	pc._tick_legend(200)
	assert(view.help.text.contains("左键：扳机键") and view.help.text.contains("摇杆上下：滚轮") and view.help.text.contains("按下：空格"))
	pc._tick_legend(200+PC.LEGEND_MS)
	assert(view.help.text.is_empty() and not view.has_method("corner_hit"))
	host.settings = ConfigFile.new()
	assert(host.settings.load(host.settings_path)==OK)
	pc._live(true)
	pc._tick_legend(20000)
	assert(view.help.text.is_empty())
	assert(view.hit([Vector3.ZERO,Vector3.FORWARD]).is_equal_approx(Vector2(.5,.5)))
	assert(not view.hit([Vector3.ZERO,Vector3.BACK]).is_finite())
	view.crop = Rect2(.25,.1,.5,.4)
	pc._move(Vector2(.3,.25))
	assert(host.inputs.back()==[host.epoch,0,12000,6000])
	_check_selection(host,pc,view)
	_check_stick_keys(host,pc,view)
	_check_mouse(host,pc,view)
	_check_trigger_menu(host,pc,view)
	_check_mouse_pause(host,pc,view)
	_check_double_click(host,pc,view)
	_check_keyboard_desktop(host,pc,view)
	_check_menu_shortcut(host,pc,view)
	_check_ps5_window(host,pc,view)
	_check_pc_players(host,pc,view)
	pc._setting("mouse_left","ax_button")
	_check_external_mouse(host,pc,view)
	_check_pinch(host,pc,view)
	pc._setting("mouse_left","trigger_click")
	_check_full_size(host,pc)
	_check_depth_model(host,pc)
	_check_depth_and_scale(host,pc)
	_check_direct_display(host)
	_check_matte_start(host,pc)
	pc._controls()
	pc._activate(66)
	var keyboard := PC.ChineseInput.popup
	var layout = keyboard.key_layout
	assert(keyboard.visible and not pc.visible and not view.shade.visible and not pc.entry.active())
	for action in [[layout.COMMAND,27],[layout.COMMAND+1,9],[4,8],[6,13],[layout.FUNCTION+11,123],[layout.COMMAND+9,46]]:
		host.inputs.clear()
		assert(keyboard._buttons.any(func(b): return b.target == action[0] and b.enabled))
		keyboard._activate(action[0])
		assert(host.inputs == [[host.epoch,3,action[1],1],[host.epoch,3,action[1],0]])
	keyboard._activate(layout.PASTE)
	assert(host.inputs.back() == [host.epoch,4,0,0,"test 中文"] and not pc.entry.active())
	host.inputs.clear()
	keyboard._activate(layout.COMMAND+2) # Ctrl
	keyboard._activate(2) # Shift
	assert(host.inputs.is_empty())
	keyboard._activate(keyboard.KEY+22) # D
	assert(host.inputs == [[host.epoch,3,160,1],[host.epoch,3,162,1],[host.epoch,3,68,1],
		[host.epoch,3,68,0],[host.epoch,3,162,0],[host.epoch,3,160,0]])
	keyboard._activate(keyboard.KEY+22)
	assert(host.inputs.slice(-2) == [[host.epoch,3,68,1],[host.epoch,3,68,0]])
	host.inputs.clear()
	keyboard._activate(layout.IME_SHIFT)
	assert(host.inputs == [[host.epoch,3,160,1],[host.epoch,3,160,0]])
	for key in "nihao1'":
		host.inputs.clear()
		keyboard._activate(keyboard.KEY+layout.KEYS.find(key))
		var vk := 0xde if key=="'" else key.to_upper().unicode_at(0)
		assert(host.inputs == [[host.epoch,3,vk,1],[host.epoch,3,vk,0]])
	_check_combinations(host, keyboard)
	_check_pc_layouts(host, pc, keyboard)
	layout = keyboard.key_layout
	keyboard._activate(layout.COMMAND+3) # Alt was selected but never sent.
	var before := host.inputs.size()
	keyboard._activate(keyboard.SYSTEM_KEYBOARD)
	assert(not keyboard.visible and host.inputs.size() == before)
	assert(pc.entry.active("pc") and not pc.entry.custom and not pc.visible and not view.shade.visible)
	host.inputs.clear()
	pc.entry.editor.text = "PC 测试"
	pc.entry.editor.text_submitted.emit(pc.entry.editor.text)
	assert(host.inputs.filter(func(input): return input[1]==4)==[[host.epoch,4,0,0,"PC 测试"]])
	assert(pc.state == "live" and not pc.entry.active())
	pc._controls()
	pc._activate(66)
	keyboard._activate(keyboard.SYSTEM_KEYBOARD)
	pc.entry.editor.text = "draft"
	pc._stop("exit")
	assert(not pc.entry.active())
	host.data = {"epoch":host.epoch,"state":"idle"}
	pc._poll(5)
	assert(not pc.active and host.returned)
	_check_rest_mode(host,pc)
	host.queue_free()
	await process_frame
	print("PC toolbox tests passed")
	quit(0)

func _check_key_positions(keyboard) -> void:
	var positions := {}
	var layout = keyboard.key_layout
	var panel := Rect2(keyboard._backdrop.position.x - keyboard._backdrop.mesh.size.x * .5,
		keyboard._backdrop.position.y - keyboard._backdrop.mesh.size.y * .5,
		keyboard._backdrop.mesh.size.x, keyboard._backdrop.mesh.size.y)
	for button in keyboard._buttons:
		assert(panel.encloses(button.rect) and not positions.has(button.target))
		for rect in positions.values(): assert(not rect.intersects(button.rect))
		positions[button.target] = button.rect
	for i in layout.KEYS.length(): assert(positions.has(keyboard.KEY+i))
	var q: Rect2 = positions[keyboard.KEY+layout.KEYS.find("q")]
	var a: Rect2 = positions[keyboard.KEY+layout.KEYS.find("a")]
	var z: Rect2 = positions[keyboard.KEY+layout.KEYS.find("z")]
	assert(q.position.x < a.position.x and a.position.x < z.position.x)
	assert(q.position.y > a.position.y and a.position.y > z.position.y)
	var cmd: Rect2 = positions[layout.COMMAND+4]
	var alt: Rect2 = positions[layout.COMMAND+3]
	assert((cmd.position.x > alt.position.x) == layout.mac)
	assert(positions[5].size.x > 5 * q.size.x and positions[6].size.x > 2 * q.size.x)
	assert(positions[layout.COMMAND+6].position.x == positions[layout.COMMAND+7].position.x)

func _check_pc_layouts(host, pc, keyboard) -> void:
	var layout = keyboard.key_layout
	var id: int = host.epoch
	assert(not layout.mac)
	_check_key_positions(keyboard)
	host.inputs.clear()
	keyboard._activate(layout.COMMAND+2)
	keyboard._activate(2)
	keyboard._activate(layout.MAC)
	assert(layout.mac and layout.selected.is_empty() and not keyboard.shift and host.inputs.is_empty())
	_check_key_positions(keyboard)
	for pair in [[4,0x5b],[16,0x5c],[3,0xa4],[15,0xa5]]:
		host.inputs.clear()
		keyboard._activate(layout.COMMAND+pair[0])
		keyboard._activate(keyboard.KEY+layout.KEYS.find("c"))
		assert(host.inputs == [[id,3,pair[1],1],[id,3,67,1],[id,3,67,0],[id,3,pair[1],0]])
	host.inputs.clear()
	keyboard._activate(layout.RIGHT_SHIFT)
	keyboard._activate(keyboard.KEY+layout.KEYS.find("2"))
	keyboard._activate(layout.CAPS)
	keyboard._activate(keyboard.KEY+layout.KEYS.find("a"))
	keyboard._activate(2)
	keyboard._activate(keyboard.KEY+layout.KEYS.find("a"))
	assert(host.inputs == [[id,3,0xa1,1],[id,3,50,1],[id,3,50,0],[id,3,0xa1,0],
		[id,3,0xa0,1],[id,3,65,1],[id,3,65,0],[id,3,0xa0,0],[id,3,65,1],[id,3,65,0]])
	host.inputs.clear()
	keyboard._activate(layout.COMMAND+4)
	keyboard._activate(layout.RIGHT_SHIFT)
	keyboard._activate(keyboard.KEY+layout.KEYS.find("/"))
	assert(host.inputs == [[id,3,0xa1,1],[id,3,0x5b,1],[id,3,0xbf,1],
		[id,3,0xbf,0],[id,3,0x5b,0],[id,3,0xa1,0]])
	keyboard._activate(9)
	host.settings = ConfigFile.new()
	assert(host.settings.load(host.settings_path)==OK)
	var address: Dictionary = pc.endpoint.duplicate()
	for other in [true,false]:
		pc.endpoint = {"ip":address.ip,"port":address.port+1} if other else address
		pc._controls()
		pc._activate(66)
		assert(keyboard.key_layout.mac == (not other) and not keyboard.key_layout.caps)
		if other: keyboard._activate(9)
	keyboard._activate(layout.WINDOWS)
	assert(not keyboard.key_layout.mac)

func _check_combinations(host, keyboard) -> void:
	var layout = keyboard.key_layout
	var ctrl: int = layout.COMMAND+2
	var c: int = keyboard.KEY+32
	var v: int = keyboard.KEY+33
	var id: int = host.epoch
	assert(not layout.combinations)
	host.inputs.clear()
	keyboard._activate(layout.COMBINATIONS)
	keyboard._activate(ctrl)
	assert(host.inputs.is_empty())
	for key in [c,c,v]:
		var vk := 67 if key == c else 86
		keyboard._activate(key)
		assert(host.inputs == [[id,3,162,1],[id,3,vk,1],[id,3,vk,0],[id,3,162,0]])
		assert(layout.selected == [162])
		host.inputs.clear()
	keyboard._activate(2) # Keep both Ctrl and Shift, including their press order.
	for i in 2:
		keyboard._activate(c)
		assert(host.inputs == [[id,3,160,1],[id,3,162,1],[id,3,67,1],
			[id,3,67,0],[id,3,162,0],[id,3,160,0]])
		host.inputs.clear()
	keyboard._activate(ctrl)
	assert(host.inputs.is_empty() and layout.selected.is_empty() and keyboard.shift)
	keyboard._activate(ctrl)
	keyboard._activate(layout.COMBINATIONS)
	assert(not layout.combinations and layout.selected.is_empty() and not keyboard.shift)
	keyboard._activate(c)
	assert(host.inputs == [[id,3,67,1],[id,3,67,0]])

func _check_gamepad(pc,host) -> void:
	var original: Dictionary = host.data
	assert(pc._buttons.all(func(b): return b.target!=77))
	host.data = {"epoch":host.epoch,"state":"playing","gamepad":PC.Pad.LOCAL}
	pc._poll(20)
	assert(pc._buttons.any(func(b): return b.target==77 and b.enabled))
	pc._activate(77)
	assert(host.inputs.back()==[host.epoch,8,1,0])
	assert(pc.gamepad_forwarding() and pc._mouse_hint()==PC.PAD_WAIT)
	host.inputs.clear()
	pc._send(0,100,200)
	assert(host.inputs.is_empty())
	host.data.gamepad = PC.Pad.WAITING
	pc._poll(21)
	assert(pc.state=="controls")
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(22)
	assert(pc.state=="live" and pc._legend_until>22)
	assert(pc._mouse_hint()==PC.PAD_RETURN)
	var view: MeshInstance3D = pc.screen
	view.pixels = Vector2i(1920,1080)
	view.reset_pose(Transform3D.IDENTITY)
	view.show()
	host.inputs.clear()
	host.stick = Vector2.UP
	for i in 90:
		host.aim(view,Vector2(.2+i*.006,.5))
		pc._point(1.0/90.0)
		if i%10==0:
			for action in ["ax_button","trigger_click","primary_click"]:
				pc.press_action("right_hand",action)
				pc.release_action("right_hand",action)
	for kind in [0,1,2,6]: pc._send(kind,1,1)
	assert(host.inputs.is_empty() and pc._buttons_down.is_empty() and not pc._last.is_finite())
	assert(pc.state=="live")
	host.stick = Vector2.ZERO
	pc._send(5)
	assert(host.inputs==[[host.epoch,5,0,0]])
	pc._controls()
	pc._activate(77)
	assert(host.inputs.back()==[host.epoch,8,0,0])
	pc._live()
	host.data.gamepad = PC.Pad.LOCAL
	pc._poll(23)
	assert(pc.state=="controls")
	assert(not pc.gamepad_forwarding() and pc._mouse_hint()==PC.MOUSE_HINT)
	pc._live()
	host.aim(view,Vector2(.5,.5))
	pc._point(.01)
	assert(host.inputs.back()==[host.epoch,0,15000,15000])
	pc._controls()
	host.rays.clear()
	view.hide()
	host.data.gamepad = PC.Pad.ABSENT
	pc._poll(24)
	assert(pc._buttons.all(func(b): return b.target!=77))
	host.data = original
	host.inputs.clear()

func _check_picture(pc, host) -> void:
	assert(pc._buttons.any(func(b): return b.target == PC.PICTURE_BUTTON and b.enabled))
	var before: Vector2i = pc.screen.pixels
	pc.screen.pixels = Vector2i(1280,720)
	pc._activate(PC.PICTURE_BUTTON)
	assert(pc.state=="settings" and pc.tab==PC.PICTURE_TAB and pc.screen.picture_values.is_empty())
	var select := func(key: String, value: Variant) -> void:
		for b in pc._buttons:
			var item: Dictionary = pc.fields.targets.get(b.target,{})
			if item.get("key")==key and item.get("value")==value:
				assert(b.enabled and pc.fields.action(b.target))
				return
		assert(false, "Missing picture control " + key)
	select.call("picture_quality",true)
	assert(host.settings.get_value("pc","picture_quality") and pc.screen.picture_values.size()==19)
	pc._setting("picture_sharpness",150.0,false)
	assert(pc.screen.picture_values[0]==1.5 and not host.settings.has_section_key("pc","picture_sharpness"))
	pc._setting("picture_sharpness",0.0)
	assert(pc.screen.picture_values.is_empty())
	select.call("picture_upscale",1)
	assert(pc.screen.picture_size(pc.screen.picture_level)==Vector2i(2560,1440))
	assert(pc.screen.picture_values.size()==19 and pc.screen.picture_values[17]==1)
	pc._setting("picture_denoise",3)
	assert(is_equal_approx(pc.screen.picture_values[14],PC.Screen.Video.DENOISE[3].y))
	select.call("picture_upscale",2)
	assert(pc.screen.picture_size(pc.screen.picture_level)==Vector2i(3840,2160))
	for mode in ["4k","depth","matte"]:
		pc.screen.pixels = Vector2i(3840,2160) if mode=="4k" else Vector2i(1280,720)
		pc.screen.layout = 1 if mode=="depth" else 0
		pc.screen.matte = mode=="matte"
		pc.refresh()
		var levels: Array = pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")=="picture_upscale")
		assert(levels.size()==3 and levels.all(func(b): return not b.enabled))
		assert(pc.screen.picture_level==2)
	pc.screen.matte = false
	pc.screen.pixels = before
	select.call("picture_quality",false)
	assert(pc.screen.picture_values.is_empty() and pc.screen.picture_level==0)
	assert(host.settings.get_value("pc","picture_upscale")==2 and not host.settings.has_section_key("video","picture_upscale"))
	pc.ps5 = true
	pc.screen.pixels = Vector2i(1920,1080)
	pc.refresh()
	var ultra: Array = pc._buttons.filter(func(b):
		var field: Dictionary = pc.fields.targets.get(b.target,{})
		return field.get("key")=="picture_upscale" and field.get("value")==2)
	assert(ultra.size()==1 and ultra[0].node.get_child(0).text=="4K")
	select.call("picture_upscale",2)
	assert(pc.picture.picture_quality and pc.screen.picture_level == 2)
	assert(pc.screen.picture_size(2) == Vector2i(3840,2160))
	assert(host.settings.get_value("pc","picture_quality"))
	select.call("picture_quality",false)
	pc.screen.pixels = before
	pc._back()
	pc._activate(75)
	assert(pc.fields.targets.values().any(func(row): return row.get("key")=="ps_trigger_feedback"))
	assert(pc._buttons.any(func(button): return button.target==PC.KEYS_BUTTON))
	pc._setting("ps_trigger_feedback",false)
	assert(not pc.ps_feedback and not host.settings.get_value("ps5","trigger_feedback"))
	assert(not pc.ps_motion.enabled and pc.fields.targets.values().any(func(row): return row.get("key")=="ps_motion"))
	pc._setting("ps_motion","right")
	assert(pc.ps_motion.enabled and host.settings.get_value("ps5","motion")=="right")
	host.inputs.clear()
	pc._setting("ps_motion","pad")
	assert(not pc.ps_motion.enabled and pc.ps_pad_motion and host.settings.get_value("ps5","motion")=="pad","One of them at a time")
	assert(host.inputs.any(func(i): return i.slice(0,4)==[host.epoch,16,1,0]))
	pc._setting("ps_motion","nonsense")
	assert(pc.ps_pad_motion and host.settings.get_value("ps5","motion")=="pad")
	var ways: Array = pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")=="ps_motion")
	assert(ways.size()==3,"All three are on the page, it draws no list to open")
	host.inputs.clear()
	pc._setting("ps_motion","off")
	assert(not pc.ps_motion.enabled and not pc.ps_pad_motion and host.settings.get_value("ps5","motion")=="off")
	assert(host.inputs.any(func(i): return i.slice(0,4)==[host.epoch,16,0,0]))
	pc._setting("ps_trigger_feedback",true)
	pc.ps5 = false
	pc._back()
	assert(pc.state=="controls")

func _check_shadow_lift(pc, host) -> void:
	var tab: int = pc.tab
	var key: String = PC.QiyuController.SHADOW_LIFT_KEY
	var options := func() -> Array: return pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")==key)
	pc._activate(90)
	assert(options.call().is_empty()) # Other headsets do not decode the picture.
	PC.QiyuController.runtime = true
	pc._activate(90)
	assert(options.call().size()==2 and not PC.QiyuController.shadow_lift)
	assert(pc.fields.action(options.call()[1].target))
	assert(PC.QiyuController.shadow_lift and host.settings.get_value("video",key) and not host.settings.has_section_key("pc",key))
	assert(is_equal_approx(PC.QiyuController.display_gamma(),PC.QiyuController.DISPLAY_GAMMA))
	assert(pc.state=="settings" and pc.tab==0 and options.call().size()==2)
	assert(pc.fields.action(options.call()[0].target))
	assert(not PC.QiyuController.shadow_lift and not host.settings.get_value("video",key))
	PC.QiyuController.runtime = false
	host.settings.erase_section_key("video",key)
	pc._activate(90+tab)

func _toggle_stats(pc) -> void:
	var switches: Array = pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")=="show_stats")
	assert(switches.size()==1 and switches[0].node.position.x>0 and switches[0].node.position.y<-.26)
	assert(pc.fields.action(switches[0].target))

func _check_meter(pc) -> void:
	var start := [5,4,1,0,0,1920,1080,60,264,15000,-200,600,-1]
	assert(pc.info.sample(100,start,null))
	assert(pc.info.values.rtt=="—" and not pc.info.values.has("rate"))
	var next := [65,63,1,0,0,1920,1080,60,264,15000,999800,250600,4]
	assert(not pc.info.sample(1099,next,null))
	assert(pc.info.sample(1100,next,null))
	assert(pc.info.values.rate.contains("10.0 Mbps") and pc.info.values.frames=="60.0 / 59.0 fps")
	assert(not pc.info.overlay.contains("RTT") and pc.info.overlay.contains("网络延迟 4 ms"))
	var before = pc._readouts.rate
	pc._refresh_info()
	assert(before == pc._readouts.rate and before.text==pc.info.values.rate)
	assert(pc.info.sample(2100,next,null))
	assert(pc.info.values.peak.contains("10.0 Mbps") and pc.info.values.rate.contains("0 kbps"))
	# Lost packets: of a PS5 only, and of the last second, not of the whole stream.
	assert(not pc.info.values.has("loss") and not PC.Info.rows(1,false).has(PC.Info.LOSS[0]) and PC.Info.rows(1,true).has(PC.Info.LOSS[0]))
	var meter: RefCounted = PC.Info.new()
	var seen := func(now: int, sent: int, lost: int) -> String:
		var stats := next.duplicate()
		stats.resize(23)
		stats.fill(0)
		assert(meter.sample(now,stats+[sent,lost],null))
		return str(meter.values.get("loss",""))
	assert(seen.call(1000,0,0)=="" and seen.call(2000,1000,100)=="10.0 %" and meter.overlay.ends_with("丢包率 10.0 %"))
	assert(seen.call(3000,3000,103)=="0.1 %" and seen.call(4000,3000,103)=="—" and seen.call(5000,4000,103)=="0.0 %")

func _check_selection(host,pc,view) -> void:
	const RIGHT := "right_hand"
	var pose: Transform3D = view.global_transform
	pc._controls()
	var region = pc._buttons.filter(func(b): return b.target==60).front()
	var rect: Rect2 = region.rect
	assert(region.base_color==pc.ACCENT and region.node.get_child(0).text=="选画面")
	pc._activate(60)
	assert(view.crop==PC.Screen.FULL)
	pc._controls()
	assert(pc._buttons.any(func(b): return b.target==60 and b.rect==rect and b.base_color==pc.TILE))
	assert(pc._buttons.all(func(b): return b.target!=61))
	pc._activate(60)
	assert(pc.state=="select" and view.crop==PC.Screen.FULL and not view.outline.visible)
	assert(not pc.device_status and pc._buttons.all(func(b): return b.target != pc.SCENERY))
	pc._back()
	assert(pc.state=="live" and view.crop==PC.Screen.FULL and view.global_transform==pose)
	pc._controls()
	pc._activate(60)
	host.inputs.clear()
	host.aim(view,Vector2(.1,.1))
	pc.press_action(RIGHT,"trigger_click")
	host.aim(view,Vector2(.13,.14))
	pc.release_action(RIGHT,"trigger_click")
	assert(pc._too_small and pc._draft==Rect2() and not view.outline.visible)
	assert(pc._buttons.any(func(b): return b.target==69 and not b.enabled))
	pc._activate(69)
	assert(pc.state=="select")
	host.aim(view,Vector2(.2,.15))
	pc.press_action(RIGHT,"trigger_click")
	host.aim(view,Vector2(1.1,.85))
	pc._point(.01)
	assert(view.outline.visible and view.dot.visible and view._edges[0].mesh.size.x>1.7)
	assert(view._edges[0].material_override.render_priority > PC.Screen.VIDEO_PRIORITY)
	pc.release_action(RIGHT,"trigger_click")
	assert(pc.state=="select" and view.crop==PC.Screen.FULL and view.outline.visible)
	assert(is_equal_approx(pc._draft.end.x,1.0))
	pc.press_action(RIGHT,"ax_button")
	assert(pc.state=="select")
	host.aim(view,Vector2(.8,.75),"left_hand")
	pc.press_action("left_hand","primary_click")
	assert(not pc._first.is_finite())
	pc.press_action("left_hand","trigger_click")
	pc.release_action("left_hand","primary_click")
	assert(pc._first.is_finite())
	host.aim(view,Vector2(.2,.25),"left_hand")
	pc.release_action("left_hand","trigger_click")
	assert(host.inputs.is_empty())
	var apply = pc._buttons.filter(func(b): return b.target==69).front()
	assert(apply.enabled)
	assert(pc.press_pointer(RIGHT,Vector3.ZERO,apply.node.global_position.normalized(),true))
	assert(pc.state=="live" and not pc.visible and not view.outline.visible)
	assert(view.crop.is_equal_approx(Rect2(.2,.25,.6,.5)))
	assert(host.inputs.all(func(input): return input[1] in [5,7,9]))
	assert(host.inputs.back()==[host.epoch,9,1,0])
	pc._controls()
	assert(pc._buttons.any(func(b): return b.target==60 and b.rect==rect and b.base_color==pc.ACCENT))
	assert(pc._buttons.all(func(b): return b.target!=61))
	pc._live()

func _check_stick_keys(host,pc,view) -> void:
	var id: int = host.epoch
	for hand in ["left_hand","right_hand"]:
		host.rays.clear()
		host.aim(view,Vector2(.5,.5),hand)
		pc._live()
		pc._point(.01)
		host.inputs.clear()
		for y in [1,-1]:
			host.stick = Vector2(0,y)
			pc._point(.1)
			assert(host.inputs==[[id,2,y,0]])
			host.inputs.clear()
			host.stick = Vector2.ZERO
			pc._point(.01)
		for mode in ["wheel","arrows"]:
			pc._setting("stick_y",mode)
			for push in [[Vector2.LEFT,0x25],[Vector2.RIGHT,0x27],[Vector2(0,1),0x26],[Vector2(0,-1),0x28]]:
				if mode=="wheel" and push[0].y: continue
				host.stick = Vector2.ZERO
				pc._point(.01)
				host.inputs.clear()
				host.stick = push[0]
				var pair := [[id,3,push[1],1],[id,3,push[1],0]]
				pc._point(.01,1000)
				pc._point(.01,1000+PC.KEY_DELAY_MS-1)
				assert(host.inputs==pair)
				pc._point(.01,1000+PC.KEY_DELAY_MS)
				pc._point(.01,1001+PC.KEY_DELAY_MS)
				pc._point(.01,1000+PC.KEY_DELAY_MS+PC.KEY_REPEAT_MS)
				assert(host.inputs==pair+pair+pair)
				host.stick = -host.stick
				pc._point(.01,3000)
				assert(host.inputs.size()==6) # Changing keys requires neutral.
			host.stick = Vector2.ZERO
			pc._point(.01)
			host.inputs.clear()
			host.stick = Vector2(.7,.7)
			pc._point(.2)
			assert(host.inputs.is_empty())
			host.stick = Vector2.ZERO
			pc._point(.01)
			pc.press_action(hand,"primary_click")
			pc.release_action(hand,"primary_click")
			assert(host.inputs==[[id,3,32,1],[id,3,32,0]])
		pc._setting("stick_y","wheel")
		pc._point(.01)
		host.stick = Vector2.RIGHT
		pc._point(.01)
		pc._controls()
		host.inputs.clear()
		pc.press_action(hand,"primary_click")
		assert(host.inputs.is_empty())
		pc._live()
		pc._point(.01)
		host.aim(view,Vector2(1.2,.5),hand)
		pc._point(.01)
		pc.press_action(hand,"primary_click")
		host.aim(view,Vector2(.5,.5),hand)
		pc._point(.01)
		assert(host.inputs.all(func(e): return e[1] not in [2,3]))
		host.stick = Vector2.ZERO
		pc._point(.01)
		for action in ["trigger_click","grip_click"]:
			pc.press_action(hand,action)
			pc.press_action(hand,"primary_click")
			host.stick = Vector2.RIGHT
			pc._point(.01)
			pc.release_action(hand,"primary_click")
			pc.release_action(hand,action)
			pc._point(.01)
			host.stick = Vector2.ZERO
			pc._point(.01)
			assert(host.inputs.all(func(e): return e[1] not in [2,3]))
	host.rays.clear()
	pc._live()

func _check_mouse(host,pc,view) -> void:
	view.layout = 1
	for hand in ["left_hand","right_hand"]:
		host.rays.clear()
		pc._release_all()
		host.inputs.clear()
		host.aim(view,Vector2(.5,.5),hand)
		pc._point(.01)
		assert(host.inputs.back()==[host.epoch,0,15000,15000])
		host.aim(view,Vector2(.506,.5),hand)
		pc.press_action(hand,"trigger_click")
		assert(host.inputs.size()==2 and host.inputs.back()==[host.epoch,1,1,1])
		pc._point(.01)
		pc.release_action(hand,"trigger_click")
		assert(host.inputs.size()==3 and host.inputs.back()==[host.epoch,1,1,0])
		pc.press_action(hand,"trigger_click")
		host.aim(view,Vector2(.75,.5),hand)
		pc._point(.01,pc._pressed_ms+110)
		assert(host.inputs.back()==[host.epoch,1,1,1] and not view.dot.visible)
		pc._point(.01,pc._pressed_ms+170)
		assert(host.inputs.back()==[host.epoch,0,19500,15000])
		pc.release_action(hand,"trigger_click")
		pc.press_action(hand,"trigger_click")
		host.aim(view,Vector2(.45,.5),hand)
		pc._point(.01,pc._pressed_ms+225)
		pc.release_action(hand,"trigger_click")
		assert(host.inputs[-2]==[host.epoch,1,1,1] and host.inputs[-1]==[host.epoch,1,1,0])
		pc.press_action(hand,"trigger_click")
		host.aim(view,Vector2(.79,.5),hand)
		pc.release_action(hand,"trigger_click")
		assert(host.inputs[-2]==[host.epoch,1,1,1] and host.inputs[-1]==[host.epoch,1,1,0])
		pc.press_action(hand,"ax_button")
		assert(host.inputs.back()==[host.epoch,1,3,1])
		pc.release_action(hand,"ax_button")
		assert(host.inputs.back()==[host.epoch,1,3,0])
		pc.press_action(hand,"by_button")
		assert(pc.state=="controls" and view.help.text.is_empty())
		pc.press_action(hand,"by_button")
		assert(pc.state=="live" and view.help.text.is_empty())
	pc._controls()
	assert(pc._buttons.any(func(b): return b.target==66 and b.enabled))
	view.layout = 0

func _check_double_click(host,pc,view) -> void:
	var centre := Vector2(.5,.5)
	for hand in ["left_hand","right_hand"]:
		for left in ["trigger_click","ax_button"]:
			var right := "ax_button" if left=="trigger_click" else "trigger_click"
			pc._setting("mouse_left",left)
			pc._live()
			host.rays.clear()
			host.aim(view,centre,hand)
			pc._point(.01)
			host.inputs.clear()
			pc.press_action(hand,left)
			assert(host.inputs==[[host.epoch,1,1,1]]) # No delay for single clicks.
			pc.release_action(hand,left)
			host.aim(view,centre+Vector2(.006,.001),hand)
			pc._point(.01,pc._pressed_ms+467)
			assert(pc._near_click(centre,pc._pressed_ms+467) and not pc._near_click(centre,pc._pressed_ms+468))
			pc.press_action(hand,left)
			pc.release_action(hand,left)
			assert(host.inputs==[[host.epoch,1,1,1],[host.epoch,1,1,0],[host.epoch,1,1,1],[host.epoch,1,1,0]])
			# A distinct target wins even during the original 100 ms release guard.
			host.aim(view,Vector2(.52,.5),hand)
			pc.press_action(hand,left)
			assert(host.inputs[-2][1]==0 and host.inputs[-2][2]>15000)
			pc.release_action(hand,left)
			pc.press_action(hand,right)
			pc.release_action(hand,right)
			assert(host.inputs[-2]==[host.epoch,1,3,1] and host.inputs.back()==[host.epoch,1,3,0])
			assert(pc._repeat_until==0)
			pc.press_action(hand,left)
			host.aim(view,Vector2(.76,.5),hand)
			pc._point(.01,pc._pressed_ms+100)
			pc._point(.01,pc._pressed_ms+180)
			pc.release_action(hand,left)
			assert(host.inputs[-2][1]==0 and host.inputs.back()==[host.epoch,1,1,0] and pc._repeat_until==0)
			pc.press_action(hand,left)
			pc.release_action(hand,left)
			host.aim(view,Vector2(.765,.5),hand)
			pc._point(.01,pc._pressed_ms+468)
			assert(host.inputs.back()[1]==0 and pc._repeat_until==0)
			pc._controls()

func _check_keyboard_desktop(host,pc,view) -> void:
	pc._poll_due = Time.get_ticks_msec() + 60000
	view.desktop = TestLayer.new()
	pc._setting("stick_y","wheel")
	for hand in ["right_hand","left_hand"]:
		host.rays.clear()
		var left := "trigger_click" if hand == "right_hand" else "ax_button"
		pc._setting("mouse_left",left)
		pc._live()
		pc._open_keyboard()
		var keyboard := PC.ChineseInput.popup
		keyboard.global_position = Vector3(0,2,-1)
		host.inputs.clear()
		host.aim(view,Vector2(.5,.5),hand)
		pc.tick(.01)
		assert(host.inputs.size()==1 and host.inputs[0][1]==0)
		host.stick = Vector2(0,-1)
		pc.tick(.1)
		host.stick = Vector2.ZERO
		assert(host.inputs.back()==[host.epoch,2,-1,0])
		pc.press_action(hand,"primary_click")
		pc.release_action(hand,"primary_click")
		assert(host.inputs.slice(-2)==[[host.epoch,3,32,1],[host.epoch,3,32,0]])
		var right := "ax_button" if left == "trigger_click" else "trigger_click"
		pc.press_action(hand,right)
		pc.release_action(hand,right)
		assert(host.inputs.slice(-2)==[[host.epoch,1,3,1],[host.epoch,1,3,0]])
		pc.press_action(hand,left)
		assert(host.inputs.back()==[host.epoch,1,1,1])
		# Finish a desktop drag over the keyboard without typing or losing mouse-up.
		keyboard.global_position = Vector3(0,0,-1)
		var key: Node3D = keyboard._buttons.filter(func(b): return b.target==keyboard.KEY+22).front().node
		host.rays[hand] = [Vector3.ZERO,key.global_position.normalized()]
		assert(view.hit(host._ray(hand)).is_finite())
		pc._pressed_ms -= 500
		pc.tick(.01)
		pc._outside_ms -= 500
		pc.tick(.01)
		assert(host.inputs.back()[1]==0)
		pc.release_action(hand,left)
		assert(host.inputs.back()==[host.epoch,1,1,0] and pc._buttons_down.is_empty())
		host.inputs.clear()
		pc.tick(.01)
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(host.inputs==[[host.epoch,3,68,1],[host.epoch,3,68,0]])
		assert(pc.state=="keyboard" and not pc._devices_remote)
		keyboard.global_position.y = 2
		host.inputs.clear()
		pc._mouse_paused = true
		pc.tick(.01)
		pc.press_action(hand,left)
		pc.release_action(hand,left)
		assert(host.inputs.is_empty())
		pc._mouse_paused = false
		pc._back()
		assert(pc.state=="live" and pc._devices_remote)
	view.desktop = null
	pc._poll_due = 0
	host.rays.clear()

## A computer's stream on a headset: mouse, VR controllers or a gamepad, one at a time.
class HeadsetPlugin extends RefCounted:
	var java := ["pc_command","ps5_xr","ps5_triggers","ps5_rumble"]
	func has_java_method(method: String) -> bool: return method in java
	func pc_command(_operation: String, _args: String) -> int: return 1
	func pc_status() -> String: return "{}"
	func pc_input(_id: int, _kind: int, _x: int, _y: int, _text: String) -> void: pass

func _check_pc_players(host,pc,view) -> void:
	var original: Dictionary = host.data
	var target := func(id: int) -> Array: return pc._buttons.filter(func(b): return b.target==id)
	var says := func(text: String) -> bool:
		return pc.find_children("*","Label3D",true,false).any(func(l): return not l.is_queued_for_deletion() and l.text.contains(text))
	var sent := func() -> Array: return host.inputs.filter(func(e): return e[1] in [0,1,2,6,8,13,14])
	host.data = {"epoch":host.epoch,"state":"playing","gamepad":PC.Pad.ABSENT}
	pc._pad = PC.Pad.ABSENT
	# Only a headset can play this way. The same page on a computer keeps its one gamepad button.
	pc._controls()
	assert(not pc.players_offered and target.call(pc.PLAYER_BUTTON).is_empty() and is_equal_approx(pc._backdrop.mesh.size.y,.748))
	var probe := PC.new()
	host.add_child(probe)
	for java in [["pc_command"],["pc_command","ps5_xr"]]:
		var plugin := HeadsetPlugin.new()
		plugin.java = java
		probe.begin(plugin,false)
		assert(probe.players_offered == (java.size() == 2) and probe.ps_player == PC.Player.NONE and probe.ps_triggers.pc)
		probe.begin(plugin,false,null,true)
		assert(probe.players_offered and not probe.ps_triggers.pc,"A PS5 always has the choice")
	probe.screen.queue_free()
	probe.queue_free()
	pc._takes_vr = true
	host.settings.set_value("pc","controller_map_shown",false)
	pc.refresh()
	var names: Array = range(3).map(func(i): return target.call(pc.PLAYER_BUTTON+i)[0].node.get_child(0).text)
	assert(names == ["Mouse","VR controllers","External gamepad"].map(func(n): return pc.I18n.t(n)))
	assert(target.call(77).is_empty() and pc.ps_player == PC.Player.NONE)
	for i in pc._buttons.size():
		for j in i: assert(not pc._buttons[i].rect.grow(-.001).intersects(pc._buttons[j].rect),"Buttons overlap: %d %d" % [pc._buttons[i].target,pc._buttons[j].target])
		assert(Rect2(Vector2.ONE*-.5*pc._backdrop.mesh.size,pc._backdrop.mesh.size).encloses(pc._buttons[i].rect) or pc._buttons[i].target < 0,"%d leaves the panel" % pc._buttons[i].target)
	# The mouse is what it always was.
	host.inputs.clear()
	pc._live()
	host.aim(view,Vector2(.4,.5))
	pc._point(.01)
	assert(host.inputs.back()==[host.epoch,0,13200,15000]) # a cropped picture
	pc._controls()
	# The first choice of the VR controllers shows where the other keys are, with an Xbox gamepad.
	host.inputs.clear()
	pc._activate(pc.PLAYER_BUTTON+PC.Player.VR)
	assert(sent.call()==[[host.epoch,14,1,0]] and pc.ps_vr_remote,"The gamepad is plugged in")
	assert(pc.state=="settings" and pc.tab==pc.KEYS_TAB and host.settings.get_value("pc","controller_map_shown"))
	assert(says.call("LT") and says.call("RB") and says.call("Start") and not says.call("L2"))
	_check_map_labels(pc,24)
	# Another layout shows on the page, in the hint and in what is sent, and is this page's own.
	var ps_layout: Variant = host.settings.get_value("ps5","face_layout",0)
	pc._activate(pc.LAYOUT_BUTTON+2)
	assert(host.settings.get_value("pc","face_layout")==2 and host.settings.get_value("ps5","face_layout",0)==ps_layout)
	assert(pc._stream_hint().begins_with("A→X   B→Y   X→A   Y→B   ·"),pc._stream_hint())
	pc._activate(pc.LAYOUT_BUTTON)
	for language in pc.I18n.ids():
		pc.I18n.use(language)
		var line: String = pc._stream_hint()
		assert(line.contains("LB/RB") and line.contains("LT/RT") and not line.contains("×") and not line.contains("L2"),line)
	pc.I18n.use("zh")
	pc._activate(pc.CLOSE)
	assert(pc.state=="live" and pc.ps_vr_remote,"Continue goes straight to the game")
	# In the game neither a ray nor a key of a VR controller moves or clicks the mouse.
	host.inputs.clear()
	host.stick = Vector2.UP
	for i in 30:
		host.aim(view,Vector2(.2+i*.01,.5))
		pc._point(1.0/90.0)
		for hand in ["left_hand","right_hand"]:
			for action in ["ax_button","by_button","trigger_click","grip_click","primary_click"]:
				pc.press_action(hand,action)
				pc.release_action(hand,action)
	host.stick = Vector2.ZERO
	assert(sent.call().is_empty() and pc.state=="live" and pc._buttons_down.is_empty() and pc._grip.capture.is_empty())
	# A mouse connected to the headset still works, and so does the keyboard.
	pc._send(10,3,4)
	pc._tap_key(0x41)
	assert(host.inputs.slice(-3)==[[host.epoch,10,3,4],[host.epoch,3,0x41,1],[host.epoch,3,0x41,0]])
	# The row under the picture: D-pad, Menu, Back, Xbox, Start, keyboard.
	var row: Node3D = view.menu_shortcut
	for hand in ["right_hand","left_hand"]:
		host.rays.clear()
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		pc._point(.01)
		assert(row.visible and row._buttons.map(func(b): return b.target) == [row.MENU,row.KEYBOARD,row.LEFT,row.UP,row.DOWN,row.RIGHT,row.CREATE,row.PS,row.OPTIONS])
		var order: Array = row._buttons.duplicate()
		order.sort_custom(func(a,b): return a.node.position.x < b.node.position.x)
		assert(order.map(func(b): return b.target) == [row.LEFT,row.UP,row.DOWN,row.RIGHT,row.MENU,row.CREATE,row.PS,row.OPTIONS,row.KEYBOARD])
		for i in 8: assert(not order[i].rect.grow(-.001).intersects(order[i+1].rect))
		# Bits of the flags in Limelight.h.
		for key in [[row.UP,0],[row.DOWN,1],[row.LEFT,2],[row.RIGHT,3],[row.OPTIONS,4],[row.CREATE,5],[row.PS,10]]:
			var face: Node3D = row._buttons.filter(func(b): return b.target==key[0])[0].node
			host.rays[hand] = [Vector3.ZERO,face.global_position.normalized()]
			pc._point(.01)
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			pc.release_action(hand,"trigger_click")
			assert(pc.state=="live" and host.inputs==[[host.epoch,13,key[1],1],[host.epoch,13,key[1],0]],"One key and nothing else")
	host.rays.clear()
	# The panel holds the game back but leaves the gamepad plugged in, and offers the vibration switch.
	host.inputs.clear()
	pc.press_action("left_hand","menu_button")
	assert(pc.state=="controls" and pc.ps_vr_remote and sent.call().is_empty())
	assert(not target.call(78)[0].enabled and target.call(pc.KEYS_BUTTON).size()==1)
	pc._activate(75)
	assert(pc.tab==0 and says.call(pc.I18n.t("VR controller vibration")) and not says.call(pc.I18n.t("Left mouse button")))
	pc._setting("ps_trigger_feedback",false)
	assert(not pc.ps_feedback and host.settings.get_value("pc","trigger_feedback")==false and host.settings.get_value("ps5","trigger_feedback",true))
	pc._setting("ps_trigger_feedback",true)
	pc._back()
	# A gamepad instead: the VR one is unplugged first, and the new one may arrive later.
	host.inputs.clear()
	pc._activate(pc.PLAYER_BUTTON+PC.Player.PAD)
	assert(sent.call()==[[host.epoch,14,0,0]] and pc.ps_player==PC.Player.PAD)
	assert(says.call(pc.I18n.t("Connect a gamepad to this headset by Bluetooth or USB")))
	host.data.gamepad = PC.Pad.LOCAL
	pc._poll(40)
	assert(sent.call()==[[host.epoch,14,0,0],[host.epoch,8,1,0]])
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(41)
	assert(pc.state=="live")
	host.aim_local(view,view.position_at(Vector2(.5,1.04)),"right_hand")
	pc._point(.01)
	assert(row._buttons.map(func(b): return b.target) == [row.MENU,row.KEYBOARD],"A real gamepad has all of them")
	host.rays.clear()
	# L3 + R3 gives it back to the headset, and the mouse is there again.
	host.data.gamepad = PC.Pad.LOCAL
	pc._poll(42)
	assert(pc.state=="controls" and pc.ps_player==PC.Player.NONE)
	pc._poll(43)
	assert(pc.ps_player==PC.Player.NONE and not pc.gamepad_forwarding(),"It is not taken again at once")
	# From the gamepad straight to the VR controllers and back to the mouse.
	pc._activate(pc.PLAYER_BUTTON+PC.Player.PAD)
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(44)
	pc._controls()
	host.inputs.clear()
	pc._activate(pc.PLAYER_BUTTON+PC.Player.VR)
	assert(sent.call()==[[host.epoch,8,0,0],[host.epoch,14,1,0]] and pc.state=="controls","One gamepad at a time, and the map only once")
	host.data.gamepad = PC.Pad.LOCAL
	pc._poll(45)
	assert(pc.ps_vr_remote)
	pc._mouse_paused = true
	host.inputs.clear()
	pc._activate(pc.PLAYER_BUTTON)
	assert(sent.call()==[[host.epoch,14,0,0]] and not pc._mouse_paused and pc._mouse_hint()==PC.MOUSE_HINT)
	pc._live()
	host.aim(view,Vector2(.5,.5))
	pc._point(.01)
	assert(host.inputs.back()==[host.epoch,0,15000,15000])
	host.rays.clear()
	pc._controls()
	pc._takes_vr = false
	pc._pad = PC.Pad.ABSENT
	pc._live()
	host.data = original
	host.inputs.clear()

class TriggerRig extends Node:
	var left_controller := XRController3D.new()
	var right_controller := XRController3D.new()
	var hand_lock = null
	var pads := []
	# A headset answers from this list only. Object.has_method knows nothing about Java methods,
	# so a caller that asks has_method finds these functions here and none on a real device.
	var java := []
	func has_java_method(method: String) -> bool: return method in java
	func ps5_xr(token: int, buttons: int, lx: int, ly: int, rx: int, ry: int) -> void:
		pads.append([token,buttons,lx,ly,rx,ry])
	var pairs := []
	var pointing := false
	var focused := true
	func _controller_allowed(_hand): return focused
	func _gripless(_hand): return pointing
	var motors := 0
	var asked := 0
	func ps5_rumble(token: int) -> int:
		assert(token==5)
		asked += 1
		return motors
	func ps5_triggers(token: int, l2: int, r2: int) -> PackedByteArray:
		pairs.append([token,l2,r2])
		return PackedByteArray()

func _check_vr_triggers(triggers: RefCounted) -> void:
	triggers.pc = false
	var rig := TriggerRig.new()
	root.add_child(rig)
	var trackers := []
	for i in 2:
		var tracker := XRControllerTracker.new()
		tracker.name = "left_hand" if not i else "right_hand"
		tracker.set_pose("aim",Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		tracker.set_input("trigger",.8)
		trackers.append(tracker)
		XRServer.add_tracker(tracker)
		var device: XRController3D = rig.left_controller if i == 0 else rig.right_controller
		device.tracker = tracker.name
		device.pose = "aim"
		rig.add_child(device)
		tracker.set_pose("aim",Transform3D(Basis.IDENTITY,Vector3(0,0,-.1)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	# Let go first: anything held on entry is ignored, which would hide a wrong check.
	for held in [false,true]:
		for t in trackers:
			t.set_input("ax_button",held)
			t.set_input("trigger",.8 if held else 0.0)
		triggers.update(rig,rig,5,1,0)
	triggers.reset(rig,5)
	assert(rig.pairs.is_empty() and rig.pads.is_empty(),"Ask the plugin's Java method list, not Object.has_method")
	for t in trackers: t.set_input("ax_button",false)
	rig.java = ["ps5_xr","ps5_triggers"]
	var sent: int = triggers.changes
	triggers.update(rig,rig,5,1,0)
	assert(rig.pairs.is_empty(),"Enter live with a held trigger")
	for t in trackers: t.set_input("trigger",0.0)
	triggers.update(rig,rig,5,2,0)
	for t in trackers:
		for key in ["ax_button","by_button","grip_click","primary_click"]: t.set_input(key,true)
	trackers[0].set_input("primary",Vector2.LEFT)
	trackers[1].set_input("primary",Vector2.UP)
	triggers.update(rig,rig,5,2,0)
	assert(rig.pads.back()==[5,0xf0f,-32767,0,0,-32767],"Quest face buttons, grip, stick clicks and separate axes")
	assert(triggers.changes==sent+rig.pads.size(),"Diagnostics count what reached the plugin")
	for t in trackers:
		for key in ["ax_button","by_button","grip_click","primary_click"]: t.set_input(key,false)
		t.set_input("primary",Vector2(.05,.03))
	triggers.update(rig,rig,5,2,0)
	assert(rig.pads.back()==[5,0,0,0,0,0],"Release all and dead zone")
	for side in 2:
		for index in 4:
			var action := ["ax_button","by_button","grip_click","primary_click"][index] as String
			trackers[side].set_input(action,true)
			triggers.update(rig,rig,5,2,0)
			assert(rig.pads.back()[1]==[[4,8,256,1024],[1,2,512,2048]][side][index])
			trackers[side].set_input(action,false)
			triggers.update(rig,rig,5,2,0)
	# The other two layouts: A, B, X, Y. Every symbol stays within reach once, whichever is chosen.
	for entry in [[1,[1,4,2,8]],[2,[4,8,1,2]],[0,[1,2,4,8]]]:
		triggers.layout = entry[0]
		for i in 4:
			var tracker: XRControllerTracker = trackers[1 if i < 2 else 0]
			var action: String = ["ax_button","by_button"][i%2]
			tracker.set_input(action,true)
			triggers.update(rig,rig,5,2,0)
			assert(rig.pads.back()[1]==entry[1][i],"Layout %d key %d" % [entry[0],i])
			tracker.set_input(action,false)
			triggers.update(rig,rig,5,2,0)
	_check_auto_run(rig,trackers,triggers)
	trackers[0].set_input("trigger",.5)
	trackers[1].set_input("trigger",1.0)
	triggers.update(rig,rig,5,3,0)
	assert(rig.pairs==[[5,128,255]],"Both independent triggers")
	# What the motion sensors are read from, in the same frame.
	assert(triggers.playing==[true,true] and rig.right_controller.get_pose() is XRPose)
	assert(rig.right_controller.get_pose().transform.origin.is_equal_approx(Vector3(0,0,-.1)))
	trackers[0].set_input("trigger",0.0)
	triggers.update(rig,rig,5,4,0)
	assert(rig.pairs.back()==[5,0,255])
	rig.pointing = true
	triggers.update(rig,rig,5,5,0)
	assert(rig.pairs.back()==[5,0,0],"Hand tracking takeover releases both triggers")
	assert(triggers.playing==[false,false])
	rig.pointing = false
	triggers.update(rig,rig,5,6,0)
	assert(rig.pairs.size()==3,"Held trigger cannot retrigger on tracking recovery")
	trackers[1].set_input("trigger",0.0)
	triggers.update(rig,rig,5,7,0)
	trackers[1].set_input("trigger",1.0)
	triggers.update(rig,rig,5,8,0)
	assert(rig.pairs.back()==[5,0,255])
	# Pulling the trigger on a key under the picture must not fire in the game as well.
	trackers[1].set_input("trigger",0.0)
	triggers.update(rig,rig,5,9,0)
	var pairs: int = rig.pairs.size()
	triggers.pointing[1] = true
	triggers.update(rig,rig,5,10,0)
	trackers[1].set_input("trigger",1.0)
	triggers.update(rig,rig,5,11,0)
	triggers.pointing[1] = false
	triggers.update(rig,rig,5,12,0)
	assert(rig.pairs.size()==pairs,"The pull belongs to the key until it is let go")
	trackers[1].set_input("trigger",0.0)
	triggers.update(rig,rig,5,13,0)
	trackers[1].set_input("trigger",1.0)
	triggers.pointing[1] = true
	triggers.update(rig,rig,5,14,0)
	assert(rig.pairs.size()==pairs)
	triggers.pointing[1] = false
	trackers[1].set_input("trigger",0.0)
	triggers.update(rig,rig,5,15,0)
	trackers[1].set_input("trigger",1.0)
	triggers.update(rig,rig,5,16,0)
	assert(rig.pairs.back()==[5,0,255])
	# Vibration: only with the setting on, only a few times a second, and both hands feel one motor.
	rig.java.append("ps5_rumble")
	rig.motors = 255 << 8
	triggers.update(rig,rig,5,100,0.0)
	assert(rig.asked==0)
	triggers.update(rig,rig,5,200,1.0)
	triggers.update(rig,rig,5,210,1.0)
	assert(rig.asked==1)
	triggers.update(rig,rig,5,250,1.0)
	assert(rig.asked==2)
	assert(triggers.rumble_strength(0,0)==0.0 and is_equal_approx(triggers.rumble_strength(255<<8,0),1.0))
	assert(triggers.rumble_strength(255<<8,1)>.5 and triggers.rumble_strength(255<<8,1)<1.0 and triggers.rumble_strength(40,1)>.2)
	# A game made for the PS5 plays a wave in each grip: the other hand stays still.
	var wave: int = triggers.WAVE
	assert(triggers.rumble_strength(wave|255<<8,1)==0.0 and triggers.rumble_strength(wave|40,0)==0.0)
	assert(is_equal_approx(triggers.rumble_strength(wave|255<<8,0),1.0) and triggers.rumble_strength(wave|40,1)>.2)
	assert(triggers.rumble_strength(wave,0)==0.0 and triggers.rumble_strength(wave,1)==0.0)
	triggers.reset(rig,5)
	assert(rig.pairs.back()==[5,0,0],"Release on menu entry")
	# A computer sees an Xbox gamepad: the flags of Limelight.h, the same letters, up is up.
	for t in trackers: t.set_input("trigger",0.0)
	triggers.pc = true
	triggers.update(rig,rig,5,300,0)
	for side in 2:
		for index in 4:
			var action := ["ax_button","by_button","grip_click","primary_click"][index] as String
			trackers[side].set_input(action,true)
			triggers.update(rig,rig,5,301,0)
			assert(rig.pads.back()[1]==[[0x4000,0x8000,0x100,0x40],[0x1000,0x2000,0x200,0x80]][side][index])
			trackers[side].set_input(action,false)
			triggers.update(rig,rig,5,302,0)
	triggers.layout = 1
	trackers[1].set_input("by_button",true)
	triggers.update(rig,rig,5,303,0)
	assert(rig.pads.back()[1]==0x4000,"B gives X in the second layout")
	trackers[1].set_input("by_button",false)
	triggers.layout = 0
	trackers[0].set_input("primary",Vector2(0,1)) # OpenXR's up
	triggers.update(rig,rig,5,304,0)
	assert(rig.pads.back()==[5,0,0,32767,0,0])
	trackers[0].set_input("primary",Vector2.ZERO)
	triggers.update(rig,rig,5,305,0)
	triggers.reset(rig,5)
	for t in trackers: XRServer.remove_tracker(t)
	rig.queue_free()

class MotionRig extends RefCounted:
	var java := ["ps5_motion"]
	var sent := []
	var asked := 0
	func has_java_method(method: String) -> bool: return method in java
	func ps5_motion(token: int, numbers: PackedFloat32Array) -> int:
		assert(token==5 and numbers.size() in [0,10])
		sent.append(numbers)
		return asked
	func turn() -> Vector3: return Vector3(sent.back()[0],sent.back()[1],sent.back()[2])
	func pull() -> Vector3: return Vector3(sent.back()[3],sent.back()[4],sent.back()[5])
	func lying() -> Quaternion: return Quaternion(sent.back()[6],sent.back()[7],sent.back()[8],sent.back()[9])

## The right controller as the motion sensors of a DualSense.
func _check_motion() -> void:
	var motion: RefCounted = load("res://scripts/toolbox/ps5_motion.gd").new()
	var rig := MotionRig.new()
	var hand := XRControllerTracker.new()
	const STEP := .0125
	var held := func(turned: Basis, place := Vector3.ZERO, spin := Vector3.ZERO, speed := Vector3.ZERO, on_key := false) -> void:
		hand.set_pose("aim",Transform3D(turned,place),speed,spin,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		motion.update(rig,5,hand.get_pose("aim"),on_key,STEP)
	held.call(Basis.IDENTITY)
	motion.reset(rig,5)
	assert(rig.sent.is_empty(),"Off: the console hears nothing new")
	motion.enabled = true
	motion.update(rig,5,null,false,STEP)
	assert(rig.sent.is_empty(),"No hand yet")
	# Facing left and leaning up a little as the game resumes: that is level, straight ahead.
	var start := Basis(Vector3.UP,.7) * Basis(Vector3.RIGHT,.4)
	held.call(start)
	assert(rig.turn().is_zero_approx() and rig.pull().is_equal_approx(Vector3.UP) and rig.lying().is_equal_approx(Quaternion.IDENTITY))
	assert(motion.centred==1)
	# Lean the right side down by a quarter turn: gravity now comes from the pad's left.
	var ahead := Basis(Vector3.UP,.7) * Vector3.FORWARD
	held.call(Basis(ahead,PI/2)*start,Vector3.ZERO,ahead*2.0)
	assert(rig.pull().is_equal_approx(Vector3.LEFT),str(rig.pull()))
	assert(rig.turn().is_equal_approx(Vector3(0,0,-2)),"Turning is told in the pad's own axes")
	assert(absf(rig.lying().get_angle()-PI/2)<.001 and rig.lying().get_axis().is_equal_approx(Vector3.FORWARD))
	# Turning right in place is a turn about the pad's up, whichever way it leaned at the start.
	held.call(Basis(Vector3.UP,-.2)*start,Vector3.ZERO,Vector3.DOWN*3.0)
	assert(rig.turn().is_equal_approx(Vector3(0,-3,0)) and rig.pull().is_equal_approx(Vector3.UP))
	# A headset that gives no speeds: the way covered tells the same.
	held.call(Basis(Vector3.UP,-.2-3.0*STEP)*start)
	assert(rig.turn().distance_to(Vector3(0,-3,0))<.01,str(rig.turn()))
	# A shake: rising ever faster reads as many times the pull at rest. At an even speed it is over.
	var peak := 0.0
	for i in 8:
		held.call(start,Vector3.UP*.1*i,Vector3.ZERO,Vector3.UP*1.2*i)
		peak = maxf(peak,rig.pull().y)
	assert(peak>8.0,str(peak))
	for i in 12: held.call(start,Vector3.UP,Vector3(.001,0,0),Vector3.UP*8.4)
	assert(rig.pull().distance_to(Vector3.UP)<.01)
	# Pointing at a key under the picture holds the pad still. A fast swing across the keys does not.
	var before: Quaternion = rig.lying()
	held.call(Basis(Vector3.RIGHT,-.3)*start,Vector3.UP,Vector3.LEFT*4.0,Vector3.ZERO,true)
	assert(not rig.lying().is_equal_approx(before) and rig.turn().length()>3.9)
	before = rig.lying()
	held.call(Basis(Vector3.RIGHT,-.35)*start,Vector3.UP,Vector3.LEFT*.5,Vector3.ZERO,true)
	held.call(Basis(Vector3.RIGHT,-.4)*start,Vector3.UP,Vector3.LEFT*3.0,Vector3.ZERO,true)
	assert(rig.lying().is_equal_approx(before) and rig.turn().is_zero_approx())
	assert(is_equal_approx(rig.pull().length(),1.0),"Still, but gravity stays")
	held.call(Basis(Vector3.RIGHT,-.4)*start,Vector3.UP,Vector3(.001,0,0))
	assert(not rig.lying().is_equal_approx(before) and motion.centred==1,"Leaving the key is no new middle")
	# Lost for a moment: still. Back: the same middle.
	motion.update(rig,5,null,false,STEP)
	assert(rig.turn().is_zero_approx())
	# The game takes the way the pad is held now as its middle, even upside down.
	var over := Basis(Vector3.RIGHT,2.8)
	held.call(over)
	assert(rig.pull().y<0.0)
	rig.asked += 1
	held.call(over)
	held.call(over)
	assert(rig.lying().is_equal_approx(Quaternion.IDENTITY) and rig.pull().is_equal_approx(Vector3.UP) and motion.centred==2)
	held.call(over)
	assert(motion.centred==2,"Once for each request")
	# The menu: a pad lying still. Afterwards the way it is held is the new middle.
	motion.reset(rig,5)
	assert(rig.sent.back().is_empty())
	var count: int = rig.sent.size()
	motion.reset(rig,5)
	assert(rig.sent.size()==count)
	held.call(start)
	assert(rig.lying().is_equal_approx(Quaternion.IDENTITY) and motion.centred==3)
	# Resumed with the hand hanging down: that is no level, so gravity stays where it is.
	motion.reset(rig,5)
	held.call(Basis(Vector3.RIGHT,-1.3))
	assert(rig.pull().distance_to(Vector3.UP)>.9 and absf(rig.lying().get_angle()-1.3)<.001)
	# Straight up and straight down still have a heading.
	for lean in [PI/2,-PI/2]:
		assert(motion.heading(Quaternion(Vector3.UP,1.0)*Quaternion(Vector3.RIGHT,lean)).angle_to(Quaternion(Vector3.UP,1.0))<.01)
	# An older plugin, or a session that ended.
	count = rig.sent.size()
	motion.update(rig,-1,hand.get_pose("aim"),false,STEP)
	rig.java = []
	motion.update(rig,5,hand.get_pose("aim"),false,STEP)
	motion.reset(rig,5)
	assert(rig.sent.size()==count)

## "No controller", "VR controllers" and "Gamepad" exclude each other; a gamepad may arrive later.
func _check_ps5_gamepad(host,pc) -> void:
	host.settings.set_value("ps5","controller_map_shown",true)
	var original: Dictionary = host.data
	var says := func(text: String) -> bool:
		return pc.find_children("*","Label3D",true,false).any(func(l): return not l.is_queued_for_deletion() and l.text == PC.I18n.t(text))
	var sent := func() -> Array: return host.inputs.filter(func(e): return e[1] == 8)
	assert([438,439,440].all(func(t): return pc._buttons.any(func(b): return b.target==t and b.enabled)))
	assert(pc._buttons.all(func(b): return b.target!=77) and says.call(PC.PS_OWN_PAD))
	host.inputs.clear()
	pc._activate(440)
	assert(pc.ps_player==PC.Player.PAD and sent.call().is_empty() and says.call("Connect a gamepad to this headset by Bluetooth or USB"),"No gamepad yet: say how to connect it")
	host.data = {"epoch":host.epoch,"state":"playing","gamepad":PC.Pad.LOCAL}
	pc._poll(40)
	assert(sent.call()==[[host.epoch,8,1,0]] and pc.gamepad_forwarding(),"It takes over as soon as it is there")
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(41)
	assert(pc.state=="live")
	# The headset's own menu took the gamepad away for a moment.
	host.inputs.clear()
	host.focused = false
	host.data.gamepad = PC.Pad.LOCAL
	pc._poll(42)
	assert(pc.ps_player==PC.Player.PAD and sent.call().is_empty())
	host.focused = true
	pc._poll(43)
	assert(host.inputs.back()==[host.epoch,8,1,0],"Take over again after the headset menu")
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(44)
	assert(pc.state=="live")
	# Handed back on purpose with L3 + R3.
	host.data.gamepad = PC.Pad.LOCAL
	host.inputs.clear()
	pc._poll(45)
	pc._poll(46)
	assert(pc.state=="controls" and pc.ps_player==PC.Player.NONE and sent.call().is_empty(),"L3 + R3 is not answered by taking it again")
	pc._activate(440)
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(47)
	pc._controls()
	host.inputs.clear()
	pc._activate(439)
	assert(sent.call()==[[host.epoch,8,0,0]] and pc.ps_vr_remote and not pc.gamepad_forwarding(),"One player at a time")
	host.data.gamepad = PC.Pad.LOCAL
	pc._live()
	pc._poll(48)
	assert(pc.state=="live","Choosing the VR controllers is not an interrupted gamepad")
	pc._controls()
	host.inputs.clear()
	pc._activate(440)
	assert(sent.call()==[[host.epoch,8,1,0]])
	pc._activate(438)
	assert(sent.call().back()==[host.epoch,8,0,0] and pc.ps_player==PC.Player.NONE)
	host.data.gamepad = PC.Pad.ABSENT
	pc._poll(49)
	assert(pc._pad==PC.Pad.ABSENT and pc.state=="controls")
	# Disconnected and back in the game: the gamepad is still chosen, and the console answers seconds later.
	host.data.gamepad = PC.Pad.LOCAL
	pc._activate(440)
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(50)
	pc._command("start")
	assert(pc.state=="checking" and pc.ps_player==PC.Player.PAD and not pc.gamepad_forwarding())
	host.inputs.clear()
	host.data = {"epoch":host.epoch,"state":"playing","gamepad":PC.Pad.LOCAL}
	pc._poll(51)
	assert(sent.call()==[[host.epoch,8,1,0]] and pc.state=="live","Asked for without choosing it again")
	host.data.gamepad = PC.Pad.WAITING
	for i in 20: pc._poll(52+i)
	assert(sent.call().size()==1 and pc.gamepad_forwarding(),"Asked for once, it waits for the console")
	host.data.gamepad = PC.Pad.REMOTE
	pc._poll(80)
	assert(pc.state=="live" and pc._pad==PC.Pad.REMOTE and pc.ps_player==PC.Player.PAD)
	# The plugin shakes it, asked about twenty times a second, unless vibration is switched off.
	var looks := func(ms: int) -> int:
		pc.ps_triggers._rumble_due = 0
		var before: int = host.rumbles
		for i in ms/10: pc.ps_triggers.shake_gamepad(host,host.epoch,1000+i*10)
		return host.rumbles-before
	assert(looks.call(1000)==20)
	pc.state = "" # the picture has no decoder here
	for on in [true,false]:
		pc.ps_feedback = on
		pc.ps_triggers._rumble_due = 0
		var before: int = host.rumbles
		pc.tick(.01)
		assert(host.rumbles-before==int(on))
	pc.ps_feedback = true
	pc.state = "live"
	pc._activate(75)
	assert(says.call("The game's vibration is played on the gamepad."))
	assert(not says.call("Auto run"),"A gamepad's stick is easy to click")
	host.data.gamepad_motors = 0
	pc._poll(80)
	assert(pc._pad_motors==0 and says.call("This gamepad does not vibrate when connected to this headset."))
	host.data.gamepad_motors = 2
	pc._poll(80)
	assert(pc._pad_motors==2 and says.call("The game's vibration is played on the gamepad."))
	# The console's own switch for vibration silences the gamepad, so the page says where it is.
	host.data.console_vibration = 0
	pc._poll(80)
	assert(says.call("Vibration is turned off in the PS5's settings.") and not says.call("The game's vibration is played on the gamepad."))
	host.data.console_vibration = 3
	pc._poll(80)
	assert(says.call("The game's vibration is played on the gamepad."))
	# Its own sensors: said so, and said when this headset cannot read them.
	pc._setting("ps_motion","pad")
	host.data.gamepad_parts = 7
	pc._poll(80)
	assert(pc._motion_note().contains(pc.I18n.t("Uses the motion sensors in the connected gamepad.")))
	host.data.gamepad_parts = 0
	pc._poll(80)
	assert(pc._motion_note()==pc.I18n.t("This headset cannot read the gamepad's motion sensors."))
	host.inputs.clear()
	pc._claim_pad()
	assert(sent.call().front()==[host.epoch,8,1,1],"Lending it says that its sensors play")
	pc._poll(80)
	pc.state = "settings"
	pc._setting("ps_motion","off")
	pc._controls()
	pc._activate(438)
	host.data.gamepad = PC.Pad.ABSENT
	pc._poll(81)
	host.data = original
	host.inputs.clear()

## A key lasts as long as its trigger. The touchpad has sides, and a drag over it is a swipe.
func _check_held_keys(host, pc, button: Node3D, hand: String) -> void:
	var before: Variant = host.rays.get(hand)
	var node := func(target: int) -> Node3D: return button._buttons.filter(func(b): return b.target==target)[0].node
	var aim := func(target: int, at := Vector2(.5,.5)) -> void:
		var face: Node3D = node.call(target)
		var size: Vector2 = face.mesh.size
		host.rays[hand] = [Vector3.ZERO,face.to_global(Vector3((at.x-.5)*size.x,(.5-at.y)*size.y,0)).normalized()]
	var only := func(kind: int) -> Array: return host.inputs.filter(func(e): return e[1]==kind).map(func(e): return [e[2],e[3]])
	for player in [PC.Player.NONE,PC.Player.VR]:
		pc.ps_player = player
		aim.call(button.PS)
		pc._point(.01)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		for i in 4: pc._follow_keys(Time.get_ticks_msec()+1000*i)
		assert(only.call(13)==[[15,1]],"Held for as long as the trigger")
		# The ray may leave the key meanwhile: a thumb on a button does not slide off it either.
		aim.call(button.LEFT)
		pc._follow_keys(Time.get_ticks_msec()+5000)
		assert(only.call(13)==[[15,1]] and button.visible)
		pc.release_action(hand,"trigger_click")
		assert(only.call(13)==[[15,1],[15,0]] and only.call(15).is_empty())
		# Another panel takes over: nothing stays down.
		aim.call(button.CREATE)
		pc._point(.01)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		pc._release_all()
		assert(only.call(13)==[[13,1],[13,0]])
		pc.release_action(hand,"trigger_click")
		assert(only.call(13).size()==2)
		aim.call(button.PS)
		pc._point(.01)
		# The touchpad: a short pull presses the side it points at.
		for side in [[.2,384],[.8,1535]]:
			aim.call(button.TOUCHPAD,Vector2(side[0],.5))
			pc._point(.01)
			assert(button.pointed(hand)==button.TOUCHPAD)
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			assert(host.inputs.is_empty(),"Press or swipe is not known yet")
			pc.release_action(hand,"trigger_click")
			assert(host.inputs==[[host.epoch,15,side[1],539],[host.epoch,13,14,1],[host.epoch,13,14,0],[host.epoch,15,-1,0]],str(host.inputs))
		# A longer one holds it, an unsteady hand included.
		host.inputs.clear()
		var start := Time.get_ticks_msec()
		pc.press_action(hand,"trigger_click")
		aim.call(button.TOUCHPAD,Vector2(.84,.56))
		pc._follow_keys(start+120)
		assert(host.inputs.is_empty())
		pc._follow_keys(start+1000)
		pc._follow_keys(start+2000)
		assert(only.call(13)==[[14,1]] and only.call(15)==[[1535,539]],str(host.inputs))
		pc.release_action(hand,"trigger_click")
		assert(only.call(13)==[[14,1],[14,0]] and only.call(15).back()==[-1,0])
		# Dragged only after that, the finger goes along from where it presses, and the press stays.
		aim.call(button.TOUCHPAD,Vector2(.2,.5))
		pc._point(.01)
		host.inputs.clear()
		start = Time.get_ticks_msec()
		pc.press_action(hand,"trigger_click")
		pc._follow_keys(start+70)
		pc._follow_keys(start+400)
		for i in 11:
			aim.call(button.TOUCHPAD,Vector2(.2+.05*i,.5))
			for again in 3: pc._follow_keys(start+500+i*40+again)
		var slid: Array = only.call(15)
		assert(only.call(13)==[[14,1]] and slid.front()==[384,539] and slid.back()[0] > 900,str(slid))
		for i in slid.size()-1: assert(slid[i+1][0] > slid[i][0],"Each place once, in order: %s" % [slid])
		pc.release_action(hand,"trigger_click")
		assert(only.call(13)==[[14,1],[14,0]] and only.call(15).back()==[-1,0])
		# A drag is a swipe: the finger moves, nothing is pressed, and it goes on past the edge.
		for way in [Vector2(-1,0),Vector2(1,0),Vector2(0,-1),Vector2(0,1)]:
			aim.call(button.TOUCHPAD,Vector2(.5,.5)+way*.4)
			pc._point(.01)
			host.inputs.clear()
			start = Time.get_ticks_msec()
			pc.press_action(hand,"trigger_click")
			for i in 9:
				aim.call(button.TOUCHPAD,Vector2(.5,.5)+way*(.4+.1*i))
				pc._follow_keys(start+70+i*12)
			pc.release_action(hand,"trigger_click")
			var path: Array = only.call(15)
			assert(only.call(13).is_empty() and path.size() >= 4 and path.back()==[-1,0],"%s: %s" % [way,path])
			path.pop_back()
			var gone := Vector2(path.back()[0]-path.front()[0],path.back()[1]-path.front()[1])
			assert(gone.dot(way) > 300 and absf(gone.cross(way)) < 2,"Starting at the edge, it still goes far enough: %s" % gone)
			assert(path.all(func(p): return p[0] >= 0 and p[0] <= 1919 and p[1] >= 0 and p[1] <= 1078))
	pc.ps_player = PC.Player.NONE
	# The two keys of the stream menu work the same way, for hands too.
	pc._controls()
	for key in [[430,15],[431,14]]:
		host.inputs.clear()
		pc._activate(key[0])
		pc.release_action(pc._menu_hand,"trigger_click")
		assert(only.call(13)==[[key[1],1],[key[1],0]],str(host.inputs))
	_check_console_tiles(host,pc,hand)
	pc._live()
	if before == null: host.rays.erase(hand)
	else: host.rays[hand] = before
	pc._point(.01)
	host.inputs.clear()

## PS and the touchpad on the stream's menu: tiles with an icon like the others, held for as long as the
## trigger is, the touchpad's sides told apart, and all of it to be seen.
func _check_console_tiles(host, pc, hand: String) -> void:
	var tile := func(target: int) -> Dictionary: return pc._buttons.filter(func(b): return b.target==target)[0]
	var ink := func(node) -> Color: return node.material_override.albedo_color
	var only := func(kind: int) -> Array: return host.inputs.filter(func(i): return i[1]==kind).map(func(i): return i.slice(2))
	var aim := func(target: int, at := Vector2(.5,.5), off := Vector2.ZERO) -> void:
		var face: MeshInstance3D = tile.call(target).node
		var spot := Vector2((at.x-.5)*face.mesh.size.x,(.5-at.y)*face.mesh.size.y)+off
		host.rays[hand] = [Vector3.ZERO,face.to_global(Vector3(spot.x,spot.y,0)).normalized()]
		pc.update_pointer(hand,host.rays[hand][0],host.rays[hand][1],true)
	var pull := func() -> void: assert(pc.press_pointer(hand,host.rays[hand][0],host.rays[hand][1],true))
	var size: Vector2 = tile.call(63).node.mesh.size
	for target in [pc.PS_BUTTON,pc.TOUCHPAD_BUTTON]:
		var node: Node3D = tile.call(target).node
		assert(node.mesh.size==size and node.get_child(1).mesh.size==tile.call(63).node.get_child(1).mesh.size,"As the tiles beside it")
	host.rays.erase(hand)
	pc.update_pointer(hand,Vector3.ZERO,Vector3.ZERO,false)
	pc._follow_keys(0)
	var pad: Dictionary = pc._key_tiles[pc.TOUCHPAD_BUTTON]
	var idle: Color = ink.call(pad.sides[0])
	assert(ink.call(pad.sides[1])==idle and not pad.finger.visible)
	for side in 2:
		var at := Vector2([.2,.8][side],.5)
		aim.call(pc.TOUCHPAD_BUTTON,at)
		pc._follow_keys(Time.get_ticks_msec())
		assert(ink.call(pad.sides[side])!=idle and ink.call(pad.sides[1-side])==idle,"The side that a pull presses is lit")
		# A short pull.
		host.inputs.clear()
		pull.call()
		pc.release_action(hand,"trigger_click")
		assert(only.call(13)==[[14,1],[14,0]] and only.call(15)==[[[384,1535][side],539],[-1,0]],str(host.inputs))
		# A long one, by a hand that is not still: by the angle it may, which is more than the row's measure here.
		host.inputs.clear()
		var far: float = tile.call(pc.TOUCHPAD_BUTTON).node.global_position.length()/pc.global_basis.get_scale().x
		assert(.0125*far > pc.row_keys.SLIP)
		var start := Time.get_ticks_msec()
		pull.call()
		aim.call(pc.TOUCHPAD_BUTTON,at,Vector2(0,.0125*far))
		pc._follow_keys(start+150)
		assert(host.inputs.is_empty())
		for i in 5: pc._follow_keys(start+400+i*500)
		assert(only.call(13)==[[14,1]] and only.call(15).size()==1,"Held, and no swipe: %s" % [host.inputs])
		assert(pad.finger.visible and signf(pad.finger.position.x)==[-1.0,1.0][side] and pad.button.base_color==pc.ACCENT,"It looks held")
		pc.release_action(hand,"trigger_click")
		assert(only.call(13)==[[14,1],[14,0]])
		pc._follow_keys(start+3000)
		assert(not pad.finger.visible and pad.button.base_color==pc.TILE)
	# A drag is a swipe here too.
	aim.call(pc.TOUCHPAD_BUTTON,Vector2(.3,.5))
	host.inputs.clear()
	var begun := Time.get_ticks_msec()
	pull.call()
	for i in 6:
		aim.call(pc.TOUCHPAD_BUTTON,Vector2(.3+.1*i,.5))
		pc._follow_keys(begun+70+i*12)
	assert(only.call(13).is_empty() and only.call(15).size() > 3 and pad.finger.visible and ink.call(pad.sides[0])==idle)
	pc.release_action(hand,"trigger_click")
	assert(only.call(13).is_empty() and only.call(15).back()==[-1,0])
	# PS stays down until the trigger is let go, and its page may be drawn again meanwhile.
	aim.call(pc.PS_BUTTON)
	host.inputs.clear()
	begun = Time.get_ticks_msec()
	pull.call()
	pc._follow_keys(begun+20)
	assert(tile.call(pc.PS_BUTTON).base_color==pc.ACCENT)
	pc.refresh()
	for i in 5: pc._follow_keys(begun+500+i*500)
	assert(only.call(13)==[[15,1]] and tile.call(pc.PS_BUTTON).base_color==pc.ACCENT)
	pc.release_action(hand,"trigger_click")
	pc._follow_keys(begun+4000)
	assert(only.call(13)==[[15,1],[15,0]] and tile.call(pc.PS_BUTTON).base_color==pc.TILE)
	# In every palette the icons and names stay readable: at rest, under the ray and while held.
	var ui := preload("res://scripts/ui_theme.gd")
	var contrast := preload("res://tests/menu_contrast.gd")
	var before: Array = [ui.current,ui.glass]
	for look in ["default","pearl","sand","jade","ocean","dusk","smoke","mist","dark","light"]:
		for glass in [false,true]:
			ui.use(look,glass)
			for target in [pc.PS_BUTTON,pc.TOUCHPAD_BUTTON]:
				for way in ["rest","ray","held"]:
					host.rays.erase(hand)
					pc.update_pointer(hand,Vector3.ZERO,Vector3.ZERO,false)
					pc.refresh()
					var at := Time.get_ticks_msec()
					if way != "rest": aim.call(target,Vector2(.8,.5))
					if way == "held": pull.call()
					for i in 2: pc._follow_keys(at+1000)
					assert(tile.call(target).base_color==(pc.ACCENT if way=="held" else pc.TILE))
					# The mark of the side that is not pointed at is fainter on purpose.
					for fault in contrast.faults(pc,way!="rest"):
						if tile.call(target).rect.has_point(Vector2(fault.at.x,fault.at.y)) and fault.ratio < (1.8 if fault.ink.a < .9 else 3.0):
							assert(false,"%s glass %s, %d %s: %s" % [look,glass,target,way,fault])
					pc._hover.clear()
					pc.release_action(hand,"trigger_click")
	ui.use(before[0],before[1])
	pc.refresh()
	# Left with the key held, it is let go.
	aim.call(pc.PS_BUTTON)
	host.inputs.clear()
	pull.call()
	pc._live()
	pc._follow_keys(begun+5000)
	assert(only.call(13)==[[15,1],[15,0]])
	pc._controls()
	host.rays.erase(hand)

## Rest mode is asked about first, then told along with the stop; the list of consoles follows.
## A fully pushed left stick presses the chosen key: one click of L3 for each push, others while it is pushed.
func _check_auto_run(rig, trackers: Array, triggers) -> void:
	# Each step: the stick, how long it stays so, and when the key [bit] is down in that time.
	var play := func(key: String, steps: Array) -> Array:
		triggers.run = key
		var now := 0
		var downs := []
		var down := false
		for step in steps:
			trackers[0].set_input("primary",step[0])
			var end: int = now+step[1]
			while now < end:
				triggers.update(rig,rig,5,now,0)
				if down != (triggers._last_buttons != 0):
					down = not down
					downs.append([now,triggers._last_buttons])
				now += 10
		trackers[0].set_input("primary",Vector2.ZERO)
		triggers.reset(rig,5)
		triggers.update(rig,rig,5,now,0)
		return downs
	var full := Vector2(0,1)
	var still := Vector2.ZERO
	assert(play.call("off",[[full,1000]])==[])
	assert(play.call("stick",[[still,100],[full,1000],[Vector2(.5,.75),500],[still,100],[full,500]])==[[350,1024],[470,0],[1950,1024],[2070,0]],"One click for each push")
	assert(play.call("stick",[[full,200],[still,500]])==[],"A flick does not run")
	assert(play.call("stick",[[Vector2(0,.8),1000]])==[],"Walking does not run")
	assert(play.call("circle",[[full,1000],[still,300]])==[[250,2],[1000,0]])
	assert(play.call("circle",[[full,300],[still,900]])==[[250,2],[850,0]],"Never so short that it is a dodge")
	assert(play.call("shoulder",[[full,1000],[still,300]])==[[250,256],[1000,0]])
	triggers.pc = true
	assert(play.call("stick",[[full,500]])==[[250,0x40],[370,0]] and play.call("circle",[[full,900]])[0]==[250,0x2000])
	triggers.pc = false
	triggers.run = "off"

func _check_rest_mode(host, pc) -> void:
	pc.active = true
	pc.ps5 = true
	pc.epoch = host.epoch
	pc._controls()
	var tile: Array = pc._buttons.filter(func(b): return b.target==pc.REST_BUTTON)
	assert(tile.size()==1 and tile[0].enabled)
	pc._activate(pc.REST_BUTTON)
	assert(pc.state=="quit_stream" and [1,71].all(func(t): return pc._buttons.any(func(b): return b.target==t and b.enabled)))
	pc._activate(1)
	assert(pc.state=="controls","Cancel goes back to the stream")
	host.command = ""
	pc._activate(67)
	assert(host.command=="stop" and not host.args.get("rest",false),"Disconnect leaves the console on")
	pc._closing = ""
	pc._controls()
	pc._activate(pc.REST_BUTTON)
	pc._activate(71)
	assert(host.command=="stop" and host.args=={"rest":true} and pc._closing=="rest" and pc.state=="checking")
	host.data = {"epoch":host.epoch,"state":"idle"}
	pc._poll(90)
	assert(host.command=="ps5_scan" and pc._closing.is_empty())

func _check_map_labels(pc, expected: int) -> void:
	# The words lie on top of the drawing, so every language must fit between its lines.
	var spoken: String = pc.I18n.language if "language" in pc.I18n else "en"
	for language in pc.I18n.ids():
		pc.I18n.use(language)
		pc.refresh()
		var boxes := []
		for label in pc.find_children("*","Label3D",true,false):
			if label.is_queued_for_deletion() or not label.visible or label.text.is_empty(): continue
			if label.get_parent() != pc or label.autowrap_mode != TextServer.AUTOWRAP_OFF: continue
			# A label measures itself only after a frame, so the font is asked.
			var height: int = label.font_size/pc.TEXT_RASTER_SCALE
			var extent := Vector2(pc.text_width(label.text,height),height*.0011)
			var area := Rect2(Vector2(label.position.x,label.position.y)-extent*.5,extent)
			if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT: area.position.x = label.position.x
			if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT: area.position.x = label.position.x-extent.x
			for button in pc._buttons: assert(not button.rect.intersects(area),"%s: %s lies under a button" % [language,label.text])
			assert(Rect2(-.67,-.44,1.34,.88).encloses(area),"%s: %s leaves the page" % [language,label.text])
			for other in boxes: assert(not other[0].intersects(area),"%s: %s runs into %s" % [language,label.text,other[1]])
			boxes.append([area,label.text])
		assert(boxes.size() >= expected,"%s: %d" % [language,boxes.size()])
	pc.I18n.use(spoken)
	pc.refresh()

func _check_ps5_window(host,pc,view) -> void:
	var triggers: RefCounted = pc.ps_triggers
	_check_vr_triggers(triggers)
	_check_motion()
	assert(triggers.amount(0.0)==0 and triggers.amount(.5)==128 and triggers.amount(1.0)==255)
	var effects := PackedByteArray()
	effects.resize(22)
	# L2: feedback zone 2, R2: weapon between zones 3 and 6.
	effects[0] = 0x21
	effects[1] = 4
	effects[3] = 7 << 6 & 255
	effects[4] = 1
	effects[11] = 0x25
	effects[12] = 72
	effects[14] = 4
	assert(triggers.strength(effects,0,60)==8 and triggers.strength(effects,1,60)==0)
	assert(triggers.strength(effects,1,105)==5 and triggers.strength(effects,1,185)==0)
	effects[11] = 0x26
	effects[12] = 1
	effects[13] = 2
	effects[14] = 6
	effects[20] = 40
	assert(triggers.strength(effects,1,24)==7 and triggers.strength(effects,1,0)==0)
	effects[20] = 0
	assert(triggers.strength(effects,1,24)==0)
	assert(triggers.strength(PackedByteArray(),0,255)==0)

	pc.ps5 = true
	pc._pad = PC.Pad.ABSENT
	pc._live()
	assert(pc.ps_player==PC.Player.NONE and not pc.ps_vr_remote,"PS5 starts with local screen positioning")
	pc.press_action("right_hand","by_button")
	assert(pc.state=="controls","B opens the local panel by default")
	_check_ps5_gamepad(host,pc)
	host.inputs.clear()
	pc._activate(439)
	assert(pc.state=="controls" and pc.ps_vr_remote,"VR game input must be explicitly selected")
	pc._activate(75)
	assert(pc.find_children("*","Label3D",true,false).any(func(n): return not n.is_queued_for_deletion() and n.text==pc.I18n.t("Auto run")))
	# Each of its keys is a button that can be pressed: nothing on these pages draws the list of a drop-down.
	for key in ["stick","circle","shoulder","off","circle"]:
		var choices: Array = pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")=="run_key")
		assert(choices.size()==4)
		var wanted: Array = choices.filter(func(b): return pc.fields.targets[b.target].get("value")==key)
		assert(wanted.size()==1 and wanted[0].enabled and pc.fields.action(wanted[0].target))
		assert(pc.ps_triggers.run==key and host.settings.get_value("ps5","run_key")==key)
	for page in [0,1,2,3,4]:
		pc.tab = page
		pc.refresh()
		assert(not pc.fields.targets.values().any(func(row): return row.kind=="open"),"A drop-down on page %d has nothing to draw its list" % page)
	pc.tab = 0
	pc.refresh()
	pc._setting("run_key","nonsense")
	assert(pc.ps_triggers.run=="circle" and host.settings.get_value("ps5","run_key")=="circle")
	pc._setting("run_key","off")
	for i in pc._buttons.size():
		for j in i: assert(not pc._buttons[i].rect.grow(-.001).intersects(pc._buttons[j].rect),"Buttons overlap: %d %d" % [pc._buttons[i].target,pc._buttons[j].target])
	pc._controls()
	pc._activate(439)
	# The map of both controllers: opened by itself the first time only, and from its button.
	pc._activate(pc.KEYS_BUTTON)
	assert(pc.state=="settings" and pc.tab==pc.KEYS_TAB and pc._buttons.any(func(b): return b.target==pc.CLOSE))
	_check_map_labels(pc,20)
	# Another pair for the right hand: the drawing, the line of key names and the saved choice follow.
	var drawing := func() -> Texture2D:
		for node in pc.find_children("*","MeshInstance3D",true,false):
			if not node.is_queued_for_deletion() and node.mesh is QuadMesh and node.mesh.size.is_equal_approx(PC.KeyMap.SIZE*.001):
				return node.material_override.albedo_texture
		return null
	var first: Texture2D = drawing.call()
	assert(first and pc.ps_triggers.layout==0)
	pc._activate(pc.LAYOUT_BUTTON+1)
	assert(pc.state=="settings" and pc.tab==pc.KEYS_TAB and drawing.call()!=first,"The map shows the chosen keys")
	assert(pc.ps_triggers.layout==1 and host.settings.get_value("ps5","face_layout")==1)
	pc._input_mode = "controller"
	assert(pc._stream_hint().begins_with("A ×   B □   X ○   Y △   ·"),pc._stream_hint())
	pc._activate(pc.LAYOUT_BUTTON)
	assert(drawing.call()==first and pc._stream_hint().begins_with("A ×   B ○   X □   Y △   ·"))
	pc._back()
	assert(pc.state=="controls")
	host.inputs.clear()
	pc._activate(438)
	host.settings.set_value("ps5","controller_map_shown",false)
	pc._activate(439)
	assert(pc.state=="settings" and pc.tab==pc.KEYS_TAB and host.settings.get_value("ps5","controller_map_shown"))
	pc._activate(pc.CLOSE)
	assert(pc.state=="live" and pc.ps_vr_remote,"Continue goes straight to the game")
	pc._controls()
	pc._live()
	var output: int = pc._output_frames
	var last: int = pc._last_frame
	var next_request: int = pc._ps_refresh_at
	var next_sample: int = pc._ps_stats_at
	pc._last_frame = 1000
	pc._ps_refresh_at = 0
	pc._output_frames = 128
	host.inputs.clear()
	for now in [1200,3499,3500,3700,5999]:
		pc._ps_watch_video([128,128,301,0,0,1920,1080,60,265],now)
	assert(host.inputs.size()==1 and host.inputs[0][1]==5,"Frozen PS5 feed requests one refresh even with no packet backlog")
	pc._last_frame = 6030
	pc._ps_watch_video([129,129,303,0,0,1920,1080,60,265],6040)
	assert(host.inputs.size()==1,"Resume cancels recovery")
	pc._output_frames = output
	pc._last_frame = last
	pc._ps_refresh_at = next_request
	pc._ps_stats_at = next_sample
	for hand in ["left_hand","right_hand"]:
		for action in ["by_button","ax_button","grip_click","primary_click"]:
			pc.press_action(hand,action)
			pc.release_action(hand,action)
			assert(pc.state == "live" and pc._grip.capture.is_empty(),"PS5 gets game inputs, not local back/drag")
	pc.press_action("left_hand","menu_button")
	assert(pc.state=="controls","Left menu still opens stream controls")
	pc._activate(438)
	assert(pc.ps_player==PC.Player.NONE and not pc.ps_vr_remote,"Switch back to adjusting the screen")
	pc._live()
	pc.press_action("left_hand","by_button")
	assert(pc.state=="controls","Y returns to local menu behavior after switching off")
	pc._live()
	var angle: float = view.window_curve
	var button: Node3D = view.menu_shortcut
	view.window_curve = 55
	view.apply_style(PC.Screen.Style.DEFAULTS,true)
	assert(view.curve == 55 and view.move_dot_point() != null)
	for hand in ["right_hand","left_hand"]:
		host.rays.clear()
		host.inputs.clear()
		host.aim_local(view,view.position_at(Vector2(.5,.54)),hand)
		pc._point(.01)
		assert(not view.dot.visible and host.inputs.is_empty())
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		pc._point(.01)
		assert(button.visible and button._buttons.map(func(b): return b.target) == [button.MENU,button.LEFT,button.UP,button.DOWN,button.RIGHT,button.CREATE,button.TOUCHPAD,button.PS,button.OPTIONS])
		var places: Array = button._buttons.map(func(b): return b.node.position.x)
		assert(places.slice(1,5).all(func(x): return x < 0) and places.slice(5).all(func(x): return x > 0),"D-pad left of the menu key, the other four right of it")
		var across: Array = button._buttons.duplicate()
		across.sort_custom(func(a,b): return a.rect.position.x < b.rect.position.x)
		for i in across.size()-1: assert(not across[i].rect.grow(-.001).intersects(across[i+1].rect),"The wide touchpad leaves its neighbours room")
		_check_held_keys(host,pc,button,hand)
		# Below the picture but on no key, where the ray of a hand held low lies: that is no pointing. It would
		# keep the trigger from the game and the motion sensors still.
		host.aim_local(view,view.position_at(Vector2(.97,1.04)),hand)
		pc._point(.01)
		assert(button.visible and button.pointed(hand)==0)
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		pc._point(.01)
		# Chiaki's bits. The keys work whoever plays.
		for player in [PC.Player.NONE,PC.Player.VR]:
			pc.ps_player = player
			for key in [[button.LEFT,4],[button.RIGHT,5],[button.UP,6],[button.DOWN,7],[button.CREATE,13],[button.TOUCHPAD,14],[button.PS,15],[button.OPTIONS,12]]:
				var face: Node3D = button._buttons.filter(func(b): return b.target==key[0])[0].node
				host.rays[hand] = [Vector3.ZERO,face.global_position.normalized()]
				pc._point(.01)
				assert(button.pointed(hand)==key[0])
				host.inputs.clear()
				pc.press_action(hand,"trigger_click")
				pc.release_action(hand,"trigger_click")
				var sent := [[host.epoch,13,key[1],1],[host.epoch,13,key[1],0]]
				if key[0] == button.TOUCHPAD:
					sent.push_front([host.epoch,15,960,539])
					sent.append([host.epoch,15,-1,0])
				assert(pc.state=="live" and host.inputs==sent,"One key, and nothing else for the console: %s" % [host.inputs])
			# A shot that is already under way is not a key press.
			host.inputs.clear()
			triggers.last.fill(200)
			if player == PC.Player.VR: pc.press_action(hand,"trigger_click")
			assert(host.inputs.is_empty())
			triggers.last.fill(0)
		# A gamepad on the headset lacks only these two.
		pc.ps_player = PC.Player.PAD
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		pc._point(.01)
		assert(button._buttons.map(func(b): return b.target) == [button.MENU,button.PS,button.TOUCHPAD])
		for key in [[button.PS,15],[button.TOUCHPAD,14]]:
			var face: Node3D = button._buttons.filter(func(b): return b.target==key[0])[0].node
			host.rays[hand] = [Vector3.ZERO,face.global_position.normalized()]
			pc._point(.01)
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			pc.release_action(hand,"trigger_click")
			assert(host.inputs.filter(func(e): return e[1]==13)==[[host.epoch,13,key[1],1],[host.epoch,13,key[1],0]])
		pc.ps_player = PC.Player.NONE
		host.rays[hand] = [Vector3.ZERO,button.global_position.normalized()]
		pc._point(.01)
		assert(button._buttons.size()==9,"The whole row again without the gamepad")
		host.inputs.clear()
		host.rays[hand] = [Vector3.ZERO,button.global_position.normalized()]
		pc._point(.01)
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="controls" and not button.visible)
		assert(pc._buttons.any(func(b): return b.target==76 and b.enabled))
		assert(pc._buttons.any(func(b): return b.target==75 and b.enabled))
		assert(host.inputs.all(func(e): return e[1] in [7,9]))
		pc._live()
	host.rays.clear()
	pc._pad = PC.Pad.ABSENT
	pc.ps5 = false
	view.window_curve = angle
	view.apply_style({},false)
	pc._live()

func _check_menu_shortcut(host,pc,view) -> void:
	var button: Node3D = view.menu_shortcut
	for hand in ["right_hand","left_hand"]:
		var swapped: bool = hand == "left_hand"
		pc._setting("mouse_left","ax_button" if swapped else "trigger_click")
		pc._live()
		host.rays.clear()
		host.aim_local(view,view.position_at(Vector2(.5,.997)),hand)
		pc._point(.01,100)
		assert(not button.visible)
		# Passing below the taskbar reveals the shortcut. Neither hover nor
		# a trigger press on empty space opens it.
		host.inputs.clear()
		host.aim_local(view,view.position_at(Vector2(.28,1.04)),hand)
		pc._point(.01,200)
		assert(button.is_visible_in_tree() and button.position.y < -view.size.y*.5)
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="live" and host.inputs.is_empty())
		host.rays.clear()
		pc._point(.01,799)
		assert(button.visible)
		pc._point(.01,800)
		assert(not button.visible)
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		for mode in ["eye","hand"]:
			host.mode = mode
			pc._point(.01)
			assert(not button.visible)
		host.mode = "controller"
		pc._point(.01)
		assert(button.visible)
		# Returning to the last desktop row during the grace period still belongs to the PC.
		host.aim_local(view,view.position_at(Vector2(.5,.997)),hand)
		pc.press_action(hand,"trigger_click")
		assert(host.inputs.back()==[host.epoch,1,3 if swapped else 1,1] and not button.visible)
		host.aim_local(view,view.position_at(Vector2(.5,1.04)),hand)
		pc._point(.01)
		assert(not button.visible and pc.state=="live")
		pc.release_action(hand,"trigger_click")
		host.inputs.clear()
		pc._mouse_paused = swapped
		pc._point(.01)
		assert(button.visible and button.scene_overlay)
		host.rays[hand] = [Vector3.ZERO,button.global_position.normalized()]
		pc._point(.01)
		assert(button._hover[hand]==1)
		pc.press_action(hand,"ax_button")
		pc.release_action(hand,"ax_button")
		assert(pc.state=="live" and host.inputs.is_empty())
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="controls" and not button.visible)
		assert(host.inputs.all(func(e): return e[1] in [7,9]))
		pc._live()
		pc._point(.01)
		assert(button._buttons.size()==2 and button._tips.is_empty())
		var key: Vector3 = button._buttons[1].node.global_position
		host.rays[hand] = [Vector3.ZERO,key.normalized()]
		pc._point(.01)
		assert(button._hover[hand]==button.KEYBOARD)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="keyboard" and PC.ChineseInput.active() and not pc._devices_remote and not button.visible)
		assert(host.inputs.all(func(e): return e[1] in [7,9]))
		# Move the floating keyboard away to expose the same shortcut for closing it.
		PC.ChineseInput.popup.global_position += Vector3.UP*2
		pc._point(.01,1000)
		assert(button._keyboard_open and button._hover[hand]==button.KEYBOARD)
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="live" and pc._devices_remote and not PC.ChineseInput.active())
		pc._mouse_paused = false
	pc._setting("mouse_left","trigger_click")
	pc._live()

func _check_trigger_menu(host,pc,view) -> void:
	for hand in ["left_hand","right_hand"]:
		pc._live()
		host.rays.clear()
		host.inputs.clear()
		# A missing pose or a trigger landing just beyond an edge is not a menu command.
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="live" and not pc.visible and host.inputs.is_empty())
		host.aim(view,Vector2(1.002,.5),hand)
		for blocked in [false,true]:
			pc._mouse_paused = blocked
			pc.press_action(hand,"trigger_click")
			pc.release_action(hand,"trigger_click")
			assert(pc.state=="live" and host.inputs.is_empty())
		pc._mouse_paused = false
		host.aim(view,Vector2(.5,.5),hand)
		view.matte = true
		for button in ["trigger_click","ax_button","primary_click"]:
			pc.press_action(hand,button)
			pc.release_action(hand,button)
			assert(pc.state=="live" and host.inputs.is_empty())
		view.matte = false
		pc.press_action(hand,"by_button")
		assert(pc.state=="controls")
		pc._live()
		host.mode = "eye"
		host.rays.clear()
		pc.press_action(hand,"trigger_click")
		assert(pc.state=="live")
		host.aim(view,Vector2(1.3,.5),hand)
		pc.press_action(hand,"trigger_click")
		assert(pc.state=="controls")
		host.mode = "controller"

func _check_mouse_pause(host,pc,view) -> void:
	pc._live()
	host.aim(view,Vector2(.5,.5))
	pc.press_action("right_hand","trigger_click")
	assert(not pc._buttons_down.is_empty())
	pc._controls()
	assert(pc._buttons_down.is_empty() and host.inputs[-2][1]==7)
	assert(host.inputs.back()==[host.epoch,9,0,0])
	pc._activate(78)
	assert(pc._mouse_paused and pc._mouse_hint()=="Mouse input paused")
	assert(pc._buttons.any(func(b): return b.target==78 and b.base_color==pc.ACCENT))
	pc._live()
	host.inputs.clear()
	host.stick = Vector2.UP
	for mode in ["controller","eye","hand"]:
		host.mode = mode
		for hand in ["left_hand","right_hand"]:
			host.aim(view,Vector2(.4,.6),hand)
			pc._point(.2)
			for action in ["trigger_click","ax_button","primary_click"]:
				pc.press_action(hand,action)
				pc.release_action(hand,action)
	for kind in [0,1,2,6]: pc._send(kind,1,1)
	pc.external_mouse({"kind":"mouse_motion","device":2,"dx":15,"dy":32})
	pc.external_mouse({"kind":"mouse","device":2,"buttons":1})
	pc.external_mouse({"kind":"mouse_scroll","device":2,"vertical":1})
	assert(host.inputs.is_empty() and pc._pinch=="" and pc._buttons_down.is_empty())
	pc._controls()
	pc._activate(66)
	PC.ChineseInput.popup._activate(PC.ChineseInput.popup.SYSTEM_KEYBOARD)
	pc.entry.editor.text = "hello"
	pc.entry.editor.text_submitted.emit("hello")
	assert(pc.state == "live" and pc._mouse_paused and host.inputs.has([host.epoch,4,0,0,"hello"]))
	host.aim(view,Vector2(1.2,.5))
	pc.press_action("right_hand","trigger_click")
	assert(pc.state=="controls")
	host.stick = Vector2.ZERO
	host.mode = "controller"
	pc._activate(78)
	assert(not pc._mouse_paused and pc._mouse_hint()==PC.MOUSE_HINT)
	pc._live()
	host.aim(view,Vector2(.5,.5))
	pc._point(.01)
	assert(host.inputs.back()[1]==0)
	pc._controls()

func _check_external_mouse(host,pc,view) -> void:
	var move := {"kind":"mouse_motion","device":3,"dx":5.5,"dy":-.5}
	pc._controls()
	host.inputs.clear()
	pc.external_mouse(move)
	assert(host.inputs.is_empty())
	pc._live()
	assert(host.inputs.back()==[host.epoch,9,1,0])
	host.inputs.clear()
	pc.external_mouse(move)
	pc.external_mouse(move)
	assert(host.inputs==[[host.epoch,10,5,0],[host.epoch,10,6,-1]])
	host.aim(view,Vector2(.7,.4))
	pc._point(.016)
	assert(host.inputs.size()==2)
	pc.external_mouse({"kind":"mouse","device":3,"buttons":2})
	pc.external_mouse({"kind":"mouse","device":3,"buttons":2})
	assert(host.inputs.size()==3 and host.inputs.back()==[host.epoch,11,3,1])
	pc.external_mouse({"kind":"mouse_motion","device":-20,"dx":18,"dy":5})
	assert(host.inputs.back()==[host.epoch,10,18,5])
	pc.external_mouse({"kind":"mouse","device":3,"buttons":0})
	assert(host.inputs.back()==[host.epoch,11,3,0])
	pc.external_mouse({"kind":"mouse_scroll","device":3,"vertical":-.25,"horizontal":1})
	assert(host.inputs.back()==[host.epoch,12,-30,120])
	pc.external_mouse({"kind":"mouse","device":3,"buttons":1})
	pc.mouse_disconnected(3)
	assert(host.inputs.back()[1]==7 and pc._physical_buttons==0)
	pc._point(.016)
	assert(host.inputs.back()[1]==0)
	pc._controls()

func _check_pinch(host,pc,view) -> void:
	view.crop = PC.Screen.FULL
	for mode in ["eye","hand"]:
		host.mode = mode
		pc._input_help(mode)
		assert(pc.I18n.t(pc._mouse_hint()).contains("长捏"))
		for hand in ["left_hand","right_hand"]:
			host.rays.clear()
			pc._live()
			host.aim(view,Vector2(.5,.5),hand)
			pc._point(.01)
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			assert(host.inputs.is_empty())
			pc.release_action(hand,"trigger_click")
			assert(host.inputs==[[host.epoch,1,1,1],[host.epoch,1,1,0]])
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			pc._point(.01,pc._pressed_ms+PC.RIGHT_HOLD_MS-1)
			assert(host.inputs.is_empty())
			pc._point(.01,pc._pressed_ms+PC.RIGHT_HOLD_MS)
			pc._point(.01,pc._pressed_ms+1200)
			pc.release_action(hand,"trigger_click")
			assert(host.inputs==[[host.epoch,1,3,1],[host.epoch,1,3,0]])
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			host.aim(view,Vector2(.71,.5),hand)
			pc._point(.01,pc._pressed_ms+140)
			pc._point(.01,pc._pressed_ms+190)
			pc.release_action(hand,"trigger_click")
			assert(host.inputs==[[host.epoch,1,1,1],[host.epoch,0,21300,15000],[host.epoch,1,1,0]])
			host.inputs.clear()
			pc.press_action(hand,"trigger_click")
			pc._release_all()
			pc.release_action(hand,"trigger_click")
			assert(host.inputs.all(func(e):return e[1]!=1))
			host.aim(view,Vector2(1.2,.5),hand)
			pc.press_action(hand,"trigger_click")
			assert(pc.state=="controls")
	host.mode = "controller"
	pc._input_help(host.mode)
	assert(pc._mouse_hint()==PC.AX_MOUSE_HINT)

func _check_full_size(host,pc) -> void:
	var previous = pc.screen
	var view := StreamingScreen.new()
	host.add_child(view)
	pc.screen = view
	view.pixels = Vector2i(3840,2160)
	view.reset_pose(Transform3D.IDENTITY)
	view.desktop = StreamPage.new()
	view.show()
	assert(not pc._full_size())
	host.modern_gpu = true
	assert(pc._full_size() and not host.settings.has_section_key("video", PC.DepthFullSize.KEY))
	pc._mode(1)
	assert(view._requested_pair == Vector2i(7680,2160))
	view.depth.available = true
	assert(view.present()=="" and view.switched)
	var first = view.depth
	pc._controls()
	pc._activate(75)
	pc._activate(91)
	var options = pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")==PC.DepthFullSize.KEY)
	assert(options.size()==2 and pc.fields.action(options[0].target))
	assert(not host.settings.get_value("video", PC.DepthFullSize.KEY))
	assert(not host.settings.has_section_key("pc", PC.DepthFullSize.KEY))
	assert(view.depth!=first and not view.switched and view.layout==1 and pc.state=="settings")
	assert(view._requested_pair == Vector2i(5120,1440))
	var prior = host.data
	host.data = {"epoch":pc.epoch,"state":"playing"}
	host.settings.set_value("video",PC.DepthFullSize.KEY,true)
	pc._poll(100)
	assert(view._requested_pair == Vector2i(7680,2160))
	host.data = prior
	pc._mode(0)
	view.crop = Rect2(.25,.25,.5,.5)
	pc._mode(1)
	assert(view._requested_pair == Vector2i(3840,1080))
	first = view.depth
	pc._setting(PC.DepthFullSize.KEY,false)
	assert(first==view.depth and view.crop==Rect2(.25,.25,.5,.5))
	assert(PC.Screen.Layer.pair_pixels(view.pixels,PC.Screen.FULL,3840,1)==Vector2i(3840,1080))
	assert(PC.Screen.Layer.pair_pixels(Vector2i(2560,1440),PC.Screen.FULL,3840,9)==Vector2i(5120,1440))
	pc._mode(0)
	host.settings.erase_section_key("video",PC.DepthFullSize.KEY)
	host.modern_gpu = false
	pc.screen = previous
	view.free()

func _check_direct_display(host) -> void:
	var view := StreamingScreen.new()
	host.add_child(view)
	view.pixels = Vector2i(3840,2160)
	view.reset_pose(Transform3D.IDENTITY)
	var layer := TestLayer.new()
	view._direct = layer
	view._hole = ShaderMaterial.new()
	view._hole.shader = PC.Screen.HOLE
	assert(view._desktop_output(true))
	view.crop = Rect2(.25,.25,.5,.5)
	view.curve = 45
	view.resize()
	assert(view.present()=="" and layer.submitted and view.material_override==view._hole)
	assert(layer.crop_sent==view.crop and layer.bend_sent==view.shape and layer.bend_sent.mode=="horizontal")
	# Keep the direct layer until the first enhanced frame. A lost
	# submission must reattach the decoder before destroying the GL pass.
	view.picture_level = 2
	view.picture_values.resize(19)
	assert(view._present_picture()=="" and view._enhanced==null)
	view.picture_values[0] = 1.0
	var processed := TestLayer.new()
	processed.pixels = view.pixels
	view._enhanced = processed
	view._enhanced_attached = true
	view._enhanced_poll = Time.get_ticks_msec()+6000
	view._enhanced_deadline = view._enhanced_poll
	view._enhanced_sent = view.picture_values
	view.returned_to_desktop = false
	assert(view._present_picture()=="" and not processed.submitted and layer.submitted)
	# Its time starts with the stream's first frame: a PS5 needs longer for that one than the limit.
	view.frames_arrived = false
	view._enhanced_deadline = Time.get_ticks_msec()-1
	assert(view._present_picture()=="" and view._enhanced==processed)
	view.frames_arrived = true
	assert(view._present_picture()=="" and view._enhanced_deadline>Time.get_ticks_msec()+view.PICTURE_WAIT_MS-1000)
	view._enhanced_ready = true
	assert(view._present_picture()=="" and processed.submitted and not layer.submitted)
	assert(processed.crop_sent==view.crop and processed.bend_sent==view.shape)
	view.set_sbs(PC.Screen.SBS.FULL,true)
	assert(processed.packed_sbs and processed.swap_eyes)
	view.set_sbs(PC.Screen.SBS.OFF,false)
	processed.fail = true
	assert(view._present_picture()=="picture" and view._enhanced==null and view.returned_to_desktop)
	view.picture_values = PackedFloat32Array()
	assert(view.present()=="" and layer.submitted)
	for mode in [1,0]:
		assert(view.set_mode(mode,mode==0))
		view.depth.available = true
		view.depth.effect_info.matte_frames = 1
		assert(view.present()=="" and view.switched and not layer.submitted)
		assert(view.material_override==view.depth.material)
		assert(view.set_mode(0,false) and view.present()=="" and layer.submitted)
		assert(view.material_override==view._hole)
	# A native pair takes over only after the first real swap. A failed
	# submission falls back to a texture without losing the session.
	view.curve = 0
	view.resize()
	var stereo := TestLayer.new()
	view.depth = stereo
	view.layout = 1
	view.switched = true
	view._start_effect()
	assert(view.present()=="" and layer.submitted and not stereo.submitted)
	stereo.effect_info.presented = true
	assert(view.present()=="" and not layer.submitted and stereo.submitted)
	assert(view.native_layer_shown() and not view.eye_buffer_shown() and view.material_override==view._hole and stereo.crop_sent==PC.Screen.FULL)
	stereo.fail = true
	assert(view.present()=="" and not stereo.submitted and not view.switched and view.layout==1)
	view.depth.available = true
	assert(view.present()=="" and view.switched and not view.native_layer_shown() and view.eye_buffer_shown())
	view.hide()
	assert(not view.eye_buffer_shown())
	view.show()
	assert(view.set_mode(0) and view.present()=="" and layer.submitted)
	view.crop = PC.Screen.FULL
	view.set_sbs(PC.Screen.SBS.HALF,true)
	assert(view.present()=="" and layer.submitted and layer.packed_sbs and layer.swap_eyes)
	assert(not layer.stereo and not view.depth and not view.set_mode(1))
	assert(not view.set_mode(0,true) and view.native_layer_shown())
	var fallback := TestFallback.new()
	fallback.material = ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = PC.Screen.Page.SHADER.code.replace("samplerExternalOES","sampler2D")
	fallback.material.shader = shader
	view._fallback = fallback
	layer.fail = true
	assert(view.present()=="" and view._direct_failed and not layer.submitted)
	assert(view.desktop==fallback and view.material_override==fallback.material and fallback.received==view.crop)
	assert(fallback.material.get_shader_parameter("stereo") and fallback.material.get_shader_parameter("swap_eyes"))
	view.set_sbs(PC.Screen.SBS.OFF,false)
	assert(not fallback.material.get_shader_parameter("stereo") and not fallback.material.get_shader_parameter("swap_eyes"))
	assert(view._desktop_output(true) and not layer.packed_sbs and not layer.swap_eyes)
	view.set_sbs(PC.Screen.SBS.FULL,true)
	view.close()
	assert(not view.sbs and not view.swap_eyes)
	assert(not layer.submitted and not view.desktop and not view._direct and not view._fallback)
	view.queue_free()

func _check_matte_start(host,pc) -> void:
	var previous = pc.screen
	var view := StreamingScreen.new()
	host.add_child(view)
	pc.screen = view
	view.pixels = Vector2i(3840,2160)
	view.reset_pose(Transform3D.IDENTITY)
	view.show()
	var raw := StreamPage.new()
	view.desktop = raw
	pc._poll_due = Time.get_ticks_msec() + 60000
	var changes := []
	var watch := func(): changes.append(pc.person_passthrough_active())
	pc.passthrough_changed.connect(watch)
	for outcome in ["empty","pending_depth","cancel","timeout"]:
		host.inputs.clear()
		pc._mode(1 if outcome in ["timeout","pending_depth"] else 0,true)
		var effect: RefCounted = view.depth
		assert(changes.back() and not view.switched and not view.help.text.is_empty())
		pc.tick(.016)
		assert(view.layers == 0 and raw.calls == 0 and host.inputs.all(func(x): return x[1] in [7,9]))
		host.inputs.clear()
		if outcome == "cancel":
			pc._mode(0)
		else:
			effect.available = true
			pc.tick(.016)
			assert(view.switched and view.layers == 0 and raw.calls == 0)
			assert(host.inputs.size()==1 and host.inputs[0][1]==5)
			if outcome == "timeout":
				view.preparing_until = 1
				pc.tick(.016)
				assert(pc.state == "controls" and not pc._warn.is_empty())
			else:
				# A completed all-zero alpha mask is a successful frame.
				effect.effect_info = {"frames":1,"matte_frames":1}
				if outcome == "empty": effect.effect_state = "ready"
				pc.tick(.016)
				assert(view.layers != 0 and view.material_override == effect.material)
				assert(raw.calls == 0 and view.help.text.is_empty() and pc.person_passthrough_active())
				pc._controls()
				assert(not view.shade.visible)
				pc._mode(0)
		assert(not changes.back() and not view.matte and not view.switched)
		assert(view.layers != 0 and view.material_override == raw.material)
	assert(changes==[true,false,true,false,true,false,true,false])
	var previous_data: Dictionary = host.data
	pc._mode(0,true)
	assert(pc.person_passthrough_active())
	host.data = {"epoch":pc.epoch,"state":"error","error":"stream"}
	pc._poll(Time.get_ticks_msec())
	assert(not changes.back() and not pc.person_passthrough_active() and view.desktop==null)
	host.data = previous_data
	pc.passthrough_changed.disconnect(watch)
	pc._poll_due = 0
	pc.screen = previous
	view.free()

func _check_sbs(host,pc,view) -> void:
	var crop := Rect2(.12,.2,.44,.63)
	view.crop = crop
	view.pixels = Vector2i(3840,1080)
	pc._mode(1,true)
	pc._controls()
	pc._activate(PC.SBS_BUTTON)
	assert(pc.state=="settings" and pc.tab==PC.SBS_TAB)
	pc.fields.action(pc.fields.targets.keys()[1])
	assert(view.sbs==PC.Screen.SBS.FULL and view.layout==0 and not view.matte and view.crop==PC.Screen.FULL)
	assert(pc._mouse_hint()=="Full SBS")
	assert(is_equal_approx(view.size.aspect(),16.0/9) and pc._mouse_blocked())
	pc.fields.action(pc.fields.targets.keys()[3])
	assert(view.swap_eyes)
	pc._back()
	for target in [60,68,74]:
		assert(pc._buttons.any(func(b): return b.target==target and not b.enabled))
		pc._activate(target)
		assert(pc.state=="controls" and view.layout==0 and not view.matte and view.crop==PC.Screen.FULL)
	pc._live()
	host.inputs.clear()
	host.aim(view,Vector2(.5,.5))
	pc._point(.01)
	pc.press_action("right_hand","trigger_click")
	pc.release_action("right_hand","trigger_click")
	assert(host.inputs.is_empty())
	host.stick = Vector2.RIGHT
	pc._point(.01)
	host.stick = Vector2.ZERO
	pc._point(.01)
	pc.press_action("right_hand","primary_click")
	pc.release_action("right_hand","primary_click")
	assert(host.inputs==[[host.epoch,3,39,1],[host.epoch,3,39,0],[host.epoch,3,32,1],[host.epoch,3,32,0]])
	pc._controls()
	pc._activate(PC.SBS_BUTTON)
	view.pixels = Vector2i(1920,1080)
	pc.fields.action(pc.fields.targets.keys()[2])
	assert(view.sbs==PC.Screen.SBS.HALF and view.swap_eyes and is_equal_approx(view.size.aspect(),16.0/9))
	pc.fields.action(pc.fields.targets.keys()[0])
	assert(not view.sbs and not view.swap_eyes and view.layout==1 and view.matte and view.crop==crop)
	assert(not pc._mouse_blocked() and pc._before_sbs.is_empty())
	pc._mode(0)
	pc._restore_desktop()
	host.rays.clear()

## The depth model is the one videos and web pages use. A stream converting now goes on with the chosen one, and the
## page has room for the row: the panel is taller there, its title and tabs where every other page has them.
func _check_depth_model(host,pc) -> void:
	var previous = pc.screen
	var view := StreamingScreen.new()
	host.add_child(view)
	pc.screen = view
	view.pixels = Vector2i(1920,1080)
	view.reset_pose(Transform3D.IDENTITY)
	view.desktop = StreamPage.new()
	view.show()
	assert(not host.settings.has_section_key("video",PC.DepthModel.KEY) and pc._model_setting(PC.DepthModel.KEY)==PC.DepthModel.OWN)
	pc._mode(1)
	view.depth.available = true
	assert(view.present()=="" and view.switched)
	pc._controls()
	pc._activate(75)
	pc._activate(90)
	var place := func(target: int) -> Rect2: return pc._buttons.filter(func(b): return b.target==target)[0].rect
	var fixed := [90,91,92,93,98,1,pc.CLOSE].map(place)
	var top := func() -> float: return pc._backdrop.position.y+pc._backdrop.mesh.size.y*.5
	var edge: float = top.call()
	var short: float = pc._backdrop.mesh.size.y
	pc._activate(91)
	assert([90,91,92,93,98,1,pc.CLOSE].map(place)==fixed and is_equal_approx(top.call(),edge) and pc._backdrop.mesh.size.y > short+.07)
	var panel := Rect2(Vector2(pc._backdrop.position.x,pc._backdrop.position.y)-pc._backdrop.mesh.size*.5,pc._backdrop.mesh.size)
	for i in pc._buttons.size():
		assert(panel.grow(-.02).encloses(pc._buttons[i].rect) or pc._buttons[i].target < 0,"%d is at the edge" % pc._buttons[i].target)
		for j in i: assert(not pc._buttons[i].rect.intersects(pc._buttons[j].rect),"%d and %d overlap" % [pc._buttons[i].target,pc._buttons[j].target])
	var offered := func() -> Array: return pc._buttons.filter(func(b): return pc.fields.targets.get(b.target,{}).get("key")==PC.DepthModel.KEY)
	assert(offered.call().size()==2)
	for step in [[1,PC.DepthModel.ZIP],[0,PC.DepthModel.OWN]]:
		var running = view.depth
		assert(pc.fields.action(offered.call()[step[0]].target))
		assert(host.settings.get_value("video",PC.DepthModel.KEY)==step[1] and not host.settings.has_section_key("pc",PC.DepthModel.KEY))
		assert(view.depth!=running and view.layout==1 and pc.state=="settings" and pc.tab==1,"The stream goes on in 3D with "+step[1])
	var kept = view.depth
	assert(pc.fields.action(offered.call()[0].target) and view.depth==kept,"The model in use is not started again")
	pc._mode(0)
	assert(pc.fields.action(offered.call()[1].target) and not view.depth and view.layout==0,"In 2D it is only remembered")
	host.settings.erase_section_key("video",PC.DepthModel.KEY)
	pc.screen = previous
	view.free()

func _check_depth_and_scale(host,pc) -> void:
	# Use a recording substitute only for the Android-only decoder target switch.
	var previous = pc.screen
	var view := FakeSurface.new()
	host.add_child(view)
	pc.screen = view
	view.pixels = Vector2i(1920,1080)
	view.reset_pose(Transform3D.IDENTITY)
	view.show()
	for angle in [30,90,150]:
		view.window_curve = angle
		view.apply_style(PC.Screen.Style.DEFAULTS,true)
		for x in [.02,.5,.98]:
			var uv := Vector2(x,.65)
			host.aim_local(view,view.position_at(uv),"right_hand")
			assert(view.hit(host._ray("right_hand")).distance_to(uv)<.0001)
	view.apply_style({},false)
	_check_sbs(host,pc,view)
	pc._activate(68)
	assert(view.layout==1 and not view.matte)
	pc._controls()
	assert(pc._buttons.any(func(b): return b.target==68 and b.base_color==pc.ACCENT))
	pc._activate(74)
	assert(view.matte and view.layout==1 and pc.person_passthrough_active())
	view.switched = true
	assert(pc.person_passthrough_active())
	host.inputs.clear()
	pc._point(.1)
	assert(host.inputs.is_empty())
	pc._controls()
	pc._activate(68)
	assert(view.matte and view.layout==0)
	pc._controls()
	pc._activate(60)
	assert(not view.matte)
	pc._back()
	assert(view.matte and view.layout==0)
	pc._controls()
	pc._activate(74)
	assert(not view.matte and view.layout==0)
	pc._controls()
	pc._activate(68)
	for hand in ["right_hand","left_hand"]:
		host.rays.clear()
		pc._controls()
		pc._activate(60)
		assert(pc.state=="select" and view.layout==0)
		host.aim(view,Vector2(.15,.25),hand)
		pc.press_action(hand,"trigger_click")
		host.aim(view,Vector2(.85,.75),hand)
		pc.release_action(hand,"trigger_click")
		pc._activate(69)
		assert(view.layout==1 and view.targets.back()==[1,view.crop] and view.crop!=PC.Screen.FULL)
		pc._controls()
		pc._activate(60)
		assert(view.layout==1 and view.targets.back()==[1,PC.Screen.FULL])
		var width := view.width
		var start := view.global_position
		host.aim(view,Vector2(.5,.5),hand)
		host.stick = Vector2(0,1)
		pc.press_action(hand,"grip_click")
		host.inputs.clear()
		pc._point(.1)
		assert(view.global_position.is_equal_approx(start) and view.width==width)
		host.stick = Vector2.ZERO
		pc._point(.1)
		host.stick = Vector2(.35,1)
		pc._point(.1)
		var far := view.global_position
		assert(far.length()>start.length() and view.width==width)
		host.stick = Vector2(1,.3)
		pc._point(.1)
		assert(view.width>width and far.is_equal_approx(view.global_position))
		host.stick = Vector2(-1,0)
		pc._point(.1)
		assert(is_equal_approx(view.width,width) and far.is_equal_approx(view.global_position))
		host.stick = Vector2(0,-1)
		pc._point(.1)
		assert(start.is_equal_approx(view.global_position) and host.inputs.is_empty())
		pc.release_action(hand,"grip_click")
		pc._point(.1)
		assert(host.inputs.all(func(input): return input[1]!=2))
		host.stick = Vector2.ZERO
		pc._point(.1)
		host.stick = Vector2(0,-1)
		pc._point(.1)
		assert(host.inputs.back()==[host.epoch,2,-1,0])
		host.stick = Vector2.ZERO
	pc._controls()
	pc._activate(75)
	pc._activate(98)
	pc._scene_key = "room-one"
	assert(pc.fields.targets.values().all(func(row): return row.kind != "range_slider"))
	host.settings.set_value("pc","room-one",{"width_range":Vector2(1,3),"distance_range":Vector2(1.2,4)})
	pc._restore_window()
	pc._setting("width",4)
	pc._setting("distance",5)
	pc._setting("curve",65)
	pc._scene_key = "room-two"
	pc._restore_window()
	assert(view.width==2.2 and view.window_curve==0)
	pc._scene_key = "room-one"
	pc._restore_window()
	assert(view.width==4 and is_equal_approx(view.window_distance(host._head_pose()),5) and view.window_curve==65)
	for beach in [false,true]:
		var panel := {"width":16.0,"height":9.0,"viewer":Vector3.ZERO,"anchor":Transform3D(Basis.IDENTITY,Vector3(0,0,-12)),
			"beach":beach,"free":false,"arc":30.0,"limit":120.0 if beach else 76.0,"reach":12.0}
		view.project(panel,{})
		pc.refresh()
		pc._setting("degrees",90.0)
		pc._setting("reach",10.0)
		pc._setting("scale",80.0)
		assert(is_equal_approx(view.global_position.z,-10))
		assert(is_equal_approx(view.curve,90.0) if beach else view.curve < 31.0)
		_check_projection_grip(pc,host,view)
		_check_menu_shortcut(host,pc,view)
		_check_projection_corners(pc,host,view)
		pc._controls()
		pc._activate(75)
		pc._activate(98)
		pc._activate(97)
		view.apply_style(PC.Screen.Style.DEFAULTS,true)
		assert(view.cinema.is_empty() and view.curve==65 and view.width==4)
	pc._scene_key = ""
	pc.screen = previous
	view.free()

func _check_projection_corners(pc,host,view) -> void:
	for corner in 4:
		var hand := "right_hand" if corner % 2 else "left_hand"
		var side := Vector2(1 if corner % 2 else -1,1 if corner >= 2 else -1)
		var pose: Transform3D = view.global_transform
		var degrees: float = view.cinema.degrees
		view.cinema.scale = .8
		view.resize()
		host.rays.clear()
		var inside: Vector3 = view.position_at(Vector2(.5,.5)+side*.498)
		var outside: Vector3 = view.position_at(Vector2(.5,.5)+side*.51)
		host.aim_local(view,inside,hand)
		pc._point(.01)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		host.aim_local(view,outside,hand)
		pc._point(.01)
		pc.release_action(hand,"trigger_click")
		assert(host.inputs.has([host.epoch,1,1,1]) and host.inputs.back()==[host.epoch,1,1,0])
		assert(pc._corner_drag.is_empty() and view.cinema.scale==.8)
		pc._point(.01)
		assert(pc._corners.bracket.visible and pc._corners.beam.visible and not view.menu_shortcut.visible)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		pc._point(.01)
		assert(pc._corner_drag.corner==corner and is_equal_approx(view.cinema.scale,.8))
		host.aim_local(view,inside*.74,hand)
		pc._point(.01)
		assert(view.cinema.scale<.72 and view.cinema.degrees==degrees and view.global_transform.is_equal_approx(pose))
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="live" and host.inputs.is_empty() and pc._corner_drag.is_empty() and not pc._corners.bracket.visible)
		assert(host.settings.get_value("pc",pc._projection_key(view.cinema)).scale==view.cinema.scale)
	host.aim_local(view,view.position_at(Vector2(1.01,1.01)),"right_hand")
	pc.press_action("right_hand","trigger_click")
	host.rays.clear()
	pc._point(.01)
	pc.release_action("right_hand","trigger_click")
	assert(pc._corner_drag.is_empty() and host.inputs.is_empty())
	# The middle of an edge is not a resize handle. A corner drag can also grow
	# the projection back to its envelope, never beyond it.
	host.aim_local(view,view.position_at(Vector2(.5,1.01)),"right_hand")
	pc.press_action("right_hand","trigger_click")
	assert(pc._corner_drag.is_empty() and pc.state=="live")
	pc.release_action("right_hand","trigger_click")
	host.aim_local(view,view.position_at(Vector2(1.01,1.01)),"right_hand")
	pc.press_action("right_hand","trigger_click")
	host.aim_local(view,Vector3(20,-12,0),"right_hand")
	pc._point(.01)
	assert(view.cinema.scale==1.0)
	host.aim_local(view,Vector3.ZERO,"right_hand")
	pc._point(.01)
	assert(view.cinema.scale==.1 and host.inputs.is_empty())
	pc.release_action("right_hand","trigger_click")
	# At the smallest size the shortcut still clears both bottom resize corners.
	host.aim_local(view,Vector3(0,view.lower_edge()-view.global_position.length()*.11,0),"right_hand")
	pc._point(.01)
	var button: Node3D = view.menu_shortcut
	assert(button.visible and not pc._corners.bracket.visible)
	host.rays.right_hand = [Vector3.ZERO,button.global_position.normalized()]
	pc._point(.01)
	assert(button._hover.right_hand==1)
	pc.press_action("right_hand","trigger_click")
	pc.release_action("right_hand","trigger_click")
	assert(pc.state=="controls" and pc._corner_drag.is_empty() and not button.visible)

func _check_projection_grip(pc,host,view) -> void:
	pc._live()
	for hand in ["left_hand","right_hand"]:
		host.rays.clear()
		host.aim_local(view,view.position_at(Vector2(.85,.3)),hand)
		host.inputs.clear()
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		assert(pc.state=="live" and host.inputs.back()==[host.epoch,1,1,0])
		# A fixed screen stays on its anchor. The stick alone adjusts size and distance.
		var size: Vector2 = view.size
		var start: Vector3 = view.global_position
		host.aim_local(view,view.position_at(Vector2(1.12,.4)),hand)
		host.stick = Vector2.ZERO
		pc.press_action(hand,"grip_click")
		host.inputs.clear()
		pc._point(.1)
		host.stick = Vector2(-1,.25)
		pc._point(.1)
		assert(view.size.x < size.x and view.global_position.is_equal_approx(start))
		pc.press_action(hand,"trigger_click")
		pc.release_action(hand,"trigger_click")
		host.stick = Vector2(.3,-1)
		pc._point(.1)
		assert(view.global_position.length() < start.length() and pc.state=="live" and host.inputs.is_empty())
		pc.release_action(hand,"grip_click")
		var saved: Dictionary = host.settings.get_value("pc",pc._projection_key(view.cinema))
		assert(saved.scale==view.cinema.scale and saved.distance==view.cinema.distance and saved.degrees==view.cinema.degrees)
		host.aim_local(view,view.position_at(Vector2(.5,.5)),hand)
		pc._point(.1)
		assert(host.inputs.all(func(e): return e[1]==0))
		host.stick = Vector2.ZERO
		pc._point(.1)
		pc.press_action(hand,"by_button")
		assert(pc.state=="controls")
		pc._live()

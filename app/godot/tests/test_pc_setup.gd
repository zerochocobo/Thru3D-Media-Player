extends SceneTree
## Exercise the real LibraryMenu hit test, including buttons nested inside PC cards.
## With -- --render, also save the integrated menu pages for visual review.
const Menu := preload("res://scripts/modern_ui/library.gd")
const PC := preload("res://scripts/toolbox/pc_desktop.gd")
const BASE := Menu.PcSetup.BASE
const HOST := {"name":"Studio PC","ip":"192.168.1.6","port":47989,"paired":true}

class Host extends Camera3D:
	var settings := ConfigFile.new()
	var settings_path := ProjectSettings.globalize_path("res://../../build/pc-stream/pc-setup-test.cfg")
	var epoch := 0
	var op := ""
	var args := {}
	var status := {}
	var book: Node
	func pc_command(operation: String, value: String) -> int:
		epoch += 1
		op = operation
		args = JSON.parse_string(value)
		return epoch
	func pc_status() -> String: return JSON.stringify(status)
	func pc_input(_epoch, _kind, _x, _y, _text) -> void: pass
	func _input_focused() -> bool: return true
	var aim: Variant
	func _ray(_hand: String) -> Variant: return aim
	func _head_pose() -> Transform3D: return Transform3D.IDENTITY
	func _clear_vr_passthrough_input() -> void: pass
	func _has_open_media() -> bool: return false
	func _cinema_browser_screen() -> Dictionary: return {}
	func pc_window_scene() -> String: return "room"

class Surface extends "res://scripts/toolbox/pc_screen.gd":
	func open(profile: int, head: Variant) -> bool:
		pixels = RESOLUTIONS[profile]
		desktop = preload("res://scripts/web_browser_page.gd").new()
		reset_pose(head)
		return true

# Keep preview and automated ray tests off the user's real clipboard.
class Desktop extends "res://scripts/toolbox/pc_desktop.gd":
	var clipboard := ""
	func _clipboard_text() -> String: return clipboard
	func _copy_site(url: String) -> void: clipboard = url

var host := Host.new()
var menu := Menu.new()
var pc := Desktop.new()
var viewport := SubViewport.new()
var errors := 0
var render := false

func _initialize() -> void: _run.call_deferred()

func _button(id: int, panel: Node = menu) -> Dictionary:
	for b in panel._buttons:
		if b.target == id: return b
	return {}

func _check(ok: bool, message: String) -> void:
	if not ok:
		errors += 1
		push_error(message)

func _press(id: int, panel: Node = menu) -> void:
	var b := _button(id,panel)
	_check(not b.is_empty() and b.enabled, "Missing target %d on %s" % [id,pc.state])
	if b.is_empty(): return
	var ray: Vector3 = b.node.global_position.normalized()
	var hit: Dictionary = panel.ray_hit(Vector3.ZERO,ray)
	_check(hit.get("target",-1) == id, "Target %d intercepted by %s" % [id,hit.get("target",-1)])
	_check(panel.press_pointer("right_hand",Vector3.ZERO,ray,true), "Press %d" % id)
	if panel == pc:
		host.aim = [Vector3.ZERO,ray]
		pc.release_action("right_hand","trigger_click")
		host.aim = null
	else: menu.release_pointer("right_hand",Vector3.ZERO,ray,true)

func _choose_mapping(key: String, action: String) -> void:
	for id in pc.fields.targets:
		var choice: Dictionary = pc.fields.targets[id]
		if choice.get("key") == key and choice.value == action:
			_press(id,pc)
			var saved := ConfigFile.new()
			_check(saved.load(host.settings_path)==OK and saved.get_value("pc",key)==action,"Persist " + key)
			return
	_check(false,"Missing choice " + key + ": " + action)

func _check_profiles(panel: Node, first: int) -> void:
	var sizes := ["1920×1080","1280×720","2560×1440","3840×2160","3840×1080"]
	for i in PC.PROFILE_ORDER:
		var button := _button(first+i,panel)
		var ray: Vector3 = button.node.global_position.normalized()
		panel.update_pointer("right_hand",Vector3.ZERO,ray,true)
		var tip := "%s · %s · %d Mbps" % [sizes[i],"32:9" if i==4 else "16:9",pc.bitrate(i)]
		_check(panel._tooltip and panel._tooltip.visible and panel._tooltip.get_child(0).text == tip,"Hover "+tip)
		if i==4:
			_check(button.node.get_children().any(func(n): return n is Label3D and n.text=="DFHD"),"DFHD label")
			await _shot("apps-dfhd" if panel==menu else "general-dfhd")
	panel.update_pointer("right_hand",Vector3.ZERO,Vector3.ZERO,false)

func _rate_button(fields: RefCounted, kind: String, step := 0) -> int:
	for id in fields.targets:
		var item: Dictionary = fields.targets[id]
		if item.key==PC.Setup.BITRATE and item.kind==kind and item.get("step",0)==step: return id
	_check(false,"Missing bitrate control "+kind)
	return -1

func _drag_rate(rate: int, cancel := false) -> void:
	var slider: Dictionary = menu.choices.sliders[_rate_button(menu.choices,"slider")]
	var previous := pc.bitrate(pc.profile)
	var x: float = slider.left + slider.width * inverse_lerp(slider.span.x,slider.span.y,rate)
	var ray: Vector3 = slider.node.to_global(Vector3(x,0,0)).normalized()
	_check(menu.press_pointer("right_hand",Vector3.ZERO,ray,true),"Press bitrate slider")
	menu.update_pointer("right_hand",Vector3.ZERO,ray,true)
	menu.release_pointer("left_hand",Vector3.ZERO,ray,true)
	_check(slider.label.text=="%d Mbps" % rate and pc.bitrate(pc.profile)==previous,"Only preview while held")
	if cancel: menu.cancel_pointer("right_hand")
	else: menu.release_pointer("right_hand",Vector3.ZERO,ray,true)
	_check(pc.bitrate(pc.profile)==(previous if cancel else rate) and not menu.has_pointer_capture(),"Release or cancel bitrate")

func _reply(phase: String, extra := {}) -> void:
	host.status = {"state":phase,"epoch":host.epoch}
	host.status.merge(extra)
	pc._poll(Time.get_ticks_msec())

# Android keeps answering "idle" with the same epoch after a stream has ended. The page shown for
# it must stay as it is: a redraw closes the exit popup under the status pill (user, 2026-12-29).
func _check_ended_stream(stats: Array, message: String) -> void:
	if not menu.visible: menu.toggle()
	if menu.section != Menu.Section.TOOLBOX: _press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_reply("apps",{"name":HOST.name,"running":0,"apps":[{"id":1,"name":"Desktop"}]})
	_press(BASE+100)
	_reply("playing",{"name":HOST.name,"running":1})
	_check(pc.active and not menu.visible,"Stream started")
	host.status.stats = stats
	pc._poll(Time.get_ticks_msec()+9000)
	_check(host.op=="stop" and pc.state=="checking","Release the ended stream")
	_reply("idle")
	_check(menu.visible and pc.state=="error" and pc._warn==message,"Say why it ended: "+message)
	var actions: Node = menu.app_actions
	_press(actions.STATUS)
	_check(actions.expanded,"Open the exit popup")
	for i in 5: pc._poll(Time.get_ticks_msec())
	_check(actions.expanded,"Exit popup stays open while Android reports idle")
	_check(pc._warn==message,"The reason stays on the page: "+message)
	if actions.expanded:
		_press(actions.QUIT)
		pc._poll(Time.get_ticks_msec())
		_check(actions.armed=="quit_app","Exit asks for a second press")
		var asked := []
		var note := func(operation): asked.append(operation)
		menu.app_action_requested.connect(note)
		_press(actions.QUIT)
		menu.app_action_requested.disconnect(note)
		_check(asked==["quit_app"],"Exit can be confirmed")
		actions.reset()
	_press(BASE+7)
	_check(host.op=="probe" and host.args.ip==HOST.ip,"Retry after the stream ended")
	menu.dismiss()

func _shot(page: String) -> void:
	if not render: return
	for frame in 3: await RenderingServer.frame_post_draw
	var prefix := "menu-modern-" if menu.ui_prefs.modern() else "menu-"
	var path := ProjectSettings.globalize_path("res://../../build/pc-stream/%s%s.png" % [prefix,page])
	_check(viewport.get_texture().get_image().save_png(path)==OK,"Save "+page)

func _run() -> void:
	render = OS.get_cmdline_user_args().has("--render")
	DirAccess.make_dir_recursive_absolute(host.settings_path.get_base_dir())
	viewport.size = Vector2i(1600,1100)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	host.fov = 65
	viewport.add_child(host)
	PC.I18n.use("zh")
	if OS.get_cmdline_user_args().has("modern"):
		menu.ui_prefs.layout = "modern"
		menu.ui_prefs.apply_theme(host.settings)
		_check(menu.ui_prefs.modern(),"Modern library enabled")
	host.add_child(menu)
	host.add_child(pc)
	pc.set_process(false)
	await process_frame
	pc.screen.queue_free()
	pc.screen = Surface.new()
	host.add_child(pc.screen)
	menu.tool_requested.connect(func(kind):
		if kind == "pc": pc.begin(host,false,menu))
	menu.toggle()
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
	_check(menu.visible and not pc.visible and not pc.active and host.op=="scan","Entry keeps library")
	_reply("list",{"hosts":[]})
	await _shot("empty")
	_press(BASE+4)
	_check(pc.state=="guide","Setup guide")
	await _shot("guide")
	var first_y: float = _button(BASE+80).node.position.y
	for i in PC.SITES.size():
		_check(is_equal_approx(_button(BASE+80+i).node.position.y,first_y-.122*i),"Consecutive site %d" % i)
		_press(BASE+80+i)
		_check(pc._copied==i and pc.clipboard==PC.SITES[i][1],"Copy website %d" % i)
	_press(BASE+2)
	_reply("list",{"hosts":[HOST]})
	await _shot("list")
	var scenery := [false]
	menu.scenery_requested.connect(func(): scenery[0] = true)
	_press(Menu.SCENERY)
	_check(scenery[0],"Shared scene footer")
	var pose := menu.transform
	menu.position += Vector3(.2,.13,-.25)
	menu.rotate_y(.1)
	var moved := menu.transform
	_press(BASE+4)
	_press(Menu.BACK)
	_reply("list",{"hosts":[HOST]})
	_check(menu.transform.is_equal_approx(moved),"Subpages preserve the moved menu pose")
	_press(BASE+300)
	_check(pc.state=="forget","More action on paired host")
	_press(BASE+25)
	_check(host.op=="forget" and host.args.ip==HOST.ip,"Forget selected PC")
	menu.transform = pose
	_reply("list",{"hosts":[HOST,HOST,HOST,HOST,HOST]})
	_press(BASE+6)
	_check(pc.offset==4,"Next page")
	_press(BASE+5)
	_press(BASE+2)
	_reply("list",{"hosts":[HOST]})
	_press(BASE+3)
	await _shot("manual")
	_check(not _button(BASE+24).enabled,"Cannot submit empty IP")
	pc.clipboard = " 192.168.1.8:48000 "
	_press(BASE+22)
	_check(pc.ip=="192.168.1.8" and pc.port=="48000","Paste host and port")
	_press(BASE+20)
	_press(BASE+23)
	for digit in "192.168.1.60": _press(BASE+30+"123456789.0⌫".find(digit))
	_press(BASE+41)
	_press(BASE+21)
	_press(BASE+23)
	for digit in "47990": _press(BASE+30+"123456789.0⌫".find(digit))
	_press(BASE+24)
	_check(host.op=="probe" and host.args.ip==HOST.ip and host.args.port==47990,"Manual address")
	_reply("error",{"error":"network"})
	_press(BASE+7)
	_check(host.op=="probe" and host.args.port==47990,"Retry manual endpoint")
	_reply("confirm",HOST)
	_press(BASE+25)
	_check(host.op=="pair","Pair")
	_reply("pin",{"name":HOST.name,"pin":"1234"})
	await _shot("pin")
	_press(BASE+1)
	_check(host.op=="scan","Cancel pairing")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_check(host.op=="probe" and host.args.port==HOST.port,"Probe PC card")
	_reply("error",{"error":"tls","name":HOST.name})
	_check(_button(BASE+8).is_empty(),"Transport errors never request new credentials")
	_press(BASE+7)
	_check(host.op=="probe","Retry the pinned connection")
	for code in ["unpaired","identity"]:
		_reply("error",{"error":code,"name":HOST.name})
		_check(_button(BASE+7).is_empty() and pc._can_pair_again(),"Offer explicit re-pair for "+code)
		await _shot(code)
		_press(BASE+8)
		_check(host.op=="repair" and host.args.ip==HOST.ip and host.args.port==HOST.port,"Replace only after pairing "+code)
		_reply("pin",{"name":HOST.name,"pin":"1234"})
		_press(BASE+1)
		_check(host.op=="scan","Cancel replacement without forgetting the PC")
		_reply("list",{"hosts":[HOST]})
		_press(BASE+100)
	var catalog := {"name":HOST.name,"running":0,"apps":[{"id":1,"name":"Desktop"}]}
	_reply("apps",catalog)
	_check(_button(BASE+70).is_empty(),"Idle PC has no session to end")
	_check(_button(BASE+12).node.get_children().any(func(n): return n is Label3D and n.text=="2K"),"2K before launch")
	for i in 5:
		_press(BASE+10+i)
		_check(pc.bitrate(i)==[20,10,40,80,44][i],"Moonlight 60 fps default for "+PC.PROFILES[i])
	await _shot("apps")
	await _check_profiles(menu,BASE+10)
	_drag_rate(150,true)
	_drag_rate(5)
	_drag_rate(150)
	_press(_rate_button(menu.choices,"reset"))
	_check(pc.bitrate(4)==44,"Reset bitrate to DFHD default")
	_drag_rate(55)
	_press(BASE+10)
	_check(pc.bitrate(0)==20 and pc.bitrate(4)==55,"Bitrate overrides are per resolution")
	_press(BASE+14)
	_check(menu.text_snapshot().contains("55 Mbps"),"Restore selected profile bitrate")
	_press(_rate_button(menu.choices,"reset"))
	_press(BASE+100)
	_check(host.op=="start" and host.args.profile==4 and host.args.bitrate_mbps==44 and host.args.app==1,"Launch 3840×1080")
	var running := catalog.duplicate(true)
	running.running = 1
	_reply("playing",running)
	_check(pc.active and not menu.visible and not menu.pc_setup,"Release menu on stream start")
	_check(pc.screen.pixels==Vector2i(3840,1080),"Requested desktop keeps its width and height")
	pc._controls()
	_press(PC.SBS_BUTTON,pc)
	_press(pc.fields.targets.keys()[1],pc)
	_check(pc.screen.sbs==PC.Screen.SBS.FULL and is_equal_approx(pc.screen.size.aspect(),16.0/9),"Full SBS via panel")
	_press(pc.fields.targets.keys()[3],pc)
	_check(pc.screen.swap_eyes,"Swap eyes via panel")
	await _shot("sbs")
	_press(pc.fields.targets.keys()[0],pc)
	_check(not pc.screen.sbs and is_equal_approx(pc.screen.size.aspect(),32.0/9),"Return to 32:9")
	_press(1,pc)
	_press(75,pc)
	await _check_profiles(pc,10)
	_press(_rate_button(pc.fields,"nudge",1),pc)
	_check(pc.bitrate(4)==45 and host.args.bitrate_mbps==44,"Rate change targets the next connection")
	_press(_rate_button(pc.fields,"reset"),pc)
	_check(pc.bitrate(4)==44 and pc.text_snapshot().contains("44 Mbps"),"Reset via settings")
	_press(_rate_button(pc.fields,"nudge",-1),pc)
	_check(pc.bitrate(4)==43 and pc._tips[14].contains("43 Mbps"),"Tip follows custom value")
	_check(pc._mouse_hint()==PC.MOUSE_HINT,"Default trigger")
	_choose_mapping("mouse_left","ax_button")
	_check(pc._mouse_hint()==PC.AX_MOUSE_HINT and pc.text_snapshot().contains("右键：扳机键"),"Updated PC hint")
	_check(pc.text_snapshot().contains("B/Y 或指向屏幕下方"),"Controller menu hint")
	await _shot("mouse-left-ax")
	_choose_mapping("mouse_left","trigger_click")
	_check(pc._stick_y=="wheel" and pc.text_snapshot().contains("鼠标滚轮"),"Wheel by default")
	_choose_mapping("stick_y","arrows")
	_check(pc._mouse_hint()==PC.ARROWS_HINT and pc.text_snapshot().contains("按下：空格"),"Arrow keys and Space hint")
	_choose_mapping("stick_y","wheel")
	_check(pc._mouse_hint()==PC.MOUSE_HINT,"Wheel restored")
	_choose_mapping("stick_y","arrows")
	_choose_mapping("mouse_left","ax_button")
	_check(pc._mouse_hint()==PC.AX_ARROWS_HINT,"Independent mouse and stick choices")
	_press(1,pc)
	_press(70,pc)
	_check(pc.state=="quit_stream" and pc.quit_subject().contains("Desktop") and host.op=="start","Confirm first")
	_reply("playing",running)
	_check(pc.state=="quit_stream","Polling cannot bypass confirmation")
	pc.press_action("right_hand","by_button")
	_check(pc.state=="controls" and host.op=="start","Back leaves stream running")
	_press(70,pc)
	_press(1,pc)
	_check(pc.state=="controls" and host.op=="start","Cancel leaves stream running")
	_press(67,pc)
	_check(host.op=="stop" and host.args.is_empty(),"Disconnect only")
	_reply("idle")
	_check(host.op=="scan" and menu.visible and not pc.active and menu.pc_setup==pc,"Return to PC list")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_reply("apps",running)
	await _shot("running")
	_press(BASE+70)
	_check(pc.state=="quit_apps" and host.op=="probe","Confirm without resuming")
	await _shot("quit")
	_press(Menu.BACK)
	_check(pc.state=="apps" and host.op=="probe","Back leaves PC app intact")
	_press(BASE+100)
	_check(host.op=="start" and host.args.resume and host.args.bitrate_mbps==43,"Resume with edited bitrate")
	_reply("playing",running)
	pc._controls()
	var playing_epoch := host.epoch
	_press(70,pc)
	_press(71,pc)
	pc._activate(71)
	_check(host.op=="quit" and host.args.epoch==playing_epoch and host.epoch==playing_epoch+1,"Quit exactly once")
	_reply("stopping")
	_check(pc.state=="checking" and not pc.active and pc.screen.desktop!=null,"Wait for host acknowledgement")
	_reply("error",{"error":"network"})
	_check(pc.state=="error" and pc._warn==PC.ERRORS.quit and not pc.screen.desktop,"No false success on timeout")
	_press(BASE+7)
	_check(host.op=="probe","Retry only checks the PC")
	var paged := running.duplicate(true)
	for i in range(2,6): paged.apps.append({"id":i,"name":"App %d" % i})
	_reply("apps",paged)
	await _shot("apps-paged")
	_press(BASE+6)
	_press(BASE+70)
	_check(pc.quit_subject().contains("Desktop"),"Show the running app even when it is off the current page")
	_press(BASE+1)
	_check(pc.state=="apps" and pc.offset==4 and host.op=="probe","Cancel restores the app page")
	var apps_epoch := host.epoch
	_press(BASE+70)
	_press(BASE+71)
	_check(host.op=="quit" and host.args.epoch==apps_epoch,"End a disconnected session without launching")
	_reply("idle")
	_check(host.op=="scan" and menu.pc_setup==pc,"Verified quit returns to PC list")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_reply("apps",catalog)
	_press(BASE+100)
	_reply("playing",running)
	pc._controls()
	_press(70,pc)
	_press(71,pc)
	_check(host.op=="quit","Quit the active stream")
	_reply("idle")
	_check(host.op=="scan" and menu.pc_setup==pc and not pc.screen.desktop,"Quit releases the desktop")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_reply("apps",catalog)
	_press(BASE+100)
	_press(Menu.NAV_BASE+Menu.Section.RECENT)
	_check(host.op=="stop" and not menu.pc_setup and pc.screen.desktop!=null,"Cancel before first frame")
	_reply("idle")
	_check(menu.section==Menu.Section.RECENT and not pc.screen.desktop,"Late callback leaves library alone")
	pc._mouse_left = "trigger_click"
	pc._stick_y = "wheel"
	host.settings = ConfigFile.new()
	_check(host.settings.load(host.settings_path)==OK,"Read saved settings")
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
	_check(pc._mouse_hint()==PC.AX_ARROWS_HINT and pc._stick_y=="arrows","Reopening PC restores both mappings from disk")
	_reply("scanning",{"hosts":[]})
	_press(Menu.BACK)
	_check(not menu.pc_setup and not _button(Menu.ToolCards.BASE).is_empty(),"One back to toolbox")
	_press(Menu.ToolCards.BASE)
	_reply("scanning",{"hosts":[]})
	menu.set_compact(true)
	_check(not menu.pc_setup and host.op=="stop","Collapse library")
	menu.set_compact(false)
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
	menu.dismiss()
	_check(not menu.visible and not menu.pc_setup and not pc.active and host.op=="stop","Close library")
	_check_ended_stream([9,9,0,-1,0],PC.ERRORS.stream)
	_check_ended_stream([0,0,0,0,0],PC.ERRORS.display)
	print("PC setup ray and navigation checks: ",errors," errors")
	quit(1 if errors else 0)

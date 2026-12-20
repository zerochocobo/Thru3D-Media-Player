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
	func open(_profile: int, head: Variant) -> bool:
		pixels = Vector2i(1920,1080)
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

func _choose_left(action: String) -> void:
	for id in pc.fields.targets:
		var choice: Dictionary = pc.fields.targets[id]
		if choice.get("key") == "mouse_left" and choice.value == action:
			_press(id,pc)
			var saved := ConfigFile.new()
			_check(saved.load(host.settings_path)==OK and saved.get_value("pc","mouse_left")==action,"Persist mouse button")
			return
	_check(false,"Missing mouse choice " + action)

func _reply(phase: String, extra := {}) -> void:
	host.status = {"state":phase,"epoch":host.epoch}
	host.status.merge(extra)
	pc._poll(Time.get_ticks_msec())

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
	for i in 4: _press(BASE+10+i)
	await _shot("apps")
	_press(BASE+100)
	_check(host.op=="start" and host.args.profile==3 and host.args.app==1,"Launch 4K")
	var running := catalog.duplicate(true)
	running.running = 1
	_reply("playing",running)
	_check(pc.active and not menu.visible and not menu.pc_setup,"Release menu on stream start")
	pc._controls()
	_press(75,pc)
	_check(pc._mouse_hint()==PC.MOUSE_HINT,"Default trigger")
	_choose_left("ax_button")
	_check(pc._mouse_hint()==PC.AX_MOUSE_HINT and pc.text_snapshot().contains("右键：扳机键"),"Updated PC hint")
	_check(pc.text_snapshot().contains("B/Y 或指向屏幕下方"),"Controller menu hint")
	await _shot("mouse-left-ax")
	_choose_left("trigger_click")
	_choose_left("ax_button")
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
	_check(host.op=="start" and host.args.resume,"Resume after disconnect")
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
	host.settings = ConfigFile.new()
	_check(host.settings.load(host.settings_path)==OK,"Read saved settings")
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
	_check(pc._mouse_hint()==PC.AX_MOUSE_HINT,"Reopening PC restores A/X from disk")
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
	print("PC setup ray and navigation checks: ",errors," errors")
	quit(1 if errors else 0)

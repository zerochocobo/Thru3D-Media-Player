extends SceneTree
## Exercise the real LibraryMenu hit test, including buttons nested inside PC cards.
## With -- --render, also save the integrated menu pages for visual review.
const Menu := preload("res://scripts/library_menu.gd")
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

func _button(id: int) -> Dictionary:
	for b in menu._buttons:
		if b.target == id: return b
	return {}

func _check(ok: bool, message: String) -> void:
	if not ok:
		errors += 1
		push_error(message)

func _press(id: int) -> void:
	var b := _button(id)
	_check(not b.is_empty() and b.enabled, "Missing target %d on %s" % [id,pc.state])
	if b.is_empty(): return
	var ray: Vector3 = b.node.global_position.normalized()
	var hit := menu.ray_hit(Vector3.ZERO,ray)
	_check(hit.get("target",-1) == id, "Target %d intercepted by %s" % [id,hit.get("target",-1)])
	_check(menu.press_pointer("right_hand",Vector3.ZERO,ray,true), "Press %d" % id)
	menu.release_pointer("right_hand",Vector3.ZERO,ray,true)

func _reply(phase: String, extra := {}) -> void:
	host.status = {"state":phase,"epoch":host.epoch}
	host.status.merge(extra)
	pc._poll(Time.get_ticks_msec())

func _shot(page: String) -> void:
	if not render: return
	for frame in 3: await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("res://../../build/pc-stream/menu-%s.png" % page)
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
	_check(_button(BASE+12).node.get_children().any(func(n): return n is Label3D and n.text=="2K"),"2K before launch")
	for i in 4: _press(BASE+10+i)
	await _shot("apps")
	_press(BASE+100)
	_check(host.op=="start" and host.args.profile==3 and host.args.app==1,"Launch 4K")
	_reply("playing",catalog)
	_check(pc.active and not menu.visible and not menu.pc_setup,"Release menu on stream start")
	pc._controls()
	pc._activate(67)
	_check(host.op=="stop","Disconnect")
	_reply("idle")
	_check(host.op=="scan" and menu.visible and not pc.active and menu.pc_setup==pc,"Return to PC list")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_reply("apps",catalog)
	_press(BASE+100)
	_press(Menu.NAV_BASE+Menu.Section.RECENT)
	_check(host.op=="stop" and not menu.pc_setup and pc.screen.desktop!=null,"Cancel before first frame")
	_reply("idle")
	_check(menu.section==Menu.Section.RECENT and not pc.screen.desktop,"Late callback leaves library alone")
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	_press(Menu.ToolCards.BASE)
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

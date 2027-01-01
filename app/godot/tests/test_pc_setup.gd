extends SceneTree
## Exercise the real LibraryMenu hit test, including buttons nested inside PC cards.
## With -- --render, also save the integrated menu pages for visual review.
const Menu := preload("res://scripts/modern_ui/library.gd")
const PC := preload("res://scripts/toolbox/pc_desktop.gd")
const BASE := Menu.PcSetup.BASE
const HOST := {"name":"Studio PC","ip":"192.168.1.6","port":47989,"paired":true}

class Host extends Camera3D:
	var signed_in := false
	var stored_psn := ""
	func ps5_saved_account() -> String: return stored_psn
	# On a headset the plugin's own list decides, not Object.has_method.
	var unlisted := []
	func has_java_method(method: String) -> bool: return has_method(method) and method not in unlisted
	var cancelled := 0
	func account_open(kind: String, provider: String, _id: String, _data: String) -> int:
		return 23 if kind == "ps5" and provider == "psn" else -1
	func account_snapshot(_id: int) -> String:
		return JSON.stringify({"state":"done","result":{"ps5_id":"AQIDBAUGBwg="}} if signed_in else {"state":"web","web":{}})
	func account_cancel(id: int) -> void: cancelled = id
	func account_web_frame(_id: int) -> PackedByteArray: return PackedByteArray()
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

# Every console says whether it is on, resting or away, and keeps saying so on the page it opens.
func _check_ps5_power() -> void:
	var hosts := []
	for power in ["on","resting","silent",""]:
		var host_card: Dictionary = HOST.duplicate()
		host_card.merge({"ip":"192.168.231.%d" % (231+hosts.size()),"paired":power!="silent"},true)
		if power: host_card.power = power
		hosts.append(host_card)
	_reply("list",{"hosts":hosts})
	for language in PC.I18n.ids():
		PC.I18n.use(language)
		menu.refresh()
		var words: Array = PC.Setup.PS_POWER.values().map(func(word): return "●  "+PC.I18n.t(word))
		for i in 4:
			var labels: Array = _button(BASE+100+i).node.get_children().filter(func(n): return n is Label3D and n.text)
			_check(labels.filter(func(n): return n.text in words).size()==(1 if i<3 else 0) and (i==3 or labels.any(func(n): return n.text==words[i])),"State of console %d in %s" % [i,language])
			for one in labels:
				for other in labels:
					if one==other or absf(one.position.y-other.position.y)>.035 or one.position.x>=other.position.x: continue
					_check(one.position.x+one.get_aabb().end.x<other.position.x-.008,"%s: '%s' runs into '%s'" % [language,one.text,other.text])
		if language in ["de","ja"]: await _shot("ps5-power-"+language)
	PC.I18n.use("zh")
	menu.refresh()
	await _shot("ps5-power")
	_press(BASE+101)
	_check(pc.state=="confirm","Open the resting console")
	await _shot("ps5-power-resting")
	hosts[1].power = "on"
	_reply("list",{"hosts":hosts})
	var on: String = "●  "+PC.I18n.t("Powered on")
	_check(pc.state=="confirm" and menu.find_children("*","Label3D",true,false).any(func(n): return n.text==on and not n.is_queued_for_deletion()),"It came on while its page is open")
	_press(BASE+428)
	hosts[1].power = "silent"
	_reply("list",{"hosts":hosts})
	_check(pc.state=="pin","A login code is typed without interruption")
	_press(BASE+429)
	_press(Menu.BACK)
	_check(host.op=="ps5_scan","Back to the consoles")

# A PS5 in rest mode is woken first. Retry connects again: it never asks a paired console for a code.
## Addresses typed by hand: one of a paired console opens it, another asks which console it belongs to.
func _check_ps5_addresses() -> void:
	for case in [["192.168.1.5",1],["10.0.0.1",1],["172.20.1.1",1],["172.32.1.1",3],["100.101.102.103",2],["203.0.113.7",3],
			["127.0.0.1",0],["169.254.1.1",0],["224.0.0.1",0],["1.2.3",0],["1.2.3.256",0],["01.2.3.4",0],["",0],["::1",0],
			["2001:db8::7",3],["fd7a:115c:a1e0::1",2],["ps5.example.com",3],["ps5.lan",3],["1.2.3.4.nip.io",3],["xn--fiqs8s.xn--p1ai",3],
			["::",0],["fe80::1",0],["ff02::1",0],["::ffff:192.168.1.5",0],["2001:db8",0],["2001:db8::1::2",0],["2001:db8:1:2:3:4:5:6:7",0],
			["2001:db8:1:2:3:4:5::6:7",0],["20011:db8::1",0],["2001:db8::g",0],["2001:db8::1%wlan0",0],[":2001:db8::1",0],["a.b.c.d",0],
			["ps5",0],["ps5..com",0],["-ps5.com",0],["ps5-.com",0],["ps5.com:9295",0],["http://ps5.com",0],["ps 5.com",0],["ps5.com/",0]]:
		_check(pc.Address.place(case[0])==case[1],"Place of %s" % case[0])
	# One address is always written in one way, the one the plugin and the list know it by.
	for case in [[" [2001:0DB8:0:0:0:0:0:7] ","2001:db8::7"],["2001:db8:0:1:0:0:0:1","2001:db8:0:1::1"],["2001:db8:0:1:1:1:1:1","2001:db8:0:1:1:1:1:1"],
			["2001:db8:1:2:3:4:5:6","2001:db8:1:2:3:4:5:6"],["2001:db8:1::","2001:db8:1::"],["2001:0:0:1:0:0:1:1","2001::1:0:0:1:1"],
			["PS5.Example.com","ps5.example.com"],["203.0.113.7","203.0.113.7"],["::1",""]]:
		_check(pc.Address.tidy(case[0])==case[1],"%s is written %s" % [case[0],pc.Address.tidy(case[0])])
	var home := {"ip":"192.168.231.5","port":9302,"name":"PS5-123","paired":true,"power":"on","console":0}
	var second := {"ip":"192.168.231.6","port":9302,"name":"Wohnzimmer und Kinderzimmer 2026","paired":true,"power":"resting","console":1}
	_reply("list",{"hosts":[home,second]})
	await _shot("ps5-names")
	_press(BASE+403)
	pc.clipboard = "::1"
	_press(BASE+405)
	_check(not _button(BASE+437).enabled,"Not an address of a console")
	_press(BASE+pc.PS_TYPING)
	_check(not _button(BASE+416).is_empty() and _button(BASE+450).is_empty(),"Digits for IPv4")
	pc.clipboard = home.ip
	_press(BASE+405)
	_press(BASE+437)
	_check(pc.state=="confirm" and pc.endpoint.ip==home.ip and pc.profile==0,"A paired address opens its console")
	_press(Menu.BACK)
	_reply("list",{"hosts":[home,second]})
	_press(BASE+403)
	pc.clipboard = "203.0.113.7"
	_press(BASE+405)
	for language in ["de","ja","zh"]:
		PC.I18n.use(language)
		menu.refresh()
		await _shot("ps5-outside-"+language)
	_press(BASE+437)
	_check(pc.ps_focus==3 and _button(BASE+pc.PS_KNOWN+1).enabled and _button(BASE+pc.PS_OTHER).enabled,"Ask which console it is")
	await _shot("ps5-which")
	_press(Menu.BACK)
	_check(pc.ps_focus==0 and pc.ps_fields[0]=="203.0.113.7","Back to the address")
	_press(BASE+437)
	_press(BASE+pc.PS_OTHER)
	_check(pc.state=="manual" and pc.ps_focus in [1,2],"Another console is paired as usual")
	_press(Menu.BACK)
	if pc.ps_focus==1: _press(Menu.BACK)
	_press(BASE+437)
	_press(BASE+pc.PS_KNOWN)
	_check(host.op=="ps5_link" and host.args=={"ip":"203.0.113.7","from":home.ip},"Use the pairing it has")
	var away := home.merged({"ip":"203.0.113.7","power":"silent"},true)
	_reply("list",{"hosts":[home,second,away]})
	_check(pc.state=="confirm" and pc.endpoint.ip==away.ip,"Then open it")
	_check(pc.profile==1 and pc.ps_rate==10,"A smaller picture from outside")
	_check(pc.ps_fps==60,"60 frames to begin with")
	_press(BASE+493)
	_press(BASE+pc.PS_QUALITY[3])
	_check(pc.profile==6 and pc.ps_rate==2,"360p")
	_check(not _button(BASE+413).enabled,"2 Mbps is the least")
	_press(BASE+414)
	_check(pc.ps_rate==3,"Small steps at the bottom")
	_press(BASE+pc.PS_QUALITY[2])
	_check(pc.profile==5 and pc.ps_rate==6,"540p")
	await _shot("ps5-outside-start")
	_press(BASE+407)
	_check(host.op=="ps5_start" and host.args.profile==5 and host.args.fps==30 and host.args.bitrate_mbps==6 and host.args.ip==away.ip and pc.screen.pixels==Vector2i(960,540),"Start it small")
	_reply("error",{"error":"stream"})
	await _shot("ps5-outside-failed")
	_press(BASE+415)
	_check(host.op=="ps5_start" and host.args.profile==5,"Try again with the same")
	_reply("error",{"error":"stream"})
	_press(Menu.BACK)
	_reply("list",{"hosts":[home,second,away]})
	_press(BASE+100)
	_check(pc.profile==0 and pc.ps_rate==15 and pc.ps_fps==60,"At home it is as it was")
	_press(BASE+408)
	_check(_button(BASE+409).node.get_child(0).text==PC.I18n.t("Remove address"),"One of two addresses")
	await _shot("ps5-remove-address")
	_press(BASE+432)
	_press(Menu.BACK)
	_reply("list",{"hosts":[home,second,away]})
	_press(BASE+101)
	_press(BASE+408)
	_check(_button(BASE+409).node.get_child(0).text==PC.I18n.t("Remove pairing"),"The only address")
	_press(BASE+432)
	_press(Menu.BACK)

## What players know as their ID is their PSN name, and it does not pair. The page has to say so and offer
## the way that does, whichever way the name gets there.
func _check_ps5_account() -> void:
	var before: String = pc.ps_fields[1]
	var usual := PC.I18n.t("12 characters ending in “=”, not your online ID (PSN name)")
	var wrong := PC.I18n.t(pc.PS_WRONG_ID)
	_press(BASE+404)
	_check(menu.text_snapshot().contains(usual) and not _button(BASE+434).is_empty(),"Say what an account ID looks like, beside the sign-in")
	_check(pc.PS_KEYS.length()==40 and pc.PS_KEYS.contains("-"),"Four full rows, with the hyphen of PSN names")
	await _shot("ps5-id-empty")
	for key in "my-": _press(BASE+450+pc.PS_KEYS.find(key))
	_check(pc.ps_fields[1]=="my-" and menu.text_snapshot().contains(wrong) and not pc.ps_account_valid(),"A name with a hyphen is told at once")
	_press(BASE+435)
	_press(BASE+450+pc.PS_KEYS.find("-"))
	_check(pc.ps_fields[1]=="my-_","An underscore with the shift key")
	_press(BASE+435)
	for language in ["de","ja","es","zh"]:
		PC.I18n.use(language)
		menu.refresh()
		await _shot("ps5-id-name-"+language)
	_press(BASE+404)
	for key in "gamer": _press(BASE+450+pc.PS_KEYS.find(key))
	_check(menu.text_snapshot().contains(usual) and _button(BASE+437).enabled,"A plain name looks like the start of an ID")
	_press(BASE+437)
	_check(pc.ps_manual_id and menu.text_snapshot().contains(wrong),"Continue says why it does not go on")
	_press(BASE+450)
	_check(menu.text_snapshot().contains(usual),"Typing on clears the message")
	pc.clipboard = ""
	_press(BASE+405)
	_check(pc.ps_fields[1]=="gamer1" and menu.text_snapshot().contains(PC.I18n.t("Nothing has been copied in this headset yet")),"Paste without anything copied says so")
	pc.clipboard = "a.player.with.a.long.name@example.com"
	_press(BASE+405)
	_check(pc.ps_fields[1]=="gamer1" and menu.text_snapshot().contains(wrong),"An e-mail address is no account ID")
	pc.clipboard = "aB-_cD1234g="
	_press(BASE+405)
	_check(pc.ps_fields[1]=="aB+/cD1234g=" and pc.ps_account_valid() and menu.text_snapshot().contains(usual),"The other way to write + and /")
	_press(BASE+404)
	for key in "a-b_": pc.ps_upper = key=="_"; _press(BASE+450+pc.PS_KEYS.find("-" if key=="_" else key))
	pc.ps_upper = false
	_check(pc.ps_fields[1]=="a-b_" and not pc.ps_account_valid(),"No account ID either")
	_press(BASE+404)
	pc.clipboard = "hello"
	pc.ps_focus = 2
	pc.ps_manual_id = false
	menu.refresh()
	_press(BASE+405)
	_check(pc.ps_fields[2].is_empty() and menu.text_snapshot().contains(PC.I18n.t("The copied text is not an 8-digit code")),"Paste without a link code says so")
	await _shot("ps5-pair-paste")
	pc.clipboard = ""
	_press(BASE+405)
	_check(menu.text_snapshot().contains(PC.I18n.t("Nothing has been copied in this headset yet")),"An empty paste says so here too")
	_press(BASE+416)
	_check(not menu.text_snapshot().contains(PC.I18n.t("The copied text is not an 8-digit code")),"Typing clears that too")
	pc.ps_fields[2] = ""
	pc.ps_fields[1] = before
	_press(BASE+401)

## An IPv6 address and a domain name are typed with letters, and reach the plugin in one form.
func _check_ps5_names() -> void:
	var home := {"ip":"192.168.231.5","port":9302,"name":"PS5-123","paired":true,"power":"on","console":0}
	_reply("list",{"hosts":[home]})
	_press(BASE+403)
	_press(BASE+pc.PS_TYPING+1)
	await _shot("ps5-letters")
	for key in "ps5.example-1.com": _press(BASE+450+pc.PS_LETTERS.find(key))
	_press(BASE+450+pc.PS_LETTERS.find("⌫"))
	_check(pc.ps_fields[0]=="ps5.example-1.co" and _button(BASE+437).enabled,"Type a domain name")
	_press(BASE+450+pc.PS_LETTERS.find("m"))
	for language in ["de","ja","es","zh"]:
		PC.I18n.use(language)
		menu.refresh()
		await _shot("ps5-letters-"+language)
	_press(BASE+437)
	_check(pc.ps_focus==3,"Ask which console it is")
	await _shot("ps5-letters-which")
	_press(BASE+pc.PS_KNOWN)
	_check(host.op=="ps5_link" and host.args=={"ip":"ps5.example-1.com","from":home.ip},"Link the name")
	var named := home.merged({"ip":"ps5.example-1.com","power":"silent"},true)
	_reply("list",{"hosts":[home,named]})
	_check(pc.state=="confirm" and pc.endpoint.ip==named.ip and pc.profile in pc.PS_PROFILES,"Then open it")
	_press(BASE+407)
	_reply("error",{"error":"name"})
	_check(menu.text_snapshot().contains(PC.I18n.t("Domain name not found")),"Say that the name is unknown")
	await _shot("ps5-name-unknown")
	_press(BASE+415)
	_check(host.op=="ps5_start" and host.args.ip==named.ip,"Look it up again")
	_reply("error",{"error":"stream"})
	_press(Menu.BACK)
	# Typed in full and in capitals, it is the address the list has.
	var long := "2001:db8:1234:5678:9abc:def0:1234:5678"
	var sixth := home.merged({"ip":long,"power":"resting"},true)
	_reply("list",{"hosts":[home,named,sixth]})
	await _shot("ps5-names-long")
	_press(BASE+403)
	pc.clipboard = "[2001:0DB8:1234:5678:9ABC:DEF0:1234:5678]"
	_press(BASE+405)
	_check(pc.ps_letters and pc.ps_fields[0]==long,"Pasted without the brackets, and with the letters to go on")
	_check(menu.text_snapshot().contains(PC.I18n.t(preload("res://scripts/toolbox/pc_setup.gd").PS_RELAY)),"An IPv6 address has to belong to a relay")
	await _shot("ps5-letters-long")
	for language in ["de","ja","es","zh"]:
		PC.I18n.use(language)
		menu.refresh()
		await _shot("ps5-letters-long-"+language)
	_press(BASE+437)
	_check(pc.state=="confirm" and pc.endpoint.ip==long,"A known address opens its console")
	await _shot("ps5-start-long")
	_press(BASE+408)
	await _shot("ps5-remove-long")
	_press(BASE+432)
	_press(Menu.BACK)
	_reply("list",{"hosts":[home]})
	_press(BASE+403)
	pc.clipboard = long
	_press(BASE+405)
	_press(BASE+437)
	_press(BASE+pc.PS_OTHER)
	host.stored_psn = "aB+/cD1234g="
	pc.ps_fields[1] = host.stored_psn
	pc.ps_focus = 2
	menu.refresh()
	await _shot("ps5-pair-long")
	_press(BASE+400)
	_check(pc.ps_letters and pc.ps_fields[0]==long,"Back to the letters it was typed with")
	host.stored_psn = ""
	_reply("list",{"hosts":[home]})
	pc._panel("list")

func _check_ps5_wake() -> void:
	host.stored_psn = "aB+/cD1234g="
	pc._ps_open_form(HOST.ip)
	_press(BASE+407)
	_check(host.op=="ps5_start" and pc.state=="checking" and not pc.waking,"Connect")
	_check(_button(BASE+441).is_empty(),"No cancel button while only connecting")
	_reply("waking")
	_check(pc.waking and pc.state=="checking" and host.op=="ps5_start","Show that the PS5 is waking")
	var row: Node = _button(BASE+441).node
	_reply("waking")
	_check(is_instance_valid(row) and _button(BASE+441).node==row,"Drawn once, not on every poll")
	await _shot("ps5-waking")
	_press(BASE+441)
	_check(host.op=="stop" and pc._closing=="scan" and not pc.waking,"Cancel waking")
	_reply("waking")
	_check(not pc.waking,"A late answer does not bring the page back")
	_reply("idle")
	_check(host.op=="ps5_scan" and pc.screen.desktop==null,"Back to the consoles")
	_reply("list",{"hosts":[HOST]})
	_press(BASE+100)
	_press(BASE+407)
	_reply("waking")
	_reply("error",{"error":"asleep"})
	_check(pc.state=="error" and pc.failure=="asleep" and not pc.waking and pc.screen.desktop==null,"It did not wake")
	await _shot("ps5-asleep")
	_press(BASE+415)
	_check(host.op=="ps5_start" and host.args.ip==HOST.ip and pc.state=="checking","Retry connects again")
	_reply("error",{"error":"stream"})
	_check(pc.failure=="stream","Refused")
	_press(BASE+415)
	_check(host.op=="ps5_start" and pc.state=="checking","Retry after a refusal connects too")
	# Nothing answered the search and no picture came: the console is off or may not wake by network.
	for silent in [true,false]:
		if not silent: _press(BASE+415)
		_reply("playing",{"name":"PS5","running":1,"silent":silent,"stats":[0,0,0,-428,0]})
		pc._poll(Time.get_ticks_msec())
		_check(host.op=="stop","Release the refused stream")
		_reply("idle")
		_check(pc.state=="error" and pc.failure==("asleep" if silent else "stream"),"Tell a silent PS5 from a refusal")
	pc._panel("confirm")
	host.stored_psn = ""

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
		if kind in ["pc","ps5"]: pc.begin(host,false,menu,kind=="ps5"))
	menu.toggle()
	_press(Menu.NAV_BASE+Menu.Section.TOOLBOX)
	var game_card := _button(Menu.ToolCards.BASE+1)
	var beta := Menu.I18n.t("Beta")
	_check(game_card.node.get_children().any(func(child): return child is Label3D and child.text==beta and child.visible),"Visible localized PS5 beta badge")
	await _shot("ps5-toolbox")
	_press(Menu.ToolCards.BASE+1)
	_check(host.op == "ps5_scan","PS5 follows PC")
	await _check_ps5_power()
	await _check_ps5_addresses()
	await _check_ps5_names()
	_reply("list",{"hosts":[HOST.merged({"paired":false},true)]})
	_press(BASE+403)
	_check(pc.state == "manual","PS5 link device")
	await _shot("ps5-pair")
	pc.clipboard = HOST.ip
	_press(BASE+405)
	_press(BASE+437)
	_check(_button(BASE+450).is_empty() and _button(BASE+416).is_empty(),"No keyboard on PSN choice")
	await _shot("ps5-account")
	var previous_platform: Object = menu.platform
	menu.platform = host
	_press(BASE+434)
	_check(menu.account_panel.view=="web","PSN in the account browser")
	_press(menu.AccountPanel.BASE)
	_check(host.cancelled==23 and pc.ps_fields==[HOST.ip,"",""],"Cancel login keeps PS5 address")
	_press(BASE+434)
	host.signed_in = true
	menu.account_panel.poll()
	_check(not menu.account_panel.active() and pc.ps_fields==[HOST.ip,"AQIDBAUGBwg=",""] and pc.ps_focus==2,"Login fills Base64 and selects link code")
	menu.platform = previous_platform
	host.stored_psn = pc.ps_fields[1]
	pc.ps_fields[2] = "87654321"
	_press(Menu.BACK)
	_press(Menu.BACK)
	_press(Menu.BACK)
	_reply("list",{"hosts":[HOST.merged({"paired":false},true)]})
	_press(BASE+100)
	_check(pc.state=="manual" and pc.ps_fields==[HOST.ip,host.stored_psn,""] and pc.ps_focus==2,"Reopen a detected PS5 directly at a fresh code")
	_press(Menu.BACK)
	_press(Menu.BACK)
	_reply("list",{"hosts":[]})
	_press(BASE+403)
	_check(pc.ps_focus==0 and pc.ps_fields==["",host.stored_psn,""],"Manual IP also reuses the account")
	host.unlisted.append("ps5_saved_account")
	pc._ps_open_form(HOST.ip)
	_check(pc.ps_fields==[HOST.ip,"",""],"The saved account is found through the plugin's Java method list")
	host.unlisted.clear()
	pc._ps_open_form("")
	pc.clipboard = HOST.ip
	_press(BASE+405)
	_press(BASE+437)
	_check(pc.ps_focus==2 and _button(BASE+434).is_empty(),"IP entry skips PSN when saved")
	_press(BASE+401)
	await _shot("ps5-keyboard")
	await _check_ps5_account()
	_press(BASE+404)
	_press(BASE+450)
	_check(_button(BASE+401).node.get_child(0).text=="1","One account digit shown as entered")
	_press(BASE+404)
	for key in "a+/=":
		_press(BASE+450+pc.PS_KEYS.find(key))
	_press(BASE+435)
	_press(BASE+450+pc.PS_KEYS.find("b"))
	_check(pc.ps_fields[1]=="a+/=B","Account keyboard preserves case and Base64 punctuation")
	_press(BASE+436)
	_check(pc.ps_fields[1]=="a+/=","Account backspace")
	pc.clipboard = "aB+/cD1234g="
	_press(BASE+405)
	_press(BASE+437)
	_check(_button(BASE+434).is_empty() and not _button(BASE+406).enabled,"Only link code needed")
	pc.clipboard = "0123 4567"
	_press(BASE+405)
	_check(pc.ps_fields[2]=="01234567","Pasted pairing code preserves leading zero")
	_press(BASE+400)
	_press(BASE+437)
	_check(pc.ps_focus==2 and pc.ps_fields[2]=="01234567","Editing IP keeps previous link code")
	for i in 8: _press(BASE+427)
	pc.clipboard = "aB+/cD1234g="
	for i in 8: _press(BASE+416+i)
	_check(_button(BASE+401).node.get_child(0).text==pc.clipboard,"Show account ID")
	_check(_button(BASE+402).node.get_child(0).text=="1234   5678","Show PS5 link code")
	await _shot("ps5-link-values")
	_press(BASE+406)
	_check(host.op=="ps5_pair" and host.args.account==pc.clipboard and host.args.pin=="12345678" and host.args.ip==HOST.ip,"PS5 pairing")
	_check(pc.ps_fields[2].is_empty(),"Drop pairing code as soon as sent")
	_reply("error",{"error":"pair"})
	_press(BASE+415)
	_check(pc.state=="manual" and pc.ps_focus==2 and pc.ps_fields==[HOST.ip,pc.clipboard,""],"Retry without a second PSN sign-in")
	pc.clipboard = "12345678"
	_press(BASE+405)
	_press(BASE+406)
	_reply("list",{"hosts":[HOST]})
	_check(pc.ps_fields==["","",""],"Drop temporary account after success")
	host.stored_psn = ""
	_press(BASE+100)
	await _shot("ps5-connect")
	_press(BASE+428)
	for i in 4: _press(BASE+416+i)
	_press(BASE+429)
	_check(_button(BASE+428).node.get_child(0).text=="1234","Show optional login code")
	_press(BASE+411)
	_press(BASE+412)
	_press(BASE+412)
	_check(pc.ps_hevc,"Quality stays selected")
	_press(BASE+433)
	_press(BASE+433)
	_check(not pc.ps_hevc,"Compatibility stays selected")
	await _shot("ps5-compatibility")
	_press(BASE+414)
	_press(BASE+407)
	_check(host.op=="ps5_start" and not host.args.hevc and host.args.login=="1234" and pc.ps_login.is_empty() and host.args.profile==1 and host.args.ip==HOST.ip,"PS5 launch")
	_reply("error",{"error":"stream"})
	_press(BASE+415)
	_check(pc.state=="confirm","A login code is asked for again before retrying")
	await _check_ps5_wake()
	_press(BASE+408)
	await _shot("ps5-remove")
	_press(BASE+432)
	_check(pc.state=="confirm" and host.op!="ps5_forget","Cancel keeps the selected PS5")
	_press(BASE+408)
	_press(Menu.BACK)
	_check(pc.state=="confirm" and host.op!="ps5_forget","Back keeps pairing")
	_press(BASE+408)
	_press(BASE+409)
	_check(host.op=="ps5_forget","Forget PS5")
	_reply("list",{"hosts":[]})
	_press(Menu.BACK)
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

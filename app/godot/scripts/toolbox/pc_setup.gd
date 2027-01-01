extends RefCounted
## Connection pages share the library's ray targets, backdrop and navigation.
## The desktop preview can also draw the same pages on a standalone RayMenu.
const I18n := preload("res://scripts/i18n.gd")
const Art := preload("res://scripts/toolbox/pc_illustration.gd")
const BASE := 982000
const BITRATE := "pc_bitrate"
const RATE_SPAN := Vector3(5,150,1)
const PS_PORTS := "From outside, forward ports 9295–9297 and 9302 (TCP and UDP) on your router to the PS5"
const PS_RELAY := "The PS5 itself only takes IPv4. Enter the IPv6 address of a router or relay that passes ports 9295–9297 and 9302 (TCP and UDP) on to it"
const Address := preload("res://scripts/toolbox/ps5_address.gd")
const PS_POWER := {"on":"Powered on", "resting":"In rest mode", "silent":"Not reachable"}
var menu: Node
var pc: Node
var base := 0
var center := Vector2.ZERO

func draw(panel: Node, session: Node) -> void:
	menu = panel
	pc = session
	if menu != pc:
		base = BASE
		center.x = .13
	if pc.state == "quit_stream":
		_quit_confirmation()
		return
	var title := str({"guide":"Setup guide","manual":"Enter IP","pin":"Pair PC","confirm":"Pair PC","forget":"Forget this PC"}.get(pc.state,"Connect to PC"))
	var heading := str(pc.data.get("name","")).left(22) if pc.state=="apps" else I18n.t(title)
	if pc.ps5:
		heading = I18n.t("Pair PS5" if pc.state == "manual" else "PS5 Streaming")
	if base:
		menu._button(menu.BACK, "", Vector2(-.52,.46), Vector2(.09,.07), true, "back")
		var label: Label3D = menu._label(heading, Vector3(.13,.46,.004), 24)
		label.font = menu.ui_bold_font()
		if label.get_aabb().size.x > .68: menu.set_label_size(label,18)
	else:
		_glyph(1,"back",Vector2(-.655,.414),.084,true,I18n.t("Back"))
		_caption(heading,Vector2(-.568,.414),28)
		_glyph(menu.CLOSE,"close",Vector2(.655,.414),.084,true,I18n.t("Close"))
	if pc.ps5 and pc.epoch >= 0 and pc.state != "checking":
		_console()
		return
	match pc.state:
		"list","scanning","apps": _catalog(pc.state=="apps")
		"quit_apps": _quit_confirmation()
		"guide": _guide()
		"manual":
			_row(20,pc.ip if pc.ip else "IP",-.19,.196,.8,not pc.editing_port)
			_row(21,pc.port if pc.port else "47989",.42,.196,.34,pc.editing_port)
			_line(I18n.t("PC IPv4 · base port (default 47989)"),.304).modulate = menu.MUTED
			for i in 12:
				_row(30+i,"123456789.0⌫"[i],-.43 + (i%3)*.19,.038 - (i/3)*.12,.17)
			_row(22,"Paste",.35,.038,.43)
			_row(23,"Clear",.35,-.082,.43)
			_row(24,"Connect",.35,-.322,.43,not pc.ip.is_empty(),not pc.ip.is_empty())
		"confirm","forget":
			Art.draw(menu,"pc",center+Vector2(0,.161),.36)
			_line(str(pc.data.name).left(30),-.071,true)
			_line("%s:%d" % [pc.endpoint.ip,pc.endpoint.port],-.164).modulate = menu.MUTED
			_row(25,"Forget this PC" if pc.state=="forget" else "Pair PC",0,-.348,.59,pc.state!="forget")
		"pin":
			Art.draw(menu,"link",center+Vector2(0,.201),.8)
			_line(str(pc.data.name).left(30),.032)
			_line(I18n.t("Enter the PIN on your PC"),-.05).modulate = menu.MUTED
			for i in str(pc.data.pin).length():
				var digit: Label3D = menu._label(str(pc.data.pin)[i],Vector3(center.x-.225+.15*i,-.18,.005),64)
				digit.font = menu.ui_bold_font()
				digit.modulate = menu.ACCENT
			_row(1,"Cancel",0,-.367,.35)
		"error":
			var renew: bool = pc._can_pair_again()
			if renew:
				_line(str(pc.data.get("name","")).left(30),.205,true)
				_line("%s:%d" % [pc.endpoint.ip,pc.endpoint.port],.104).modulate = menu.MUTED
			_line(I18n.t(pc._warn),-.055 if renew else .05)
			if pc.epoch >= 0:
				_row(2,"Find PCs",-.3,-.26,.5)
				if renew: _row(8,"Pair again",.3,-.26,.5,true)
				else: _row(7,"Retry" if pc.endpoint else "Enter IP",.3,-.26,.5,true)
		_:
			Art.draw(menu,"link",center+Vector2(0,.07),.86)
			var status := "Disconnecting…" if not pc._closing.is_empty() else "Waking the PS5, about half a minute…" if pc.waking else "Connecting…"
			if pc.waking: _row(441,"Cancel",0,-.33,.35)
			_line(I18n.t("Ending stream…" if pc._closing=="quit" else "Putting the PS5 in rest mode…" if pc._closing=="rest" else status),-.16)

func _ps_device(ip: String) -> void:
	menu._icon("gamepad", Vector3(center.x-.53,.324,.006),.072,menu.ACCENT)
	_caption("PS5    " + Address.short(ip), Vector2(-.463,.324),22)
	_row(400,"Enter address",.425,.324,.28)

## What has to stand between for this address, empty when nothing does. A PS5 refuses the stream at an IPv6
## address of its own.
func _ps_ports(ip: String) -> String:
	var place := Address.place(ip)
	return I18n.t(PS_RELAY) if place and ":" in ip else I18n.t(PS_PORTS) if place == 3 else ""

func _ps_number_pad(x: float, top: float, address: bool) -> void:
	for i in 12:
		if i == 9 and not address: continue
		var key := "123456789.0⌫"[i]
		_button(416+i,key,Vector2(x+(i%3-1)*.18,top-(i/3)*.116),Vector2(.16,.096))
		menu.set_label_size(menu._buttons.back().node.get_child(0),25)

## What the last press came to, else [usual].
func _ps_note(usual := "", y := -.5) -> void:
	if pc.ps_note: _small(I18n.t(pc.ps_note),y).modulate = menu.ACCENT
	else: _small(usual,y)

func _ps_link() -> void:
	var ip := str(pc.ps_fields[0])
	var account := str(pc.ps_fields[1])
	if pc.ps_focus == 0:
		var usable := Address.place(ip) > 0
		_caption(I18n.t("PS5 address"),Vector2(-.565,.351),25)
		_button(pc.PS_TYPING,"IPv4",Vector2(.055,.351),Vector2(.19,.086),true,not pc.ps_letters)
		_row(pc.PS_TYPING+1,"IPv6 · Domain name",.365,.351,.4,pc.ps_letters)
		_ps_note(_ps_ports(ip))
		var shown := ip if ip else "192.168.1.…"
		if pc.ps_letters and ip.is_empty(): shown = "2001:db8::…   ·   ps5.example.com"
		# The end is where it is being typed.
		while shown.length() > 8 and menu.text_width(shown,22) > .78: shown = "…"+shown.trim_prefix("…").substr(1)
		_button(400,shown,Vector2(-.123,.223),Vector2(.884,.097))
		_row(405,"Paste",.455,.223,.22)
		if pc.ps_letters:
			for i in pc.PS_LETTERS.length():
				_button(450+i,pc.PS_LETTERS[i],Vector2(-.514+(i%10)*.1142,.088-(i/10)*.114),Vector2(.102,.097))
		else: _ps_number_pad(0,.083,true)
		_row(404,"Clear",-.274,-.395,.244,false,not ip.is_empty())
		_row(437,"Continue",.145,-.395,.502,usable,usable)
		return
	if pc.ps_focus == 3:
		_line(I18n.t("Which PS5 is at this address?"),.333,true)
		_line(Address.short(ip,40),.236).modulate = menu.MUTED
		for i in pc.ps_paired.size():
			_button(pc.PS_KNOWN+i,menu._fit_title("%s   ·   %s" % [pc.ps_paired[i].name,Address.short(pc.ps_paired[i].ip)],"",.84,22),Vector2(0,.12-i*.122),Vector2(.9,.1),true,pc.ps_paired.size()==1)
		_row(pc.PS_OTHER,"Another PS5",0,-.3,.5)
		return
	if pc.ps_focus == 1 and pc.ps_manual_id:
		var wrong: bool = pc.ps_name_typed() or pc.ps_note == pc.PS_WRONG_ID
		_caption(I18n.t("PSN account ID"),Vector2(-.588,.351),25)
		_row(434,"Sign in to PSN",.372,.351,.44,wrong)
		# Right below the field: at the bottom of the page a first-time reader missed it.
		if wrong: _small(I18n.t(pc.PS_WRONG_ID),.134).modulate = menu.ACCENT
		else: _ps_note(I18n.t("12 characters ending in “=”, not your online ID (PSN name)"),.134)
		_button(401,account if account else "aB+/cD12…=",Vector2(-.203,.22),Vector2(.77,.096))
		_row(405,"Paste",.295,.22,.193)
		_row(404,"Clear",.502,.22,.179,false,not account.is_empty())
		for i in pc.PS_KEYS.length():
			_button(450+i,pc.ps_id_key(i),Vector2(-.54+(i%10)*.12,.04-(i/10)*.105),Vector2(.106,.091))
		_row(435,"Aa",-.473,-.39,.226,pc.ps_upper)
		_row(436,"⌫",-.22,-.39,.23,false,not account.is_empty())
		_row(437,"Continue",.302,-.39,.58,pc.ps_account_valid(),not account.is_empty())
		return
	if pc.ps_focus == 1:
		_ps_device(ip)
		_line(I18n.t("Use the same account as on your PS5."),.148,true)
		_button(434,I18n.t("Sign in to PSN"),Vector2(0,-.01),Vector2(.66,.122),true,true)
		_small(I18n.t("Gets your account ID for you"),-.106)
		_row(401,"Enter 12-character account ID",0,-.215,.66)
		if not account.is_empty():
			_button(437,I18n.t("Continue")+"   ·   "+account,Vector2(0,-.345),Vector2(.72,.087),pc.ps_account_valid())
		return
	menu._icon("gamepad",Vector3(center.x-.502,.292,.006),.093,menu.ACCENT)
	_caption("PS5",Vector2(-.425,.292),26)
	_button(400,Address.short(ip),Vector2(-.317,.169),Vector2(.5,.094))
	_caption(I18n.t("PSN account ID"),Vector2(-.563,.024),21,true)
	_button(401,account,Vector2(-.317,-.077),Vector2(.5,.094))
	_caption(I18n.t("Where is the code?"),Vector2(-.563,-.225),21)
	var hint := _caption(I18n.t("PS5 → Settings → System → Remote Play → Link Device"),Vector2(-.563,-.323),19,true)
	hint.width = .5 / hint.pixel_size
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var digits := str(pc.ps_fields[2]).rpad(8,"–")
	menu._label(I18n.t("8-digit code"),Vector3(center.x+.319,.342,.006),22)
	_button(402,digits.left(4)+"   "+digits.right(4),Vector2(.319,.212),Vector2(.52,.128))
	var code: Label3D = menu._buttons.back().node.get_child(0)
	code.font = menu.ui_bold_font()
	menu.set_label_size(code,32)
	_ps_number_pad(.319,.057,false)
	_row(405,"Paste",.139,-.291,.16)
	_ps_note()
	_button(406,I18n.t("Pair"),Vector2(.319,-.414),Vector2(.52,.092),pc.ps_ready(),pc.ps_ready())

func _ps_start() -> void:
	menu._icon("gamepad",Vector3(center.x-.53,.333,.006),.072,menu.ACCENT)
	var ip := str(pc.endpoint.ip)
	_caption(menu._fit_title(pc.ps_name(ip),"    " + Address.short(ip),.57,23),Vector2(-.464,.333),23)
	for host in pc.data.get("hosts",[]):
		if host.ip == pc.endpoint.ip: _ps_power(host,Vector2(.13,.333))
	_row(408,"Remove address" if pc.ps_other_addresses(ip) else "Remove pairing",-.379,-.389,.371)
	_caption(I18n.t("Resolution"),Vector2(-.565,.207),20,true)
	for i in pc.PS_QUALITY.size():
		var size: int = pc.PS_PROFILES.keys()[i]
		_button(pc.PS_QUALITY[i],pc.PROFILES[size],Vector2(-.0785+.1885*i,.207),Vector2(.1765,.086),true,pc.profile==size)
	_caption(I18n.t("Frame rate"),Vector2(-.565,.099),20,true)
	for id in pc.PS_FRAMES:
		_button(id,"%d fps" % pc.PS_FRAMES[id],Vector2(.01 if id==492 else .397,.099),Vector2(.36,.086),true,pc.ps_fps==pc.PS_FRAMES[id])
	_caption(I18n.t("Video mode"),Vector2(-.565,-.009),20,true)
	_row(412,"Prefer quality",.01,-.009,.36,pc.ps_hevc)
	_row(433,"Prefer compatibility",.397,-.009,.36,not pc.ps_hevc)
	_caption(I18n.t("Bitrate"),Vector2(-.565,-.117),20,true)
	_button(413,"−",Vector2(-.092,-.117),Vector2(.157,.086),pc.ps_next_rate(false)!=pc.ps_rate)
	menu._label("%d Mbps" % pc.ps_rate,Vector3(center.x+.20,-.117,.006),22)
	_button(414,"+",Vector2(.498,-.117),Vector2(.157,.086),pc.ps_next_rate(true)!=pc.ps_rate)
	_caption(I18n.t("Login PIN"),Vector2(-.565,-.225),20,true)
	_button(428,pc.ps_login if pc.ps_login else I18n.t("Optional"),Vector2(.204,-.225),Vector2(.746,.086))
	_button(407,I18n.t("Start streaming"),Vector2(.204,-.389),Vector2(.746,.115),true,true)

## Whether the console is on, resting or away. Nothing until it is known.
func _ps_power(host: Dictionary, xy: Vector2, parent: Node = null) -> void:
	var on := str(host.get("power",""))
	if not PS_POWER.has(on): return
	var label := _caption("●  "+I18n.t(PS_POWER[on]),xy,18,on!="on",parent)
	if on == "on": label.modulate = menu.ACCENT

func _console() -> void:
	match pc.state:
		"list","scanning":
			_glyph(415,"refresh",Vector2(.53,.45),.082,pc.state != "scanning",I18n.t("Refresh"))
			var hosts: Array = pc.data.get("hosts",[])
			if hosts.is_empty():
				_line(I18n.t("Searching…" if pc.state == "scanning" else "Enable Remote Play on PS5"),.13,true)
			for i in mini(4,hosts.size()-pc.offset):
				var host: Dictionary = hosts[pc.offset+i]
				var y := .255-.141*i
				_button(100+pc.offset+i,"",Vector2(0,y),Vector2(1.14,.122))
				var card: Dictionary = menu._buttons.back()
				menu._icon("gamepad",Vector3(-.488,0,.006),.077,menu.ACCENT,card.node)
				_caption(menu._fit_title(pc.ps_name(host.ip),"",.265,22),Vector2(-.402,.023),22,false,card.node)
				var ip := str(host.ip)
				var most := 24
				while most > 8 and menu.text_width(Address.short(ip,most),18) > .25: most -= 2
				_caption(Address.short(ip,most),Vector2(-.402,-.025),18,true,card.node)
				_ps_power(host,Vector2(-.12,0),card.node)
				_caption(I18n.t("Connect" if host.paired else "Pair"),Vector2(.246,0),21,false,card.node)
				menu._icon("next",Vector3(.497,0,.006),.04,menu.ACCENT,card.node)
			if hosts.size() > 4:
				_glyph(5,"previous",Vector2(-.46,-.34),.08,pc.offset>0)
				_glyph(6,"next",Vector2(.46,-.34),.08,pc.offset+4<hosts.size())
			_row(403,"Enter address",0,-.34,.5,hosts.is_empty())
		"manual": _ps_link()
		"confirm": _ps_start()
		"pin":
			_line(I18n.t("Login PIN"),.356,true)
			_line(str(pc.ps_login).rpad(4,"–"),.236,true)
			_ps_number_pad(0,.093,false)
			_row(429,"Done",0,-.39,.52,true,pc.ps_login.length() in [0,4])
		"forget":
			var ip := str(pc.endpoint.ip)
			var others: Array = pc.ps_other_addresses(ip)
			_line(I18n.t("Remove this address?" if others else "Remove PS5 pairing?"),.27,true)
			_line(menu._fit_title(pc.ps_name(ip),"   ·   " + Address.short(ip),1.0,20),.145)
			_line(I18n.t("The PS5 stays paired at {ip}.").format({"ip":Address.short(others[0])}) if others else I18n.t("This headset will need to pair again to connect."),-.015)
			_row(432,"Cancel",-.28,-.26,.47,true)
			_row(409,"Remove address" if others else "Remove pairing",.28,-.26,.47)
		"error":
			var reason: String = pc.failure
			var ip := str(pc.endpoint.get("ip",""))
			if reason == "name":
				_line(I18n.t("Domain name not found"),.2,true)
				_line(Address.short(ip,60),.06).modulate = menu.MUTED
				_row(415,"Retry",0,-.29,.48,true)
				return
			if reason in ["asleep","stream"] and _ps_ports(ip):
				_line(I18n.t("The PS5 is not responding" if reason=="asleep" else "PS5 connection failed"),.2,true)
				_line(_ps_ports(ip),.01).modulate = menu.MUTED
				_row(415,"Retry",0,-.29,.48,true)
				return
			if reason == "asleep":
				_line(I18n.t("The PS5 is not responding"),.2,true)
				_line(I18n.t("Turn the PS5 on. To wake it from this headset, allow turning it on from the network: Settings → System → Power Saving → Features Available in Rest Mode"),-.01).modulate = menu.MUTED
				_row(415,"Retry",0,-.29,.48,true)
				return
			_line(I18n.t("Check the account ID and 8-digit link code" if reason in ["account","pair"] else "Check the address" if reason=="address" else "PS5 connection failed"),.04,true)
			_row(415,"Retry",0,-.25,.48,true)

func _quit_confirmation() -> void:
	if pc.ps5:
		_line(I18n.t("Put the PS5 in rest mode?"),.15,true)
		_line(I18n.t("The stream ends. Connecting again wakes it up."),.02).modulate = menu.MUTED
		_row(1,"Cancel",-.266,-.183,.48)
		_row(71,"Rest mode",.266,-.183,.48,true)
		return
	_line(I18n.t("End stream on PC?"),.186,true)
	_line(menu._fit_title(pc.quit_subject(),"",1.05,20),.083).modulate = menu.MUTED
	var warning := _line(I18n.t("All clients will disconnect and the app may close. Save your work first."),-.027)
	warning.width = 1.08 / warning.pixel_size
	_row(1,"Cancel",-.266,-.183,.48,true)
	_row(71,"End stream",.266,-.183,.48)

func _guide() -> void:
	Art.draw(menu,"link",center+Vector2(-.442,.271),.456)
	var hint := _caption(I18n.t("Install any one of these on your PC"),Vector2(-.136,.271),22)
	hint.width = .81 / hint.pixel_size
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for i in range(pc.SITES.size()):
		var y := .105 - i*.122
		_button(80+i,"",Vector2(0,y),Vector2(1.356,.084))
		var card: Dictionary = menu._buttons.back()
		card.caption_grown = true
		card.fixed_ink = true
		_caption(pc.SITES[i][0],Vector2(-.642,0),19,false,card.node)
		var url := _caption(pc.SITES[i][1],Vector2(-.313,0),19,true,card.node)
		url.modulate = menu.MUTED.lerp(card.foreground,.53)
		menu._icon("check" if pc._copied==i else "copy",Vector3(.613,0,.006),.038,menu.ACCENT,card.node)
	_caption(I18n.t("Same network · enter the PIN on your PC"),Vector2(-.66,-.425),18,true)
	_row(2,"Find PCs",.481,-.425,.39,true)

static func profile_row(panel: Node, session: Node, first: int, centre: Vector2, width: float) -> void:
	var pitch: float = (width+.015)/session.PROFILE_ORDER.size()
	for j in session.PROFILE_ORDER.size():
		var i: int = session.PROFILE_ORDER[j]
		var pixels: Vector2i = session.Screen.RESOLUTIONS[i]
		var xy := centre+Vector2(pitch*(j+.5)-.5*(width+.015),0)
		panel._button(first+i,session.PROFILES[i],xy,Vector2(pitch-.015,.078),true,"",session.profile==i)
		panel._tips[first+i] = "%d×%d · %s · %d Mbps" % [pixels.x,pixels.y,
			"32:9" if pixels.x*9 == pixels.y*32 else "16:9",session.bitrate(i)]

static func bitrate_row(session: Node) -> Dictionary:
	var preset: int = session.RATES[session.profile]
	return {"key":BITRATE,"value":session.bitrate(session.profile),"slider":true,"span":RATE_SPAN,
		"unit":" Mbps","decimals":0,"value_width":.21,"nudge_step":1,"tick":preset,
		"reset_value":preset,"release_only":true}

func _catalog(apps: bool) -> void:
	var items: Array = pc.data.apps if apps else pc.data.hosts
	if apps and int(pc.data.running) > 0:
		_row(70,"End stream",0,.35,.42)
	if not apps:
		_glyph(2,"refresh",Vector2(.525,.46 if base else .414),.084,pc.state != "scanning",I18n.t("Find PCs"))
		if not items.is_empty(): _glyph(4,"help",Vector2(.408,.46 if base else .414),.084,true,I18n.t("Setup guide"))
	if items.is_empty():
		Art.draw(menu,"link",center+Vector2(0,.137),.95)
		_line(I18n.t("No apps on this PC" if apps else "Searching…" if pc.state == "scanning" else "No PCs found"),-.1,true)
		if not apps:
			_line(I18n.t("Install and run Sunshine or similar streaming software on your PC"),-.193).modulate = menu.MUTED
			_row(4,"Setup guide",-.246,-.352,.44)
			_row(3,"Enter IP",.246,-.352,.44,true)
		return
	var n := mini(4,items.size()-pc.offset)
	var large := items.size() <= 2
	var paged_apps := apps and items.size()>4
	for i in n:
		var item: Dictionary = items[i+pc.offset]
		var xy := Vector2(-.346 if i%2==0 else .346, .158 - (i/2)*.265)
		if paged_apps: xy.y = .178 - (i/2)*.232
		if large: xy = Vector2(0 if n==1 else xy.x, .018)
		var running: bool = apps and int(item.id)==int(pc.data.running)
		var available: bool = not apps or running or int(pc.data.running)==0
		_button(100+pc.offset+i,"",xy,Vector2(.658,.543 if large else .212 if paged_apps else .242),available)
		var card: Dictionary = menu._buttons.back()
		card.caption_grown = true
		card.fixed_ink = true
		var label := str(item.name).replace("\n"," ")
		if large:
			if not apps or label.to_lower() in ["desktop","桌面","デスクトップ"]:
				Art.draw(menu,"pc",Vector2(0,.083),.319,card.node)
			else: menu._icon("gamepad",Vector3(0,.083,.005),.223,menu.ACCENT,card.node)
			var name_label: Label3D = menu._label(label.left(24),Vector3(0,-.092,.005),26,card.node)
			name_label.font = menu.ui_bold_font()
			if name_label.get_aabb().size.x > .56: menu.set_label_size(name_label,18)
			var detail := I18n.t("Resume" if running else "Connect") if apps else "%s:%d" % [item.ip,item.port]
			menu._label(detail,Vector3(0,-.176,.005),19,card.node).modulate = menu.MUTED
			if not apps and item.paired:
				menu._icon("check",Vector3(-.259,.204,.005),.051,menu.ACCENT,card.node)
				_glyph(300+pc.offset+i,"more",xy+Vector2(.258,.204),.09,true,I18n.t("Forget this PC"))
				menu._buttons.back().node.position.z += .009
			elif available: menu._icon("play",Vector3(.255,-.177,.005),.044,menu.ACCENT,card.node)
			continue
		if not apps or label.to_lower() in ["desktop","桌面","デスクトップ"]:
			Art.draw(menu,"pc",Vector2(-.217,0),.191,card.node)
		else: menu._icon("gamepad",Vector3(-.214,0,.005),.115,menu.ACCENT,card.node)
		var title := _caption(label.left(24),Vector2(-.096,.041),22,false,card.node)
		if title.get_aabb().size.x > .38: menu.set_label_size(title,16)
		while title.text.length() > 4 and title.get_aabb().size.x > .38:
			title.text = title.text.left(title.text.length()-2) + "…"
		var subtitle := I18n.t("Resume" if running else "Connect") if apps else "%s:%d" % [item.ip,item.port]
		_caption(subtitle, Vector2(-.096,-.02),16,true,card.node)
		if not apps and item.paired:
			menu._icon("check",Vector3(-.075,-.079,.005),.039,menu.ACCENT,card.node)
			_glyph(300+pc.offset+i,"more",xy+Vector2(.258,-.061),.079,true,I18n.t("Forget this PC"))
			menu._buttons.back().node.position.z += .009
		elif available: menu._icon("play",Vector3(.26,-.055,.005),.045,menu.ACCENT,card.node)
	if items.size()>4:
		var y := -.22 if apps else -.285
		_glyph(5,"previous",Vector2(-.14,y),.079,pc.offset>0)
		_line("%d / %d" % [1+pc.offset/4,ceili(items.size()/4.0)],y)
		_glyph(6,"next",Vector2(.14,y),.079,pc.offset+4<items.size())
	if apps:
		if int(pc.data.running) == 0: _line(I18n.t(pc._mouse_hint()),.337)
		menu._icon("quality",Vector3(center.x-.627,-.32,.005),.07,menu.MUTED)
		profile_row(menu,pc,base+10,center+Vector2(.055,-.32),1.22)
		_caption(I18n.t("Target bitrate"),Vector2(-.656,-.422),18)
		var fields: RefCounted = menu.choices if base else pc.fields
		fields.begin("pc_apps_%d" % pc.profile)
		fields.field(null,bitrate_row(pc),center+Vector2(.18,-.422),.97,.069)
	else:
		_caption(I18n.t("Searching…" if pc.state=="scanning" else "Same local network · or enter the PC address"),Vector2(-.665,-.385),17,true)
		_row(3,"Enter IP",.488,-.387,.375,true)

func _button(id: int, title: String, xy: Vector2, size: Vector2, enabled := true, chosen := false) -> void:
	menu._button(base+id,title,center+xy,size,enabled,"",chosen)

func _glyph(id: int, icon: String, xy: Vector2, size: float, enabled := true, tip := "") -> void:
	menu._glyph(base+id,icon,center+xy,size,enabled,tip)

func _row(id: int, title: String, x: float, y: float, w: float, chosen := false, enabled := true) -> void:
	_button(id,I18n.t(title),Vector2(x,y),Vector2(w,.086),enabled,chosen)

func _line(text: String, y: float, large := false) -> Label3D:
	var item: Label3D = menu._label(text,Vector3(center.x,y,.005),28 if large else 20)
	item.width = 1.3 / item.pixel_size
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return item

func _small(text: String, y: float) -> Label3D:
	var line := _line(text,y)
	menu.set_label_size(line,17)
	line.width = 1.2 / line.pixel_size
	line.modulate = menu.MUTED
	return line

func _caption(value: String, xy: Vector2, font_size := 20, muted := false, parent: Node = null) -> Label3D:
	if not parent: xy += center
	var label: Label3D = menu._label(value,Vector3(xy.x,xy.y,.006),font_size,parent if parent else menu)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if muted: label.modulate = menu.MUTED
	else: label.font = menu.ui_bold_font()
	return label

extends RefCounted
## Connection pages share the library's ray targets, backdrop and navigation.
## The desktop preview can also draw the same pages on a standalone RayMenu.
const I18n := preload("res://scripts/i18n.gd")
const Art := preload("res://scripts/toolbox/pc_illustration.gd")
const BASE := 982000
const BITRATE := "pc_bitrate"
const RATE_SPAN := Vector3(5,150,1)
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
	if base:
		menu._button(menu.BACK, "", Vector2(-.52,.46), Vector2(.09,.07), true, "back")
		var label: Label3D = menu._label(heading, Vector3(.13,.46,.004), 24)
		label.font = menu.ui_bold_font()
		if label.get_aabb().size.x > .68: menu.set_label_size(label,18)
	else:
		_glyph(1,"back",Vector2(-.655,.414),.084,true,I18n.t("Back"))
		_caption(heading,Vector2(-.568,.414),28)
		_glyph(menu.CLOSE,"close",Vector2(.655,.414),.084,true,I18n.t("Close"))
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
			var status := "Connecting…" if pc._closing.is_empty() else "Disconnecting…"
			_line(I18n.t("Ending stream…" if pc._closing=="quit" else status),-.16)

func _quit_confirmation() -> void:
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

func _caption(value: String, xy: Vector2, font_size := 20, muted := false, parent: Node = null) -> Label3D:
	if not parent: xy += center
	var label: Label3D = menu._label(value,Vector3(xy.x,xy.y,.006),font_size,parent if parent else menu)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if muted: label.modulate = menu.MUTED
	else: label.font = menu.ui_bold_font()
	return label

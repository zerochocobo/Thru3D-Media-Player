extends RefCounted
## Which key of the PS5's controller each key of the VR controllers is: the two VR controllers at the
## sides, the PS5's in the middle, a line for every key that has a neighbour there. The four symbols
## say it themselves, so they stand next to their VR key in their own colours instead of a line across
## the whole picture. Keys the VR controllers lack carry the colour of the row under the picture.
## A computer sees an Xbox gamepad ([pc]): letters for symbols, left stick and D-pad change places.
const Triggers := preload("res://scripts/toolbox/ps5_triggers.gd")
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const MenuIcons := preload("res://scripts/menu_icons.gd")
## Drawn in millimetres of the panel.
const SIZE := Vector2(1240,470)
const RASTER := 1.6
const TRIGGER := "#e07b1f"
const GRIP := "#159e92"
const STICK := "#8467ea"
const TRIANGLE := "#2fa866"
const CIRCLE := "#e2484d"
const CROSS := "#3d7df0"
const SQUARE := "#d857a0"
const YELLOW := "#c98a00"
## By face key: lower, right, left, upper.
const FACE_COLOURS := [CROSS,CIRCLE,SQUARE,TRIANGLE]
const PC_COLOURS := [TRIANGLE,CIRCLE,CROSS,YELLOW]
const PC_FACES := [[748,199],[782,165],[714,165],[748,131]]
static var _textures := {}

static func _hex(color: Color) -> String: return "#" + color.to_html(false)

static func symbol(kind: String, x: float, y: float, r: float, width := 4.0) -> String:
	match kind:
		"triangle": return '<path d="M%f %fL%f %fH%fZ" stroke="%s" stroke-width="%f" fill="none"/>' % [x,y-r,x+r*.95,y+r*.7,x-r*.95,TRIANGLE,width]
		"circle": return '<circle cx="%f" cy="%f" r="%f" stroke="%s" stroke-width="%f" fill="none"/>' % [x,y,r*.92,CIRCLE,width]
		"cross": return '<path d="M%f %fL%f %fM%f %fL%f %f" stroke="%s" stroke-width="%f" fill="none"/>' % [x-r*.8,y-r*.8,x+r*.8,y+r*.8,x+r*.8,y-r*.8,x-r*.8,y+r*.8,CROSS,width]
	return '<rect x="%f" y="%f" width="%f" height="%f" stroke="%s" stroke-width="%f" fill="none"/>' % [x-r*.8,y-r*.8,r*1.6,r*1.6,SQUARE,width]

static func _line(path: String, colour: String, back: String) -> String:
	# A gap in the panel's colour lets one line pass over another.
	return '<path d="%s" fill="none" stroke="%s" stroke-width="13"/><path d="%s" fill="none" stroke="%s" stroke-width="4.5"/>' % [path,back,path,colour]

## The left half. The right half is the same picture mirrored, apart from the keys themselves.
static func _half(ink: String, body: String, face: String, back: String, other: String, left: bool, pc := false) -> String:
	# The left stick of an Xbox gamepad is level with the VR controller's.
	var stick := Vector2i(494,158) if pc and left else Vector2i(556,252)
	var svg := ""
	# VR controller: handle, head, trigger, grip, stick.
	svg += '<rect x="128" y="190" width="70" height="250" rx="35" fill="%s"/>' % body
	svg += '<circle cx="172" cy="158" r="86" fill="%s"/>' % body
	svg += _line("M214 52H452",TRIGGER,back)
	svg += _line("M226 158H478" if pc and left else "M226 158H372Q386 158 386 172V238Q386 252 400 252H540",STICK,back)
	svg += _line("M206 292H332Q346 292 346 278V98Q346 84 360 84H446",GRIP,back)
	svg += '<rect x="132" y="36" width="84" height="33" rx="13" fill="%s"/>' % TRIGGER
	svg += '<rect x="174" y="242" width="30" height="100" rx="14" fill="%s"/>' % GRIP
	svg += '<circle cx="203" cy="158" r="33" fill="%s"/><circle cx="203" cy="158" r="19" fill="%s"/>' % [STICK,face]
	# Shoulders and stick of the PS5 controller.
	svg += '<rect x="452" y="36" width="86" height="31" rx="11" fill="%s"/><rect x="444" y="72" width="98" height="24" rx="10" fill="%s"/>' % [TRIGGER,GRIP]
	svg += '<circle cx="%d" cy="%d" r="31" fill="%s"/><circle cx="%d" cy="%d" r="18" fill="%s"/>' % [stick.x,stick.y,STICK,stick.x,stick.y,face]
	return svg

## The four symbols of a layout as text, in the order everyone reads the keys: A, B, X, Y.
static func symbols_text(layout: int, pc := false) -> String:
	var parts := []
	for i in 4:
		var face: int = Triggers.LAYOUTS[layout][i]
		parts.append("ABXY"[i] + ("→"+"ABXY"[face] if pc else " "+Triggers.SYMBOLS[face]))
	return "   ".join(parts)

static func picture(layout := 0, pc := false) -> Texture2D:
	var ink := _hex(UiTheme.color("text"))
	var back := UiTheme.color("panel")
	var tile := UiTheme.color("tile")
	var key := "%s%s%d%s" % [ink,_hex(back),layout,"pc" if pc else ""]
	if _textures.has(key): return _textures[key]
	var body := _hex(back.lerp(UiTheme.color("text"),.16))
	var shell := _hex(back.lerp(UiTheme.color("text"),.09))
	var face := _hex(back)
	var other := _hex(UiTheme.color("accent"))
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d"><g stroke-linecap="round" stroke-linejoin="round">' % [SIZE.x*RASTER,SIZE.y*RASTER,SIZE.x,SIZE.y]
	# The gamepad's body.
	svg += '<path d="M470 122Q482 100 520 100H720Q758 100 770 122Q812 210 826 312Q832 386 790 388Q760 388 738 340Q724 312 698 312H542Q516 312 502 340Q480 388 450 388Q408 386 414 312Q428 210 470 122Z" fill="%s" stroke="%s" stroke-width="3"/>' % [shell,body]
	svg += _half(ink,body,face,face,other,true,pc)
	svg += '<g transform="translate(%f 0) scale(-1 1)">%s</g>' % [SIZE.x,_half(ink,body,face,face,other,false,pc)]
	# D-pad, Create, touchpad, Options, PS: the keys under the picture.
	if pc: svg += '<g transform="translate(556 252) scale(1.25) translate(-504 -163)">'
	svg += '<path d="M480 153H494V139Q494 135 498 135H510Q514 135 514 139V153H528Q532 153 532 157V169Q532 173 528 173H514V187Q514 191 510 191H498Q494 191 494 187V173H480Q476 173 476 169V157Q476 153 480 153Z" fill="%s"/>' % other
	if pc:
		svg += '</g><circle cx="620" cy="130" r="22" fill="%s"/>' % other
		svg += '<g transform="translate(607.4 117.4) scale(1.05)">%s</g>' % MenuIcons.PATHS.pad_xbox.replace("white",face)
		for entry in [["pad_back",575],["ps_options",665]]:
			svg += '<circle cx="%d" cy="176" r="15" fill="%s"/><g transform="translate(%f 167) scale(.75)" stroke="%s" fill="none">%s</g>' % [entry[1],other,entry[1]-9.0,face,MenuIcons.PATHS[entry[0]]]
	else: svg += '<path d="M560 112H680Q690 112 688 122L680 172Q678 182 668 182H572Q562 182 560 172L552 122Q550 112 560 112Z" fill="%s"/>' % other
	if not pc: svg += '<rect x="531" y="116" width="11" height="28" rx="5.5" fill="%s"/><rect x="698" y="116" width="11" height="28" rx="5.5" fill="%s"/>' % [other,other]
	if not pc: svg += '<g transform="translate(600 232) scale(1.66)">%s</g>' % MenuIcons.PATHS.ps_logo.replace("white",other)
	if pc:
		for i in 4: svg += '<circle cx="%d" cy="%d" r="17" fill="%s"/>' % [PC_FACES[i][0],PC_FACES[i][1],PC_COLOURS[i]]
	for entry in [] if pc else [["triangle",736,134],["circle",766,163],["cross",736,192],["square",706,163]]:
		svg += '<circle cx="%d" cy="%d" r="15" fill="%s"/>' % [entry[1],entry[2],face] + symbol(entry[0],entry[1],entry[2],8.0,3.4)
	# Face keys of the VR controllers with the symbol beside them.
	var places := [[1112,184,1210,184],[1104,124,1210,96],[128,184,30,184],[136,124,30,96]] # A, B, X, Y
	for i in 4:
		var kind: int = Triggers.LAYOUTS[layout][i]
		var entry: Array = [["cross","circle","square","triangle"][kind]] + places[i]
		var colour: String = (PC_COLOURS if pc else FACE_COLOURS)[kind]
		svg += '<path d="M%d %dL%d %d" stroke="%s" stroke-width="4.5"/>' % [entry[1],entry[2],entry[3],entry[4],colour]
		svg += '<circle cx="%d" cy="%d" r="23" fill="%s"/>' % [entry[1],entry[2],colour]
		svg += '<circle cx="%d" cy="%d" r="27" fill="%s" stroke="%s" stroke-width="4"/>' % [entry[3],entry[4],face,colour]
		if not pc: svg += symbol(entry[0],entry[3],entry[4],13.0,4.6)
	# The left Menu key opens the player's own menu.
	svg += '<path d="M180 212L96 258" stroke="%s" stroke-width="4"/><circle cx="180" cy="212" r="12" fill="%s"/>' % [ink,ink]
	svg += "</g></svg>"
	var image := Image.new()
	if image.load_svg_from_string(svg) != OK: return null
	image.fix_alpha_edges()
	image.generate_mipmaps()
	_textures[key] = ImageTexture.create_from_image(image)
	return _textures[key]

## What A and B are in a layout, on a button that chooses it.
static func right_hand(menu: Node3D, button: Dictionary, layout: int, pc := false) -> void:
	for i in 2:
		var face: int = Triggers.LAYOUTS[layout][i]
		var kind: String = "pc%d" % face if pc else ["cross","circle","square","triangle"][face]
		if not _textures.has(kind):
			# On a light disc of its own: a chosen button is as blue as the cross.
			var image := Image.new()
			image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 48 48"><g stroke-linecap="round" stroke-linejoin="round"><circle cx="24" cy="24" r="23" fill="white"/>%s</g></svg>' % (
				'<circle cx="24" cy="24" r="20" fill="%s"/>' % PC_COLOURS[face] if pc else symbol(kind,24,24,12.0,4.4)))
			image.fix_alpha_edges()
			image.generate_mipmaps()
			_textures[kind] = ImageTexture.create_from_image(image)
		var x := -.041 + i*.08
		var letter: Label3D = menu._label("AB"[i],Vector3(x-.021,0,.006),20,button.node)
		letter.modulate = button.foreground
		letter.font = menu.ui_bold_font()
		var disc := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2.ONE*.042
		disc.mesh = mesh
		disc.position = Vector3(x+.018,0,.005)
		var material: StandardMaterial3D = menu._material(Color.WHITE,13)
		material.albedo_texture = _textures[kind]
		disc.material_override = material
		button.node.add_child(disc)
		if pc:
			var name: Label3D = menu._label("ABXY"[face],Vector3(x+.018,0,.007),16,button.node)
			name.modulate = Color.WHITE
			name.render_priority = 14
			name.font = menu.ui_bold_font()

## Draws the map on [menu], centred at [centre].
static func draw(menu: Node3D, centre: Vector2, layout := 0, pc := false) -> void:
	var node := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = SIZE*.001
	node.mesh = mesh
	node.position = Vector3(centre.x,centre.y,.004)
	var material: StandardMaterial3D = menu._material(Color.WHITE,12)
	material.albedo_texture = picture(layout,pc)
	node.material_override = material
	menu.add_child(node)
	menu._decorations.append(node)
	var place := func(text: String, x: float, y: float, size: int, color: Color, room := 200.0, bold := false) -> Label3D:
		# A label knows its own size only after the next frame; the font knows it now.
		while size > 11 and menu.text_width(text,size) > room*.001: size -= 1
		var label: Label3D = menu._label(text,Vector3(centre.x+(x-SIZE.x*.5)*.001,centre.y-(y-SIZE.y*.5)*.001,.006),size)
		label.modulate = color
		label.render_priority = 14
		if bold: label.font = menu.ui_bold_font()
		return label
	var ink := UiTheme.color("text")
	for side in [[0,1.0,"X","Y"],[1,-1.0,"A","B"]]:
		var at := func(x: float) -> float: return x if side[0] == 0 else SIZE.x-x
		place.call(I18n.t("Trigger"),at.call(288),32,18,ink,130)
		place.call(I18n.t("Stick"),at.call(290),138,18,ink,84)
		place.call(I18n.t("Grip"),at.call(268),272,18,ink,110)
		place.call((["LT","RT"] if pc else ["L2","R2"])[side[0]],at.call(495),51.5,15,Color.WHITE,80,true)
		place.call((["LB","RB"] if pc else ["L1","R1"])[side[0]],at.call(493),84,14,Color.WHITE,80,true)
		var beside: bool = pc and side[0] == 0
		place.call((["LS","RS"] if pc else ["L3","R3"])[side[0]],494.0 if beside else at.call(556),158 if beside else 252,12,ink,40,true)
		# Pressing the stick is a key of its own, which L3 alone does not tell anyone.
		place.call(I18n.t("Stick press"),494.0 if beside else at.call(556),204 if beside else 298,14,ink,120)
		place.call(side[3],at.call(136),124,16,Color.WHITE,40,true)
		place.call(side[2],at.call(128),184,16,Color.WHITE,40,true)
	place.call(I18n.t("Menu button"),58,276,17,ink,112)
	if pc:
		var spots := [[1210,184],[1210,96],[30,184],[30,96]] # beside A, B, X, Y
		for i in 4:
			place.call("ABXY"[i],PC_FACES[i][0],PC_FACES[i][1],14,Color.WHITE,40,true)
			var face: int = Triggers.LAYOUTS[layout][i]
			place.call("ABXY"[face],spots[i][0],spots[i][1],19,Color(PC_COLOURS[face]),44,true)

## The row under the picture, as it looks there, in the colour its keys have on the map.
static func strip(menu: Node3D, keys: Array, centre: Vector2) -> void:
	var accent := UiTheme.color("accent")
	var pitch := .066
	var left := centre.x-pitch*(keys.size()-1)*.5
	var y := centre.y
	for i in keys.size():
		var own: bool = keys[i][0] == "menu"
		var at := Vector2(left+pitch*i,y)
		var disc: MeshInstance3D = menu._decoration(Vector2.ONE*.048,at,UiTheme.color("text") if own else accent)
		disc.material_override.set_shader_parameter("corner_radius",.024)
		menu._icon(keys[i][0],Vector3(at.x,y,.006),.030,UiTheme.color("panel") if own else UiTheme.color("primary_ink"),menu)
		if keys[i][1]:
			var name: Label3D = menu._label(keys[i][1],Vector3(at.x,y-.037,.006),13)
			name.modulate = UiTheme.color("text")

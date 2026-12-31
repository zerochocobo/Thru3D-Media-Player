extends RefCounted
## The chart holds seat plans, never the other rooms' models. Only the open
## block has individual ray targets. The smaller studio fits on a single page.
const I18n := preload("res://scripts/i18n.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const AREA := 10800
const ALL := 10810
const CONFIRM := 10814
const SEAT := 10820
const HALL := 10860
const DECOR := 10870
const VHS := Halls.VHS
const HALL_IDS := Halls.PUBLIC + [VHS]
const HALL_NAMES := {Halls.GRAND:"Grand", Halls.SCOPE:"Scope", Halls.STUDIO:"Studio", VHS:"VHS room"}
const WALL_ART := ["Off", "Drama", "Sci-fi"]
const CHART_MIDDLE := -.168
const CHART_HEIGHT := .512
# One-based boundaries. The centre block straddles the screen axis.
const BLOCKS := {
	Halls.GRAND: [[1, 6, 11, 15], [1, 9, 16, 24]],
	Halls.SCOPE: [[1, 5, 9], [1, 5, 12, 16]],
}
var zone := -1
var from_adjust: bool
var direct := false
var selected: String
var current: String
var screen: Dictionary
var seats := {}
var _art := preload("res://scripts/environments/cinema_chart_art.gd").new()
var hall: String
var active_hall: String
var halls: Dictionary
var revealed: bool
var decor: int
var _previews := {}
var _direct_area: Rect2i

func _init(plan: Dictionary, adjust: bool) -> void:
	from_adjust = adjust
	active_hall = str(plan.get("hall", Halls.GRAND))
	halls = plan.get("halls", {active_hall: plan})
	revealed = plan.get("revealed", false)
	decor = int(plan.get("decor", 1))
	_preview(active_hall)

func _preview(id: String) -> void:
	if not hall.is_empty(): _previews[hall] = selected
	hall = id
	var plan: Dictionary = halls[hall]
	screen = plan.screen
	current = plan.current if hall == active_hall else ""
	seats.clear()
	zone = -1
	_direct_area = Rect2i(Vector2i.ONE, Vector2i.ZERO)
	for seat: Dictionary in plan.seats:
		seats[seat.id] = seat
		if not BLOCKS.has(hall):
			_direct_area.size = _direct_area.size.max(Vector2i(seat.column, seat.row))
	var initial: String = current if seats.has(current) else plan.last
	selected = _previews.get(hall, initial if seats.has(initial) else plan.default)

func _id(row: int, column: int) -> String:
	return "%s%02d" % [String.chr(64 + row), column]

func _area(index: int) -> Rect2i:
	if not BLOCKS.has(hall): return _direct_area
	var rows: Array = BLOCKS[hall][0]
	var columns: Array = BLOCKS[hall][1]
	var col := index % 3
	var row := index / 3
	return Rect2i(columns[col], rows[row], columns[col+1]-columns[col], rows[row+1]-rows[row])

func _chair_ink(menu, id: String, detail: bool) -> Color:
	if id == selected: return menu.ACCENT
	if id == current: return Color("ffc781")
	if menu.UiTheme.light(): return Color("bbc7d6") if detail else Color("718197")
	return Color("47566c") if detail else Color("a3b5cd")

func _target(menu, target: int, centre: Vector2, size: Vector2, caption: String = "", enabled: bool = true) -> Dictionary:
	menu._button(target,caption,centre,size,enabled)
	var b: Dictionary = menu._buttons.back()
	menu._quiet_face(b)
	b.caption_grown = true
	b.fixed_ink = true
	b.node.material_override.set_shader_parameter("rim",0.)
	b.node.material_override.set_shader_parameter("corner_radius",.015)
	b.hover_color = Color(menu.PANEL.lerp(menu.ACCENT,.29),1.) # Solid: a translucent one hides the seats in the headset.
	return b

func _overview(menu) -> void:
	var rows: Array = BLOCKS[hall][0]
	var cols: Array = BLOCKS[hall][1]
	var count: int = rows.back()-1
	var front := CHART_MIDDLE + CHART_HEIGHT*.5
	var dy := (CHART_HEIGHT-.026*(rows.size()-2))/count
	var dx := .045 if hall == Halls.GRAND else .065
	var pitch := Vector2(dx,dy)
	var seat_size := pitch * Vector2(.82,.85)
	for i in 3 * (rows.size()-1):
		var area := _area(i)
		var section := i/3
		var top := front - (area.position.y-1)*dy-section*.026
		var mid := Vector2((i%3-1)*.411, top - area.size.y*dy*.5)
		var b := _target(menu,AREA+i,mid,Vector2(.405,area.size.y*dy+.019))
		var points := PackedVector2Array()
		var inks := PackedColorArray()
		for y in area.size.y:
			var row := area.position.y+y
			if i%3 == 0:
				var py := top - (y+.5)*dy + .005
				for edge in [-1,1]:
					menu._label(String.chr(64+row),Vector3(.654*edge,py,.008),menu.TEXT_AUX).modulate=menu.MUTED
			for x in area.size.x:
				var id := _id(row,area.position.x+x)
				var px := (x-(area.size.x-1)*.5)*dx
				var bow := .016*(pow((mid.x+px)/.58,2)-.5)
				var p := Vector2(px,((area.size.y-1)*.5-y)*dy+bow)
				points.append(p)
				inks.append(_chair_ink(menu,id,false))
		_art.chairs(menu,b.node,points,inks,seat_size)

func _detail(menu) -> void:
	var area := _area(zone)
	if zone >= 0:
		menu._button(ALL, I18n.t("All seats"), Vector2(.558,.163), Vector2(.224,.068))
	var points := PackedVector2Array()
	var inks := PackedColorArray()
	var pitch := Vector2(.146 if area.size.x > 7 else .16, .102 if area.size.y > 4 else .12)
	for y in area.size.y:
		var row := area.position.y + y
		var py := CHART_MIDDLE+((area.size.y-1)*.5 - y)*pitch.y
		for edge in [-1,1]:
			menu._label(String.chr(64+row),Vector3(.647*edge,py+.012,.008),menu.TEXT_BODY).modulate=menu.MUTED
		for x in area.size.x:
			var column := area.position.x + x
			var id := _id(row,column)
			var px := (x-(area.size.x-1)*.5)*pitch.x
			var point := Vector2(px,py+.025*(pow(px/.515,2)-.5))
			var b := _target(menu,SEAT+y*8+x,point,pitch-Vector2(.006,.003),"%02d"%column,seats.has(id))
			var label: Label3D = b.node.get_child(0)
			label.position.y=.01
			label.render_priority=14
			label.font=menu.ui_bold_font()
			label.modulate=Color("101d27") if id == current or id == selected else menu.UiTheme.color("text")
			menu.set_label_size(label,21)
			points.append(point)
			inks.append(_chair_ink(menu,id,true))
	_art.chairs(menu,menu,points,inks,Vector2(.109,.091))

func _can_decorate(menu) -> bool:
	var state: Dictionary = menu.DecorView.state(menu)
	return menu.DecorView.offered(menu) and state.get("place") == VHS and state.get("available", false)

func height(menu) -> float:
	if hall != VHS: return 1.26
	var extra := .12 if menu._state.has("cinema_free_screen") else 0.
	return (.74 if current.is_empty() or _can_decorate(menu) else .59) + extra

func _format(id: String) -> String:
	var spec: Dictionary = halls[id].screen
	if id == VHS: return "4:3"
	var ratio := "16:9" if id == Halls.STUDIO else "%.2f:1" % (float(spec.width)/float(spec.height))
	return "%.0f m  ·  %s" % [spec.width,ratio]

func header(menu, y: float) -> void:
	menu._left(I18n.t("Choose seat" if halls.size()==1 else "Halls & seats"),Vector2(-.548,y),menu.TEXT_PAGE_TITLE).font=menu.ui_bold_font()
	var where: String = halls[active_hall].current
	if not where.is_empty():
		var status: Label3D = menu._label(I18n.t(HALL_NAMES[active_hall])+"   ·   "+where,Vector3(.545,y,.008),menu.TEXT_BODY)
		status.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
		status.modulate=menu.MUTED
	var pitch := 1.372/halls.size()
	var x := (1-halls.size())*pitch*.5
	for index in HALL_IDS.size():
		var id: String = HALL_IDS[index]
		if not halls.has(id): continue
		var mystery := id == VHS and not revealed
		var name := "?" if mystery else I18n.t(HALL_NAMES[id])
		var size := Vector2(pitch-.018,.208)
		menu._button(HALL+index,name,Vector2(x,y-.187),size,true,"",hall==id)
		var b: Dictionary = menu._buttons.back()
		b.fixed_ink = true
		b.caption_grown = true
		b.hover_color = menu.ACCENT; b.hover_frame = true
		var title: Label3D = b.node.get_child(0)
		title.font = menu.ui_bold_font()
		title.render_priority = 14
		if mystery:
			_art.mystery(menu,b.node,size-Vector2.ONE*.013)
			menu.set_label_size(title,57)
			title.modulate = Color("b5ffe7")
		elif halls.size() == 1:
			title.text = name+"    ·    "+_format(id)
		else:
			_art.cover(menu,b.node,id,size-Vector2.ONE*.013)
			title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			title.position = Vector3(-size.x*.5+.026,-.03,.007)
			title.modulate=Color.WHITE
			menu.set_label_size(title,24)
			var info: Label3D = menu._left(_format(id),Vector2(title.position.x,-.071),menu.TEXT_AUX,size.x-.05,Color("d6e0ef"),b.node)
			info.render_priority=14
			if id == hall:
				var tick := Vector3(size.x*.5-.048,.053,.007)
				var circle: MeshInstance3D = menu._quad(Vector2(.05,.05),tick,menu.ACCENT,13)
				circle.material_override.set_shader_parameter("corner_radius",.025)
				b.node.add_child(circle)
				var icon: MeshInstance3D = menu._icon("check",tick+Vector3(0,0,.002),.033,menu.UiTheme.color("primary_ink"),b.node)
				icon.material_override.render_priority=14
		x += pitch

func draw(menu) -> void:
	if hall == VHS:
		var y: float = menu._top - .495
		menu._left(I18n.t("Movie posters"),Vector2(-.62,y),menu.TEXT_BODY,.30)
		for i in WALL_ART.size():
			menu._button(DECOR+i,I18n.t(WALL_ART[i]),Vector2(-.1+i*.291,y),Vector2(.273,.08),true,"",i==decor)
		if menu._state.has("cinema_free_screen"):
			y -= .12
			menu.draw_free_screen(y)
		var decorate := _can_decorate(menu)
		var offset := .28 if decorate and current.is_empty() else 0.0
		if decorate:
			menu._button(menu.DECOR, menu.DecorView.entry_text(menu), Vector2(-offset,y-.127), Vector2(.49,.085))
			menu._tips[menu.DECOR] = I18n.t("Put your own models and pictures in this scene")
		if current.is_empty(): menu._button(CONFIRM,I18n.t("Return to seat"),Vector2(offset,y-.127),Vector2(.49,.085))
		return
	_art.screen(menu,Vector2(0,.127),.84 if zone>=0 else 1.07)
	menu._label(I18n.t("Cinema screen"),Vector3(0,.196,.008),menu.TEXT_AUX).modulate=menu.MUTED
	if zone < 0 and BLOCKS.has(hall): _overview(menu)
	else: _detail(menu)
	var footer_y: float = menu._bottom + .096
	menu._rule(footer_y + .076)
	var eye: Array = seats[selected].eye_position
	var d := float(eye[2]) - float(screen.position[2])
	var x := float(eye[0]) - float(screen.position[0])
	var half := float(screen.width)*.5
	var fov := rad_to_deg(atan2(half-x,d)+atan2(half+x,d))
	var tilt := rad_to_deg(atan2(float(screen.position[1])-float(eye[1]),Vector2(x,d).length()))
	var angle := "0°" if absf(tilt)<.05 else "%s %.1f°" % ["↑" if tilt>0 else "↓",absf(tilt)]
	menu._icon("cinema_seats",Vector3(-.625,footer_y,.008),.058,menu.ACCENT)
	menu._left(selected,Vector2(-.568,footer_y),32,.154,menu.ACCENT).font = menu.ui_bold_font()
	menu._left("%.1f m    ·    %.0f°    ·    %s" % [d,fov,angle],Vector2(-.386,footer_y),menu.TEXT_TITLE,.59)
	menu._button(CONFIRM,I18n.t("Take seat"),Vector2(.456,footer_y),Vector2(.428,.102),selected!=current,"",selected!=current)
	var take: Dictionary = menu._buttons.back()
	take.caption_grown = true
	var caption: Label3D = take.node.get_child(0)
	menu.set_label_size(caption,23)
	caption.font = menu.ui_bold_font()

func activate(menu, target: int) -> void:
	if target >= HALL and target < HALL + HALL_IDS.size():
		var id: String = HALL_IDS[target-HALL]
		if not halls.has(id) or hall == id: return
		if id == VHS and active_hall != VHS:
			menu.command.emit("switch_cinema_hall", {"hall": id, "seat": halls[id].default})
			return
		_preview(id)
		menu.refresh()
		return
	if target == CONFIRM:
		if hall != active_hall:
			menu.command.emit("switch_cinema_hall", {"hall": hall, "seat": selected})
		elif selected != current: menu.command.emit("take_cinema_seat", selected)
		return
	if hall == VHS:
		if target == menu.DECOR and _can_decorate(menu):
			menu.show_decor()
			return
		if target >= DECOR and target < DECOR + WALL_ART.size() and decor != target - DECOR:
			decor = target - DECOR
			menu.command.emit("cinema_decor", decor)
			menu.refresh()
		return
	if target == ALL: zone = -1
	elif target >= AREA and BLOCKS.has(hall) and target < AREA + 3 * (BLOCKS[hall][0].size() - 1) and zone < 0: zone = target-AREA
	elif target >= SEAT and target < SEAT+40 and (zone >= 0 or not BLOCKS.has(hall)):
		var area := _area(zone)
		var p := area.position + Vector2i((target-SEAT)%8,(target-SEAT)/8)
		if not area.has_point(p) or not seats.has(_id(p.y,p.x)): return
		selected = _id(p.y,p.x)
	else: return
	menu.refresh()

extends SceneTree
const Menu:=preload("res://scripts/scenery_menu.gd")
const Catalog:=preload("res://scripts/background_library.gd")
const I18n:=preload("res://scripts/i18n.gd")
var checks:=0
var failures: Array=[]
var events: Array=[]
func check(value: bool,text: String) -> void:
	checks+=1
	if not value: failures.append(text); printerr(text)
func target(menu: Node3D,key: String,value: Variant=null,kind: String="choose") -> int:
	for id in menu.choices.targets:
		var item: Dictionary=menu.choices.targets[id]
		if item.get("kind")==kind and item.get("key")==key and (kind=="open" or item.get("value")==value): return id
	return -1
func button(menu: Node3D,id: int) -> Dictionary:
	for item in menu._buttons:
		if item.target==id: return item
	return {}
func origin(menu: Node3D,id: int) -> Vector3:
	var item:=button(menu,id)
	return item.node.global_position+item.node.global_basis.z*.5 if not item.is_empty() else Vector3.ZERO
func tap(menu: Node3D,id: int) -> void:
	var point:=origin(menu,id)
	menu.press_pointer("left_hand",point,-menu.global_basis.z,true)
	menu.release_pointer("left_hand",point,-menu.global_basis.z,true)
func _initialize() -> void: _run.call_deferred()
func _run() -> void:
	I18n.use("en")
	var state: Dictionary={"selected":"cinema","choice":"cinema","cinema_ready":true,"cinema_lights":"auto","cinema_interaction":"watch","cinema_viewing_brightness":"low","cinema_screen_light":1.0,"status":""}
	var library:=Catalog.new(); library.directory=ProjectSettings.globalize_path("res://../../build/output/cinema-menu-fixture"); root.add_child(library)
	var menu:=Menu.new(); menu.library=library; menu.state_provider=func(_mode): return state
	menu.command.connect(func(operation,value):
		if operation=="adjust": events.append([value.key,value.value]); state[value.key]=value.value
		elif operation=="home": events.append(["cinema_home",true]))
	root.add_child(menu); menu.open("global")
	check(menu._cards.any(func(item): return item.id=="cinema" and item.title=="Cinema"),"Scene card uses the cinema name")
	check(menu._cards[0].id=="christmas_cabin" and menu._cards[0].title=="Christmas Cabin","The Christmas cabin leads the built-in scenes")
	check(not menu._buttons.any(func(item): return item.target in [menu.FREE_MOVEMENT,menu.CINEMA_LIGHTS]),"Cinema shortcuts leave the shared footer")
	tap(menu,menu.ADJUST)
	check(menu.view=="adjust","Scene adjustment opens by ray")
	check(target(menu,"background_yaw",null,"slider")<0,"Cinema has no panorama direction field")
	check(target(menu,"cinema_interaction","move")>=0,"Movement lives in scene adjustments")
	for level in ["soft","dim","low"]:
		tap(menu,target(menu,"cinema_viewing_brightness",level))
		check(events.back()==["cinema_viewing_brightness",level],"Ray dispatches viewing brightness "+level)
	for level in [0.,.5,1.6,1.]:
		tap(menu,target(menu,"cinema_screen_light",level))
		check(events.back()==["cinema_screen_light",level],"Ray dispatches reflected light "+str(level))
	var before:=events.size(); var move:=target(menu,"cinema_interaction","move"); var point:=origin(menu,move)
	menu.press_pointer("left_hand",point,-menu.global_basis.z,true)
	check(events.size()==before,"Choice waits for trigger release")
	menu.release_pointer("right_hand",point,-menu.global_basis.z,true)
	check(events.size()==before,"Other hand cannot commit capture")
	menu.release_pointer("left_hand",point,-menu.global_basis.z,true)
	check(events.back()==["cinema_interaction","move"],"Owning hand enables movement")
	tap(menu,menu.CURRENT)
	check(events.back()==["cinema_home",true],"Return to start uses the existing setting action")
	state.cinema_ready=false; state.status="Loading cinema…"; menu.choices.reset(); menu.refresh()
	check(not button(menu,menu.CURRENT).enabled,"Loading disables return to start")
	for value in ["watch","move"]: check(not button(menu,target(menu,"cinema_interaction",value)).enabled,"Loading disables interaction "+value)
	before=events.size(); tap(menu,target(menu,"cinema_interaction","watch")); tap(menu,menu.CURRENT)
	check(events.size()==before,"Loading cannot dispatch disabled actions")
	state.cinema_ready=true; state.status=""
	for language in ["zh","zh_Hant","ja","en"]:
		I18n.use(language); menu.refresh()
		var title: String = {"zh":"影院","zh_Hant":"影院","ja":"シアター","en":"Cinema"}[language]
		check(menu._selected_title()==title and menu._builtin_title("cinema")==title,"Cinema scene and settings title "+language)
		_adjust_buttons(menu,state,language)
		for text in ["Scene","Image mode","Cinema lighting","Viewing brightness","Free movement","Return to start","Reflected screen light","This scene uses reflected screen light.","Off","Low","Medium","High"]:
			check(language=="en" or I18n.t(text)!=text,"Translation exists "+language+text)
	_other_reflections(menu)
	_seat_chart(menu,state)
	menu.free(); library.free()
	print("CINEMA_BACKGROUND_MENU checks=%d failures=%d"%[checks,failures.size()]); quit(0 if failures.is_empty() else 1)

func _adjust_buttons(menu: Node3D, state: Dictionary, language: String) -> void:
	var levels := {0.0:"Off",0.5:"Low",1.0:"Medium",1.6:"High"}
	var movement := {"watch":"Watch","move":"Free movement"}
	var scenes := {
		"cinema":{"cinema_lights":{"auto":"Auto lights","on":"Lights on","off":"Lights off"},
			"cinema_interaction":movement,"cinema_viewing_brightness":{"soft":"Soft light","dim":"Dim","low":"Low light"},"cinema_screen_light":levels},
		"private_beach":{"beach_time_mode":{"auto":"Auto","day":"Day","night":"Night"},"cinema_interaction":movement,"beach_screen_light":levels}}
	state.beach_time_mode = "auto"
	state.beach_screen_light = 1.0
	for scene: String in scenes:
		state.choice = scene; state.selected = scene; state.cinema_free_screen = false; menu.refresh()
		check(menu._labels.any(func(label): return label.text == I18n.t("Reflected screen light")), "Reflection label fits "+language+" "+scene)
		var occupied: Array[Rect2] = []
		for key: String in scenes[scene]:
			check(target(menu,key,null,"open")<0,"No dropdown for "+key)
			var y := INF
			for value in scenes[scene][key]:
				var text := I18n.t(scenes[scene][key][value])
				var detail := language+" "+key+" "+text
				var id := target(menu,key,value)
				var control := button(menu,id)
				check(not control.is_empty(),"Direct button exists "+detail)
				if control.is_empty(): continue
				var rect: Rect2 = control.rect
				if is_inf(y): y = rect.position.y
				check(is_equal_approx(y,rect.position.y) and not occupied.any(func(other): return other.intersects(rect)),"Separate buttons in one row "+detail)
				occupied.append(rect)
				var label: Label3D = control.node.get_child(0)
				check(label.text==text and menu.text_width(label.text,int(label.font_size/menu.TEXT_RASTER_SCALE)) <= rect.size.x,"Full label fits "+detail)
				check(int(menu.ray_hit(origin(menu,id),-menu.global_basis.z).get("target",-1))==id,"Reachable by ray "+detail)
				check((control.base_color==menu.SELECTED)==(state[key]==value),"Current choice highlighted "+detail)
		var light := "cinema_screen_light" if scene=="cinema" else "beach_screen_light"
		state.erase("cinema_free_screen")
		state.photo_active = true; menu.refresh()
		check(target(menu,light,1.0)<0,"Photos have no reflected movie light in "+scene)
		state.erase("photo_active")
		if scene == "private_beach":
			_beach_volume(menu, state, language)
		else:
			check(target(menu,"beach_volume",null,"slider") < 0, "Cinema has no surf slider")
	state.choice = "cinema"; state.selected = "cinema"; menu.refresh()

func _other_reflections(menu: Node3D) -> void:
	var provider: Callable = menu.state_provider
	var state := {"choice":"magic_cottage","selected":"magic_cottage","attic_wand":Menu.Wand.DEFAULT_STYLE,"attic_style":"starship",
		"attic_lift":0,"seat_forward":0,"cottage_screen":{"play_dim":.5}}
	menu.state_provider = func(_mode): return state
	menu.refresh()
	check(target(menu,"attic_screen_light",false)<0,"No reflection switch without a vista")
	state.attic_world = preload("res://environments/magic_cottage/vistas/conditions.gd").options(null,"starship")
	menu.refresh()
	tap(menu,target(menu,"attic_screen_light",false))
	check(events.back()==["attic_screen_light",false],"Attic reflection switch dispatches independently")
	state.photo_active = true; menu.refresh()
	check(target(menu,"attic_screen_light",false)<0,"Photo mode hides attic reflection")
	state.clear()
	state.merge({"choice":"dark","selected":"dark","scene_import":{"active":"room","screen_light":.7}})
	menu.refresh()
	for level in [0.,.35,1.,.7]:
		tap(menu,target(menu,"scene_screen_light",level))
		check(events.back()==["scene_screen_light",level],"Imported scene dispatches "+str(level))
	state.scene_import.gaussian = true; menu.refresh()
	check(target(menu,"scene_screen_light",.7)<0,"Gaussian scenes cannot receive reflected light")
	state.scene_import.gaussian = false; state.photo_active = true; menu.refresh()
	check(target(menu,"scene_screen_light",.7)<0,"Photo mode hides imported scene reflection")
	menu.state_provider = provider
	menu.refresh()

func _beach_volume(menu: Node3D, state: Dictionary, language: String) -> void:
	for photo in [false, true]:
		state.beach_volume = 60.0
		state.photo_active = photo
		if not photo: state.cinema_free_screen = false
		else: state.erase("cinema_free_screen")
		menu.refresh()
		var slider := target(menu,"beach_volume",null,"slider")
		var detail := language + (" photo" if photo else " video")
		check(slider >= 0, "Beach surf slider available " + detail)
		if slider < 0: continue
		var control: Dictionary = menu.choices.sliders[slider]
		check(control.span == Vector3(0,100,5) and control.label.text == "60%", "Surf range and percentage " + detail)
		# The two step buttons share the rail's edges. Allow for float rounding there.
		var rail: Rect2 = button(menu,slider).rect.grow(-.00001)
		check(not menu._buttons.any(func(b): return b.target != slider and b.rect.intersects(rail)),
			"Surf slider clear of other controls " + detail)
		tap(menu,slider)
		check(state.beach_volume == 50.0, "Ray hits the middle of the surf slider " + detail)
		var nudged := []
		for step in [5.0,-5.0]:
			for id in menu.choices.targets:
				var item: Dictionary = menu.choices.targets[id]
				if item.get("key") == "beach_volume" and item.kind == "nudge" and item.step == step:
					tap(menu,id)
					nudged.append(state.beach_volume)
					break
		check(nudged == [55.0,50.0], "Surf buttons adjust by five percent " + detail)
	state.erase("photo_active")

func _seat_chart(menu: Node3D, state: Dictionary) -> void:
	var data := preload("res://scripts/environments/cinema_blueprint.gd").manifest()
	state.cinema_seats = true
	menu.show_seats({"current":"I12","last":"I12","default":data.default_seat,"screen":data.screen,"seats":data.seats})
	var map = menu.seat_map
	check(map.selected == "I12" and not button(menu,map.CONFIRM).enabled,"Current centre seat cannot be confirmed again")
	var actions: Array = menu._buttons.filter(func(item): return item.target >= map.ALL and item.target < map.SEAT)
	check(actions.size() == 1 and actions[0].target == map.CONFIRM,"Only Take seat remains below the seating chart")
	var found := {}
	for zone in 9:
		tap(menu,map.AREA+zone)
		check(map.zone == zone,"Ray selects block %d" % zone)
		var area: Rect2i = map._area(zone)
		var targets: Array = menu._buttons.filter(func(item): return item.target >= map.SEAT and item.target < map.SEAT+40)
		check(targets.size() == area.get_area() and targets.size() <= 40,"Only the visible seats in this block are interactive")
		for b in targets:
			var index: int = b.target - map.SEAT
			var id: String = map._id(area.position.y + index/8,area.position.x + index%8)
			var hit: Dictionary = menu.ray_hit(origin(menu, b.target), -menu.global_basis.z)
			check(b.enabled and hit.get("target") == b.target and not found.has(id),"Unique, reachable seat "+id)
			found[id] = true
		tap(menu,targets.back().target)
		check(map.selected == map._id(area.end.y-1,area.end.x-1),"Edge seat can be selected")
		tap(menu,map.ALL)
	check(data.seats.all(func(s): return found.has(s.id)),"Every authored chair is accessible")
	tap(menu,map.AREA+4)
	for language in ["zh","zh_Hant","ja","en"]:
		I18n.use(language); menu.refresh()
		for id in [map.ALL, map.CONFIRM]:
			var b := button(menu,id)
			var label: Label3D = b.node.get_child(0)
			check(menu.text_width(label.text,int(label.font_size/menu.TEXT_RASTER_SCALE)) <= b.rect.size.x-.015,"Seat action fits "+language+label.text)
		for key in ["All seats","Take seat"]:
			check(language=="en" or I18n.t(key)!=key,"Seat action translated "+language+key)
	state.cinema_seats = false
	menu.refresh()
	check(menu.view == "scene" and menu.seat_map == null, "Changing scenes discards the chart")

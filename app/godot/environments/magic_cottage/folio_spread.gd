extends Node
## Typeset one spread into two GPU textures. Refresh once per edit or page change.
const Menu := preload("res://scripts/ray_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Plant := preload("specimen.gd")
const Discovery := preload("discovery.gd")
const TITLES := {"Recipe":"Potion Recipes","Herbal":"Herbal","Atlas":"Star Atlas","Journal":"Film Journal"}
var ink := Color("#422a36")
var heading := Color("#683647")
var pages := Node3D.new()
var marks := Node3D.new()
var views: Array[SubViewport] = []

func _ready() -> void:
	var paper_world := World3D.new()
	var environment := Environment.new()
	environment.background_mode=Environment.BG_COLOR
	environment.background_color=Color("#deca9f")
	environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color=Color.WHITE
	environment.ambient_light_energy=.76
	paper_world.environment=environment
	for side in [-1.,1.]:
		var view:=SubViewport.new()
		view.world_3d=paper_world
		view.size=Vector2i(720,834)
		view.render_target_update_mode=SubViewport.UPDATE_DISABLED
		add_child(view)
		var camera:=Camera3D.new()
		camera.projection=Camera3D.PROJECTION_ORTHOGONAL
		camera.size=.451
		camera.position=Vector3(side*.195,0,1.)
		view.add_child(camera)
		camera.current=true
		views.append(view)
	views[0].add_child(pages)
	pages.add_child(marks)
	for x in [-.195,.195]:
		slab(pages,Vector3(x,0,0),Vector3(.392,.451,.02),Color("#e4cf9d"))
		slab(pages,Vector3(x,.130,.016),Vector3(.235,.0018,.002),Color("#916f44"))
	var lamp:=DirectionalLight3D.new()
	lamp.rotation_degrees=Vector3(-38,-28,0)
	lamp.light_energy=.65
	pages.add_child(lamp)

func slab(parent: Node, pos: Vector3, size: Vector3, colour: Color) -> void:
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = colour
	box.material = mat
	if is_equal_approx(size.z,.02):
		var vellum := ShaderMaterial.new()
		vellum.shader = preload("vellum.gdshader")
		box.material = vellum
	part.mesh = box
	part.position = pos
	parent.add_child(part)

func label(value: String,x: float,y: float,size: float,color: Color,max_width := .32) -> void:
	var text := Label3D.new()
	text.text = value
	text.font = Menu.ui_font()
	text.font_size = 48
	text.pixel_size = size/48.
	# Fit the longest line within the available paper width in each locale.
	var width := text.font.get_multiline_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, text.font_size).x * text.pixel_size
	if width > max_width:
		text.pixel_size *= max_width / width
	text.outline_size = 0
	text.modulate = color
	text.position = Vector3(x,y,.027)
	marks.add_child(text)

func icon(id: int, x: float, y: float) -> void:
	var item := Sprite3D.new()
	item.texture = load("res://environments/magic_cottage/ingredients.png")
	item.hframes = 6
	item.frame = id
	item.pixel_size = .00040
	item.position = Vector3(x,y,.028)
	marks.add_child(item)

func equation(entry: Dictionary, y: float, paired: bool) -> void:
	var key: String = entry.key
	for i in 3:
		var x := -.325+i*.122
		if i < int(entry.visible): icon(int(key[i]),x,y)
		else: label("?",x,y,.038 if paired else .047,heading)
		if i<2: label("+",x+.061,y,.022,ink)
	var id: int = Discovery.FORMULAS[key]
	label(I18n.t(Discovery.EFFECTS[id]),.193,y+(.03 if paired else 0.),.025 if paired else .032,heading)
	label(I18n.t(Discovery.VERSES[id]),.193,y-.033 if paired else -.058,.016 if paired else .021,ink)
	if int(entry.visible)==3 and id in [10,12,19]:
		label(I18n.t("Both windows under attack · Repel four"),.193,-.116,.014,heading)

func paint(kind: String,entries: Array,page: int,archive: Discovery,atlas: Texture2D) -> void:
	for child in marks.get_children():
		marks.remove_child(child)
		child.queue_free()
	label(I18n.t(TITLES[kind]),-.193,.162,.030,heading)
	label("‹",-.345,-.164,.043,heading)
	label("›",.345,-.164,.043,heading)
	label("%d / %d" % [page+1,maxi(1,entries.size())],.19,-.171,.015,ink)
	var entry: Dictionary = {} if entries.is_empty() else entries[page]
	if kind == "Recipe" and not entry.is_empty():
		for x in [-.195,.195]:
			slab(marks,Vector3(x,0,.018),Vector3(.313,.0018,.001),Color("#946d46"))
		if entry.has("second"):
			equation(entry,.068,true)
			equation(entry.second,-.065,true)
		else:
			equation(entry,.065,false)
			label(I18n.t("Proven Recipe" if entry.visible==3 else "Unfinished Manuscript"),-.193,-.083,.018,heading)
	elif kind == "Herbal":
		if entry.has("pot"):
			pot(archive)
		elif entry.is_empty():
			label(I18n.t("No plants recorded yet"),.194,.025,.032,ink)
		else:
			var plant := Plant.new()
			marks.add_child(plant)
			plant.position = Vector3(-.19,-.102,.065)
			plant.scale = Vector3.ONE*.39
			plant.build(entry.id,2)
			label(I18n.t(Discovery.SPECIES[entry.id]),.19,.045,.035,ink)
			label(I18n.t("Grown: %d / 10") % archive.herbs.size(),.19,-.035,.019,heading)
	elif kind == "Atlas":
		var art := Sprite3D.new()
		art.texture = atlas
		art.hframes = 8
		art.vframes = 8
		art.frame = page
		art.pixel_size = .00084
		art.position = Vector3(-.19,-.004,.025)
		marks.add_child(art)
		label(I18n.t("Star Chart %02d") % (page+1),.19,.02,.033,ink)
	elif kind == "Journal":
		label(I18n.t("Starlight Attic"),.19,.07,.037,heading)
		label(I18n.t("The stars our screen,\nthe night our mirror."),.19,-.028,.025,ink)
	for view in views: view.render_target_update_mode=SubViewport.UPDATE_ONCE

## The pot on the dresser: its plant as it is now, a growth track with three stages, water, and the
## ten-slot collection.
func pot(archive: Discovery) -> void:
	var plant := Plant.new()
	marks.add_child(plant)
	plant.position = Vector3(-.19,-.102,.065)
	plant.scale = Vector3.ONE*.39
	plant.build(archive.species,archive.stage)
	var known := archive.herbs.has(archive.species)
	label(I18n.t(Discovery.SPECIES[archive.species] if known else "Unknown Sprout"),.19,.105,.030,heading)
	var grown := clampf(float(archive.effective_ms)/Discovery.FULL,0.,1.)
	const LEFT := .055
	const WIDTH := .27
	slab(marks,Vector3(LEFT+WIDTH*.5,.040,.020),Vector3(WIDTH,.010,.001),Color("#cdb487"))
	if grown>0.: slab(marks,Vector3(LEFT+WIDTH*grown*.5,.040,.021),Vector3(WIDTH*grown,.010,.001),Color("#6f9a4c"))
	var marks_at := [0.,float(Discovery.MIDDLE)/Discovery.FULL,1.]
	var names := ["Sprout","Leaves","Bloom"]
	for i in 3:
		var reached := archive.stage>=i
		slab(marks,Vector3(LEFT+WIDTH*marks_at[i],.040,.022),Vector3(.016,.022,.001),Color("#6f9a4c") if reached else Color("#a88c62"))
		label(I18n.t(names[i]),LEFT+WIDTH*marks_at[i],.006,.014,heading if reached else ink,.085)
	label(I18n.t("Watered · Grows twice as fast" if archive.wet else "Water to double growth speed"),.19,-.019,.017,ink if archive.wet else heading)
	label(bloom_hint(archive),.19,-.050,.015,ink)
	for i in Discovery.SPECIES.size():
		var x := LEFT+.012+(i%5)*.0615
		var y := -.105-(i/5)*.036
		slab(marks,Vector3(x,y,.020),Vector3(.030,.030,.001),Plant.PALETTE[i] if archive.herbs.has(i) else Color("#c9b083"))
	label(I18n.t("Grown: %d / 10") % archive.herbs.size(),.19,-.081,.014,ink)

## How long until the pot flowers, in whole minutes of time spent in the attic.
static func bloom_hint(archive: Discovery) -> String:
	if archive.stage == 2: return I18n.t("In bloom · Recorded in the herbal")
	var left := float(Discovery.FULL-archive.effective_ms)/60000.
	var watered := maxi(1,ceili(left*.5))
	if archive.wet: return I18n.t("Blooms in about %d min") % watered
	return I18n.t("Blooms in %d min\nWith water: %d min") % [maxi(1,ceili(left)),watered]

func side(index: int) -> Texture2D:
	return views[index].get_texture()

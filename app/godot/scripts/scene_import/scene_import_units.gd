extends RefCounted
## Files say their numbers are metres and often they are not: a hall drawn in millimetres came out
## twelve kilometres long, a shop the size of a matchbox. This works out what one unit of a scene
## amounts to, from how high its rooms are. Whatever could be meant is left as it is.
const Audit := preload("res://scripts/scene_import/scene_import_audit.gd")
const Layout := preload("res://scripts/scene_import/scene_import_layout.gd")
## What scenes are drawn in: centimetres, inches, millimetres, and the same slips the other way.
const LARGE: Array[float] = [0.01, 0.0254, 0.001]
const SMALL: Array[float] = [10.0, 100.0, 1000.0]
## Metres from a floor to what is over it: what a room can have, and what it most likely has.
const ROOM := Vector2(1.9, 13.0)
const USUAL_ROOM := 2.7
## Rooms between these are taken as they are. Above HIGH a hall is told from a giant's parlour by its
## furniture: FURNITURE is as high as the lower quarter of what stands in a real one reaches.
const LOW := 1.9
const HIGH := 12.0
const HIGHEST := 25.0
const FURNITURE := 2.0
const PLAIN := Vector3(2.0, 6.0, 2.5)
## Nobody could be meant to stand in what is below SMALLEST any way round, or comes out below NARROWEST
## across; above WIDEST not even a landscape is meant.
const SMALLEST := 1.0
const NARROWEST := 1.5
const WIDEST := 1500.0
const GRID := 20
## A solid thing is as full of room as a house to a plumb line, except that the line enters through its
## top and leaves through its underside. From this share of lines that go from a ceiling to a floor on,
## something is a place: a tiny one, where faces are often the wrong way round, and a low one.
const TINY_PLACE := 0.15
const LOW_PLACE := 0.5
## An object this many times the size of the scene is what surrounds it.
const AROUND := 4.0

## Metres per unit; 1 when the numbers could be metres.
static func guess(root: Node3D, items: Array[Dictionary]) -> float:
	var bounds := AABB()
	for index in items.size(): bounds = items[index].bounds if index == 0 else bounds.merge(items[index].bounds)
	var core := Layout.core_of(items, bounds, bounds.size.length() * 0.01)
	var wide := maxf(core.size.x, core.size.z)
	if wide <= 0.0 or core.size.y <= 0.0 or not core.size.is_finite(): return 1.0
	# As high as a storey or two and wide enough to walk in: nothing to look into.
	if core.size.y >= PLAIN.x and core.size.y <= PLAIN.y and wide >= PLAIN.z: return 1.0
	var small := core.get_longest_axis_size() < SMALLEST
	var room := _room(root, items, core)
	if room.is_empty(): return 1.0 if wide <= WIDEST else _open(core.size.y, wide)
	var height: float = room.height
	if small and room.hollow < TINY_PLACE: return 1.0
	# One thing with nothing level in it: a sphere with a picture on its inside.
	if not room.level and items.size() < 3: return 1.0
	if not small and height <= HIGHEST:
		var giant: bool = height > HIGH and room.level and room.furniture > FURNITURE
		# A box that is all room is one built small; a car is mostly car.
		var toy: bool = height < LOW and room.level and height > bounds.size.y * 0.8 and room.hollow > LOW_PLACE
		return USUAL_ROOM / height if giant or toy else 1.0
	var best := 0.0
	for unit: float in (SMALL if small else LARGE):
		if height * unit < ROOM.x or height * unit > ROOM.y or wide * unit < NARROWEST: continue
		if best == 0.0 or absf(log(height * unit / USUAL_ROOM)) < absf(log(height * best / USUAL_ROOM)): best = unit
	if best > 0.0: return best
	# None of them: whoever made it had a scale of their own, or it is a cathedral.
	if room.level and (small or room.furniture > FURNITURE): return USUAL_ROOM / height
	return 1.0 if wide <= WIDEST else _open(core.size.y, wide)

## No rooms to go by: the unit that comes closest to a house and its garden.
static func _open(high: float, wide: float) -> float:
	var best := LARGE[0]
	var nearest := INF
	for unit in LARGE:
		var off := absf(log(high * unit / 5.0)) + absf(log(wide * unit / 20.0))
		if off < nearest:
			nearest = off
			best = unit
	return best

## In the scene's own units: how high the rooms are where nothing stands in them, how much of it is
## room indeed (see TINY_PLACE), whether the floor is level, and how high the lower quarter of what stands on it reaches (0 for nothing). Empty in the open.
static func _room(root: Node3D, items: Array[Dictionary], core: AABB) -> Dictionary:
	var gaps: Array[float] = []
	var floors: Array[float] = []
	var roofed := 0
	var met: Array[Array] = []
	# Without the sky: under a dome everything would be one high room.
	var near := items.filter(func(item: Dictionary) -> bool: return item.bounds.get_longest_axis_size() < core.get_longest_axis_size() * AROUND)
	for column in Layout.columns_of(root, near, core, GRID, core.size.y * 0.0001):
		if column == null: continue
		met.append(column)
		var widest := 0.0
		var under := 0.0
		var inside := false
		for index in range(1, column.size()):
			if column[index - 1][0] - column[index][0] > widest:
				widest = column[index - 1][0] - column[index][0]
				under = column[index][0]
				inside = column[index][1] and not column[index - 1][1]
		if widest <= core.size.y * 0.02: continue
		gaps.append(widest)
		floors.append(under)
		roofed += int(inside)
	if gaps.is_empty() or gaps.size() < met.size() * 0.4: return {}
	gaps.sort()
	floors.sort()
	var ground := floors[floors.size() / 2]
	var level := floors.filter(func(height: float) -> bool: return absf(height - ground) < core.size.y * 0.03).size()
	var height := gaps[gaps.size() * 3 / 4]
	var tops: Array[float] = []
	for column in met:
		for hit: Array in column:
			if hit[1] and hit[0] > ground + height * 0.03 and hit[0] < ground + height * 0.6: tops.append(hit[0] - ground)
	tops.sort()
	return {"height": height, "hollow": roofed / float(gaps.size()), "level": level > floors.size() * 0.4 and height > core.size.y * 0.5,
		"furniture": tops[tops.size() / 4] if not tops.is_empty() else 0.0}

## Brings the scene to metres, its lamps' reach with it. Returns its root, which places the scene and
## must not carry anything of its own.
static func apply(root: Node3D, unit: float) -> Node3D:
	if unit == 1.0: return root
	if root is VisualInstance3D or root.transform != Transform3D.IDENTITY:
		var around := Node3D.new()
		around.name = root.name
		around.add_child(root)
		root = around
	for child in root.get_children():
		if child is Node3D: child.transform = Transform3D(Basis.from_scale(Vector3.ONE * unit), Vector3.ZERO) * child.transform
	for light in root.find_children("*", "Light3D", true, false):
		if not light is DirectionalLight3D: light.set_param(Light3D.PARAM_RANGE, light.get_param(Light3D.PARAM_RANGE) * unit)
	return root

extends RefCounted
## Beach-local coordinates throughout. Each 1.25 m page contains signed horizontal
## normal slopes, height and a coverage mask. No per-frame work for dry marks.
const SAND := preload("res://environments/beach_v3/sand.gdshader")
const Surface := preload("beach_surface.gd")
const WIND := preload("res://environments/beach_v3/sand_wind.res")
const METRES := 1.25
const GRID := Vector2i(64,40)
const CELLS := 4
const ORIGIN := Vector2i(32,20)
const PAD := 3
const FLAT := Color8(128,128,128,0)
var _soles: Image

class Page:
	var tile: Vector2i
	var image: Image
	var index: int
	var origin: Vector2
	var touched: int
	var wet_height := PackedInt32Array()
	var shore_z := PackedFloat32Array()
	var profile := PackedVector2Array()

var _host: Node3D
var _node: MeshInstance3D
var _original: ShaderMaterial
var _surface: ShaderMaterial
var _enabled := false
var _low := false
var _tiles := {}
var _tide: Array[Page] = []
var _dirty := {}
var _atlas: Texture2DArray
var _addresses: Image
var _lookup: ImageTexture
var _remap := false
var _inner := 192
var _capacity := 32
var _step := METRES/192.0
var _pixels := 192+PAD*2
var _time_to_wash := 0.0
var _serial := 0
var _eye := Vector2.ZERO
var _shore: Array = []
var _uprush := 2.0

func setup(host: Node3D, _parent: Node3D) -> void:
	dispose()
	_host = host
	_node = host._content.find_child("Beach_Terrain",true,false) as MeshInstance3D
	if not _node or not _node.material_override is ShaderMaterial:
		push_error("V3 beach needs the original terrain")
		return
	_original = _node.material_override as ShaderMaterial
	_surface = _original
	if host.original_for_comparison:
		_surface = host._material(SAND)
		for uniform in SAND.get_shader_uniform_list():
			var value: Variant = _original.get_shader_parameter(uniform.name)
			if value != null: _surface.set_shader_parameter(uniform.name,value)
	_low = host.low_end
	_inner = 144 if _low else 192
	_capacity = 20 if _low else 32
	_pixels = _inner + PAD*2
	_step = METRES / _inner
	_soles = preload("sand_sole144.res") if _low else preload("sand_sole192.res")
	_shore = host.bundle.config.shore.points
	_uprush = host.bundle.config.shore.uprush_offset
	_surface.set_shader_parameter("wind",ImageTexture.create_from_image(WIND))
	_surface.set_shader_parameter("limited",_low)
	_surface.set_shader_parameter("page_info",Vector4(_inner,_pixels,PAD,1.0/METRES))
	if _surface != _original:
		host._animated.append(_surface)
		host._shadow.bind(_surface)
		host._shadow.bind_receiver(_surface)
	set_enabled(true)

func set_enabled(active: bool) -> void:
	_enabled = active and is_instance_valid(_node) and _surface != null
	if is_instance_valid(_node):
		_node.material_override = _surface if _enabled else _original

func dispose() -> void:
	set_enabled(false)
	if _surface and is_instance_valid(_host):
		_host._surfaces.erase(_surface)
		_host._animated.erase(_surface)
		if _host._shadow != null:
			_host._shadow.materials.erase(_surface)
			_host._shadow.receiver_materials.erase(_surface)
	_tiles.clear()
	_dirty.clear()
	_tide.clear()
	_node = null
	_original = null
	_surface = null
	_host = null
	_atlas = null
	_lookup = null
	_soles = null
	_addresses = null
	_shore = []
	_remap = false

func embers(a: Vector4,b: Vector4) -> void:
	if _surface:
		_surface.set_shader_parameter("ember_a",a)
		_surface.set_shader_parameter("ember_b",b)

func clear_marks() -> void:
	_tiles.clear()
	_tide.clear()
	_dirty.clear()
	if _addresses: _addresses.fill(Color.BLACK)
	if _surface: _surface.set_shader_parameter("has_marks",false)
	_remap = false

func _allocate() -> bool:
	if _atlas: return true
	var blank := Image.create(_pixels,_pixels,false,Image.FORMAT_RGBA8)
	blank.fill(FLAT)
	var layers: Array[Image] = []
	for i in _capacity: layers.append(blank)
	_atlas = Texture2DArray.new()
	if _atlas.create_from_images(layers) != OK:
		push_error("Unable to allocate beach relief cache")
		_atlas = null
		return false
	_addresses = Image.create(GRID.x*CELLS,GRID.y*CELLS,false,Image.FORMAT_R8)
	_addresses.fill(Color.BLACK)
	_lookup = ImageTexture.create_from_image(_addresses)
	_surface.set_shader_parameter("page_table",_lookup)
	_surface.set_shader_parameter("relief",_atlas)
	return true

func _shore_z(x: float) -> float:
	for i in range(1,_shore.size()):
		if x <= _shore[i][0]:
			var a: Array = _shore[i-1]
			var b: Array = _shore[i]
			return lerpf(a[1],b[1],(x-a[0])/(b[0]-a[0]))
	return float(_shore.back()[1])

func _page(tile: Vector2i, start: Vector2, end: Vector2) -> Page:
	_serial += 1
	var page: Page = _tiles.get(tile)
	if not page:
		page = Page.new()
		page.tile = tile
		page.origin = Vector2(tile)*METRES - Vector2.ONE*(_step*PAD)
		page.index = _tiles.size()
		if _tiles.size() >= _capacity:
			# Recycle distant pages first. Repeated strokes beside the seated
			# viewer should survive a detour around the beach.
			var oldest: Page
			var best := INF
			for entry: Page in _tiles.values():
				var score := entry.touched + (100000.0 if _eye.distance_squared_to(entry.origin)<16 else 0.0)
				if score < best:
					best = score
					oldest = entry
			page.index = oldest.index
			_tiles.erase(oldest.tile)
			_tide.erase(oldest)
			_dirty.erase(oldest.tile)
			_addresses.fill_rect(Rect2i((oldest.tile+ORIGIN)*CELLS,Vector2i.ONE*CELLS),Color.BLACK)
		page.image = Image.create(_pixels,_pixels,false,Image.FORMAT_RGBA8)
		page.image.fill(FLAT)
		_tiles[tile] = page
		if page.origin.y <= maxf(_shore_z(page.origin.x),_shore_z(page.origin.x+METRES)) + _uprush + .25:
			page.wet_height.resize(_pixels)
			for col in _pixels:
				var x := page.origin.x+(col+.5)*_step
				page.shore_z.append(_shore_z(x))
				page.profile.append(Surface.wash_profile(x))
			_tide.append(page)
	page.touched = _serial
	# A sparse page may have just one toe near an edge. Occupancy by 31 cm
	# cell lets the rest of the tile skip fetching the full-resolution stamp.
	var begin := Vector2i((start*(CELLS/METRES)).floor())+ORIGIN*CELLS
	var finish := Vector2i((end*(CELLS/METRES)).ceil())+ORIGIN*CELLS
	var area := Rect2i(begin,finish-begin).intersection(Rect2i((tile+ORIGIN)*CELLS,Vector2i.ONE*CELLS))
	if area.has_area():
		_addresses.fill_rect(area,Color8(page.index+1,0,0))
		_remap = true
	_dirty[tile] = page
	page.wet_height.fill(0)
	return page

func stroke(from: Vector3, to: Vector3, width: float) -> void:
	if not _enabled or not from.is_finite() or not to.is_finite() or not is_finite(width) or width <= 0.0: return
	var a := Vector2(from.x,from.z)
	var b := Vector2(to.x,to.z)
	if not _on_sand(a) or not _on_sand(b): return
	var radius := clampf(width*.5,_step*1.2,.12)
	var length := a.distance_to(b)
	var steps := maxi(1,ceili(length/maxf(.12,radius*4)))
	var axis := a.direction_to(b) if length>.00001 else Vector2.RIGHT
	for i in steps:
		var center := a.lerp(b,(i+.5)/steps)
		_press(center,axis,Vector2.ONE*radius,minf(.018,radius*.45),length/steps*.5)

func impact(pos: Vector3, radius: float) -> void:
	if not _enabled or not pos.is_finite() or not is_finite(radius) or radius <= 0.0: return
	var point := Vector2(pos.x,pos.z)
	if _on_sand(point):
		var r := clampf(radius,_step*1.5,.23)
		_press(point,Vector2.RIGHT,Vector2.ONE*r,minf(.022,r*.35))

func footprint(center: Vector3, yaw: float, left: bool) -> void:
	if not _enabled or not center.is_finite() or not is_finite(yaw): return
	var p := Vector2(center.x,center.z)
	if not _on_sand(p) or not _allocate(): return
	# Bake both arch shapes at 7.5 degree increments to keep the per-step
	# cost to a native masked blit. The stamps never occupy a GPU sampler.
	var index := posmod(roundi(yaw*48.0/TAU),48)+(0 if left else 48)
	var size := _soles.get_width() >> 3
	var rect := Rect2i((index%8)*size,(index>>3)*size,size,size)
	var radius := Vector2.ONE*_step*(size*.5+PAD)
	var low := Vector2i(((p-radius)/METRES).floor())
	var high := Vector2i(((p+radius)/METRES).floor())
	for j in range(low.y,high.y+1):
		for i in range(low.x,high.x+1):
			var page := _page(Vector2i(i,j),p-radius,p+radius)
			var dest := Vector2i(((p-page.origin)/_step).round())-Vector2i.ONE*(size>>1)
			page.image.blit_rect_mask(_soles,_soles,rect,dest)

func _on_sand(p: Vector2) -> bool:
	return absf(p.x)<=35.0 and p.y>=-24.0 and p.y<=21.0

func _press(center: Vector2, axis: Vector2, size: Vector2, depth: float, half_length := 0.0) -> void:
	if not _allocate(): return
	var transverse := Vector2(-axis.y,axis.x)
	var span := axis.abs()*(half_length+size.x*1.5)+transverse.abs()*(size.y*1.5)
	# Duplicate a narrow fringe so that filtering and oblique parallax work
	# on either side of a page boundary, regardless of which was drawn first.
	var pad := Vector2.ONE*(_step*PAD)
	var low := Vector2i(((center-span-pad)/METRES).floor())
	var high := Vector2i(((center+span+pad)/METRES).floor())
	for j in range(low.y,high.y+1):
		for i in range(low.x,high.x+1):
			var page := _page(Vector2i(i,j),center-span-pad,center+span+pad)
			var local := center-page.origin
			var begin := Vector2i(((local-span)/_step).floor()).maxi(0)
			var end := Vector2i(((local+span)/_step).ceil()).mini(_pixels)
			for row in range(begin.y,end.y):
				var vz := (row+.5)*_step-local.y
				for col in range(begin.x,end.x):
					var vx := (col+.5)*_step-local.x
					var x := axis.x*vx + axis.y*vz
					x = (x-clampf(x,-half_length,half_length))/size.x
					var z := (transverse.x*vx+transverse.y*vz)/size.y
					var q2 := x*x+z*z
					if q2>=2.25: continue
					var q := sqrt(q2)
					# A compacted bowl flows continuously into raised loose
					# shoulders. Keep the deepest cut when dabs overlap.
					var t := clampf((q-.12)/.94,0.0,1.0)
					var crest := maxf(0.0,(q-1.06)/.44)
					var h := depth*(-1.0+1.29*t*t*(3.0-2.0*t)-.29*crest*crest*(3.0-2.0*crest))
					var old := (page.image.get_pixel(col,row).b*255.0-128.0)*(.024/127.0)
					if (h<0 and old<h) or (h>=0 and (old<0 or old>h)): continue
					var derivative := depth*(1.29*t*(1.0-t)/.94-.29*crest*(1.0-crest)/.44)*-6.0/maxf(.001,q)
					var slope := (axis*(x/size.x)+transverse*(z/size.y))*derivative
					var strength := 1.0-crest*crest*(3.0-2.0*crest)
					page.image.set_pixel(col,row,Color(.502+slope.x*.36,.502+slope.y*.36,.502+h*20.75,strength))

func _wash(page: Page, seconds: float) -> void:
	# Same swash as wash.gdshaderinc. Clear columns only behind the
	# advancing edge, never a rectangular swath above the peak waterline.
	for col in _pixels:
		var x := page.origin.x + (col+.5)*_step
		var z := page.shore_z[col]+Surface.wash_height(x,seconds,_uprush,page.profile[col])
		var height := clampi(floori((z-page.origin.y)/_step+.5),0,_pixels)
		var old := page.wet_height[col]
		if height <= old: continue
		page.image.fill_rect(Rect2i(col,old,1,height-old),FLAT)
		page.wet_height[col] = height
		_dirty[page.tile] = page

func advance(delta: float, eye: Vector3) -> void:
	if not _enabled: return
	_eye = Vector2(eye.x,eye.z)
	if _low != _host.low_end:
		_low = _host.low_end
		_surface.set_shader_parameter("limited",_low)
	if _tiles.is_empty(): return
	_time_to_wash -= delta
	if _time_to_wash <= 0.0:
		_time_to_wash = .13
		for page in _tide: _wash(page,_host.elapsed)
	if _dirty.is_empty(): return
	for page: Page in _dirty.values(): _atlas.update_layer(page.image,page.index)
	_dirty.clear()
	if _remap:
		_lookup.update(_addresses)
		_surface.set_shader_parameter("has_marks",true)
		_remap = false

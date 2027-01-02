extends Node3D
## A bounded, original-pixel detail cache over the inexpensive full-sphere fallback.
const Methods := preload("res://scripts/platform_methods.gd")
const Info := preload("res://scripts/image_info.gd")
const SHADER := preload("res://shaders/panorama_tile.gdshader")
const TILE := 1024
const MAX_TILES := 32 # At most ~172 MiB RGBA8+mips, independent of original dimensions.
const STEREO_TILE := 512 # Packed pair uploads about 2 MiB before mips.
const MAX_STEREO_TILES := 64 # Same resident pixel budget as 32 mono tiles.
var photo: Node3D
var platform: Object
var source := ""
var dimensions := Vector2i.ZERO
var _mono_size := Vector2i.ZERO
var _stereo := false
var _strength := -1.0
var _eyes := 0
var session := 0
var tiles := {}
var details := {}
var wanted: Array[Vector2i] = []
var failed := {}
var pending := Vector2i(-1,-1)
var _clock := 0.0
var _thread: Thread
var _planner: Thread
var _plan_session := 0
var _planned_direction := Vector3.ZERO
var _planned_eye := Vector3.ZERO
var _last_view := Vector3.ZERO
var _upload_delay := 0.0
var _tile_job := {}
var _last_opacity := -1.0
var _last_revealed := false
var _detail_state := []
var error := ""
var scene_import_busy := false

func configure(info: Dictionary, host: Object) -> void:
	clear()
	platform=host; source=str(info.get("region_source",""))
	dimensions=Vector2i(int(info.get("width",0)),int(info.get("height",0)))
	_mono_size=dimensions
	if dimensions.x!=dimensions.y*2 or dimensions.x<8192 or int(info.get("orientation",1))!=1: source=""
	if Info.panorama_rect(info)!=Vector4(0,0,1,1): source=""
func clear() -> void:
	_stop_session()
	source=""; _mono_size=Vector2i.ZERO

func _stop_session() -> void:
	if session>0 and Methods.supports(platform,"panorama_regions_close"): platform.panorama_regions_close(session)
	session=0; pending=Vector2i(-1,-1); wanted.clear(); failed.clear(); _tile_job={}
	for detail in details.values(): detail.hide(); detail.queue_free()
	details.clear()
	for tile in tiles.values(): tile.hide(); tile.queue_free()
	tiles.clear(); error=""; visible=false
	_last_opacity=-1.0; _detail_state.clear()
	_stereo=false; _strength=-1.0; _plan_session=0; _planned_direction=Vector3.ZERO; _clock=0.0
	_last_view=Vector3.ZERO; _upload_delay=0.0

## Flips the tiles with the picture under them. Their own space stays the file's, so which ones to fetch follows by itself.
func flip(axes: Vector2i) -> void:
	basis=Basis.from_scale(Vector3(1-2*axes.x,1-2*axes.y,1))
	if not tiles.is_empty(): _update_materials()

func _exit_tree() -> void:
	clear()
	if _thread: _thread.wait_to_finish(); _thread=null
	if _planner: _planner.wait_to_finish(); _planner=null

func active() -> bool:
	if scene_import_busy or photo==null or not photo.panel.visible or photo.geometry!=3 or photo.stereo_sbs or photo.loading \
		or photo._transition_active or photo.gallery.overview() or photo.portrait_requested: return false
	if photo.depth_enabled:
		return photo._display_depth_data.get("panorama",false) and not str(photo._display_depth_data.get("detail_source","")).is_empty() \
			and Methods.supports(platform,"panorama_stereo_regions_open")
	return not source.is_empty() and Methods.supports(platform,"panorama_regions_open")
static func core_rect(size: Vector2i, cell: Vector2i, edge: int = TILE) -> Rect2i:
	var start:=cell*edge
	return Rect2i(start,Vector2i(mini(edge,size.x-start.x),mini(edge,size.y-start.y)))
static func direction(uv: Vector2) -> Vector3:
	var longitude: float=(uv.x-0.5)*TAU
	var latitude: float=(0.5-uv.y)*PI
	return Vector3(sin(longitude)*cos(latitude),sin(latitude),-cos(longitude)*cos(latitude))
static func priority_cells(size: Vector2i, forward: Vector3, eye: Vector3 = Vector3.ZERO, edge: int = TILE, limit: int = MAX_TILES) -> Array[Vector2i]:
	if size.x<1 or size.y<1 or not forward.is_finite() or forward.length_squared()<0.1: return []
	var candidates: Array[Dictionary]=[]
	for row in ceili(float(size.y)/edge):
		for column in ceili(float(size.x)/edge):
			var cell:=Vector2i(column,row)
			var rect:=core_rect(size,cell,edge)
			var centre: Vector2=(Vector2(rect.position)+Vector2(rect.size)*0.5)/Vector2(size)
			var ray: Vector3=direction(centre)*50.0-eye
			var score: float=ray.normalized().dot(forward.normalized())
			if score>0.15: candidates.append({"cell":cell,"score":score})
	candidates.sort_custom(func(a: Dictionary,b: Dictionary): return float(a.score)>float(b.score))
	var result: Array[Vector2i]=[]
	for index in mini(limit,candidates.size()): result.append(candidates[index].cell)
	return result

func _process(delta: float) -> void:
	var enabled := active()
	var stereo: bool = enabled and photo.depth_enabled
	var strength: float = float(photo._display_depth_data.get("strength",-1.0)) if stereo else -1.0
	var eyes: int = int(photo._display_depth_data.get("eyes",0)) if stereo else 0
	if session>0 and (not enabled or stereo!=_stereo or strength!=_strength or eyes!=_eyes): _stop_session()
	# A source/strength switch invalidates the job but never waits on file IO in a frame.
	if _thread and _tile_job.is_empty() and not _thread.is_alive(): _thread.wait_to_finish(); _thread=null
	if _planner and not _planner.is_alive():
		var cells: Array = _planner.wait_to_finish()
		_planner=null
		if session>0 and _plan_session==session: wanted.assign(cells)
	visible=enabled
	if not enabled: return
	if session==0:
		_stereo=stereo; _strength=strength; _eyes=eyes
		if stereo:
			dimensions=photo._display_depth_data.detail_size
			session=int(platform.panorama_stereo_regions_open(photo._display_depth_data.detail_source,strength))
		else:
			dimensions=_mono_size
			session=int(platform.panorama_regions_open(source))
		if session<=0: error="Panorama detail unavailable"; return
	_update_materials()
	var forward: Vector3=global_basis.inverse()*(-photo.view_camera.global_basis.z) if photo.view_camera else Vector3.FORWARD
	if photo.inspect: forward=basis.inverse()*photo._detail_direction
	forward=forward.normalized()
	# The base is already stereoscopic everywhere. During a brisk turn keep using it
	# and retain at most one pending tile instead of submitting texture uploads mid-turn.
	if stereo:
		if _last_view!=Vector3.ZERO and _last_view.dot(forward)<cos(deg_to_rad(45.0)*clampf(delta,1.0/144.0,0.1)):
			_upload_delay=0.1
		else: _upload_delay=maxf(0.0,_upload_delay-delta)
		_last_view=forward
	_clock-=delta
	if _clock<=0 and not _planner:
		_clock=0.1
		var eye: Vector3=to_local(photo.view_camera.global_position) if photo.view_camera else Vector3.ZERO
		if photo.inspect: eye=Vector3.ZERO
		if _planned_direction.dot(forward)<0.99985 or _planned_eye.distance_squared_to(eye)>0.0025:
			_planned_direction=forward; _planned_eye=eye; _plan_session=session
			_planner=Thread.new()
			if _planner.start(priority_cells.bind(dimensions,forward,eye,STEREO_TILE if stereo else TILE,MAX_STEREO_TILES if stereo else MAX_TILES),Thread.PRIORITY_LOW)!=OK:
				_planner=null; _planned_direction=Vector3.ZERO
	if _upload_delay>0.0: return
	if _thread:
		if _tile_job.is_empty() or _thread.is_alive(): return
		var image: Image=_thread.wait_to_finish(); _thread=null
		var tile_size:=Vector2i(int(_tile_job.width)*(2 if stereo else 1),int(_tile_job.height))
		if image!=null and image.get_size()!=tile_size: image=null
		if image!=null and wanted.has(pending): _install(pending,image,_tile_job)
		elif image==null: failed[pending]=true; error="Panorama detail unavailable"
		pending=Vector2i(-1,-1); _tile_job={}
	var report: Variant=JSON.parse_string(platform.panorama_regions_status(session))
	if not report is Dictionary: return
	if report.get("state")=="error": error="Panorama detail unavailable"; return
	if pending.x>=0:
		if report.get("state") not in ["tile","tile_error"]: return
		if Vector2i(int(report.get("column",-1)),int(report.get("row",-1)))!=pending: return
		if report.state=="tile_error": failed[pending]=true; error="Panorama detail unavailable"; pending=Vector2i(-1,-1)
		else:
			_tile_job=report
			_thread=Thread.new()
			if _thread.start(_decode.bind(str(report.path),stereo),Thread.PRIORITY_LOW)!=OK:
				_thread=null; failed[pending]=true; pending=Vector2i(-1,-1); error="Panorama detail unavailable"
			return
	for cell in wanted:
		if not tiles.has(cell) and not failed.has(cell):
			if platform.panorama_regions_request(session,cell.x,cell.y): pending=cell
			break
static func _decode(path: String, stereo: bool = false) -> Image:
	var image:=preload("res://scripts/raw_image.gd").read(path, (STEREO_TILE+4)*2 if stereo else TILE+4)
	if image == null: return null
	image.generate_mipmaps()
	return image
static func patch_mesh(size: Vector2i, cell: Vector2i, decoded: Rect2i, edge: int = TILE) -> ArrayMesh:
	var core:=core_rect(size,cell,edge)
	var columns:=maxi(2,ceili(float(core.size.x)/size.x*144))
	var rows:=maxi(2,ceili(float(core.size.y)/size.y*72))
	var vertices:=PackedVector3Array(); var uvs:=PackedVector2Array(); var indices:=PackedInt32Array()
	for row in rows+1:
		for column in columns+1:
			var pixel:=Vector2(core.position)+Vector2(core.size)*Vector2(float(column)/columns,float(row)/rows)
			vertices.append(direction(pixel/Vector2(size))*50.0)
			uvs.append((pixel-Vector2(decoded.position))/Vector2(decoded.size))
	for row in rows:
		for column in columns:
			var a:=row*(columns+1)+column; var b:=a+columns+1
			indices.append_array(PackedInt32Array([a,b,a+1,a+1,b,b+1]))
	var arrays:=[]; arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices; arrays[Mesh.ARRAY_TEX_UV]=uvs; arrays[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new(); mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh
func _install(cell: Vector2i, image: Image, report: Dictionary) -> void:
	if tiles.has(cell): return
	var limit := MAX_STEREO_TILES if _stereo else MAX_TILES
	if tiles.size()>=limit:
		for old in tiles.keys():
			if wanted.has(old): continue
			tiles[old].queue_free(); tiles.erase(old)
			details[old].queue_free(); details.erase(old)
			break
	var tile:=MeshInstance3D.new()
	var rect:=Rect2i(int(report.x),int(report.y),int(report.width),int(report.height))
	var edge := STEREO_TILE if _stereo else TILE
	tile.mesh=patch_mesh(dimensions,cell,rect,edge)
	var material:=ShaderMaterial.new(); material.shader=SHADER; material.render_priority=-9
	material.set_shader_parameter("tile_texture",ImageTexture.create_from_image(image))
	material.set_shader_parameter("stereo_tile",_stereo)
	tile.material_override=material; add_child(tile); tiles[cell]=tile
	# The loupe shares the same original-pixel texture, rather than magnifying the base preview.
	var detail:=MeshInstance3D.new(); detail.mesh=photo._detail.mesh
	var magnifier:=ShaderMaterial.new(); magnifier.shader=SHADER; magnifier.render_priority=3
	magnifier.set_shader_parameter("tile_texture",material.get_shader_parameter("tile_texture"))
	magnifier.set_shader_parameter("stereo_tile",_stereo)
	magnifier.set_shader_parameter("detail_projection",true)
	var core:=core_rect(dimensions,cell,edge)
	for target in [material,magnifier]:
		target.set_shader_parameter("full_size",Vector2(dimensions))
		target.set_shader_parameter("core_rect",Vector4(core.position.x,core.position.y,core.size.x,core.size.y))
		target.set_shader_parameter("decoded_rect",Vector4(rect.position.x,rect.position.y,rect.size.x,rect.size.y))
	detail.material_override=magnifier; photo._detail.add_child(detail); details[cell]=detail
	photo.color_grade.apply(material); photo.color_grade.apply(magnifier)
	_sync_tile(tile,detail)
func apply_color_grade(grade: RefCounted) -> void:
	for tile in tiles.values(): grade.apply(tile.material_override)
	for detail in details.values(): grade.apply(detail.material_override)
func _update_materials() -> void:
	var opacity: float=photo.material.get_shader_parameter("presentation_opacity")
	var revealed: bool=photo._reveal_seconds==0
	var detail_state := [visible and photo.inspect,photo.active_mirror()]
	if detail_state[0]:
		for key in ["detail_forward","detail_right","detail_up","content_zoom"]:
			detail_state.append(photo._detail_material.get_shader_parameter(key))
	if opacity==_last_opacity and revealed==_last_revealed and _detail_state==detail_state: return
	_last_opacity=opacity; _last_revealed=revealed; _detail_state=detail_state
	for cell in tiles: _sync_tile(tiles[cell],details[cell])

func _sync_tile(tile: MeshInstance3D, detail: MeshInstance3D) -> void:
	for target in [tile,detail]: target.material_override.set_shader_parameter("mirror_axes",Vector2(photo.active_mirror()))
	tile.material_override.set_shader_parameter("opacity",photo.material.get_shader_parameter("presentation_opacity"))
	tile.visible=photo._reveal_seconds==0
	detail.visible=visible and photo.inspect
	if detail.visible:
		for key in ["detail_forward","detail_right","detail_up","content_zoom"]:
			detail.material_override.set_shader_parameter(key,photo._detail_material.get_shader_parameter(key))

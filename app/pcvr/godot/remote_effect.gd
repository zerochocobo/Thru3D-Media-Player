extends "res://pcvr/web_surface.gd"
## 3D and the cut-out for a streamed desktop: the browser page's own producers over the part of the
## desktop on show. pc_screen.gd asks for them through Producer, as it does the headset's.

## What web_surface.gd takes for a page.
class Picture extends RefCounted:
	var frame: Texture2D
	var frame_number := 0

class Producer extends RefCounted:
	var node: Node3D
	var material: ShaderMaterial
	var pixels := Vector2i.ZERO # one eye, as on the headset twice over
	var effect_state := "preparing"
	var effect_info := {}

	func _init(owner: Node3D) -> void:
		node = owner
		material = node.page

	func configure_effect(strength: float,position: float,_identity: String,fill: bool,depth: bool,foreground: float) -> String:
		if not is_instance_valid(node): return "depth"
		if not node.advance(strength,position,fill,depth,foreground): return "depth"
		effect_info = {"frames":node.picture.frame_number,"maps":int(node._web_pair.revision),"matte_frames":node._mask_serial,
			"matte_backend":node._jobs.mask.worker.backend if node._jobs.has("mask") else ""}
		effect_state = "ready" if node.complete(depth) else "preparing"
		pixels = Vector2i(node.picture.frame.get_size())*Vector2i(2,1) if node.picture.frame else Vector2i.ZERO
		return ""

	func input_surface() -> bool: return is_instance_valid(node) and node.picture.frame!=null

	func present(_pose: Transform3D,_size: Vector2,_crop: Rect2) -> bool:
		if not is_instance_valid(node) or not node.picture.frame: return false
		return node._maps.has("mask") if node.screen.matte else node._maps.has("depth")

	func destroy() -> void:
		if is_instance_valid(node): node.queue_free()
		node = null

var picture := Picture.new()
var source: Node # remote.gd
var screen: Node3D # pc_screen.gd
var _part: SubViewport # the chosen part, or a picture made smaller
var _part_view: TextureRect
var _taken := -1
var _drawing := false

func _ready() -> void:
	page.shader = Page.SHADER
	set_process(false) # advance() runs with the screen

## The headset's limit for an eye: a 4K desktop is made in 2560 without "4K full resolution".
func _part_size(whole: Vector2,depth: bool) -> Vector2i:
	var part: Vector2 = whole*screen.crop.size
	var limit: int = screen.DepthFullSize.LIMITED_WIDTH if depth and not screen.full_size else maxi(int(part.x),1)
	return Vector2i((part*minf(1.0,limit/maxf(part.x,1.0))).round()).clamp(Vector2i(16,16),Vector2i(8192,8192))

func _take(depth: bool) -> void:
	var frame: Texture2D = source.texture
	if not frame: return
	var whole := frame.get_size()
	var size := _part_size(whole,depth)
	if screen.crop==screen.FULL and size==Vector2i(whole):
		if _part: _part.queue_free(); _part = null
		_drawing = false
		picture.frame = frame
		if _taken!=source.frame_number: picture.frame_number += 1
		_taken = source.frame_number
		return
	if not _part:
		_part = SubViewport.new()
		_part.disable_3d = true
		_part.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_part_view = TextureRect.new()
		_part_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_part.add_child(_part_view)
		add_child(_part)
		picture.frame = null
		_taken = -1
	if _drawing: # asked for with the last picture, drawn by now
		_drawing = false
		picture.frame = _part.get_texture()
		picture.frame_number += 1
	var scale: Vector2 = Vector2(size)/(whole*screen.crop.size)
	if _taken==source.frame_number and _part.size==size and _part_view.position==-screen.crop.position*whole*scale: return
	if _part.size!=size: picture.frame = null
	_taken = source.frame_number
	_part.size = size
	_part_view.texture = frame
	_part_view.size = whole*scale
	_part_view.position = -screen.crop.position*whole*scale
	_part.render_target_update_mode = SubViewport.UPDATE_ONCE
	_drawing = true

func complete(depth: bool) -> bool:
	return (not depth or _maps.has("depth")) and (not screen.matte or _maps.has("mask"))

func advance(strength: float,position_: float,fill: bool,depth: bool,foreground: float) -> bool:
	_take(depth)
	var frame := picture.frame
	if not frame: return true
	page.set_shader_parameter("pc_desktop",false)
	page.set_shader_parameter("page",frame)
	page.set_shader_parameter("page_size",frame.get_size())
	page.set_shader_parameter("matte_range",screen.matte_range)
	_shift = 0.0175*clampf(strength,0.0,2.0)
	_plane = screen.preferences.Position.convergence(position_)
	_foreground = foreground
	_layered = fill
	page.set_shader_parameter("pc_parallax",Vector2(_shift*0.5,_plane))
	var app: Node = screen.get_parent().get_parent()
	if not _effect("mask",screen.matte,picture,mask.cpu) \
		or not _effect("depth",depth,picture,app!=null and app.has_method("_depth_backend") and app._depth_backend()=="cpu"): return false
	# Picture quality mode, on what is shown. The models keep reading the plain desktop.
	var warped: bool = page.get_shader_parameter("pc_desktop")==true
	page.set_shader_parameter("page",_picture.apply(self,_web_pair.output if warped else frame,screen.picture_values,2 if warped else 1,
		warped and screen.matte,(picture.frame_number+_web_pair.serial)*2+int(warped)))
	return true

func _exit_tree() -> void:
	super()
	picture.frame = null

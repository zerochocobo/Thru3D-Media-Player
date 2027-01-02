extends OpenXRCompositionLayerQuad
## The startup logo on its own compositor layer. In the eye buffers its 2048 pixel picture came down to
## about 500 on Quest 3 and was resampled once more for the display: visibly soft (user, 2026-12-30).
## The logo keeps its place and size; only who draws it changes.
##
## Set by the launch scene, which QIYU never runs: there the player's logo stays in the eye buffers.
static var wanted := false

## Exactly half the picture, so its first mipmap is used as it is; about 1.4x the density of Quest 3.
const PIXELS := Vector2i(1024, 384)
## Over the eye buffers, like the logo that ignores depth; under a website in VR (100).
const ORDER := 10
const SUPERSAMPLING := "XR_FB_composition_layer_settings/manual/supersampling_mode"

var logo: MeshInstance3D
var drawn := false

## [base]: the XR origin or camera the logo stands with. Below any other node the engine asks for the
## layer's place while it is outside the tree, one error each time. Null, with the logo left as it is,
## where the runtime has no quad layers.
static func over(target: MeshInstance3D, base: Node3D, texture: Texture2D, tested := false) -> OpenXRCompositionLayerQuad:
	if not wanted or base == null: return null
	var layer = new()
	if not tested and not layer.is_natively_supported():
		layer.free()
		return null
	layer._build(target, texture)
	base.add_child(layer)
	layer.take_over()
	return layer

func _build(target: MeshInstance3D, texture: Texture2D) -> void:
	name = "LogoLayer"
	logo = target
	var picture := TextureRect.new()
	picture.texture = texture
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_SCALE
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_submit(picture, PIXELS, (target.mesh as QuadMesh).size)

func _submit(picture: Control, pixels: Vector2i, metres: Vector2) -> void:
	var view := SubViewport.new()
	view.size = pixels
	view.transparent_bg = true
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	picture.size = Vector2(pixels)
	view.add_child(picture)
	add_child(view)
	sort_order = ORDER
	alpha_blend = true
	enable_hole_punch = false
	quad_size = metres
	layer_viewport = view
	for property in get_property_list():
		if property.name == SUPERSAMPLING: set(SUPERSAMPLING, 1)
	var xr := XRServer.find_interface("OpenXR")
	if xr: xr.session_stopping.connect(give_back)

func _process(_delta: float) -> void:
	take_over()

func take_over() -> void:
	if not is_instance_valid(logo): return
	transform = (get_parent() as Node3D).global_transform.affine_inverse() * logo.global_transform
	if not drawn and _eyes_drawn(): draw()

## The eye buffers must have been drawn first, with the logo in them. Godot 4.7.2 remembers for good the
## texture of the first viewport that ever drew into an XR image (thread_local in texture_remap_proxies)
## and touches it at every later change of image: this one is freed within seconds, and the log then got
## hundreds of "tex is null" (Quest 3, 2026-12-30). The root viewport stays.
func _eyes_drawn() -> bool:
	return OpenXRAPIExtension.new().is_running() and RenderingServer.viewport_get_render_info(get_viewport().get_viewport_rid(),
		RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME) > 0

## Once. A viewport that goes round a layer's images keeps one of them as its own and frees it a second
## time ("t is null" and "is_render_target" in texture_free); with a single image it does not.
func draw() -> void:
	drawn = true
	layer_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	# Drawn by no camera from this frame on, and still there to be put back.
	logo.layers = 0

## The eye buffers draw the logo again: it fades, or the headset came off. The next session would need a
## new image, and the logo has only seconds left.
func give_back() -> void:
	if is_instance_valid(logo): logo.layers = 1
	queue_free()

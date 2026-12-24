extends SubViewport
## One draw per card. The viewport owns the wait, so leaving the player
## disconnects pending callbacks even when the sort has not finished yet.
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const SORT_TIMEOUT := 120
const PREVIEW_POINTS := 48_000
var _ready_frame := 0
var _callback: Callable
var _pending: MultiMeshInstance3D
var _waiting := 0

func _init() -> void:
	render_target_update_mode = SubViewport.UPDATE_DISABLED

## A model behind the head may have no visible splats. Project from this
## camera with its own bounded order and the source's immutable textures.
func capture(done: Callable, source: Raster = null) -> void:
	_callback = done
	if source:
		_pending = source
		_waiting = SORT_TIMEOUT
		var card := source.shared_model()
		if not card.is_empty():
			var camera := get_camera_3d()
			var preview := Raster.new()
			card.drawn = mini(PREVIEW_POINTS, int(card.drawn))
			card.start_budget = card.drawn
			preview.layers = camera.cull_mask
			preview.prepare(card, func() -> Transform3D: return camera.global_transform)
			preview._budget.adaptive = false
			add_child(preview)
			preview.global_transform = source.global_transform
			_pending = preview
	set_process(true)

func _process(_delta: float) -> void:
	if not _callback.is_valid():
		queue_free()
		return
	if _waiting > 0:
		if not is_instance_valid(_pending) or not _pending.is_visible_in_tree():
			_finish(null)
			return
		if not _pending.multimesh or _pending.multimesh.visible_instance_count == 0:
			_waiting -= 1
			if _waiting == 0: _finish(null)
			return
		_waiting = 0
	_ready_frame += 1
	if _ready_frame < 3: return
	set_process(false)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(_read, CONNECT_ONE_SHOT)

func _read() -> void:
	_finish(get_texture().get_image())

func _finish(image: Image) -> void:
	set_process(false)
	queue_free()
	if _callback.is_valid(): _callback.call(image)

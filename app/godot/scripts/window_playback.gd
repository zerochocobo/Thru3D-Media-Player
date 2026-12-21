extends Node3D
## Touch-driven, non-XR view of one video. The immersive player owns the queue.
const I18n := preload("res://scripts/i18n.gd")
const Controls := preload("res://scripts/window_playback_menu.gd")
var camera := Camera3D.new()
var screen := MeshInstance3D.new()
var quad := QuadMesh.new()
var texture := ExternalTexture.new()
var material := ShaderMaterial.new()
var bar := Controls.new()
var bridge
var last_input := 0
var next_poll := 0
var pressed := false
var start := Vector2.ZERO

func _ready() -> void:
	if OS.get_name() != "Android": return
	bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WindowPlaybackActivity")
	add_child(camera)
	camera.fov = 52
	camera.current = true
	add_child(screen)
	screen.mesh = quad
	screen.position.z = -2
	screen.visible = false
	screen.material_override = material
	material.shader = load("res://shaders/video_oes.gdshader")
	texture.size = Vector2(256, 256)
	material.set_shader_parameter("video_texture", texture)
	add_child(bar)
	bar.command.connect(_command)
	get_viewport().size_changed.connect(_resize)
	_resize()

func _resize() -> void:
	var size := get_viewport().get_visible_rect().size
	var aspect := size.x / maxf(1, size.y)
	var ratio := maxf(1, bar.data.get("width", 1)) / maxf(1, bar.data.get("height", 1))
	var height := 4 * tan(deg_to_rad(camera.fov * 0.5)) * minf(1, aspect / ratio)
	quad.size = Vector2(height * ratio, height)
	bar.scale = Vector3.ONE * minf(1.32, aspect * 0.82)
	bar.position = Vector3(0, -0.235, -1.1)

func _process(_delta: float) -> void:
	if not bridge: return
	var matrix = bridge.updateFrame(texture.get_external_texture_id())
	if matrix != null and matrix.size() == 16:
		var uv := Projection.IDENTITY
		for col in 4:
			var i := col * 4
			uv[col] = Vector4(matrix[i], matrix[i+1], matrix[i+2], matrix[i+3])
		material.set_shader_parameter("surface_transform", uv)
		screen.visible = true
	var now := Time.get_ticks_msec()
	if now < next_poll: return
	next_poll = now + 200
	var data: Variant = JSON.parse_string(bridge.stateJson())
	if not data is Dictionary or data.is_empty(): return
	if bar.data.is_empty():
		I18n.use(str(data.language))
		last_input = now
		bar.visible = true
	var resized: bool = bar.data.get("width") != data.width or bar.data.get("height") != data.height
	bar.sync(data)
	if resized: _resize()
	if data.playing and not data.failed and not pressed and now - last_input > 8000:
		bar.visible = false

func _command(action: String, position: int) -> void:
	if bridge: bridge.command(action, position)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST: _command("return", 0)
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT: pressed = false

func _input(event: InputEvent) -> void:
	if not bridge or bar.data.is_empty(): return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	if event.pressed:
		start = event.position
		pressed = true
		last_input = Time.get_ticks_msec()
		return
	if not pressed: return
	pressed = false
	var held := Time.get_ticks_msec() - last_input >= 500
	last_input = Time.get_ticks_msec()
	if start.distance_to(event.position) > 0.04 * get_viewport().get_visible_rect().size.y: return
	if bar.visible:
		var hit := bar.ray_hit(camera.global_position, camera.project_ray_normal(event.position))
		if not hit.is_empty():
			bar.select_control(hit.target, hit.point.x)
			return
	bar.visible = held or not bar.visible
	if bar.visible: bar.refresh()

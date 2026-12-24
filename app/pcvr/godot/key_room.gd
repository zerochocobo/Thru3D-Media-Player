extends Node
## The real room behind cut-outs, over a PC stream. ALVR, Steam Link and Virtual Desktop offer the
## PC no camera passthrough (they report the opaque blend mode alone), but each can make one colour
## of the streamed picture see-through on the headset. So the parts of the eye buffers left clear are
## painted in that colour. A runtime with alpha blending of its own is used directly instead.
## Stands where the headset's own replacement room does: XrDisplay.room.
const Words := preload("res://scripts/i18n.gd")
const Fonts := preload("res://scripts/ray_menu.gd")
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const SETTING := "room_key"
const COLORS := {"green":Color(0,1,0),"blue":Color(0,0,1),"magenta":Color(1,0,1)}
const LABELS := {"green":"Green","blue":"Blue","magenta":"Magenta"}
const HELP := "Use the same key color in the streaming app.\nSteamVR: Settings > Play Area > Per-Application Video Settings > Key Content\n(not listed? The headset needs Steam Link 2.1 or later, on Quest in the beta channel)\nALVR: Video > Passthrough > RGB Chroma Key\nVirtual Desktop: VR passthrough"
const HINT_SECONDS := 25.0
const HINT_SIZE := Vector2i(1800,820)

var display: RefCounted
var painter: Object
var choice := "green"
var shown := false
var hint: Node3D
var _hinted := false
var _failures := 0
var _painted := 0 # since the room was last shown
var _unasked := 0.0 # seconds of pictures the painter was never asked for

static func native_room(xr: XRInterface) -> bool:
	return xr!=null and xr.is_initialized() and XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in xr.get_supported_environment_blend_modes()

func attach(target: RefCounted) -> void:
	name = "KeyRoom"
	display = target
	display.room = self

## The painter comes with the decoder's library, which is loaded after the display is set up.
func prepare(id: String) -> void:
	choose(id)
	if ClassDB.class_exists("PcvrKey"): painter = ClassDB.instantiate("PcvrKey")
	if not painter or not painter.supported(): _lose("painter"); return
	# Both eyes are drawn then, and not yet handed to the runtime (PcvrEyes in pcvr_key.inc).
	painter.set_before_submit(paint)

func choose(id: String) -> void:
	choice = id if id in COLORS else "green"

func _exit_tree() -> void:
	shown = false
	if painter: painter.set_before_submit(Callable())

func show_room(on: bool) -> void:
	if on==shown: return
	shown = on
	_painted = 0
	_unasked = 0.0
	DiagnosticLog.record("key_room",{"on":on,"color":choice})
	if not on: _end_hint()

func _process(delta: float) -> void:
	if not shown: return
	# Not at start-up: until pictures are taken nobody is there to read, nor known to look anywhere.
	if _painted>=45 and not _hinted: _show_hint()
	if _painted or _failures or not XRServer.primary_interface is OpenXRInterface: return
	var app := get_parent()
	if get_viewport().use_xr and app.has_method("_input_focused") and app._input_focused(): _unasked += minf(delta,0.1)
	if _unasked>3.0: _lose("not asked")

func _end_hint() -> void:
	if is_instance_valid(hint): hint.queue_free()
	hint = null

func paint() -> void:
	if not shown or not painter: return
	var view := get_viewport()
	var eyes := RenderingServer.viewport_get_texture(view.get_viewport_rid())
	var views := XRServer.primary_interface.get_view_count() if view.use_xr and XRServer.primary_interface else 1
	if painter.fill(RenderingServer.texture_get_native_handle(eyes),views,COLORS[choice]):
		_failures = 0
		_painted += 1
		if _painted==90: DiagnosticLog.record("key_room",{"painted":_painted,"views":views,"gpu_ms":snappedf(painter.gpu_ms(),0.01)})
	else:
		_failures += 1
		if _failures==60: _lose.call_deferred("eye buffer")

func _lose(reason: String) -> void:
	DiagnosticLog.record("key_room",{"lost":reason})
	show_room(false)
	if display.room!=self: return
	display.room = null
	if get_parent().has_method("room_lost"): get_parent().room_lost()

static func hint_label() -> Label:
	var label := Label.new()
	label.text = Words.t(HELP)
	label.language = Words.language
	label.add_theme_font_override("font",Fonts.ui_font())
	label.add_theme_font_size_override("font_size",58)
	label.add_theme_constant_override("line_spacing",22)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size = HINT_SIZE
	return label

## Told once per run, in the key colour itself, only darker: it goes with the colour as soon as the
## streaming app makes that see-through, and stays for whoever is left looking at a plain colour.
func _show_hint() -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera or DisplayServer.get_name()=="headless": return
	_hinted = true
	var port := SubViewport.new()
	port.size = HINT_SIZE
	port.transparent_bg = true
	port.disable_3d = true
	port.render_target_update_mode = SubViewport.UPDATE_ONCE
	var label := hint_label()
	port.add_child(label)
	var shader := Shader.new()
	# Light without alpha: the painter darkens the key by it (pcvr_key.inc).
	shader.code = "shader_type spatial;\nrender_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;\n" \
		+ "uniform sampler2D words : filter_linear;\nvoid fragment() { ALBEDO = vec3(0.6 * texture(words,UV).a); ALPHA = 0.0; }"
	var material := ShaderMaterial.new()
	material.shader = shader
	material.render_priority = -100
	var board := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(HINT_SIZE)*0.0015
	board.mesh = quad
	board.material_override = material
	board.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	board.add_child(port)
	add_child(board)
	material.set_shader_parameter("words",port.get_texture())
	var ahead := -camera.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized() if ahead.length_squared()>0.01 else Vector3.FORWARD
	board.look_at_from_position(camera.global_position+ahead*2.6+Vector3.UP*0.9,camera.global_position+Vector3.UP*0.9-ahead*0.001,Vector3.UP,true)
	hint = board
	var clock := Timer.new()
	clock.one_shot = true
	clock.timeout.connect(_end_hint)
	board.add_child(clock)
	clock.start(HINT_SECONDS)

extends Node3D
## The bar and the words under the startup logo: what the launch is doing and how far it has come. A ring
## alone told nobody why 20 seconds passed (user, 2027-01-02).
##
## One launch shows two of these, the launch scene's and the player's, so the state is static: the second
## goes on where the first stopped. The engine reports only 0, 25 and 100 % while it reads the player.
## Each stage therefore takes the time it took at the last launch, and waits short of its end until it
## really is over. Only the shaders are counted.
const I18n := preload("res://scripts/i18n.gd")
const Layer := preload("res://scripts/launch_progress_layer.gd")

enum {PROGRAM, BUILD, SCENE, SHADERS}
## Seconds per stage on Quest 3 with the beach, 2027-01-02. The first ones after an install are a guess
## for the shaders: no launch without a shader cache has been timed on its own.
const USUAL: Array[float] = [8.5, 3.2, 6.0, 0.8]
const FIRST: Array[float] = [9.0, 3.5, 6.5, 8.0]
const TIMES := "user://launch_times.cfg"
const BAR := Vector2(0.5, 0.013)
const BELOW := 0.235
const PIXEL := 0.0007
const PRIORITY := Material.RENDER_PRIORITY_MAX
## How much larger than the bar its filling is drawn while the layer has the outline.
const BEHIND := Vector2(1.04, 2.0)
## How fast the bar may catch up, in bars per second.
const SPEED := 1.2
const LAST_SPEED := 10.0

static var times_path := TIMES
static var stage := -1
static var shown := 0.0
## An install or update has to compile its shaders once more, so this launch takes longer.
static var first := false
static var took := {}
static var _expected: Array[float] = []
static var _from := 0.0
static var _to := 0.0
static var _began := 0
static var _over := false
static var _shader: Shader

var _bar: MeshInstance3D
var _words: Label3D
var _note: Label3D
var _alpha := 1.0
var _layer: OpenXRCompositionLayerQuad

## What the engine's shader cache depends on: a new build or GPU driver may compile everything again.
static func build() -> String:
	return "%s|%s|%s|%s" % [ProjectSettings.get_setting("application/config/version", ""),
		str(Engine.get_version_info().get("hash", "")), RenderingServer.get_video_adapter_name(),
		RenderingServer.get_video_adapter_api_version()]

static func restart() -> void:
	stage = -1; shown = 0.0; took = {}; _from = 0.0; _to = 0.0; _over = false
	var saved := ConfigFile.new()
	first = saved.load(times_path) != OK or str(saved.get_value("launch", "build", "")) != build()
	_expected = (FIRST if first else USUAL).duplicate()
	if first: return
	for index in _expected.size():
		var seconds: Variant = saved.get_value("launch", str(index), _expected[index])
		if seconds is float and is_finite(seconds): _expected[index] = clampf(seconds, 0.1, 60.0)

## Stages only go forward. One that a headset skips (QIYU has no launch scene) leaves its share to the rest.
static func enter(next: int) -> void:
	if next <= stage or _over: return
	_leave()
	stage = next
	_began = Time.get_ticks_msec()
	var left := 0.0
	for index in range(next, _expected.size()): left += _expected[index]
	_from = shown
	_to = shown + (1.0 - shown) * _expected[next] / left

static func _leave() -> void:
	if stage >= 0: took[stage] = (Time.get_ticks_msec() - _began) / 1000.0

## [counted]: the part of this stage that is done, where somebody counts it; -1 elsewhere.
static func advance(delta: float, counted := -1.0) -> void:
	if stage < 0: return
	var target := 1.0
	if not _over:
		var part := counted if counted >= 0.0 else by_time((Time.get_ticks_msec() - _began) / 1000.0 / _expected[stage])
		target = lerpf(_from, _to, clampf(part, 0.0, 1.0))
	shown = maxf(shown, move_toward(shown, target, minf(delta, 0.1) * (LAST_SPEED if _over else SPEED)))

## Even up to nine tenths at the expected time, then ever slower and never at the end.
static func by_time(part: float) -> float:
	return part * 0.9 if part <= 1.0 else 1.0 - 0.1 * exp(1.0 - part)

## Everything is there. [keep]: a complete launch, whose times are the next one's.
static func finish(keep: bool) -> void:
	if _over: return
	_leave()
	_over = true
	if not keep: return
	var saved := ConfigFile.new()
	saved.set_value("launch", "build", build())
	for index in _expected.size():
		var seconds: float = took.get(index, 0.1 if index == SHADERS else _expected[index])
		# A headset lying on the table does not count.
		saved.set_value("launch", str(index), seconds if seconds <= FIRST[index] * 3.0 else _expected[index])
	saved.save(times_path)

func _init() -> void:
	name = "LaunchProgress"
	position = Vector3(0, -BELOW, 0)
	if stage < 0 or _over: restart()
	_bar = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = BAR
	_bar.mesh = quad
	var material := ShaderMaterial.new()
	material.shader = _bar_shader()
	material.set_shader_parameter("aspect", BAR.x / BAR.y)
	material.render_priority = PRIORITY
	_bar.material_override = material
	_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_bar)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(I18n.info().get("fonts", []) + ["sans-serif"])
	font.generate_mipmaps = true
	_words = _label(font, 56, -0.03)
	_note = _label(font, 40, -0.092)

func _label(font: Font, size: int, top: float) -> Label3D:
	var label := Label3D.new()
	label.font = font
	label.font_size = size
	label.pixel_size = PIXEL
	label.outline_size = 0
	label.width = 1.0 / PIXEL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.position.y = top
	label.no_depth_test = true
	label.render_priority = PRIORITY
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(label)
	return label

func refresh() -> void:
	var material := _bar.material_override as ShaderMaterial
	material.set_shader_parameter("value", shown)
	material.set_shader_parameter("alpha", _alpha)
	# The room's shaders are part of the room: the word itself was what viewers disliked.
	_words.text = I18n.t("Loading scene") if stage >= SCENE else I18n.t("Starting up")
	_note.text = I18n.t("The first start after installing or updating takes a little longer") if first else ""
	_words.modulate = Color(1, 1, 1, 0.9 * _alpha)
	_note.modulate = Color(1, 1, 1, 0.7 * _alpha)

func fade(alpha: float) -> void:
	_alpha = alpha
	if alpha < 1.0: give_back()

## Words and outline on a compositor layer, where the logo has one. [base]: see logo_layer.gd.
func sharpen(base: Node3D, tested := false) -> void:
	_layer = Layer.under(self, base, tested)

func give_back() -> void:
	if is_instance_valid(_layer): _layer.give_back()
	_layer = null

## [layer]: it draws the words and the outline, and the eye buffers only what moves behind it.
func share(layer: bool) -> void:
	_words.layers = 0 if layer else 1
	_note.layers = _words.layers
	var size := BEHIND if layer else Vector2.ONE
	_bar.scale = Vector3(size.x, size.y, 1)
	(_bar.material_override as ShaderMaterial).set_shader_parameter("behind", size)

static func _bar_shader() -> Shader:
	if _shader: return _shader
	_shader = Shader.new()
	_shader.code = """shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, cull_disabled;
uniform float value = 0.0;
uniform float alpha = 1.0;
uniform float aspect = 38.0;
// Above 1: drawn larger, behind an opening that gives the bar its outline.
uniform vec2 behind = vec2(1.0);
float capsule(vec2 p, float from, float to, float soft) {
	return 1.0 - smoothstep(0.5 - soft, 0.5, length(vec2(p.x - clamp(p.x, from, to), p.y)));
}
void fragment() {
	vec2 p = (UV - 0.5) * vec2(aspect, 1.0) * behind;
	float end = (aspect - 1.0) * 0.5;
	float soft = clamp(fwidth(p.y), 0.02, 0.5);
	float reached = mix(-end, end, clamp(value, 0.0, 1.0));
	float track = behind.y > 1.0 ? 1.0 : capsule(p, -end, end, soft);
	// Full height up to its round end: the opening cuts the rest.
	float done = behind.y > 1.0 ? 1.0 - smoothstep(0.5, 0.5 + soft, p.x < reached ? 0.0 : length(vec2(p.x - reached, p.y)))
		: capsule(p, -end, reached, soft);
	// A light that keeps moving along the bar, so that a long stage does not look stuck.
	float light = smoothstep(0.16, 0.0, abs(UV.x - (fract(TIME * 0.45) * 1.4 - 0.2)));
	ALBEDO = vec3(1.0);
	ALPHA = alpha * max(track * (0.22 + 0.1 * light), done * (0.8 + 0.2 * light));
}"""
	return _shader

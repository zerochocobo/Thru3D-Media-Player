extends RefCounted
## 3D for a whole 360 picture. Its own model gives one near map; the photo shader then looks up what each
## eye sees (the rules of native/rvm/pano_stereo.h), so the strength applies at once and the picture keeps
## its full size. The headset writes a pair of files instead.
const Vision := preload("res://pcvr/vision.gd")
const SIZE := Vector2i(1036,518)
const WIDE := 8192
static var _shader: Shader
var photo: WeakRef
var runner := Vision.new()
var id := 0 # in flight
var ready_id := 0
var near: ImageTexture
var full: ImageTexture # beyond 8192 the page shows a small overview under mono tiles; both eyes need more
var _full_id := 0
var _full_task: Thread
var _idle := 0

func _init(owner: Node) -> void:
	photo = weakref(owner)
	runner.active = "panorama"

static func available() -> bool:
	return Vision.Inference.available() and FileAccess.file_exists(Vision.Inference.program().get_base_dir().path_join("pcvr-panorama.onnx"))

const LOOKUP := """
uniform bool pano_depth = false;
uniform bool pano_whole = false;
uniform sampler2D pano_texture : source_color, filter_linear_mipmap, repeat_disable;
float pano_near(float column, float row, float width) {
	return textureLod(depth_texture, vec2(fract((column + 0.5) / width), row), 0.0).r;
}
// Where the ray at p lands in the picture for one eye. Between two neighbouring columns of the map the
// surface is a slope. A steep one is background uncovered beside a near edge: it stretches, behind the rest.
float pano_source(vec2 p, float side) {
	float width = float(textureSize(depth_texture, 0).x);
	float latitude = (0.5 - p.y) * PI;
	float t = clamp((abs(latitude) - radians(50.0)) / radians(35.0), 0.0, 1.0);
	float fade = 1.0 - t * t * (3.0 - 2.0 * t);
	float reach = radians(1.2) * depth_strength * fade / max(cos(latitude), 0.15) / TAU * width;
	if (reach < 0.001) { return p.x; }
	float column = p.x * width - 0.5;
	float first = floor(side > 0.0 ? column - reach : column);
	int count = int(ceil(reach)) + 1;
	float best = -2.0, source = column;
	float n0 = pano_near(first, p.y, width);
	for (int i = 0; i <= count && i < 24; i++) {
		float x = first + float(i);
		float n1 = pano_near(x + 1.0, p.y, width);
		float t0 = x + side * n0 * reach, t1 = x + 1.0 + side * n1 * reach;
		if (t1 > t0 && column >= t0 && column < t1) {
			float f = (column - t0) / (t1 - t0);
			float d = t1 - t0 > 2.0 ? min(n0, n1) - 0.0001 : mix(n0, n1, f);
			if (d > best) { best = d; source = x + f; }
		}
		n0 = n1;
	}
	return (source + 0.5) / width;
}
// Mip level from the ray, not from where it landed: a jump at an edge would pick the coarsest one.
vec4 view_color(vec2 p, vec2 ray) {
	if (!pano_depth) { return photo_color(p); }
	vec2 dx = dFdx(ray), dy = dFdy(ray);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	p.x = fract(p.x);
	return pano_whole ? textureGrad(pano_texture, p, dx, dy) : textureGrad(photo_texture, p, dx, dy);
}
"""

static func shader() -> Shader:
	if _shader: return _shader
	var code: String = load("res://shaders/photo.gdshader").code
	for swap: Array in [["float slideshow_amount(vec2 frame_uv, vec2 photo_uv) {",LOOKUP+"\nfloat slideshow_amount(vec2 frame_uv, vec2 photo_uv) {",1],
			["	bool outside = any(lessThan(shown","	vec2 ray = shown;\n	if (pano_depth) { shown.x = pano_source(shown, mirror_view() == 0 ? 1.0 : -1.0); if (video_geometry == 3) { shown.x = fract(shown.x); } }\n	bool outside = any(lessThan(shown",1],
			["vec4 color = photo_color(shown);","vec4 color = view_color(shown, ray);",1],
			["fwidth(shown)","fwidth(pano_depth ? ray : shown)",1],
			["			photo_color(shown + vec2(0.0, step_uv.y)).rgb","			view_color(shown + vec2(0.0, step_uv.y), ray).rgb",1],
			["			photo_color(shown - vec2(0.0, step_uv.y)).rgb","			view_color(shown - vec2(0.0, step_uv.y), ray).rgb",1],
			["			photo_color(shown + vec2(step_uv.x, 0.0)).rgb","			view_color(shown + vec2(step_uv.x, 0.0), ray).rgb",1],
			["			photo_color(shown - vec2(step_uv.x, 0.0)).rgb","			view_color(shown - vec2(step_uv.x, 0.0), ray).rgb",1]]:
		if code.count(swap[0])!=swap[2]:
			push_error("Review the shared photo shader: "+swap[0])
			return null
		code = code.replace(swap[0],swap[1])
	_shader = Shader.new()
	_shader.code = code
	return _shader

func request() -> bool:
	var owner = photo.get_ref()
	if not available() or not shader(): return false
	owner.depth_error = ""
	owner.depth_requested = true
	owner.depth_enabled = ready_id==owner._display_request and near!=null
	if not owner.depth_enabled:
		if id!=owner._display_request:
			cancel()
			id = owner._display_request
			# A run that no longer counts can still be under way. tick() asks once it is over.
			if not runner.worker.busy(): _sample(owner)
		owner._depth_busy = true
	else: _commit(owner)
	return true

func cancel() -> void:
	runner.cancel_sample()
	runner.worker.invalidate()
	id = 0

func clear(final := false) -> void:
	cancel()
	ready_id = 0
	near = null; full = null
	_full_id = 0
	if final:
		runner.worker.stop()
		if _full_task: _full_task.wait_to_finish(); _full_task = null

func _sample(owner: Node) -> void:
	runner.worker.force_cpu = owner._pc_depth.worker.force_cpu
	runner._setup(owner)
	# A whole panorama is reduced about eight times here.
	runner.sampler.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	runner.sample_texture(owner,owner._texture,SIZE,0,id)

func tick() -> void:
	var owner = photo.get_ref()
	if _full_task and not _full_task.is_alive():
		var image: Image = _full_task.wait_to_finish()
		_full_task = null
		if _full_id!=owner._display_request or not owner.depth_enabled: _full_id = 0
		elif image:
			full = ImageTexture.create_from_image(image)
			owner._apply_geometry()
	_whole_picture(owner)
	if not id:
		if runner.worker.busy(): runner.worker.poll()
		elif not runner.worker.child.is_empty():
			# It holds several hundred megabytes for a model used once per picture.
			if not _idle: _idle = Time.get_ticks_msec()+15000
			elif Time.get_ticks_msec()>=_idle: runner.worker.stop()
		return
	_idle = 0
	if id!=owner._display_request or not owner.depth_requested or not owner.panorama_depth():
		cancel()
		owner._depth_busy = false
		return
	var reply: Dictionary = runner.worker.poll()
	if reply.has("retry") or (reply.is_empty() and not runner.scheduled and not runner.worker.busy() and not runner.failed):
		_sample(owner)
		return
	if runner.failed or reply.has("error") or (reply.has("data") and reply.data.size()!=SIZE.x*SIZE.y*4):
		cancel()
		owner._depth_busy = false
		owner.depth_requested = false; owner.depth_enabled = false
		owner.depth_error = "3D unavailable"
		owner.changed.emit()
		return
	if not reply.has("data") or reply.pts!=id: return
	near = ImageTexture.create_from_image(Image.create_from_data(SIZE.x,SIZE.y,false,Image.FORMAT_RF,reply.data))
	ready_id = id
	id = 0
	_commit(owner)
	owner.changed.emit()

func _commit(owner: Node) -> void:
	owner._depth_busy = false
	owner._commit_depth_data({"model":"panorama","image":near.get_image(),"rect":Vector4(0,0,1,1),"strength":owner.panorama_strength,
		"panorama":true,"ready_depth":near,"ready_stereo":null,"rotation":0,"strategy":"panorama_ods"})
	_whole_picture(owner)
	owner._apply_geometry()

## The picture itself in place of its overview, for the one on show. It takes about 180 MB of the graphics card.
func _whole_picture(owner: Node) -> void:
	if _full_id==owner._display_request: return
	full = null
	if _full_task or not owner.depth_enabled or ready_id!=owner._display_request: return
	var source := str(owner._metadata.get("region_source",""))
	if source.is_empty(): return
	_full_id = owner._display_request
	_full_task = Thread.new()
	if _full_task.start(_whole.bind(source),Thread.PRIORITY_LOW)!=OK: _full_task = null

static func _whole(path: String) -> Image:
	var image: Image = preload("res://pcvr/photo_codec.gd").fit(path,PackedByteArray(),WIDE)
	if image: image.generate_mipmaps()
	return image

## After the shared _apply_geometry.
func apply(owner: Node) -> void:
	var on: bool = owner.depth_enabled and ready_id==owner._display_request and near!=null and owner.panorama_depth()
	for target: ShaderMaterial in [owner.material,owner._detail_material]:
		if not target: continue
		if on and target.shader!=shader(): target.shader = shader()
		if target.shader!=_shader or not _shader: continue
		target.set_shader_parameter("pano_depth",on)
		var whole: bool = on and full!=null and _full_id==owner._display_request
		target.set_shader_parameter("pano_whole",whole)
		target.set_shader_parameter("pano_texture",full if whole else null)
		if on: target.set_shader_parameter("depth_strength",owner.panorama_strength)

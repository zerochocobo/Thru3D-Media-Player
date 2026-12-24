extends RefCounted
## Measures for the shared automatic stereo focus (scripts/stereo_autofocus.gd) in the place of the headset's
## StereoFocusProbe: the graphics card draws what both eyes see around the view centre into a small picture,
## and a worker matches the two. The main thread only asks and collects.

# As the headset: 29 by 12 degrees for each eye at 12 pixels a degree.
const REACH := Vector2(14.5,6.0)
const SIZE := Vector2i(696,144)
const SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D source : filter_linear,repeat_disable;
uniform vec4 eyes;
uniform vec2 reach;
uniform bool lens = false;
uniform vec2 gaze;
uniform vec2 source_size = vec2(1.0);
uniform float fov = 180.0;
uniform int frame_layout = 1;
uniform bool half_eyes = false;
uniform bool swap_eyes = false;
void fragment() {
	float shown = step(0.5,UV.x);
	vec2 local = vec2(UV.x*2.0-shown,UV.y)-0.5;
	vec2 p = (shown<0.5 ? eyes.xy : eyes.zw)+local*2.0*reach;
	bool inside = true;
	if (lens) { // kFisheyeLens of native/xr-layer/video_layer.cpp
		float eye = swap_eyes ? 1.0-shown : shown;
		float longitude = gaze.x+local.x*2.0*reach.x;
		float latitude = gaze.y-local.y*2.0*reach.y;
		vec3 d = vec3(cos(latitude)*sin(longitude),sin(latitude),-cos(latitude)*cos(longitude));
		float radial = acos(clamp(-d.z,-1.0,1.0))/radians(fov*0.5);
		inside = radial<=1.0;
		float transverse = length(d.xy);
		vec2 axis = transverse>0.000001 ? vec2(d.x,-d.y)/transverse : vec2(0.0);
		vec2 eye_size = vec2(source_size.x*(frame_layout==1 ? 0.5 : 1.0),source_size.y*(frame_layout==2 ? 0.5 : 1.0));
		p = vec2(0.5)+0.5*radial*axis*(half_eyes ? vec2(1.0) : min(eye_size.x,eye_size.y)/eye_size);
		p = clamp(p,vec2(0.5)/eye_size,vec2(1.0)-vec2(0.5)/eye_size);
		if (frame_layout==1) p.x = (p.x+eye)*0.5;
		else if (frame_layout==2) p.y = (p.y+eye)*0.5;
	}
	COLOR = vec4(inside ? vec3(dot(texture(source,p).rgb,vec3(0.299,0.587,0.114))) : vec3(0.0),1.0);
}
"""
enum { IDLE, DRAWING, READING, MATCHING }
var source: Texture2D # the picture on the screen
var state := IDLE
var latest := PackedFloat32Array([0,0,0,0,0,0])
var _storage: Object
var _view: SubViewport
var _paper: ShaderMaterial
var _owner: WeakRef
var _task := -1
var _found := {}
var _asked := 0

func _init(owner: Node) -> void:
	_owner = weakref(owner)
	if ClassDB.class_exists("PcvrStorage") and ClassDB.class_has_method("PcvrStorage","match_eyes"): _storage = ClassDB.instantiate("PcvrStorage")

func available() -> bool: return _storage!=null

func request_mpv_stereo_focus(_session: int,_w: int,_h: int,params: PackedFloat32Array) -> bool:
	return _draw({"lens":false,"eyes":Vector4(params[0],params[1],params[2],params[3]),"reach":Vector2(REACH.x/params[4],REACH.y/params[5])})

func request_lens_stereo_focus(_texture: int,_external: bool,params: PackedFloat32Array) -> bool:
	return _draw({"lens":true,"frame_layout":int(params[0]),"half_eyes":params[1]>0.5,"fov":params[2],"source_size":Vector2(params[3],params[4]),
		"gaze":Vector2(params[7],params[8]),"swap_eyes":params[9]>0.5,"reach":Vector2(deg_to_rad(REACH.x),deg_to_rad(REACH.y))})

## (sequence, state, disparity degrees, peak, runner-up, contrast) of the last finished request.
func mpv_stereo_focus_result() -> PackedFloat32Array:
	if state==READING:
		var pixels: PackedByteArray = _storage.read_take()
		if not pixels.is_empty():
			state = MATCHING
			var found := {}
			_found = found
			_task = WorkerThreadPool.add_task(func(): found.value = _storage.match_eyes(pixels,SIZE.x,SIZE.y),false,"Stereo focus")
		elif Time.get_ticks_msec()-_asked>1000: _finish(PackedFloat32Array([-1,0,0,0,0]))
	if state==MATCHING and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_finish(_found.value)
	return latest

func _finish(value: PackedFloat32Array) -> void:
	state = IDLE
	latest = PackedFloat32Array([latest[0]+1.0])+value

func _draw(params: Dictionary) -> bool:
	var owner: Node = _owner.get_ref()
	if state!=IDLE or not _storage or not source or not owner or not owner.is_inside_tree(): return false
	if not _view:
		_view = SubViewport.new()
		_view.size = SIZE
		_view.disable_3d = true
		_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_paper = ShaderMaterial.new()
		_paper.shader = Shader.new()
		_paper.shader.code = SHADER
		var sheet := ColorRect.new()
		sheet.size = SIZE
		sheet.material = _paper
		_view.add_child(sheet)
		owner.add_child(_view)
	for name: String in params: _paper.set_shader_parameter(name,params[name])
	_paper.set_shader_parameter("source",source)
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	state = DRAWING
	_asked = Time.get_ticks_msec()
	RenderingServer.frame_post_draw.connect(_drawn,CONNECT_ONE_SHOT)
	return true

func _drawn() -> void:
	if state!=DRAWING: return
	_paper.set_shader_parameter("source",null) # a closed film's pictures must not live on here
	# Not through get_texture(): that stand-in has no graphics name of its own.
	var drawn := RenderingServer.texture_get_native_handle(RenderingServer.viewport_get_texture(_view.get_viewport_rid()))
	if _storage.read_begin(drawn,Rect2i(Vector2i.ZERO,SIZE)): state = READING
	else: _finish(PackedFloat32Array([-1,0,0,0,0]))

func close() -> void:
	if _task>=0: WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	state = IDLE
	source = null
	if is_instance_valid(_view): _view.queue_free()
	_view = null
	_storage = null # with its graphics buffer, while the window is still there

extends RefCounted
## The Windows GL context is owned by Godot's compatibility renderer. Only the
## small inference result crosses the CPU boundary. Keep the source unmodified.
const DepthEyes := preload("res://scripts/depth_eyes.gd")
var driver: Object
var output: ImageTexture
var last := {}
var limited := PackedByteArray()
var unavailable := false
var revision := 0
var serial := 0
var drawn := -1
var made := {} # The limited map that came with the raw one, and the settings it was made for.

func clear() -> void:
	if driver: driver.release_pair()
	driver = null
	output = null
	invalidate()

func invalidate() -> void:
	revision += 1
	last = {}
	unavailable = false
	drawn = -1
	limited.clear()
	made = {}

# Preparing a map takes 4 ms, a third of a headset frame. The thread that waits for the model
# does it with the settings in use. Only a setting that has just changed makes the player do it.
func ahead() -> Callable:
	return _limit.bind(driver,_shape(last,output!=null)) if driver and not last.is_empty() else Callable()

static func _limit(data: PackedByteArray,from: Object,params: Dictionary) -> Dictionary:
	return {"limited":from.limit_depth(data,params),"settings":params}

static func _shape(params: Dictionary,curved: bool) -> Dictionary:
	var kept := {"curved":curved}
	for name in ["size","eye","model","rect","trim","turns","fade","foreground","shift","plane","eyes"]: kept[name] = params[name]
	return kept

func _prepared(params: Dictionary,curved: bool) -> bool:
	return made.get("settings",{})==_shape(params,curved) and not made.limited.is_empty()

## "eyes": which of the picture's eyes moves, as DepthEyes.mode(). One shown flipped sets it anew.
func options(texture: Texture2D,shift: float,plane: float,turns: int,rect: Vector4,layered: bool,cap: int) -> Dictionary:
	var size := Vector2i(texture.get_size())
	var scale := minf(1.0,float(cap)/maxi(size.x,size.y))
	var eye := Vector2i(maxi(2,roundi(size.x*scale)),maxi(2,roundi(size.y*scale)))
	return {"size":size,"eye":eye,"model":Vector2i(512,288),"rect":rect,"turns":turns,
		"trim":Vector4.ZERO,"fade":false,"foreground":0.0,"shift":shift,"plane":plane,"eyes":DepthEyes.mode(),"layered":layered,
		"source":texture.get_rid(),"revision":revision}

func render(texture: Texture2D,raw: PackedByteArray,params: Dictionary,frame: int) -> bool:
	if raw.is_empty() or not texture: return false
	if last==params and drawn==frame: return false
	if not driver and ClassDB.class_exists("PcvrStorage"):
		driver = ClassDB.instantiate("PcvrStorage")
		if not driver.has_method("layered_pair"): driver = null
	var refresh := last!=params
	last = params
	drawn = frame
	if params.layered and not unavailable and driver:
		var size: Vector2i = params.eye * Vector2i(2,1)
		if not output or Vector2i(output.get_size())!=size:
			output = ImageTexture.create_from_image(Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8))
		var curved := _prepared(params,true)
		if output and driver.layered_pair(RenderingServer.texture_get_native_handle(texture.get_rid()),
				RenderingServer.texture_get_native_handle(output.get_rid()),
				made.limited if curved else raw,params.merged({"curved":curved})):
			limited = PackedByteArray()
			serial += 1
			return true
		unavailable = true
		push_warning("Layered fill unavailable on this renderer, using edge stretch")
	output = null
	if refresh or limited.is_empty():
		if _prepared(params,false): limited = made.limited
		elif driver: limited = driver.limit_depth(raw,params)
		if limited.is_empty(): limited = raw
		return true
	return false

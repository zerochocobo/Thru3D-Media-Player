extends RefCounted
## The Windows GL context is owned by Godot's compatibility renderer. Only the
## small inference result crosses the CPU boundary. Keep the source unmodified.
var driver: Object
var output: ImageTexture
var last := {}
var limited := PackedByteArray()
var unavailable := false
var revision := 0
var serial := 0
var drawn := -1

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

func options(texture: Texture2D,shift: float,plane: float,turns: int,rect: Vector4,layered: bool,cap: int) -> Dictionary:
	var size := Vector2i(texture.get_size())
	var scale := minf(1.0,float(cap)/maxi(size.x,size.y))
	var eye := Vector2i(maxi(2,roundi(size.x*scale)),maxi(2,roundi(size.y*scale)))
	return {"size":size,"eye":eye,"model":Vector2i(512,288),"rect":rect,"turns":turns,
		"trim":Vector4.ZERO,"fade":false,"foreground":0.0,"shift":shift,"plane":plane,"layered":layered,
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
		if output and driver.layered_pair(RenderingServer.texture_get_native_handle(texture.get_rid()),
				RenderingServer.texture_get_native_handle(output.get_rid()),raw,params):
			limited = PackedByteArray()
			serial += 1
			return true
		unavailable = true
		push_warning("Layered fill unavailable on this renderer, using edge stretch")
	output = null
	if refresh or limited.is_empty():
		if driver: limited = driver.limit_depth(raw,params)
		if limited.is_empty(): limited = raw
		return true
	return false

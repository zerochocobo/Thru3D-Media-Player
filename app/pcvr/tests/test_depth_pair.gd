extends SceneTree
const Pair = preload("res://pcvr/depth_pair.gd")
func _initialize() -> void:
	call_deferred("run")

func shape(pair: Pair,tex: Texture2D,map: Image,params: Dictionary) -> Image:
	await RenderingServer.frame_post_draw
	return pair.output.get_image() if pair.render(tex,map.get_data(),params,1) and pair.output else Image.create_empty(1024,288,false,Image.FORMAT_RGBA8)

## The largest difference between two pictures, of 255.
func most(a: Image,b: Image) -> int:
	var one := a.get_data()
	var two := b.get_data()
	var far := 0
	for i in one.size(): if i%4!=3: far = maxi(far,absi(one[i]-two[i]))
	return far

func run() -> void:
	var pair := Pair.new()
	var pic := Image.create_empty(512,288,false,Image.FORMAT_RGBA8)
	pic.fill(Color(0.16,0.28,0.63))
	pic.fill_rect(Rect2i(160,64,192,160),Color(0.9,0.85,0.1))
	var map := Image.create_empty(1024,288,false,Image.FORMAT_R8)
	map.fill(Color.BLACK)
	for eye in [0,512]: map.fill_rect(Rect2i(eye+160,64,192,160),Color.WHITE)
	var tex := ImageTexture.create_from_image(pic)
	var matte := ImageTexture.create_from_image(map)
	await RenderingServer.frame_post_draw
	for angle in range(4):
		var params := pair.options(tex,0.04375,0.35,angle,Vector4(0,0,1,1),true,512)
		params.trim = Vector4(0.01,0.02,0.03,0.04)
		params.fade = true
		if not pair.render(tex,map.get_data(),params,1) or not pair.output:
			push_error("PCVR_PAIR no output")
			quit(1)
			return
		var result := pair.output.get_image()
		var starts := []
		for eye in [0,512]:
			var first := -1
			var changes := 0
			var prior := false
			for x in range(288 if angle%2 else 512):
				var inside := (result.get_pixel(eye+256,x) if angle%2 else result.get_pixel(eye+x,144)).r>0.5
				if inside!=prior: changes+=1
				if inside and first<0: first=x
				prior = inside
			starts.append(first)
			if changes!=2:
				push_error("PCVR_PAIR contour transitions %d" % changes)
				quit(1)
				return
		print("PCVR_PAIR ",angle," ",starts)
		if abs(starts[0]-starts[1])<2 or (starts[0]>starts[1])!=(angle in [0,3]):
			quit(2)
			return
		# Prepared on another thread, both eyes come out the same.
		var curve := pair.ahead()
		var side := Thread.new()
		side.start(func(): return curve.call(map.get_data()))
		pair.made = side.wait_to_finish()
		params = params.duplicate()
		params.revision += 1
		if not pair._prepared(params,true) or pair.made.limited==map.get_data() or not pair.render(tex,map.get_data(),params,1) or pair.output.get_image().get_data()!=result.get_data():
			push_error("PCVR_PAIR prepared eyes differ")
			quit(9)
			return
		pair.made = {}
		params=params.duplicate()
		params.matte=RenderingServer.texture_get_native_handle(matte.get_rid())
		if not pair.render(tex,map.get_data(),params,2) or not pair.output:
			quit(4)
			return
		var cutout := pair.output.get_image()
		for eye in [0,512]:
			for x in range(288 if angle%2 else 512):
				var p := Vector2i(eye+256,x) if angle%2 else Vector2i(eye+x,144)
				var c := cutout.get_pixelv(p)
				var expected := clampf((result.get_pixelv(p).r-0.16)/0.74,0.0,1.0)
				if absf(c.a-expected)>0.025 or absf(c.r-result.get_pixelv(p).r)>0.01:
					push_error("PCVR_PAIR colour/alpha mismatch %s %s %s" % [angle,p,c])
					quit(5)
					return
		params=params.duplicate()
		params.layered=false
		if not pair.render(tex,map.get_data(),params,1) or pair.output or pair.limited==map.get_data():
			quit(3)
			return
		# The same map, limited by the thread that waits for the model.
		var alone := pair.limited
		var prepare := pair.ahead()
		var thread := Thread.new()
		thread.start(func(): return prepare.call(map.get_data()))
		pair.made = thread.wait_to_finish()
		if pair.made.get("limited")!=alone:
			push_error("PCVR_PAIR prepared map differs")
			quit(6)
			return
		pair.made.limited = pic.get_data().slice(0,alone.size()) # marked, to see which one is taken
		params = params.duplicate()
		params.revision += 1
		if not pair.render(tex,map.get_data(),params,1) or pair.limited!=pair.made.limited:
			push_error("PCVR_PAIR prepared map not used")
			quit(7)
			return
		params = params.duplicate()
		params.shift = 0.02
		if not pair.render(tex,map.get_data(),params,1) or pair.limited==pair.made.limited or pair.limited==alone:
			push_error("PCVR_PAIR old settings kept")
			quit(8)
			return
		pair.made = {}
	# One eye moving alone: the other shows the picture itself, the moving one what both show at twice the strength.
	var single := pair.options(tex,0.04375,0.35,0,Vector4(0,0,1,1),true,512)
	single.eyes = 0
	var both := await shape(pair,tex,map,single.merged({"shift":0.0875},true))
	for eyes in [1,2]:
		var alone := await shape(pair,tex,map,single.merged({"eyes":eyes},true))
		var moving := Rect2i(0 if eyes==1 else 512,0,512,288)
		var still := Rect2i(512-moving.position.x,0,512,288)
		if most(alone.get_region(still),pic)>1 or most(alone.get_region(moving),both.get_region(moving))>1 or most(alone.get_region(moving),pic)<50:
			push_error("PCVR_PAIR eyes %d: still %d, moving %d"%[eyes,most(alone.get_region(still),pic),most(alone.get_region(moving),both.get_region(moving))])
			quit(10)
			return
	pair.clear()
	print("PCVR_PAIR passed")
	quit(0)

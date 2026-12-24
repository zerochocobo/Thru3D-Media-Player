extends SceneTree

const Decor := preload("res://pcvr/decor_stereo.gd")
const Stereo := preload("res://scripts/scene_import/scene_picture_stereo.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
var provider := Decor.new()
var results := {}
var checks := 0
var failed := false

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _wait(token: int) -> Dictionary:
	var deadline := Time.get_ticks_msec()+90000
	while not results.has(token) and Time.get_ticks_msec()<deadline: await process_frame
	return results.get(token,{})

# Mean distance in pixels between the left and right views of the gold rectangle's leading edge.
static func _disparity(reply: Dictionary) -> float:
	if reply.get("width")!=512 or reply.get("height")!=192 or not reply.has("path"): return -1.0
	var rgba := FileAccess.get_file_as_bytes(reply.path)
	if rgba.size()!=512*192*4: return -1.0
	var gap := 0
	for y in range(64,128):
		var left := 0
		var right := 0
		while left<256 and rgba[(512*y+left)*4]<160: left+=1
		while right<256 and rgba[(512*y+256+right)*4]<160: right+=1
		if left==256 or right==256: return -1.0
		gap += absi(left-right)
	return gap/64.0

func _run() -> void:
	root.add_child(provider)
	provider.decor_stereo_ready.connect(func(token: int,payload: String): results[token] = JSON.parse_string(payload))
	var stem := Crypto.new().generate_random_bytes(16).hex_encode()
	var path := ProjectSettings.globalize_path("user://pcvr-test-"+stem+".png")
	var image := Image.create_empty(640,480,false,Image.FORMAT_RGB8)
	image.fill(Color.STEEL_BLUE)
	image.fill_rect(Rect2i(160,96,280,288),Color.GOLD)
	image.fill_rect(Rect2i(0,0,640,32),Color.RED)
	check(image.save_png(path)==OK,"fixture")
	var original := FileAccess.get_sha256(path)
	check(not provider.request_decor_stereo(10,path,"../",256,0.6),"unsafe key")
	check(not provider.request_decor_stereo(10,path,stem,256,NAN),"invalid strength")
	check(not provider.request_decor_stereo(10,path,stem,256,0.09),"below 10%")
	check(not provider.request_decor_stereo(10,path,stem,256,2.01),"above 200%")
	check(provider.request_decor_stereo(11,path,stem,256,0.1),"start at 10%")
	await process_frame
	provider.cancel_decor_stereo(11)
	check(provider.request_decor_stereo(12,path,stem,256,0.6),"replacement")
	var reply := await _wait(12)
	check(not results.has(11),"canceled result suppressed")
	check(reply.get("width")==512 and reply.get("height")==192,"pair size "+str(reply))
	if reply.has("path"):
		var data := FileAccess.get_file_as_bytes(reply.path)
		check(data.size()==512*192*4,"raw RGBA")
		var pair := Image.create_from_data(512,192,false,Image.FORMAT_RGBA8,data)
		var left := pair.get_region(Rect2i(0,0,256,192))
		var right := pair.get_region(Rect2i(256,0,256,192))
		check(left.get_pixel(128,2).r>0.9 and right.get_pixel(128,2).b<0.1,"both eyes upright")
		check(left.get_data()!=right.get_data(),"different eyes")
		var usage: Dictionary = JSON.parse_string(Decor.usage())
		check(usage.files>0 and usage.bytes>=data.size(),"included in photo cache usage")
		provider.vision.worker.stop()
		check(provider.request_decor_stereo(13,path,stem,256,0.6),"cache request")
		check(await _wait(13)==reply and provider.vision.worker.child.is_empty(),"hit without inference")
		check(provider.request_decor_stereo(14,path,stem,192,0.8),"new edge and strength")
		var next := await _wait(14)
		check(next.get("width")==384 and next.get("path")!=reply.path,"distinct cache entry")
		var gaps := []
		for token in [15,16]:
			var accepted := provider.request_decor_stereo(token,path,stem,256,float(token-14))
			check(accepted,"accepted %d%%"%[(token-14)*100])
			gaps.append(_disparity(await _wait(token)) if accepted else -1.0)
		print("PCVR_DECOR disparity at 100% and 200%: ",gaps)
		check(gaps[0]>0.0 and gaps[1]>gaps[0],"200% increases rendered disparity")
		var stereo := Stereo.new()
		stereo.setup(provider,true)
		var items := []
		for offset in [0.0,0.5]:
			var picture := Picture.config({"stereo":true,"feather":0.12,"crop":Rect2(offset,0,0.5,1)})
			items.append({"picture":picture,"picture_quad":QuadMesh.new(),"source_path":path,"full_size":Vector2(1,0.75),
				"surface":StandardMaterial3D.new(),"id":stem,"transparent":false,"node":provider})
		stereo.sync(items,{},true)
		var deadline := Time.get_ticks_msec()+30000
		while items[0].stereo_status=="working" and Time.get_ticks_msec()<deadline: await process_frame
		check(items.all(func(item): return item.stereo_status=="ready" and item.eyes.size()==2),"shared scene path ready")
		if items[0].has("eyes") and items[1].has("eyes"):
			check(items[0].eyes[0]==items[1].eyes[0] and items[0].eyes[0]!=items[0].eyes[1],"one shared pair")
			check(items[0].picture_quad.material.get_shader_parameter("crop")!=items[1].picture_quad.material.get_shader_parameter("crop"),"independent crops")
		stereo.close()
		provider.forget_decor_stereo(stem)
		check(Decor._entries(stem).is_empty() and not FileAccess.file_exists(reply.path),"forget all pairs")
	check(FileAccess.get_sha256(path)==original,"source remains intact")
	DirAccess.remove_absolute(path)
	provider.free()
	print("PCVR_TEST checks=%d failed=%s"%[checks,failed])
	quit(int(failed))

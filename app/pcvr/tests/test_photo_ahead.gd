extends SceneTree
## The next of two large panoramas waits decoded while memory is free, and a turn then only puts it up.
## Without that memory it keeps its file, as before.
const SHORT := """extends "res://pcvr/photo.gd"
var short := false
func _ahead_bytes(target: int,entry: Dictionary) -> int: return 0 if short else super(target,entry)
"""

var checks := 0
var failures := 0
var photo: Node

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_AHEAD "+label)

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,limit := 30000) -> int:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<limit:
		if rule.call(): return Time.get_ticks_msec()-start
		await process_frame
	return -1

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	await turns()
	photo = null
	for i in 4: await process_frame
	print("PCVR_AHEAD checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func turns() -> void:
	var images: Array[Dictionary] = []
	for i in 3:
		var path := ProjectSettings.globalize_path("user://ahead-%d.jpg"%i)
		var noise := FastNoiseLite.new()
		noise.seed = i
		noise.frequency = 0.02
		var image := noise.get_image(1024,512)
		image.convert(Image.FORMAT_RGB8)
		image.resize(8192,4096,Image.INTERPOLATE_NEAREST)
		check(image.save_jpg(path,0.9)==OK,"Sample")
		images.append({"title":path.get_file(),"uri":load("res://pcvr/files.gd").video_uri(path),"kind":"image","size":FileAccess.get_size(path)})
	var short := GDScript.new() # Not a class of this file: that one is still in use when the engine leaves.
	short.source_code = SHORT
	check(short.reload()==OK,"Script")
	photo = short.new()
	root.add_child(photo)
	check(photo.open_image(images[0].uri,images[0].title,images) and await until(func(): return not photo.loading and photo._texture!=null)>=0,"Opens "+photo.error)
	photo.set_projection(photo.Geometry.Geometry.EQUIRECT_360)
	var held := func(at: int) -> bool: return photo._prefetched.get(at,{}).get("result",{}).has("image")
	var settled := func(at: int) -> bool: return photo.index==at and not photo.loading and photo._texture!=null and not photo._presentation_pending
	var took := {}
	for kind in ["held","fetched"]:
		photo.short = kind=="fetched"
		for step in [1,1,-1,-1]:
			var at: int = photo.index+step
			if kind=="held":
				if step==1: check(await until(held.bind(at))>=0,"Picture %d waits decoded"%at)
			else: await until(func(): return photo._prefetched.get(at,{}).get("decoded",false),8000)
			if step!=1:
				photo.navigate(step)
				await until(settled.bind(at))
				continue
			var began := Time.get_ticks_usec()
			check(photo.navigate(step),"Turns")
			check(await until(settled.bind(at))>=0,"Arrives at %d %s"%[at,photo.error])
			took[kind] = took.get(kind,[])+[(Time.get_ticks_usec()-began)/1000]
		var sizes := []
		for entry: Dictionary in photo._prefetched.values():
			if entry.get("result",{}).has("image"): sizes.append(entry.result.image.get_data_size()/1048576)
		check(sizes.size()<=1,"No more than one is held: "+str(sizes))
	print("PCVR_AHEAD ms ",took," free GB ",snappedf(OS.get_memory_info().free/1073741824.0,0.1))
	photo.close_image()
	check(photo._prefetched.is_empty(),"Nothing is left")
	photo.queue_free()

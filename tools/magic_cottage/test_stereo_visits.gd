extends SceneTree
## Parallel cameras at a seated viewer's eyes. Hide just the animated visitor
## for the reference frame, keeping the room, time, light and weather fixed.
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const TIMES := {
	"deep_sea":[.38,.5,.64,.7], "snow_cabin":[.32,.5,.68],
	"scholar_studio":[.4,.53,.63], "starship":[.4,.5,.61]
}
var viewport := SubViewport.new()
var eye := Camera3D.new()
var room := Workshop.new()
var out: String
var failed := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_absolute_path() or DisplayServer.get_name() == "headless":
		quit(2)
		return
	out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	Engine.time_scale = 0.
	viewport.size = Vector2i(900,900)
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(eye)
	eye.fov = 82.
	room.archive.directory = out.path_join("journal")
	viewport.add_child(room)
	var sheet := Image.create_empty(768,384*TIMES.size(),false,Image.FORMAT_RGB8)
	var row := 0
	for id: String in TIMES:
		room.set_style(id)
		await RenderingServer.frame_post_draw
		var visitor := room.vista.encounter
		room.vista.next_visit = 0.
		room.tick(.001,0,null)
		for t: float in TIMES[id]:
			room.vista.seconds = t*visitor.duration-.001
			room.tick(.001,0,null)
			eye.position = room.SEAT
			eye.look_at(visitor.to_global(visitor.focus),Vector3.UP)
			var counts := []
			for side in 2:
				eye.position = room.SEAT+eye.basis.x*(-.032 if side==0 else .032)
				visitor.visible = false
				var back := await capture()
				visitor.visible = true
				var shot := await capture()
				var pixels := 0
				for y in range(0,shot.get_height(),2):
					for x in range(0,shot.get_width(),2):
						var c := shot.get_pixel(x,y)-back.get_pixel(x,y)
						if absf(c.r)+absf(c.g)+absf(c.b) > .045:
							pixels += 1
				counts.append(pixels)
				if pixels < 10: failed = true
				if shot.save_jpg(out.path_join("%s-%02d-%s.jpg"%[id,roundi(t*100),side]),.96)!=OK:
					failed = true
				if t == TIMES[id][1]:
					shot.resize(384,384,Image.INTERPOLATE_LANCZOS)
					sheet.blit_rect(shot,Rect2i(0,0,384,384),Vector2i(384*side,384*row))
			print("EYES ",id," ",t," ",counts)
		row += 1
	if sheet.save_jpg(out.path_join("pairs.jpg"),.96)!=OK: failed = true
	viewport.queue_free()
	await process_frame
	print("STEREO ", "failed" if failed else "ok")
	quit(1 if failed else 0)

func capture() -> Image:
	await RenderingServer.frame_post_draw
	var shot := viewport.get_texture().get_image()
	shot.convert(Image.FORMAT_RGB8)
	return shot

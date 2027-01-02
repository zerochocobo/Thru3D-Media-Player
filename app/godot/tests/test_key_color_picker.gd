extends SceneTree
## ChromaKey's eyedropper on a real picture (needs a window): on every screen shape the colour it reads is
## the one the viewer sees behind the cursor, and holding, releasing and leaving do what they say.

const Picker := preload("res://scripts/key_color_picker.gd")
const Key := preload("res://scripts/file_chroma_key_memory.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const ChromaMemory := preload("res://scripts/file_chroma_key_memory.gd")
const ModeMemory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
const Geometry := preload("res://scripts/video_geometry.gd")

var checks := 0
var failures: Array[String] = []
var video: Node3D
var picker := Picker.new()
var view: SubViewport
var eye: Camera3D
var stage := Node3D.new()

class Host extends RefCounted:
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _tb: bool = false, _exact: bool = false) -> int: return 11
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _position: int, _depth: bool = false, _tb: bool = false, _exact: bool = false, _keyframe: bool = false) -> int: return 11
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func set_mpv_video_layer(_enabled: bool) -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: _run.call_deferred()

## Broad blocks of different colours, each a little noisy, black and near-black among them.
func _picture() -> Image:
	var image := Image.create_empty(1024, 512, false, Image.FORMAT_RGBA8)
	var noise := RandomNumberGenerator.new(); noise.seed = 7
	for y in 512:
		for x in 1024:
			var cell := Vector2i(x / 64, y / 64)
			var c := Color.from_hsv(fmod(cell.x * 0.137 + cell.y * 0.31, 1.0), 0.15 + 0.1 * (cell.y % 5), 0.25 + 0.09 * (cell.x % 8))
			if (cell.x + cell.y) % 3 == 0: c = Color(0.012, 0.012, 0.012) if cell.x % 2 else Color(0.05, 0.05, 0.05)
			var n := noise.randf_range(-0.006, 0.006)
			image.set_pixel(x, y, Color(maxf(c.r + n, 0), maxf(c.g + n, 0), maxf(c.b + n, 0)))
	return image

func _bind(texture: Texture2D) -> void:
	var ticket := {"session_id": video.media.session_id, "slot_token": 1, "width": 1024, "height": 512, "color_target": "texture",
		"color_uv_scale": [1.0, 1.0], "rotation_degrees": 0, "pts_us": 1000000}
	video._binding.layer = false; video._binding.warped = false
	video._binding.material = video.material
	video._binding.color_rid = texture.get_rid()
	video._binding.ticket = ticket
	video.media.last_pair = ticket.duplicate(true)
	video.media.frame_counter = 1
	video.media.format = {"width": 1024, "height": 512, "pixel_aspect": 1.0, "source_rotation_degrees": 0, "unapplied_rotation_degrees": 0}
	video._waiting_first = false
	video.media.state = "paused"
	video.panel.visible = true

## What the viewer sees that way; [plain]: how even it is there.
var plain := true
func _seen(toward: Vector3) -> Color:
	eye.look_at(eye.global_position + toward, Vector3.UP if absf(toward.y) < 0.99 else Vector3.BACK)
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	var sum := Vector3.ZERO
	var first := image.get_pixel(32, 32); plain = true
	for y in range(24, 41):
		for x in range(24, 41):
			var c := image.get_pixel(x, y)
			if absf(c.r - first.r) + absf(c.g - first.g) + absf(c.b - first.b) > 0.09: plain = false
	for y in range(30, 35):
		for x in range(30, 35):
			var c := image.get_pixel(x, y); sum += Vector3(c.r, c.g, c.b)
	return Color(sum.x / 25.0, sum.y / 25.0, sum.z / 25.0)

func _hold(toward: Vector3, hand := "right_hand") -> void:
	picker.press(hand, eye.global_position, toward)
	for i in 40:
		picker.read_due(stage, eye.global_position)
		await process_frame
		if picker.found and not picker._reading: break

func _run() -> void:
	var base := ProjectSettings.globalize_path("res://../../build/output/key-color-picker/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(base)
	view = SubViewport.new(); view.size = Vector2i(64, 64); view.transparent_bg = true
	root.add_child(view) # the same world as the film
	root.add_child(stage)
	eye = Camera3D.new(); eye.fov = 5.0; eye.far = 4000.0; eye.position = Vector3(0.1, 1.5, 0.2)
	view.add_child(eye); eye.current = true
	var origin := XROrigin3D.new(); var head := XRCamera3D.new(); origin.add_child(head); root.add_child(origin)
	video = Video.new()
	video.mode_memory = ModeMemory.new(base.path_join("modes"))
	video.chroma_memory = ChromaMemory.new(base.path_join("chroma"))
	video.recent_files = Catalog.new(base.path_join("recent"))
	video.view_camera = eye
	root.add_child(video)
	video.set_process(false)
	video.platform = Host.new()
	var texture := ImageTexture.create_from_image(_picture())
	var uri := "file:///black_backdrop.mp4"
	video.open_local(uri, "black_backdrop.mp4", 0, true)
	video.panel.position = Vector3(0, 1.5, -3)
	_bind(texture)
	video.alpha_over_scenery = true # draws in the eye buffer, where this test can see it
	check(video.set_chroma_key(true) and video.chroma_active(), "ChromaKey is on")

	# 1. Every shape, a few directions: the colour read is the colour seen.
	var shapes := [["flat", Geometry.Geometry.FLAT, 0.0, false, Vector2i.ZERO], ["curved", Geometry.Geometry.FLAT, 0.6, false, Vector2i.ZERO],
		["180", Geometry.Geometry.HALF_EQUIRECT, 0.0, true, Vector2i.ZERO], ["360", Geometry.Geometry.EQUIRECT_360, 0.0, false, Vector2i.ZERO],
		["fisheye", Geometry.Geometry.FISHEYE, 0.0, true, Vector2i.ZERO], ["180 flipped", Geometry.Geometry.HALF_EQUIRECT, 0.0, true, Vector2i.RIGHT]]
	for shape in shapes:
		video.set_projection(shape[1])
		video.stereo_sbs = shape[3]
		if shape[1] == Geometry.Geometry.FLAT: video.set_screen_curve(shape[2])
		video.set_picture_mirror(shape[4])
		_bind(texture)
		video._sync_portrait()
		check(video.begin_key_pick(), "%s: the eyedropper comes out" % shape[0])
		picker.open(video)
		for toward in [Vector3(0.05, 0.03, -1), Vector3(-0.22, 0.09, -1), Vector3(0.24, -0.11, -1)]:
			var way: Vector3 = toward.normalized()
			video.show_whole_key_pick()
			var seen := await _seen(way)
			for i in 12: # off the line between two blocks, where either colour would be right
				if plain: break
				way = (way + Vector3(0.012, 0.009, 0)).normalized()
				seen = await _seen(way)
			await _hold(way)
			# The eye buffer shows dark greys darker, below 7/255 as black (engine_dark_levels.gdshaderinc); the reading does not.
			var off := maxf(absf(seen.r - picker.color.r), maxf(absf(seen.g - picker.color.g), absf(seen.b - picker.color.b)))
			if seen.r + seen.g + seen.b < 0.12 and picker.color.r + picker.color.g + picker.color.b < 0.18: off = 0.0
			check(picker.found and off < 0.02, "%s %s: read %s where %s is seen" % [shape[0], toward, picker.color, seen])
			check(video.chroma.preset == "picked" and not video.chroma.raw, "%s: holding keys with it at once" % shape[0])
			var gone := await _seen(way)
			check(gone.r + gone.g + gone.b < 0.05, "%s %s: and the backdrop there is gone (%s)" % [shape[0], toward, gone])
			picker.release("right_hand", null)
			check(picker.settled() == "taken", "%s: released on a colour" % shape[0])
		picker.close()
		video.end_key_pick(false)
		check(video.chroma.preset == "green" and not video.chroma.picking(), "%s: B brings the green screen back" % shape[0])
	video.set_picture_mirror(Vector2i.ZERO)
	video.set_projection(Geometry.Geometry.FLAT); video.stereo_sbs = false
	_bind(texture); video._sync_portrait()

	# 2. A tap waits for its colour; beside the film there is none, and the film shows whole again.
	video.begin_key_pick(); picker.open(video)
	picker.press("left_hand", eye.global_position, Vector3(0.05, 0.03, -1).normalized())
	picker.release("left_hand", null)
	check(picker.settled() == "", "A tap waits for its first colour")
	var verdict := ""
	for i in 40:
		picker.read_due(stage, eye.global_position)
		await process_frame
		verdict = picker.settled()
		if not verdict.is_empty(): break
	check(verdict == "taken", "and then takes it (%s)" % verdict)
	picker.press("left_hand", eye.global_position, Vector3(0, 1, -0.2).normalized())
	picker.release("left_hand", null)
	check(picker.settled() == "nothing", "Beside the film there is no colour")
	check(not picker.press("left_hand", eye.global_position, Vector3(0, 0, -1)) or picker.release("left_hand", null), "and it can be tried again")
	picker.close()
	var taken := picker.color
	video.end_key_pick(true)
	check(video.chroma_memory.lookup(uri).get("color", "") == taken.to_html(false) and video.chroma_memory.lookup(uri).get("preset", "") == "picked", "A colour kept is remembered with the film")

	# 3. Aimed at the backdrop near somebody: their pixels are left out of its colour.
	var edge := Image.create_empty(9, 9, false, Image.FORMAT_RGBA8)
	edge.fill(Color(0.02, 0.02, 0.02)); edge.fill_rect(Rect2i(6, 0, 3, 9), Color(0.8, 0.6, 0.5))
	var read := Picker.read(edge)
	check(read.color.is_equal_approx(Color(0.02, 0.02, 0.02)) or read.color.r < 0.03, "The person beside the cursor is left out (%s)" % read.color)
	check(read.spread < 0.02, "and does not widen what counts as the backdrop")
	edge.fill(Color(0.02, 0.02, 0.02)); edge.fill_rect(Rect2i(5, 0, 4, 9), Color(0.8, 0.6, 0.5)); edge.fill_rect(Rect2i(4, 0, 1, 9), Color(0.4, 0.3, 0.26))
	check(Picker.read(edge).color.r < 0.03, "On the outline itself it is one or the other, never their mixture (%s)" % Picker.read(edge).color)
	edge.fill(Color(0, 0, 0, 0))
	check(Picker.read(edge).is_empty(), "No picture, no colour")
	for c in [Color.BLACK, Color(0.5, 0.5, 0.5), Color(0.1, 0.3, 0.12), Color(0, 0.5, 0.5)]: check(is_zero_approx(Picker.distance(c, c)), "A colour is no distance from itself")

	# 4. The line, ring, swatch and words while aiming.
	video.begin_key_pick(); picker.open(video)
	var ray := [eye.global_position, Vector3(0, 0, -1)]
	picker.draw_guide(stage, {"right_hand": ray}, eye.global_position)
	check(picker.guide_segments({"right_hand": ray}, eye.global_position).size() == 1 + Picker.RING_STEPS, "A line to a ring")
	check(picker._caption.visible and not picker._disc.visible, "The words show before a colour does")
	await _hold(Vector3(0.05, 0.03, -1).normalized())
	picker.draw_guide(stage, {"right_hand": ray}, eye.global_position)
	check(picker._disc.visible, "The colour being tried shows beside the ring")
	video.local_uri = "file:///another.mp4"
	check(not picker.still_for(video), "Another film ends it")
	picker.close(); video.end_key_pick(false)
	check(picker.surface == null, "Nothing is left of it")

	print("KeyColorPicker: %d checks, %d failures" % [checks, failures.size()])
	for message in failures: push_error(message)
	video.close_video()
	quit(0 if failures.is_empty() else 1)

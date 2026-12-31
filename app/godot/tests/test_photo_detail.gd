extends SceneTree
## A VR picture at its own resolution: how its parts lie on the sphere, and when they come and go.
const Photo := preload("res://scripts/photo_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Detail := preload("res://scripts/photo_detail.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var opened: Array = []
	var closed: Array[int] = []
	var state := "preparing"
	var progress := 0
	var plan := {"across":2, "down":1, "part_width":8192, "part_height":8192}
	var next := 40
	func has_java_method(method: String) -> bool: return has_method(method)
	func create_layer_image(_slot: int, _w: int, _h: int, _levels: int, _static: bool) -> bool: return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_band(_slot: int, _texture: int, _row: int, _rows: int) -> bool: return true
	func release_layer_image(_slot: int, _mips: bool) -> bool: return true
	func destroy_layer_image(_slot: int) -> void: pass
	func release_photo(_id: int) -> void: pass
	func cancel_photo(_id: int) -> void: pass
	func photo_detail_open(id: int, shown: int) -> int: opened.append([id, shown]); next += 1; return next
	func photo_detail_open_lens(id: int, shown: int, fov: int, across: int, down: int) -> int: opened.append([id, shown, fov, across, down]); next += 1; return next
	func photo_detail_status(_token: int) -> String: return JSON.stringify(plan.merged({"state":state}))
	func photo_detail_upload(_token: int, _budget: int) -> int: progress += 400; return mini(progress, 1000)
	func photo_detail_close(token: int) -> void: closed.append(token); progress = 0

class Layer extends VideoLayer:
	var sent: Array = []
	var orders: Array = []
	var refuse_parts := false
	var invalidated := 0
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func invalidate() -> void: invalidated += 1
	func _apply(count: int, values: PackedFloat32Array, order := PackedInt32Array()) -> bool:
		var parts := false
		for i in count: parts = parts or values[i * STRIDE + 26] >= DETAIL_SLOT
		if parts and refuse_parts: return false
		sent = []
		for i in count: sent.append(values.slice(i * STRIDE, (i + 1) * STRIDE))
		orders = Array(order)
		return count > 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func make_photo(size := Vector2i(256, 128)) -> Node3D:
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = preload("res://scripts/file_mode_memory.gd").new("user://detail-%d" % photo.get_instance_id())
	root.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	photo.platform = Host.new()
	var origin := XROrigin3D.new(); photo.add_child(origin)
	origin.position = Vector3(0.4, 0.2, -1.0); origin.rotation = Vector3(0, 0.6, 0)
	var camera := XRCamera3D.new(); origin.add_child(camera); photo.view_camera = camera
	photo.video_layer = Layer.new(photo.platform)
	photo.queue.assign([{"uri":"file://one.jpg","title":"one"}])
	photo.index = 0; photo._request = 7; photo._display_request = 7
	photo._full_image = Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	photo._texture = ImageTexture.create_from_image(photo._full_image)
	photo._size = Vector2(size)
	photo._metadata = {"width":size.x * 2, "height":size.y * 2, "orientation":1}
	photo.geometry = Geometry.Geometry.HALF_EQUIRECT; photo.stereo_sbs = true; photo.top_bottom = false
	photo._apply_geometry(); photo.panel.visible = true; photo._layer_key = "color:7"
	return photo

## Where pixel [at] (of the parts' joint picture) lies, seen through the layer that holds it for [eye].
func places(layers: Array, eye: int, at: Vector2, across: int, part: Vector2, whole: bool) -> Array:
	var found := []
	for layer in layers:
		var slot := int(layer[26])
		if (int(layer[1]) not in [0, eye]) or (slot < VideoLayer.DETAIL_SLOT) != whole: continue
		var cell := Vector2.ZERO if whole else Vector2((slot - VideoLayer.DETAIL_SLOT) % across, (slot - VideoLayer.DETAIL_SLOT) / across) * part
		var rect := Rect2(Vector2(layer[9], layer[10]), Vector2(layer[11], layer[12]))
		var inside := at - cell
		if not Rect2(rect.position, rect.size + Vector2(0.01, 0.01)).has_point(inside): continue
		var uv := (inside - rect.position) / rect.size
		if layer[17] == 0.0: uv.y = 1.0 - uv.y # read from its last row up
		var longitude := (uv.x - 0.5) * float(layer[14])
		var latitude := lerpf(float(layer[15]), float(layer[16]), uv.y)
		var local := Vector3(sin(longitude) * cos(latitude), sin(latitude), -cos(longitude) * cos(latitude))
		var turn := Basis(Quaternion(layer[5], layer[6], layer[7], layer[8]))
		found.append(Vector3(layer[2], layer[3], layer[4]) + turn * local * float(layer[13]))
	return found

func rows(values: PackedFloat32Array) -> Array:
	var result := []
	for i in values.size() / VideoLayer.STRIDE: result.append(values.slice(i * VideoLayer.STRIDE, (i + 1) * VideoLayer.STRIDE))
	return result

func check_places(geometry: int, stereo: bool, below: bool, swap: bool, across: int, down: int, part: Vector2i, layers_expected: int, name: String, axes := Vector2i.ZERO) -> void:
	if axes != Vector2i.ZERO: name += " flipped %s" % axes
	var photo := make_photo()
	photo.geometry = geometry; photo.stereo_sbs = stereo; photo.top_bottom = below; photo.swap_eyes = swap
	photo.panel.rotation = Vector3(0.2, -0.9, 0.1); photo._apply_geometry()
	var layer: Layer = photo.video_layer
	var origin: XROrigin3D = photo._origin()
	var whole := Vector2(across, down) * Vector2(part)
	layer._flip = true
	var plain := rows(layer.layer_values(photo, origin, VideoLayer.PICTURE, whole, -1))
	photo._mirror_axes = axes; photo._apply_geometry()
	var base := rows(layer.layer_values(photo, origin, VideoLayer.PICTURE, whole, -1))
	var panel: Transform3D = (origin.global_transform.affine_inverse() * photo.panel.global_transform).orthonormalized()
	layer.runtime_layers = 16
	layer.detail = {"across":across, "down":down, "part":part}
	check(layer.show(photo, origin, VideoLayer.PICTURE, whole) and layer.detail_shown and layer.detail.is_empty(), name + ": the parts are shown once per call")
	check(layer.sent.size() == layers_expected, name + ": %d layers" % layer.sent.size())
	var under := 0
	for i in layer.sent.size():
		var detail := int(layer.sent[i][26]) >= VideoLayer.DETAIL_SLOT
		under += int(not detail)
		check(int(layer.orders[i]) == (VideoLayer.DETAIL_ORDER if detail else VideoLayer.ORDER), name + ": the parts lie above the picture")
		if detail:
			check(layer.sent[i][9] >= 0 and layer.sent[i][10] >= 0 and layer.sent[i][9] + layer.sent[i][11] <= part.x and layer.sent[i][10] + layer.sent[i][12] <= part.y, name + ": inside its part")
	if under > 0 and across > 1:
		# One join between two parts for each eye: both keep their edge back there, and only there.
		var seen := 0.0; var row := -1
		for sent in layer.sent:
			if int(sent[26]) < VideoLayer.DETAIL_SLOT or int(sent[1]) not in [0, 1]: continue
			if row < 0: row = (int(sent[26]) - VideoLayer.DETAIL_SLOT) / across
			if (int(sent[26]) - VideoLayer.DETAIL_SLOT) / across == row: seen += sent[11]
		check(is_equal_approx(seen, base[0][11] - 2.0 * VideoLayer.DETAIL_JOIN), name + ": only the join is kept back")
	check((under > 0) == (layer.sent.size() - under > (2 if stereo else 1)), name + ": the picture lies beneath an eye in several parts only")
	var random := RandomNumberGenerator.new(); random.seed = 5
	for eye in [1, 2]:
		var hits := 0
		for i in 400:
			var at := Vector2(random.randf(), random.randf()) * whole
			var expected := places(base, eye, at, 1, whole, true)
			var shown := places(layer.sent, eye, at, across, part, false)
			# The picture beneath closes the joins: there a part keeps its last pixels back.
			var edge := Vector2(minf(fposmod(at.x, part.x), part.x - fposmod(at.x, part.x)), minf(fposmod(at.y, part.y), part.y - fposmod(at.y, part.y)))
			if under > 0 and minf(edge.x, edge.y) <= VideoLayer.DETAIL_JOIN and shown.is_empty(): continue
			check(expected.size() == shown.size(), name + ": a pixel is shown to the eyes that saw it")
			if axes != Vector2i.ZERO:
				# Over on the other side of straight ahead, and there for the other eye: else near would be far.
				var before := places(plain, 3 - eye if axes.x and stereo else eye, at, 1, whole, true)
				check(before.size() == expected.size(), name + ": the eyes trade their pictures")
				if before.size() == 1 and expected.size() == 1:
					var over: Vector3 = panel.affine_inverse() * before[0] * Vector3(1 - 2 * axes.x, 1 - 2 * axes.y, 1)
					check((panel * over).distance_to(expected[0]) < 0.01, name + ": a pixel is over on the other side")
			if expected.size() == 1 and shown.size() == 1:
				hits += 1
				check((expected[0] as Vector3).distance_to(shown[0]) < 0.01 * photo.SPHERE_RADIUS / 5.0, name + ": a pixel stays where it was")
		check(hits > 100, name + ": both eyes have pixels")
	photo.close_image(); photo.free()

func wait_ms(ms: int) -> void: OS.delay_msec(ms)

func frames(photo: Node3D, count: int, ms := 0) -> void:
	for i in count:
		if ms > 0: wait_ms(ms)
		photo._process_layer()

func check_flow() -> void:
	var photo := make_photo()
	var host: Host = photo.platform
	var layer: Layer = photo.video_layer
	layer.runtime_layers = 16
	frames(photo, 3)
	check(photo.layer_shown and host.opened.is_empty(), "The decoded picture shows at once and nothing starts yet")
	frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened == [[7, 256]], "A picture looked at for a moment asks for its detail")
	frames(photo, 2, Detail.POLL_MS + 10)
	check(photo.layer_shown and layer.sent.size() == 2 and int(layer.sent[0][26]) == 0, "The decoded picture stays while the original is prepared")
	host.state = "prepared"
	frames(photo, 1, Detail.POLL_MS + 10)
	frames(photo, 2)
	check(photo.detail_parts.layout.is_empty(), "A half filled part is never shown")
	frames(photo, 1)
	frames(photo, 1)
	check(photo.detail_parts.size() == Vector2i(16384, 8192) and layer.detail_shown and layer.sent.size() == 2 and int(layer.sent[1][26]) == VideoLayer.DETAIL_SLOT + 1, "Both eyes show their own part")
	check(photo.snapshot().source_size == "16384 × 8192", "The information shows the size on show")
	photo.depth_requested = true
	frames(photo, 1)
	check(host.closed.size() == 1 and photo.layer_shown and int(layer.sent[0][26]) == 0 and layer.invalidated > 0, "3D takes the decoded picture back in the same frame")
	photo.depth_requested = false
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened.size() == 2, "Without 3D the detail comes back")
	for i in 6: frames(photo, 1, 60)
	check(photo.detail_parts.size() == Vector2i(16384, 8192), "And shows again")
	photo.loading = true
	frames(photo, 1)
	check(photo.detail_parts.layout.is_empty() and host.closed.size() == 2, "The next picture's decoding gets the memory")
	photo.loading = false
	photo._display_request = 8; photo._layer_key = "color:8"
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened[-1] == [8, 256], "The next picture asks for its own")
	host.state = "refused"
	frames(photo, 1, Detail.POLL_MS + 10)
	check(photo.layer_shown and host.closed.size() == 3, "A refused picture stays as it was")
	frames(photo, 1); frames(photo, 2, Detail.DWELL_MS + 20)
	check(host.opened.size() == 3, "And is not asked for again")
	photo.close_image(); photo.free()

func check_layer_refusal() -> void:
	var photo := make_photo()
	var host: Host = photo.platform
	var layer: Layer = photo.video_layer
	layer.runtime_layers = 16; layer.refuse_parts = true; host.state = "prepared"
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20)
	for i in 8: frames(photo, 1, 60)
	check(photo.layer_shown and layer.sent.size() == 2 and int(layer.sent[0][26]) == 0, "A runtime that refuses the parts keeps the decoded picture")
	check(photo.detail_parts.layout.is_empty() and host.closed.size() == 1 and host.opened.size() == 1, "And is asked once")
	photo.close_image(); photo.free()

## A fisheye photo: in the eye buffers until its original is there, turned into equirect eyes.
func check_fisheye() -> void:
	var photo := make_photo()
	var host: Host = photo.platform
	var layer: Layer = photo.video_layer
	layer.runtime_layers = 16
	photo._full_image = null; photo._texture_full = true
	photo.geometry = Geometry.Geometry.FISHEYE; photo.fisheye_fov = 180; photo._apply_geometry()
	frames(photo, 3)
	check(not photo.layer_shown and host.opened.is_empty(), "A fisheye photo opens in the eye buffers")
	frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened == [[7, 256, 180, 2, 1]], "Its original is asked for with the lens and the layout")
	host.state = "prepared"
	frames(photo, 1, Detail.POLL_MS + 10)
	check(not photo.layer_shown and layer.sent.is_empty(), "Nothing of it is on the layer meanwhile")
	frames(photo, 4)
	check(photo.layer_shown and layer.detail_shown and layer.sent.size() == 2 and photo._hole.visible, "Both eyes take its place once they are complete")
	check(photo.snapshot().source_size == "16384 × 8192", "The information shows the size on show")
	for i in 2:
		var sent: PackedFloat32Array = layer.sent[i]
		check(int(sent[1]) == i + 1 and int(sent[26]) == VideoLayer.DETAIL_SLOT + i and int(layer.orders[i]) == VideoLayer.DETAIL_ORDER, "Each eye has its own part, and nothing lies beneath")
		check(sent[11] == 8192.0 and sent[12] == 8192.0 and is_equal_approx(sent[14], PI) and is_equal_approx(sent[15], PI * 0.5) and is_equal_approx(sent[16], -PI * 0.5), "All of it over the lens")
	check(photo.material.get_shader_parameter("layer_cut") == Vector4(0, 0, 1, 1), "The shader leaves the hemisphere to the layer")
	frames(photo, 3)
	check(host.opened.size() == 1 and host.closed.is_empty(), "And stays")
	photo.swap_eyes = true; photo._apply_geometry(); frames(photo, 1)
	check(photo.layer_shown and host.closed.is_empty() and int(layer.sent[0][26]) == VideoLayer.DETAIL_SLOT + 1, "Swapped eyes need no new work")
	photo.swap_eyes = false; layer._flip = true
	for axes in [Vector2i.RIGHT, Vector2i.ONE, Vector2i.DOWN, Vector2i.ZERO]:
		photo._mirror_axes = axes; photo._apply_geometry(); frames(photo, 1)
		check(photo.layer_shown and host.closed.is_empty() and host.opened.size() == 1 and int(layer.sent[0][26]) == VideoLayer.DETAIL_SLOT + axes.x \
			and is_zero_approx(layer.sent[0][17]) == ((axes.x != 0) != (axes.y != 0)), "A flip needs no new work either, and trades the eyes left to right: %s" % axes)
	photo.fisheye_fov = 200; photo._apply_geometry(); frames(photo, 1)
	check(not photo.layer_shown and not photo._hole.visible and host.closed.size() == 1 and photo.material.get_shader_parameter("layer_cut") == Vector4.ZERO, "Another lens shows in the same frame, in the eye buffers")
	host.state = "refused"
	frames(photo, 1, Detail.DWELL_MS + 20); frames(photo, 1, Detail.POLL_MS + 10)
	check(host.opened[-1] == [7, 256, 200, 2, 1] and host.closed.size() == 2, "Its parts are made anew")
	frames(photo, 1); frames(photo, 2, Detail.DWELL_MS + 20)
	check(host.opened.size() == 2, "A refusal is final for that lens")
	photo.top_bottom = true; photo.fisheye_fov = 220; photo._apply_geometry(); host.state = "prepared"; host.plan = {"across":1, "down":2, "part_width":8192, "part_height":6700}
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened[-1] == [7, 256, 220, 1, 2], "Not for another one, and the eyes may lie above each other")
	frames(photo, 1, Detail.POLL_MS + 10); frames(photo, 4)
	check(photo.layer_shown and layer.sent.size() == 2 and is_equal_approx(layer.sent[0][14], deg_to_rad(220.0)) and is_equal_approx(layer.sent[0][15], PI * 0.5), "A wide lens reaches behind the viewer")
	var cut: Vector4 = photo.material.get_shader_parameter("layer_cut")
	check(is_equal_approx(cut.z, 220.0 / 360.0) and is_equal_approx(cut.x, (1.0 - cut.z) * 0.5) and photo._hole_material.get_shader_parameter("keep_rect") == cut, "What is beyond the lens stays black")
	layer.window_mask = PackedFloat32Array([1]); frames(photo, 1)
	check(not photo.layer_shown and host.closed.size() == 2, "The passthrough window takes it off the layer for a while")
	layer.window_mask = PackedFloat32Array(); frames(photo, 1)
	check(photo.layer_shown, "Only for a while")
	photo.loading = true; frames(photo, 1)
	check(not photo.layer_shown and host.closed.size() == 3, "The next picture gets the memory")
	photo.loading = false; layer.refuse_parts = true
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20); frames(photo, 1, Detail.POLL_MS + 10); frames(photo, 5)
	check(not photo.layer_shown and host.closed.size() == 4, "A runtime that refuses the parts keeps the eye buffers")
	frames(photo, 1); frames(photo, 2, Detail.DWELL_MS + 20)
	check(host.opened.size() == 4, "And is asked once")
	photo.geometry = Geometry.Geometry.HALF_EQUIRECT; photo.top_bottom = false; photo.fisheye_fov = 180
	photo._full_image = Image.create(256, 128, false, Image.FORMAT_RGBA8); layer.refuse_parts = false; photo._apply_geometry()
	frames(photo, 1); frames(photo, 1, Detail.DWELL_MS + 20)
	check(host.opened[-1] == [7, 256], "As a 180 picture it is asked for as it is")
	photo.stereo_sbs = false; photo.geometry = Geometry.Geometry.FISHEYE; photo._apply_geometry()
	check(Detail.lens(photo) == Vector3i(180, 1, 1), "One circle is one eye")
	check(photo._fisheye_on_parts(), "It may go on the layer")
	photo._yvr_openxr = true; check(photo._fisheye_on_parts(), "On YVR 1 as well")
	photo.fisheye_fov = 200; check(not photo._fisheye_on_parts(), "But not beyond a hemisphere there")
	photo._yvr_openxr = false; check(photo._fisheye_on_parts(), "Elsewhere yes")
	photo._presentation_layer_failed = true; check(not photo._fisheye_on_parts(), "Not once the layer has failed")
	photo.close_image(); photo.free()

func check_wanted() -> void:
	var photo := make_photo()
	var detail: Detail = photo.detail_parts
	detail.platform = photo.platform
	check(detail.wanted(photo), "A reduced VR picture has more to show")
	photo._mirror_axes = Vector2i.ONE
	check(detail.wanted(photo), "Flipped as well")
	photo._mirror_axes = Vector2i.ZERO
	photo._metadata.width = 280
	check(not detail.wanted(photo), "A few percent more is not worth it")
	photo._metadata.width = 512; photo._metadata.orientation = 6
	check(not detail.wanted(photo), "A turned original is left alone")
	photo._metadata.orientation = 1; photo.autoplay.enabled = true
	check(not detail.wanted(photo), "Autoplay moves on by itself")
	photo.autoplay.enabled = false; photo.geometry = Geometry.Geometry.FLAT
	check(not detail.wanted(photo), "A flat picture is left alone")
	photo.geometry = Geometry.Geometry.EQUIRECT_360; photo.stereo_sbs = false; photo.panorama_tiles.source = "x"
	check(not detail.wanted(photo), "A mono panorama has its own detail already")
	photo.stereo_sbs = true; photo.top_bottom = true
	check(detail.wanted(photo), "A stereo panorama has not")
	photo.panorama_tiles.source = ""
	photo.close_image(); photo.free()

func check_masked() -> void:
	var photo := make_photo()
	var layer: Layer = photo.video_layer
	layer.runtime_layers = 16; layer.alpha_blend = true
	layer.window_mask = layer.window_mask_values(photo, photo._origin(), Vector2(64, 64)); layer.window_mask_owner = photo
	layer.detail = {"across":2, "down":1, "part":Vector2i(8192, 8192)}
	check(layer.show(photo, photo._origin(), VideoLayer.PICTURE, Vector2(256, 128)) and not layer.detail_shown, "The passthrough window keeps the single picture")
	layer.window_mask = PackedFloat32Array(); layer.runtime_layers = 9
	layer.detail = {"across":2, "down":2, "part":Vector2i(8192, 8192)}
	check(layer.show(photo, photo._origin(), VideoLayer.PICTURE, Vector2(256, 128)) and not layer.detail_shown and layer.sent.size() == 2, "Too few layers left: the single picture")
	photo.close_image(); photo.free()

func run() -> void:
	var half: int = Geometry.Geometry.HALF_EQUIRECT
	var full: int = Geometry.Geometry.EQUIRECT_360
	check_places(half, true, false, false, 2, 1, Vector2i(8192, 8192), 2, "180 side by side")
	check_places(half, true, false, true, 2, 1, Vector2i(6000, 7000), 2, "180 with the eyes swapped")
	check_places(half, true, true, false, 1, 2, Vector2i(8192, 8192), 2, "180 top and bottom")
	check_places(full, true, true, false, 2, 2, Vector2i(8192, 8192), 6, "360 top and bottom")
	check_places(full, true, false, false, 3, 1, Vector2i(6000, 6000), 6, "360 side by side in three")
	check_places(half, false, false, false, 2, 2, Vector2i(6000, 6000), 5, "Mono 180 in four")
	for axes in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		check_places(half, true, false, true, 2, 1, Vector2i(6000, 7000), 2, "180 with the eyes swapped", axes)
		check_places(half, true, true, false, 1, 2, Vector2i(8192, 8192), 2, "180 top and bottom", axes)
		check_places(full, true, true, false, 2, 2, Vector2i(8192, 8192), 6, "360 top and bottom", axes)
		check_places(full, true, false, false, 3, 1, Vector2i(6000, 6000), 6, "360 side by side in three", axes)
		check_places(half, false, false, false, 2, 2, Vector2i(6000, 6000), 5, "Mono 180 in four", axes)
	check_wanted()
	check_masked()
	check_flow()
	check_fisheye()
	check_layer_refusal()
	print("photo detail: %d checks, %d failures" % [checks, failures.size()])
	quit(failures.size())

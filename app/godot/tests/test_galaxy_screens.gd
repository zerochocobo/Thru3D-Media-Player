extends SceneTree
## Headless: run the real VideoLayer transaction against a recording bridge.
## With GL: also exercise the production video and hole shaders in both wings.
const Screens := preload("res://scripts/environments/galaxy_concert/screens.gd")
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const Layers := preload("res://scripts/video_layer.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Hole := preload("res://shaders/video_layer_hole.gdshader")
const S := Layers.STRIDE
const SOURCE_SIZE := Vector2(3840, 2160)
var checks := 0
var failures: Array[String] = []

class Bridge extends RefCounted:
	var submitted: Array[int] = []
	var reject_extras := false
	func set_video_layers(count: int, _values: PackedFloat32Array) -> bool:
		submitted.append(count)
		return not reject_extras or count < 3
	func video_layer_address(index: int) -> int:
		return index + 1

class Movie extends "res://scripts/media_surface.gd":
	var video_layer: Layers
	var video_layer_shown := false
	var requested_play := false
	var media := {"state":"paused"}
	var _binding := Binding.new()
	var color_grade: RefCounted
	var layer_rotation := 0
	var viewing_eye := 0
	var mirror := Vector2i.ZERO
	var alignment := Vector2.ZERO
	var parked := false
	var browser_screen_owned := false
	var alpha_requested := false
	var packed_file := false
	var _cinema_alpha_overlay := false
	func stereo_offset_uv() -> Vector2: return alignment
	func active_mirror() -> Vector2i: return mirror

var bridge := Bridge.new()
var video := Movie.new()
var layers := Layers.new(bridge)
var screens := Screens.new()
var origin := XROrigin3D.new()
var viewport := SubViewport.new()
var left := Layout.wing(-1)
var right := Layout.wing(1)
var hole := ShaderMaterial.new()

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: failures.append(what)

static func configure_recording(target: Layers) -> void:
	target._provider = Layers.Provider.new()
	target._flip = true
	target._settings = true
	target.runtime_layers = 16
	target.reserved_layers = 7

func _run() -> void:
	viewport.size = Vector2i(192, 108)
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(origin)
	origin.transform = Transform3D(Basis(Vector3.UP, .37), Vector3(1.2, .4, 38))
	origin.add_child(video)
	video.initialize_surface(Binding.PAIR_SHADER)
	video._flat.size = Vector2(40, 22.5)
	video.panel.global_transform = Transform3D(Basis.IDENTITY, Layout.MAIN + Vector3.BACK*Screens.LIFT)
	video.panel.visible = true
	video.video_layer = layers
	configure_recording(layers)
	hole.shader = Hole
	hole.render_priority = -128
	viewport.add_child(screens)
	_layers()
	await _frame_rejection()
	_eye()
	if DisplayServer.get_name() != "headless": await _render()
	screens.clear()
	viewport.free()
	layers._provider.free()
	for failure in failures: push_error(failure)
	print("Concert video screens: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _show(extras: Array = [], kind := Layers.SURFACE, blend := Layers.OPAQUE) -> void:
	video.video_layer_shown = layers.show(video, origin, kind, SOURCE_SIZE, -1, Vector2.ZERO,
		Vector4(0, 0, 1, 1), blend, extras)
	_check(video.video_layer_shown, "Main video still shown")
	video.panel.material_override = hole
	screens._process(0)

static func _pose(record: PackedFloat32Array) -> Transform3D:
	var q := Quaternion(record[5], record[6], record[7], record[8])
	return Transform3D(Basis(q.normalized()), Vector3(record[2], record[3], record[4]))

func _records(extras: int, eyes: int) -> void:
	verify_records(layers, video.panel, origin, screens, hole, extras, eyes, _check)

## Shared by this isolated fixture and the full player fit matrix.
static func verify_records(target: Layers, panel: Node3D, space: Node3D, towers: Screens,
		aperture: ShaderMaterial, extras: int, eyes: int, verify: Callable) -> void:
	verify.call(target._sent_count == eyes * 3 + extras, "All eyes present, extras submitted once")
	if target._sent_count != eyes * 3 + extras: return
	for i in 2:
		var face := towers._faces[i]
		verify.call(face.visible and face.material_override == aperture, "Layer has a corresponding hole")
		for eye in eyes:
			var first := (eyes + extras + i * eyes + eye) * S
			var a := target._sent.slice(eye * S, (eye + 1) * S)
			var b := target._sent.slice(first, first + S)
			verify.call(a.slice(0, 2) == b.slice(0, 2) and a.slice(9, 13) == b.slice(9, 13)
				and a.slice(15) == b.slice(15), "Eye, source rectangle, layout, filters and colour identical")
			var primary := panel.global_transform.affine_inverse() * space.global_transform * _pose(a)
			var repeated := face.global_transform.affine_inverse() * space.global_transform * _pose(b)
			verify.call(primary.origin.distance_to(repeated.origin) < .0001
				and primary.basis.is_equal_approx(repeated.basis.orthonormalized()), "Eye pose in screen coordinates")
			verify.call(is_equal_approx(b[13], a[13] * .4) and is_equal_approx(b[14], a[14] * .4), "Aligned image scales uniformly")

func _layers() -> void:
	var caption := layers.quad_values(origin, video.panel.global_transform, Vector2(10, 1), Layers.SUBTITLE_SLOT, Vector2(800, 80))
	var extras := [{"values": caption, "order": Layers.OVERLAY_ORDER}]
	_show(extras)
	var baseline := layers._sent.duplicate()
	_check(layers._sent_count == 2, "Unattached movie retains its original layer list")
	screens.sync(video, left, right)
	_show(extras)
	_records(1, 1)
	_check(layers._sent.slice(0, baseline.size()) == baseline and layers._provider.orders[1] == Layers.OVERLAY_ORDER,
		"Main and caption preserved byte for byte")
	var before := bridge.submitted.size()
	_show(extras)
	_check(bridge.submitted.size() == before and screens.showing, "Paused pose reuses the submission")
	screens.clear()
	_check(layers._sent == baseline and layers._provider.count == 2 and not screens.showing, "Detach while paused")
	screens.sync(video, left, right)
	video.stereo_sbs = true
	video.swap_eyes = true
	video.alignment = Vector2(.015, -.033)
	video.mirror = Vector2i(1, 0)
	video.layer_rotation = 90
	_show(extras)
	_records(1, 2)
	video.top_bottom = true
	origin.rotate_y(.31)
	_show(extras, Layers.PICTURE)
	_records(1, 2)
	var pip := caption.duplicate()
	pip[26] = Layers.PIP_SLOT
	extras.append({"values": pip, "order": Layers.PIP_ORDER})
	layers.reserved_layers = 9 # 7 left, 8 required.
	_show(extras)
	_check(layers._sent_count == 4 and layers._sent[3*S+26] == Layers.PIP_SLOT and not screens.showing,
		"Drop both towers before one primary eye, subtitle or PiP")
	layers.reserved_layers = 8
	_show(extras)
	_records(2, 2)
	layers.window_mask_owner = video
	layers.alpha_blend = true
	layers.window_mask = caption
	_show()
	_check(layers.window_mask_applied and layers._sent_count == 3 and not screens.showing, "Window mask takes priority")
	layers.window_mask_owner = null
	layers.window_mask.clear()
	_show()
	_check(screens.showing, "Clearing the window restores both faces")
	layers.invalidate()
	screens._process(0)
	_check(not screens.showing and layers._provider.count == 0, "Swapchain invalidation also hides holes")
	layers.runtime_layers = 0
	_show()
	_check(layers._sent_count == 2 and not screens.showing, "Unknown runtime budget keeps the main picture alone")
	layers.runtime_layers = 16
	var photo := Movie.new()
	origin.add_child(photo)
	photo.initialize_surface(Binding.PAIR_SHADER)
	_check(layers.show(photo, origin, Layers.PICTURE) and layers._sent_count == 1, "No repeats of another provider owner's picture")
	screens.clear()
	_check(layers._provider.count == 1 and layers._owner == photo, "Clearing the towers leaves the new owner's layers intact")
	layers.hide(photo)
	photo.free()
	screens.sync(video, left, right)
	_show([], Layers.PICTURE, Layers.SOURCE_ALPHA)
	_check(layers._sent_count == 2 and not screens.showing, "No unmasked copies of cutout movies")
	video.parked = true
	_show()
	_check(layers._sent_count == 2 and not screens.showing, "No copies when parked")
	video.parked = false
	video.stereo_sbs = false
	video.top_bottom = false
	video.swap_eyes = false
	video.mirror = Vector2i.ZERO
	video.alignment = Vector2.ZERO
	video.layer_rotation = 0
	bridge.reject_extras = true
	_show()
	_check(layers._sent_count == 1 and not screens.showing, "Rejected transaction immediately resubmits the main alone")
	before = bridge.submitted.size()
	_show()
	_check(bridge.submitted.size() == before, "Native rejection does not loop")
	layers.generation += 1
	bridge.reject_extras = false
	_show()
	_records(0, 1)
	layers.hide(video)
	video.video_layer_shown = false
	video.panel.material_override = video.material
	screens._process(0)
	_check(not screens.showing and layers._sent_count == 0, "Retired frame leaves no hole")

func _frame_rejection() -> void:
	# Start on a frame boundary. The deferred fixture setup runs during
	# initialization and can share its frame number with the first signal.
	await process_frame
	var caption := layers.quad_values(origin, video.panel.global_transform, Vector2(10,1), Layers.SUBTITLE_SLOT, Vector2(800,80))
	var extras := [{"values":caption, "order":Layers.OVERLAY_ORDER}]
	video.stereo_sbs = true
	_show(extras)
	_check(screens._watch == null, "A paused film never starts the watcher")
	var primary := layers._sent.slice(0,3*S)
	video.requested_play = true
	_show(extras)
	_check(screens._watch == null, "A request to resume is not yet a playing frame")
	video.media.state = "playing"
	_show(extras)
	layers.reserved_layers = 10
	_show(extras)
	_check(not screens.showing and screens._watch == null, "No watcher after a budget fallback")
	layers.reserved_layers = 7
	for error: String in ["XR_ERROR_LAYER_LIMIT_EXCEEDED","XR_ERROR_LAYER_INVALID"]:
		_show(extras)
		_check(screens._watch != null and layers._side_count == 4, "Watch only the submitted stereo wings")
		var refusal := "OpenXR: failed to end frame! [%s]" % error
		print(refusal)
		print(refusal)
		print(refusal)
		await process_frame
		_show(extras)
		_show(extras)
		_check(screens._refusals == 1 and screens.showing, "One rejected frame even with duplicate lines and updates: %s (%d)" % [error,screens._refusals])
		for unrelated in ["XR_ERROR_VALIDATION_FAILURE","XR_ERROR_SESSION_LOST","XR_ERROR_TIME_INVALID"]:
			print("OpenXR: failed to end frame! [%s]" % unrelated)
			print("OpenXR: rendering skipped and failed to end frame! [%s]" % error)
			await process_frame
			_show(extras)
		_check(screens._refusals == 0 and screens.showing, "No downgrade for unrelated failures")
		for i in 2:
			print(refusal)
			await process_frame
			_show(extras)
		video.requested_play = false
		print(refusal)
		await process_frame
		_show(extras)
		_check(screens.showing and screens._watch == null, "Pausing cancels outstanding failures")
		video.requested_play = true
		_show(extras)
		var before := bridge.submitted.size()
		for i in 3:
			print(refusal)
			await process_frame
			_show(extras)
			_check(screens.showing == (i < 2), "Only the third consecutive rejection retires both holes")
		_check(layers._sent == primary and layers._provider.orders[2] == Layers.OVERLAY_ORDER and screens._watch == null,
			"Both eyes and caption survive frame refusal unchanged")
		for i in 16:
			await process_frame
			_show(extras)
		_check(bridge.submitted.slice(before) == [3], "No repeat submissions after frame refusal")
		layers.generation += 1
		layers.invalidate()
		_show(extras)
		_check(layers._side_count == 4 and screens.showing, "New XR session may try the wings again")
	print("OpenXR: failed to end frame! [XR_ERROR_LAYER_INVALID]")
	screens.clear()
	_check(screens._watch == null and layers._sent == primary, "Exit discards a pending rejection")
	screens.sync(video,left,right)
	_show(extras)
	_check(screens._refusals == 0 and screens.showing, "Fresh attachment ignores old logs")
	layers.hide(video)
	video.video_layer_shown = false
	video.stereo_sbs = false
	video.panel.material_override = video.material
	screens._process(0.)
	_check(screens._watch == null, "Eye-buffer playback never keeps a layer watcher")

func _eye() -> void:
	var texture := ImageTexture.create_from_image(Image.create(8, 4, false, Image.FORMAT_RGBA8))
	var binding := video._binding
	binding.material = video.material
	# Simulate the display lease without giving unbind ownership of the texture.
	binding.color_rid = texture.get_rid()
	video._flat.size = Vector2(40, 16)
	screens._process(0)
	_check(screens.showing and binding._consumers == [screens._picture], "Two faces borrow a single frame")
	_check(is_equal_approx(screens._faces[0].global_basis.y.length() * 16.0, 6.4), "Wide picture uses letterbox")
	video._flat.size = Vector2(12, 22.5)
	screens._process(0)
	_check(is_equal_approx(screens._faces[1].global_basis.x.length() * 12.0, 4.8), "Portrait picture uses pillarbox")
	video.alpha_requested = true
	screens._process(0)
	_check(not screens.showing and binding._consumers.is_empty(), "Unsupported cutout relinquishes its lease")
	video.alpha_requested = false
	screens._process(0)
	binding.color_rid = RID()
	binding.unbind()
	screens._process(0)
	_check(not screens.showing and binding._consumers.is_empty(), "Unbound ticket and both faces released")
	video._flat.size = Vector2(40, 22.5)
	video.material.set_shader_parameter("color_texture", texture)
	screens._process(0)
	_check(screens.showing, "Desktop texture is usable without a native lease")
	screens.clear()
	_check(not screens.showing and screens._preview._consumers.is_empty() and not screens._faces[1].visible,
		"Clearing both tower surfaces releases the shared material")
	video.material.set_shader_parameter("color_texture", null)

func _render() -> void:
	screens.sync(video, left, right)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var pixels := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	pixels.fill(Color.RED)
	pixels.fill_rect(Rect2i(128, 0, 128, 128), Color.GREEN)
	var texture := ImageTexture.create_from_image(pixels)
	video.material.set_shader_parameter("color_texture", texture)
	video.material.set_shader_parameter("source_size", Vector2(256, 128))
	video.material.set_shader_parameter("stereo_sbs", true)
	for anchor in [left, right]:
		camera.global_transform = anchor.translated_local(Vector3(0, 0, 10))
		for swapped in [false, true]:
			video.material.set_shader_parameter("swap_eyes", swapped)
			for frame in 4: await process_frame
			var p := viewport.get_texture().get_image().get_pixel(96, 54)
			_check((p.g > .9 and p.r < .1) if swapped else (p.r > .9 and p.g < .1), "Side selected correct SBS eye %s" % p)
			_check(screens._picture.get_shader_parameter("separate_subtitles") == true, "No side subtitles")
	# A bright backing is visible through the same positions when the layer
	# budget drops. A hole must not survive the rejected extra transaction.
	var backdrop := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(16, 9)
	backdrop.mesh = mesh
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color.YELLOW
	backdrop.material_override = glow
	viewport.add_child(backdrop)
	backdrop.global_transform = right
	_show()
	for frame in 4: await process_frame
	var clear := viewport.get_texture().get_image().get_pixel(96, 54)
	_check(clear.a < .01, "Side hole punches out backing %s" % clear)
	layers.reserved_layers = 14
	_show()
	for frame in 4: await process_frame
	var covered := viewport.get_texture().get_image().get_pixel(96, 54)
	_check(covered.r > .9 and covered.a > .9, "No stale hole after layer-budget fallback %s" % covered)

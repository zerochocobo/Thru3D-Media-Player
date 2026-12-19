extends SceneTree
## Drive production navigation/render preparation with delayed native conversion and layer uploads.
## No headset or native GPU inference is required; real Godot images/textures/meshes are used.
const Photo := preload("res://scripts/photo_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
var checks := 0
var failures: Array[String] = []
var color: Image
var proxy: Image
var depth: Image
var stereo: Image

class Host extends RefCounted:
	var calls: Array[int] = []
	var bands := 0
	var releases := 0
	var failure := ""
	var next_id := 10
	var scene_token := 0
	func has_java_method(method: String) -> bool: return has_method(method)
	func open_photo(_uri: String) -> int: next_id += 1; return next_id
	func activate_photo(_id: int) -> bool: return true
	func preload_photo(_uri: String) -> int: return 0
	func prepare_photo_3d(id: int, _strength: float) -> bool: calls.append(id); return true
	func prepare_photo_scene_depth(id: int, token: int) -> bool: calls.append(id); scene_token = token; return true
	func cancel_photo_scene_depth(_id: int, _token: int) -> void: pass
	func update_photo_3d_strength(_strength: float) -> void: pass
	func release_photo(_id: int) -> void: pass
	func cancel_photo(_id: int) -> void: pass
	func discard_photo_depth(_id: int) -> void: pass
	func create_layer_image(_slot: int, _w: int, _h: int, _levels: int, _static: bool) -> bool: return failure != "create"
	func acquire_layer_image(_slot: int) -> int: return 0 if failure == "acquire" else 1
	func copy_layer_band(_slot: int, _texture: int, _row: int, _rows: int) -> bool: bands += 1; return failure != "copy"
	func release_layer_image(_slot: int, _mips: bool) -> bool: releases += 1; return failure != "release"
	func destroy_layer_image(_slot: int) -> void: pass

class EarlyHost extends Host:
	var model := ""
	var warmed: Array[String] = []
	func set_photo_depth_mode(mode: String) -> void: model = mode
	func warm_photo_depth_runtime() -> void: warmed.append(model)
	var preload_calls: Array[int] = []
	func prepare_preloaded_photo_3d(id: int, _strength: float) -> bool: preload_calls.append(id); return true
	func cancel_preloaded_photo_depth() -> void: pass

class Layer extends VideoLayer:
	var submissions := 0
	var keys: Array[String] = []
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func hide(_owner: Object = null) -> void: pass
	func show(surface: Node3D, _origin: XROrigin3D, _source: int = SURFACE, _size := Vector2(SURFACE_SIZE, SURFACE_SIZE), _stereo: int = -1,
			_inset := Vector2.ZERO, _pano := Vector4(0, 0, 1, 1), _blend := OPAQUE, _extras: Array = [], _processed := false) -> bool:
		submissions += 1
		keys.append(surface._layer_key)
		return platform.failure != "show"

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func make_photo(layers: bool = true) -> Node3D:
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = preload("res://scripts/file_mode_memory.gd").new("user://presentation-%d" % photo.get_instance_id())
	root.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	photo.auto_depth = true; photo.platform = Host.new()
	photo.queue.assign([{"uri":"file://one.jpg","title":"one"},{"uri":"file://two.jpg","title":"two"},{"uri":"file://three.jpg","title":"three"}])
	var origin := XROrigin3D.new(); photo.add_child(origin)
	var camera := XRCamera3D.new(); origin.add_child(camera); photo.view_camera = camera
	if layers: photo.video_layer = Layer.new(photo.platform)
	return photo

func result() -> Dictionary:
	return {"image":color,"proxy":proxy,"info":{"width":color.get_width(),"height":color.get_height(),"path":"unused.jpg"}}

func converted(strength: float = 1.0) -> Dictionary:
	return {"image":depth,"rect":Vector4(0,0,1,1),"stereo_image":stereo,"strength":strength,"strategy":"video_soft_shift_gpu"}

func cold(photo: Node3D, model: String = "quality") -> int:
	photo._select(0)
	photo._process(.3) # The selection slide ends while native IO/conversion is still pending.
	var id: int = photo._request
	photo._prepare_display(result(), {"id":id,"index":0,"serial":photo._serial})
	check(photo.loading and photo.placeholder_visible() and not photo.panel.visible, "Cold selection stays covered before conversion")
	photo._finish_depth(id, converted(photo.depth_strength).merged({"model":model, "steady":false}), false)
	check(photo._presentation_pending and photo.placeholder_visible() and photo.snapshot().loading, "CPU stereo completion is not presentation completion")
	check(photo.material.get_shader_parameter("presentation_opacity") == 0.0, "No colour frame is exposed on conversion callback")
	return id

func tick(photo: Node3D, count: int = 1) -> void:
	for i in count: photo._process(.1)

func finish(photo: Node3D) -> void:
	for i in 12:
		if not photo._presentation_pending: break
		tick(photo)
	check(not photo._presentation_pending and not photo.placeholder_visible() and not photo.snapshot().loading, "Final renderer releases the cover without an arbitrary timer")

func cached(photo: Node3D, at: int, id: int) -> void:
	photo._prefetched[at] = {"id":id,"info":result().info,"result":result(),"decoded":true}
	check(photo._select(at, 1), "Prepared colour source can be selected")

func dispose(photo: Node3D) -> void:
	photo.close_image(); photo.free()

func check_overlap() -> void:
	var photo := make_photo()
	photo.platform = EarlyHost.new()
	photo.video_layer.platform = photo.platform
	photo._space_pro = true
	photo.set_depth_mode("progressive")
	cold(photo)
	photo._last_turn_ms = Time.get_ticks_msec()
	photo.resource_budget.policy = {"work":true, "retain":true, "spare_bytes":2048 * 1024 * 1024, "cache_limit":512 * 1024 * 1024}
	photo.resource_budget.reason = "ready"
	photo._prefetched[1] = {"id":21, "info":result().info, "decoded":true, "result":result()}
	photo._depth_busy = true
	photo._prefetch_during_turn()
	check(photo.platform.preload_calls.is_empty(), "A still running foreground conversion owns the native worker")
	photo._depth_busy = false
	photo._prefetch_during_turn()
	photo._prefetch_during_turn()
	check(photo._presentation_pending and photo.platform.preload_calls == [21], "After native completion one adjacent pair can start under the cover")
	photo._finish_depth(21, converted(photo.depth_strength), true)
	check(photo._prefetched[1].has("depth_data") and photo._display_request != 21, "Background completion cannot replace the selected pair")
	dispose(photo)

func check_smart_prefetch() -> void:
	var photo := make_photo()
	var host := EarlyHost.new()
	photo.platform = host
	photo.video_layer.platform = host
	photo._space_pro = true
	cold(photo)
	finish(photo)
	check(host.model == "quality" and host.warmed.is_empty(), "Smart prioritizes the first fine pair over the fast model")
	photo.resource_budget.policy = {"work":true, "retain":true, "spare_bytes":2048 * 1024 * 1024, "cache_limit":512 * 1024 * 1024}
	photo.resource_budget.reason = "ready"
	photo._prefetched[1] = {"id":21, "info":result().info, "decoded":true, "result":result()}
	photo._pump_depth_prefetch()
	check(host.model == "quality" and host.preload_calls == [21], "Smart prepares fine depth ahead at a slow pace")
	photo._warm_smart_fast(2)
	check(host.warmed.is_empty(), "A reverse neighbour does not trigger warm-up")
	photo._finish_depth(21, converted(photo.depth_strength).merged({"model":"quality"}), true)
	photo._warm_smart_fast(1)
	check(host.warmed == ["progressive"] and photo.depth_mode == "smart", "The forward pair triggers just one fast warm-up per album")
	var entry: Dictionary = photo._prefetched[1]
	entry.depth_data = converted(photo.depth_strength).merged({"model":"fast"})
	photo._smart_fast_until_ms = Time.get_ticks_msec() + Photo.SMART_TURN_MS
	photo._pump_depth_prefetch()
	check(host.preload_calls == [21] and entry.has("depth_data"), "Quick turns reuse ready fast pairs")
	photo._smart_fast_until_ms = 0
	photo.resource_budget.policy.spare_bytes = 1
	photo._pump_depth_prefetch()
	check(host.preload_calls == [21] and entry.has("depth_data"), "A budget denial keeps the cached pair")
	photo.resource_budget.policy.spare_bytes = 2048 * 1024 * 1024
	photo._pump_depth_prefetch()
	check(host.model == "quality" and host.preload_calls == [21,21] and not entry.has("depth_data"), "An idle forward neighbour upgrades after foreground refinement")
	photo._finish_depth(21, converted(photo.depth_strength).merged({"model":"quality"}), true)
	check(entry.depth_data.model == "quality", "The next turn can use the prepared quality pair")
	photo.close_image()
	check(not photo._smart_fast_warmed and photo._smart_fast_until_ms == 0, "Closing an album resets only the transient smart state")
	photo.free()

func check_space_pro_burst() -> void:
	var image := Image.create(1357, 1920, false, Image.FORMAT_RGBA8)
	image.fill(Color.GREEN)
	image.generate_mipmaps()
	var preview := Photo._preview_mip(image)
	check(preview.get_size() == Vector2i(678, 960) and preview.has_mipmaps(), "Preview reuses the first bounded level and its smaller levels")
	check(preview.get_pixel(0, 0).g > .99 and image.get_size() == Vector2i(1357, 1920), "Preview preserves the source and leaves the full layer untouched")
	check(Photo._preview_mip(color) == null, "A small picture needs no extra preview")
	var photo := make_photo()
	photo._space_pro = true
	cold(photo)
	finish(photo)
	photo._prefetch_failed.clear()
	photo.resource_budget.policy = {"work":true, "retain":true, "spare_bytes":256 * 1024 * 1024}
	photo._prefetch_during_turn()
	check(photo._prefetch_failed.is_empty(), "Low memory leaves the foreground photo alone")
	photo.resource_budget.policy.spare_bytes = 2048 * 1024 * 1024
	photo._pinch_until_ms = Time.get_ticks_msec() + 100
	photo._prefetch_during_turn()
	check(photo._prefetch_failed.is_empty(), "A pinch blocks early decode")
	photo._pinch_until_ms = 0
	photo._prefetched[1] = {"id":21, "info":result().info, "decoded":false}
	photo._prefetched[2] = {"id":22, "info":result().info, "decoded":false}
	photo._prefetch_during_turn()
	check(photo._prefetch_decode.get("id") == 21 and photo._prefetch_depth_request == 0, "Early work only queues forward colour")
	photo._prefetch_decode = {}
	photo._prefetched[1].result = result()
	photo._prefetched[1].decoded = true
	check(photo.navigate(1) and photo._slide_seconds == Photo.TRANSITION_SECONDS, "A single manual turn keeps the normal slide")
	check(photo._conversion_mode() == "quality" and photo._conversion_mode(true) == "progressive", "First manual turn keeps foreground quality and reserves speed for the next turn")
	photo._smart_lookahead_until_ms = 0
	check(photo._conversion_mode(true) == "quality", "A pause upgrades the speculative neighbour")
	check(photo._presentation_pending and photo.platform.calls.back() == 21, "First uncached pair starts without waiting")
	var before: int = photo.platform.calls.size()
	photo._prefetched[2] = {"id":22, "info":result().info, "result":result(), "decoded":true}
	check(photo.select_image(2, 1, 110) and is_equal_approx(photo._slide_seconds, .08), "Rapid turns shorten the slide without skipping the cue")
	check(photo._merge_until_ms > 0 and photo._merge_until_ms <= Time.get_ticks_msec() + Photo.MERGE_MAX_MS, "A missed turn never adds an entire long interval to the last photo")
	check(photo._pending_display.get("merged", false) and photo.placeholder_visible(), "A missed turn coalesces cold work behind the cover")
	photo._resume_merged_turn()
	check(photo.platform.calls.size() == before, "A superseded turn uses no inference")
	photo._prefetched[0] = {"id":23, "info":result().info, "result":result(), "decoded":true}
	check(photo._conversion_mode() == "progressive", "Smart fast turns use the quick model before queued work starts")
	check(photo.select_image(0, 1, 110) and photo._pending_display.job.id == 23, "Only the latest pending colour is retained")
	photo._merge_until_ms = 0
	photo._resume_merged_turn()
	photo._resume_merged_turn()
	check(photo.platform.calls.size() == before + 1 and photo.platform.calls.back() == 23, "Stopping submits just the final pair, exactly once")
	photo._finish_depth(23, converted(photo.depth_strength), false)
	finish(photo)
	check(photo.index == 0 and photo.layer_shown, "The final pair reaches the layer")
	var pair := converted(photo.depth_strength).merged({"model":"fast", "steady":false})
	photo._prefetched[1] = {"id":24, "info":result().info, "result":result(), "decoded":true, "depth_data":pair}
	photo._presentation_pending = true
	check(photo.select_image(1, 1, 300) and not photo.loading and photo.depth_enabled, "A ready pair bypasses coalescing")
	check(photo.platform.calls.size() == before + 1, "A prepared turn does not repeat conversion")
	photo._presentation_pending = true
	photo._prefetched[2] = {"id":25, "info":result().info, "result":result(), "decoded":true}
	check(photo.select_image(2, 1, 300) and photo._merge_until_ms == 0 and photo.platform.calls.back() == 25, "Smart starts a 300 ms recovery turn immediately after a miss")
	photo.select_image(0, 1, 550)
	check(is_equal_approx(photo._slide_seconds, .11) and photo._merge_until_ms == 0, "A moderate turn scales its slide without delaying conversion")
	photo.close_image()
	check(photo._slide_seconds == Photo.TRANSITION_SECONDS and photo._merge_until_ms == 0, "Closing resets the burst")
	photo.free()

func check_refined_layer() -> void:
	var photo := make_photo()
	var id := cold(photo, "fast")
	finish(photo)
	var initial: String = photo._layer_key
	check(photo.layer_shown and photo.platform.releases == 1 and initial.ends_with(":fast"), "Fast stereo reaches the picture layer")
	var replacement := converted(photo.depth_strength)
	replacement.merge({"model":"quality", "steady":false})
	replacement.stereo_image = stereo.duplicate()
	replacement.stereo_image.fill(Color.YELLOW)
	photo._finish_refined(id, replacement)
	tick(photo)
	check(not photo._upload.is_empty() and photo._upload.image == replacement.stereo_image, "Same-size refined pixels start a new layer upload")
	tick(photo, 12)
	check(photo.layer_shown and photo.platform.releases == 2 and photo._layer_key.ends_with(":quality"), "The layer submits the replacement exactly once")
	check(photo.video_layer.keys.back() != initial and photo.video_layer.keys.back() == photo._layer_key, "The compositor receives the new pair")
	dispose(photo)

func check_panorama(yvr: bool) -> void:
	const MAP := "xr/openxr/default_action_map"
	var previous: Variant = ProjectSettings.get_setting(MAP)
	if yvr: ProjectSettings.set_setting(MAP, "res://addons/quest_player/bin/yvr_input.tres")
	var photo := make_photo()
	ProjectSettings.set_setting(MAP, previous)
	photo.auto_depth = false
	photo._select(0); photo._process(.3)
	var payload := result()
	payload.info["panorama"] = true
	photo._prepare_display(payload, {"id":photo._request,"index":0,"serial":photo._serial})
	tick(photo, 12)
	check(photo.geometry == 3 and not photo.placeholder_visible() and photo.panel.visible, "Tagged 360 photo is presented")
	if yvr:
		check(photo._texture_full and photo._texture.get_width() == color.get_width() and not photo._hole.visible,
			"YVR 360 uses the full eye-buffer texture and leaves no layer cutout")
		check(photo.video_layer.submissions == 0 and photo.platform.bands == 0, "YVR 360 skips both layer uploads and submissions")
		photo.set_projection(0); tick(photo, 12)
		check(photo.layer_shown and photo.video_layer.submissions > 0, "Flat YVR photos still use a layer")
		var count: int = photo.video_layer.submissions
		photo.set_projection(3); tick(photo, 3)
		check(photo.video_layer.submissions == count and not photo.layer_shown and not photo._hole.visible and photo._texture_full,
			"Returning to 360 immediately retires the flat layer")
	else:
		check(photo.layer_shown and photo.video_layer.submissions > 0 and photo.platform.bands > 0,
			"Other OpenXR devices retain the native 360 layer")
	dispose(photo)

func run() -> void:
	color = Image.create(1024,1024,false,Image.FORMAT_RGBA8); color.fill(Color.RED)
	proxy = Image.create(64,64,false,Image.FORMAT_RGBA8); proxy.fill(Color.RED)
	depth = Image.create(518,518,false,Image.FORMAT_RF); depth.fill(Color(.7,0,0))
	stereo = Image.create(2048,1024,false,Image.FORMAT_RGBA8); stereo.fill(Color.GREEN)
	stereo.fill_rect(Rect2i(1024,0,1024,1024), Color.BLUE); stereo.generate_mipmaps()
	check_overlap()
	check_smart_prefetch()
	check_space_pro_burst()
	check_refined_layer()
	check_panorama(true)
	check_panorama(false)
	var photo := make_photo()
	var id := cold(photo)
	check(photo._stereo_texture == null and photo._depth_textures_pending, "Layer path keeps its existing memory-saving deferred stereo texture")
	tick(photo)
	check(photo.platform.bands == 1 and photo.platform.releases == 0, "Upload starts under the cover and spans multiple frames")
	check(photo.placeholder_visible() and photo.video_layer.submissions == 0 and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "Partial upload reveals neither flat preview nor incomplete stereo")
	photo.toggle_inspect()
	check(not photo.inspect and not photo._detail.visible, "Magnifier cannot expose the intermediate image behind the cover")
	photo.finish_transition()
	check(photo.placeholder_visible() and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "Finishing a slide cannot bypass pending presentation")
	finish(photo)
	check(photo.layer_shown and photo.video_layer.submissions == 1 and photo.platform.releases == 1, "Cover releases on successful final layer submission")
	check(photo._stereo_texture == null and photo.video_layer.keys[0].begins_with("stereo:%d:" % id), "Final stereo layer needs no duplicate full Godot stereo texture")
	# Cached colour must never make a colour layer while its own conversion is pending.
	cached(photo, 1, 21)
	check(is_instance_valid(photo._departing) and photo._departing.material_override.get_shader_parameter("layer_cut") == Vector4.ZERO, "Departing layer photo keeps its centre when the compositor is hidden")
	var departing: ShaderMaterial = photo._departing.material_override
	var previous_pair: Texture2D = departing.get_shader_parameter("stereo_texture")
	check(departing.get_shader_parameter("photo_stereo") and previous_pair != null, "Departure retains the completed stereo eyes, not a new depth warp of the colour proxy")
	check(previous_pair.get_width() <= Photo.PROXY_SIZE and previous_pair.get_height() <= Photo.PROXY_SIZE and photo._stereo_texture == null, "Departure only uploads a bounded pair and leaves full stereo textures deferred")
	var previous_pixels := previous_pair.get_image()
	check(previous_pixels.get_pixel(20,20).g > .9 and previous_pixels.get_pixel(previous_pixels.get_width()-20,20).b > .9, "Retained transition pair preserves distinct left and right eyes")
	check(not photo._hole.visible and not photo.layer_shown, "The stationary compositor hole is hidden in the same selection call")
	var bands: int = photo.platform.bands
	tick(photo, 4)
	check(not is_instance_valid(photo._departing), "Completed slide releases the departing render")
	check(photo.placeholder_visible() and photo.platform.bands == bands and not photo.layer_shown, "Cached 3D page remains glass, with no interim colour upload")
	photo._finish_depth(id, converted(photo.depth_strength), false)
	check(photo.placeholder_visible() and photo._display_depth_data.is_empty(), "Previous photo's late conversion cannot uncover this page")
	photo.set_depth_strength(.75)
	photo._finish_depth(21, converted(1.0), false)
	tick(photo)
	check(photo.placeholder_visible() and photo.platform.bands == bands, "Obsolete strength remains covered and triggers current-strength work")
	photo._finish_depth(21, converted(.75), false)
	finish(photo)
	check(photo._layer_key.begins_with("stereo:21:0.750:"), "Only the selected strength reaches the display")
	# Cancelling during upload discards that upload and all callbacks belonging to it.
	cached(photo, 2, 22); photo._finish_depth(22, converted(.75), false); tick(photo)
	cached(photo, 0, 23); photo._finish_depth(22, converted(.75), false)
	check(photo.placeholder_visible() and photo._display_request == 23 and photo._upload.is_empty(), "Rapid turn cancels the old upload without revealing the next colour")
	photo._finish_depth(23, converted(.75), false); tick(photo)
	photo.close_image(); photo._finish_depth(23, converted(.75), false)
	check(not photo._presentation_pending and photo._upload.is_empty() and not photo.placeholder_visible() and not photo.panel.visible, "Close rejects late completion and releases the cover")
	photo.free()
	photo = make_photo(); id = cold(photo); tick(photo)
	photo._select(1); tick(photo); photo._select(0)
	check(photo.placeholder_visible() and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "Cancelling a turn back to an unfinished current photo preserves its cover")
	finish(photo); check(photo._layer_key.begins_with("stereo:%d:" % id), "Restored selection finishes its own upload")
	dispose(photo)
	# Any layer failure falls back to complete shader textures, rather than retrying forever.
	for failure in ["create", "acquire", "copy", "release", "show"]:
		photo = make_photo(); photo.platform.failure = failure; cold(photo); finish(photo)
		check(photo._presentation_layer_failed and photo._stereo_texture != null and photo.material.get_shader_parameter("photo_stereo"), "%s failure reveals the complete shader stereo pair" % failure)
		dispose(photo)
	photo = make_photo(false); cold(photo); finish(photo)
	check(photo._stereo_texture != null and photo.material.get_shader_parameter("photo_stereo"), "Devices without layers reveal only their completed shader pair")
	dispose(photo)
	# Conversion failure leaves a usable original, and ordinary 2D keeps its instant cache path.
	photo = make_photo(); cached(photo, 0, 24); photo._finish_depth(24, {}, false); finish(photo)
	check(photo.depth_error == "3D unavailable" and not photo.depth_enabled, "Conversion failure resolves the cover to the original image")
	photo.auto_depth = false; cached(photo, 1, 25)
	check(not photo.placeholder_visible() and not photo._presentation_pending and not photo._transition_active, "2D cache hits still display instantly")
	dispose(photo)
	photo = make_photo(); cached(photo, 0, 27); photo.set_depth(false); finish(photo)
	photo._finish_depth(27, converted(photo.depth_strength), false); tick(photo)
	check(not photo.depth_enabled and not photo.placeholder_visible() and photo._layer_key == "color:27", "Disabling conversion reveals the requested 2D view and rejects late 3D activation")
	dispose(photo)
	# The spatial worker prepares while covered; it must not expose the static intermediate pair.
	photo = make_photo(); photo.spatial_preferred = true; cold(photo); tick(photo)
	check(photo.spatial_requested and photo.placeholder_visible() and not photo._spatial.visible, "Spatial preparation begins under flowing glass")
	check(photo.platform.bands == 0, "Spatial selection skips the unused static stereo upload")
	var deadline := Time.get_ticks_msec() + 10000
	while not photo._spatial.prepared and Time.get_ticks_msec() < deadline: await create_timer(.01).timeout
	check(photo._spatial.prepared and not photo._spatial.visible and photo.placeholder_visible(), "Prepared spatial mesh remains hidden until presentation commits")
	tick(photo)
	check(photo._spatial.visible and not photo.placeholder_visible() and photo.material.get_shader_parameter("spatial_hidden"), "Spatial mesh and flat-photo hiding commit together")
	dispose(photo)
	# Native stereo also stays covered while waiting for spatial depth; failure reveals native stereo.
	photo = make_photo(); photo.spatial_preferred = true; photo._request = 28
	var native := result(); native.info["native_stereo"] = true
	photo._show_placeholder(0, native.info)
	photo._prepare_display(native, {"id":28,"index":0,"serial":photo._serial})
	tick(photo, 4)
	check(photo.spatial_requested and photo._spatial_waiting and photo.placeholder_visible() and photo.platform.bands == 0, "Native spatial selection waits under glass without showing its static pair")
	photo._on_spatial_depth(28, JSON.stringify({"state":"error","scene_token":photo.platform.scene_token}))
	finish(photo)
	check(not photo.spatial_requested and not photo.spatial_error.is_empty() and photo.stereo_sbs and photo.layer_shown, "Failed spatial preparation falls back to the native stereo renderer without hanging")
	dispose(photo)
	# Gallery visibility refresh must not discard a pending selected photo's glass cover.
	photo = make_photo(); cached(photo, 0, 26)
	photo.gallery.mode = photo.Gallery.Layout.WALL; photo.gallery.focus = 0; photo.gallery.progress = 1.0
	photo._placeholder.visible = false # The expanding card owned the glass until the focus animation ended.
	photo.finish_transition(); photo.gallery._refresh_visibility()
	check(photo.placeholder_visible() and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "Expanded gallery keeps the cover through visibility and pose refresh")
	dispose(photo)
	print("Photo presentation: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

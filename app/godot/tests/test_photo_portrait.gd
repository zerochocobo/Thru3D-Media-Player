extends SceneTree
const Photo := preload("res://scripts/photo_display.gd")
const Main := preload("res://scripts/main.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo_portrait_%d" % Time.get_ticks_usec()

class SupportedDisplay extends XrDisplay:
	var mode_calls: Array[bool] = []
	func supports_passthrough() -> bool: return true
	func set_passthrough(enabled: bool) -> bool:
		mode_calls.append(enabled)
		return super.set_passthrough(enabled)

class Host extends RefCounted:
	var requests := []
	var cancelled := []
	var depth_requests := []
	var fail_depth := false
	var next_id := 1
	func prepare_photo_portrait(id: int, token: int, strength: float) -> bool:
		requests.append({"id":id,"token":token,"strength":strength}); return true
	func cancel_photo_portrait(token: int) -> void: cancelled.append(token)
	func cancel_photo(_id: int) -> void: pass
	func release_photo(_id: int) -> void: pass
	func prepare_photo_3d(id: int,strength: float) -> bool:
		depth_requests.append({"id":id,"strength":strength}); return not fail_depth
	func open_photo(_uri: String) -> int:
		next_id += 1; return next_id

class CacheHost extends Host:
	func preload_photo(_uri: String) -> int: return 0
	func preload_reading_photo(_uri: String) -> int: return 0
	func activate_photo(_id: int) -> bool: return true

class TurnHost extends Host:
	func prepare_photo_3d_rotated(id: int, strength: float, rotation: int) -> bool:
		depth_requests.append({"id":id,"strength":strength,"rotation":rotation}); return true
	func prepare_photo_portrait_rotated(id: int, token: int, strength: float, rotation: int) -> bool:
		requests.append({"id":id,"token":token,"strength":strength,"rotation":rotation}); return true

class SplatHost extends Host:
	var detail_runs := 0
	func photo_splat_detail(_path: String, _rgb: PackedByteArray, _width: int, _height: int) -> PackedByteArray:
		detail_runs += 1
		return PackedByteArray()
	var scene_token := 0
	var saved := PackedByteArray()
	func save_photo_splat(bytes: PackedByteArray) -> bool:
		saved = bytes
		return true
	func prepare_photo_scene_depth(_id: int, token: int) -> bool:
		scene_token = token
		return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var app := Main.new(); app.display = SupportedDisplay.new(); app.settings_path = folder.path_join("app.cfg"); root.add_child(app); app.set_process(false)
	app.settings.set_value("alpha", "keep_background", false)
	app.recent_menu.dismiss(); app.photo_active = true; app.player_menu = app.photo_menu
	app._update_background() # as opening a photo does: ends the flat-screen cinema presentation
	app.photo.history_enabled = false; app.photo.mode_memory = Memory.new(folder.path_join("modes"))
	var photo: Node3D = app.photo; var host := Host.new(); photo.platform = host
	check(photo.portrait_model.site_order().is_empty(), "No download sites in the public source")
	var global_sites := [["a.example.invalid",443,true,"/models/"],["b.example.invalid",443,true,"/models/"]]
	var cn_sites := [["cn.example.invalid",80,false,"/models/"]] + global_sites
	photo.portrait_model.world_sites = global_sites
	photo.portrait_model.mainland_sites = cn_sites.slice(0, 1)
	var image := Image.create(160,100,false,Image.FORMAT_RGBA8); image.fill(Color.WHITE)
	var source := folder.path_join("source.png"); image.save_png(source)
	photo.queue.assign([{"uri":"file://"+ProjectSettings.globalize_path(source),"title":"source.png"},{"uri":"file://second.png","title":"second.png"}])
	photo.auto_depth = false
	var pair := Image.create(320,100,false,Image.FORMAT_RGBA8); pair.fill(Color.WHITE)
	var near := Image.create(518,518,false,Image.FORMAT_RF); near.fill(Color(0.8,0,0))
	var depth_data := {"image":near,"rect":Vector4(0,0,1,1),"stereo_image":pair,"strength":1.0}
	photo._accept({"image":image,"thumbnail":image,"info":{}}, {"id":1,"index":0})
	photo.finish_transition(); photo.set_layout_mode(2); photo.gallery._process(0.01)
	check(not photo.can_portrait(), "Unselected wall overview cannot start a multi-photo portrait effect")
	photo.gallery.activate(0)
	# Wall layouts keep only previews (6f1b985b): selecting reloads the full photo; deliver it.
	photo._accept({"image":image,"thumbnail":image,"info":{}}, {"id":1,"index":0}); photo.finish_transition()
	photo.gallery._process(1)
	check(photo.can_portrait() and not photo.depth_requested, "A selected ordinary photo can enter portrait without manually enabling 3D")
	app.photo_menu.toggle()
	var button: Dictionary = app.photo_menu._buttons.filter(func(b):return b.target == app.photo_menu.PHOTO_PORTRAIT)[0]
	check(button.enabled, "The photo portrait control is available before any 3D conversion")
	app.video_menu._state = {"has_video":true,"geometry":1,"alpha_requested":false}
	app.video_menu._draw()
	var video_button: Dictionary = app.video_menu._buttons.filter(func(b):return b.target == 104)[0]
	check(button.rect == video_button.rect and button.base_color == video_button.base_color and button.node.get_child(1).material_override.albedo_texture == video_button.node.get_child(1).material_override.albedo_texture, "Photo/video portrait controls share their position, size, surface and icon")
	app.photo_menu.dismiss()
	# Entering/leaving passthrough may move the whole XR origin (e.g. the terrace seat).
	# The photograph and the other slots must move by exactly the same transform.
	var old_rig: Transform3D = app.xr_origin.global_transform
	var old_curve: float = photo.screen_curve; var old_pose: Transform3D = photo.global_transform * photo.flat_pose
	var poses := {}
	for index in photo.gallery.cards: poses[index] = photo.gallery.cards[index].pose
	app._on_photo_action("photo_portrait")
	check(photo.depth_requested and photo.auto_depth and host.depth_requests.size() == 1 and host.requests.is_empty(), "One click enables 3D and waits for its colour pair before requesting a matte")
	photo._finish_depth(1,depth_data,false)
	check(photo.portrait_requested and not photo.portrait_enabled and host.requests.size() == 1, "Portrait is an explicit pending request until its own matching mask arrives")
	photo.gallery._process(0.1)
	check(photo.panel.visible and not photo.gallery.visible and photo.screen_curve == 0, "Portrait temporarily presents one flat photo and hides surrounding cards")
	check(photo.snapshot().can_previous and photo.snapshot().can_next and not photo.gallery.change_batch(1), "Portrait allows image navigation while overview batch gestures remain blocked")
	check(not photo.select_image(0) and photo.portrait_requested, "Selecting the already displayed menu image keeps the portrait intact")
	check(not photo._select(-1) and photo.portrait_requested, "An invalid selection cannot cancel the portrait")
	photo.toggle_inspect(); check(not photo.inspect, "Portrait cannot open a second magnifier")
	app.photo_menu.toggle()
	var disabled := [app.photo_menu.PHOTO_LAYOUT,app.photo_menu.MODE]
	check(app.photo_menu._buttons.filter(func(button):return button.target in disabled).all(func(button):return not button.enabled), "Menus keep incompatible layout and source-mode changes disabled during portrait")
	check(app.photo_menu._buttons.filter(func(button):return button.target in [app.photo_menu.PHOTO_NEXT,app.photo_menu.PHOTO_PREVIOUS]).all(func(button):return button.enabled), "Previous and next image controls remain enabled during portrait preparation")
	check(app.photo_menu._buttons.any(func(button): return button.target == app.photo_menu.PHOTO_PORTRAIT and button.enabled), "The portrait button always remains available as an exit")
	app._save_photo_adjustments()
	check(is_equal_approx(float(app.settings.get_value("photo_screen","curve_degrees")),old_curve) and app.settings.get_value("photo_screen","layout") == 2, "Temporary flat portrait view never overwrites saved curve or layout")
	var mask := Image.create(320,100,false,Image.FORMAT_R8); mask.fill(Color.WHITE)
	var path := folder.path_join("mask.r8"); FileAccess.open(path,FileAccess.WRITE).store_buffer(mask.get_data())
	var payload := {"state":"ready","token":photo._portrait_epoch,"path":path,"width":320,"height":100,"format":"r8_sbs","strategy":"video_soft_shift_gpu","strength":1.0}
	var silhouette := Image.create(160,100,false,Image.FORMAT_RGBA8)
	silhouette.fill(Color.BLACK)
	silhouette.fill_rect(Rect2i(45,10,70,80),Color.WHITE)
	payload["source_mask"] = folder.path_join("original.t3di")
	check(preload("res://scripts/raw_image.gd").write(silhouette, payload.source_mask), "Write the unwarped person matte")
	photo._on_portrait(2,JSON.stringify(payload)); check(photo._portrait_next.is_empty(), "Wrong source cannot supply a portrait mask")
	var stale := payload.duplicate(); stale.token -= 1
	photo._on_portrait(1,JSON.stringify(stale)); check(photo._portrait_next.is_empty(), "Old toggle results never enable a new portrait request")
	photo._on_portrait(1,JSON.stringify(payload))
	var deadline := Time.get_ticks_msec()+4000
	while not photo.portrait_enabled and Time.get_ticks_msec()<deadline: await create_timer(0.01).timeout
	check(photo.portrait_enabled and photo._portrait_texture.get_width() == 320, "Matching bounded per-eye matte enables transparent 3D photo rendering")
	check(photo.material.get_shader_parameter("portrait_enabled") and photo.material.get_shader_parameter("photo_stereo"), "Portrait preserves the original generated stereo colour")
	app.photo_menu.refresh()
	var menu = app.photo_menu
	var tr_text := preload("res://scripts/i18n.gd")
	check(menu._buttons.any(func(b):return b.target == menu.PHOTO_SPLAT and b.enabled) and menu._tips[menu.PHOTO_SPLAT] == tr_text.t("Create a 3D portrait without the background"), "An offline host can still convert the cutout")
	photo.platform = SplatHost.new()
	menu.refresh()
	check(menu._buttons.any(func(b):return b.target == menu.PHOTO_SPLAT_DETAIL and b.enabled) and not menu._buttons.any(func(b):return b.target == menu.PHOTO_SPLAT), "Cutout offers just the portrait conversion")
	check(menu._tips[menu.PHOTO_SPLAT_DETAIL].contains(tr_text.t("Create a 3D portrait without the background")), "Portrait cutout describes the transparent result")
	menu._activate(menu.PHOTO_SPLAT_DETAIL)
	check(menu._confirm_detail and menu.navigate_back() and not menu._confirm_detail and not photo.portrait_splat.requested, "Back dismisses a pending download")
	photo.platform = host
	menu.refresh()
	photo.portrait_splat.budget = 8000
	app.photo_menu._activate(app.photo_menu.PHOTO_SPLAT)
	photo.portrait_splat.tick(photo)
	check(photo.portrait_splat.requested and photo.portrait_splat._mask_path == payload.source_mask, "Existing portrait only reuses its own source mask")
	app._on_photo_action("photo_splat")
	while photo.portrait_splat.worker and Time.get_ticks_msec()<deadline: await create_timer(.01).timeout
	check(not app.model_viewer.active and photo.portrait_enabled and not photo.portrait_splat.worker, "Cancelling a conversion leaves the photo active")
	app.photo_menu.refresh_values(); app.photo_menu._toggle_depth_slider()
	check(app.photo_menu._can_depth() and app.photo_menu._buttons.any(func(b):return b.target == app.photo_menu.DEPTH and b.enabled), "The normal 3D slider remains usable inside portrait")
	var back: Dictionary = app.photo_menu._buttons.filter(func(b):return b.target == app.photo_menu.PHOTO_RETURN)[0]
	check(back.enabled and back.rect.end.x < 0, "Return stays on the left and remains accessible while adjusting 3D")
	var slider_origin: Vector3 = app.photo_menu.to_global(Vector3(app.photo_menu._depth_x(), app.photo_menu._depth_span().x + 0.015, 0.2))
	var slider_hit: Dictionary = app.photo_menu.ray_hit(slider_origin,-app.photo_menu.global_basis.z)
	check(slider_hit.get("target") == app.photo_menu.DEPTH, "The depth track wins its ray area without competing with the left-side return button")
	app.photo_menu._depth_hand = "right_hand"
	var knob: MeshInstance3D = app.photo_menu._depth_knob
	var shown_pair: ImageTexture = photo._stereo_texture
	var shown_mask: ImageTexture = photo._portrait_texture
	check(photo.set_depth_strength(1.25), "Portrait accepts live 3D adjustment")
	var obsolete := payload.duplicate(); obsolete.token = photo._portrait_epoch; obsolete.strength = 1.25
	check(photo.set_depth_strength(1.5), "A rapid second adjustment supersedes the first")
	photo._on_portrait(1,JSON.stringify(obsolete))
	check(photo._portrait_next.is_empty(), "The superseded strength cannot supply a late mask")
	var stale_depth := depth_data.duplicate(); stale_depth.strength = 1.25
	photo._finish_depth(1,stale_depth,false)
	check(photo._stereo_texture == shown_pair and photo._portrait_texture == shown_mask and photo.portrait_enabled, "Intermediate colour keeps the complete visible portrait unchanged")
	var latest := depth_data.duplicate(); latest.strength = 1.5
	latest.stereo_image = pair.duplicate(); latest.stereo_image.fill(Color.RED)
	photo._finish_depth(1,latest,false)
	app.photo_menu.refresh_values()
	check(photo._stereo_texture == shown_pair and photo._portrait_texture == shown_mask and float(photo.snapshot().render_strength) == 1.0, "The new colour waits for its corresponding matte instead of exposing misaligned edges")
	check(app.photo_menu._depth_hand == "right_hand" and app.photo_menu._depth_knob == knob and app.photo_menu._depth_label.text == "150%", "Async conversion cannot replace the slider or interrupt the captured hand")
	var replacement := payload.duplicate(); replacement.token = photo._portrait_epoch; replacement.strength = 1.5
	photo._on_portrait(1,JSON.stringify(replacement))
	deadline = Time.get_ticks_msec()+4000
	while not is_equal_approx(photo._portrait_strength,1.5) and Time.get_ticks_msec()<deadline: await create_timer(0.01).timeout
	app.photo_menu.refresh_values()
	check(photo.portrait_enabled and photo._stereo_texture != shown_pair and photo._portrait_texture != shown_mask and float(photo.snapshot().render_strength) == 1.5, "The newest colour and matte replace the old pair in the same frame")
	check(app.photo_menu._depth_hand == "right_hand" and app.photo_menu._depth_knob == knob, "Matte completion preserves the active slider")
	app.photo_menu._finish_depth_drag()
	var warm_requests := host.requests.size()
	app._on_photo_action("photo_return")
	var relocation: Transform3D = app.xr_origin.global_transform * old_rig.affine_inverse()
	var restored: Transform3D = photo.global_transform * photo.flat_pose
	check(not photo.portrait_requested and is_equal_approx(photo.screen_curve,old_curve) and restored.is_equal_approx(relocation * old_pose), "Back restores the prior 3D photo shape and placement relative to the viewer")
	photo.gallery._process(0.01)
	for index in poses: check(photo.gallery.cards[index].pose.is_equal_approx(relocation * poses[index]), "Surrounding photographs retain their exact original slots relative to the viewer")
	check(photo.set_portrait(true) and photo.portrait_enabled and host.requests.size() == warm_requests, "Reopening the same portrait reuses its mask without another inference")
	check(photo.set_depth_strength(0) and photo.depth_requested and photo.portrait_requested, "Zero strength keeps the cutout active with no disparity")
	var zero := depth_data.duplicate(); zero.strength = 0.0
	photo._finish_depth(1,zero,false)
	var zero_payload := payload.duplicate(); zero_payload.token = photo._portrait_epoch; zero_payload.strength = 0.0
	photo._on_portrait(1,JSON.stringify(zero_payload))
	deadline = Time.get_ticks_msec()+4000
	while not is_equal_approx(photo._portrait_strength,0) and Time.get_ticks_msec()<deadline: await create_timer(0.01).timeout
	check(photo.portrait_enabled and float(photo.snapshot().render_strength) == 0.0, "The zero-disparity colour/matte pair also commits together")
	app.display.mode_calls.clear()
	photo.select_image(1)
	check(app.display.applied_passthrough and app._person_passthrough() and not app.display.mode_calls.has(false), "Navigation keeps the room visible through every synchronous photo change callback")
	check(not photo.portrait_requested and not photo.portrait_enabled and photo.auto_portrait and photo.pending_index == 1, "Menu image selection clears the source mask and preserves portrait continuation")
	photo.gallery._process(0.1)
	check(not photo.gallery.visible and photo.portrait_presentation_active(), "Navigation never restores the surrounding gallery or its selection rims")
	check(is_instance_valid(photo._departing) and photo._departing.material_override.get_shader_parameter("portrait_enabled"), "Departure snapshots the old cutout before its mask is cleared")
	check(photo._placeholder_material.get_shader_parameter("portrait_loading"), "Portrait navigation uses the compact transparent loading indicator")
	photo._on_portrait(1,JSON.stringify(payload)); check(not photo.portrait_enabled, "Late completion after image change cannot cut out the next photo")
	var new_id: int = photo._request
	photo._accept({"image":image,"thumbnail":image,"info":{},"depth_data":zero},{"id":new_id,"index":1})
	check(app.display.applied_passthrough and not app.display.mode_calls.has(false), "Accepting next colour does not restore the photo backdrop before its matte")
	check(photo._presentation_pending and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "A decoded next photo stays concealed until the new matte completes")
	photo.finish_transition(); photo.gallery._process(1); photo._maybe_start_portrait()
	check(photo.portrait_requested and not photo.portrait_enabled and photo.depth_strength == 0.0 and host.requests.back().id == new_id, "The next focused wall photo automatically requests its own portrait and preserves zero disparity")
	check(photo._portrait_texture == null and photo._portrait_mask.is_empty(), "The next source starts without the departing photo's matte")
	photo._on_portrait(1,JSON.stringify(payload))
	var next_payload := zero_payload.duplicate(); next_payload.token = photo._portrait_epoch
	var next_stale := next_payload.duplicate(); next_stale.token -= 1
	photo._on_portrait(new_id,JSON.stringify(next_stale))
	check(photo._portrait_next.is_empty(), "Neither the old source nor an old generation can supply the new photo's matte")
	photo._on_portrait(new_id,JSON.stringify(next_payload))
	deadline = Time.get_ticks_msec()+4000
	while not photo.portrait_enabled and Time.get_ticks_msec()<deadline: await create_timer(0.01).timeout
	check(photo.portrait_enabled and host.requests.back().id == new_id, "The next photo becomes transparent after its own matching matte arrives")
	check(app.display.applied_passthrough and not app.display.mode_calls.has(false), "The complete cutout appears without toggling the room off and back on")
	app.photo_menu._toggle_depth_slider(); app.photo_menu.refresh_values()
	var next_button: Dictionary = app.photo_menu._buttons.filter(func(b):return b.target == app.photo_menu.PHOTO_NEXT)[0]
	var ray_origin: Vector3 = next_button.node.global_position + next_button.node.global_basis.z
	app.photo_menu.press_pointer("right_hand",ray_origin,-app.photo_menu.global_basis.z,true)
	app.photo_menu.release_pointer("right_hand",ray_origin,-app.photo_menu.global_basis.z,true)
	check(photo.loading and photo.pending_index == 0 and photo.auto_portrait, "The enabled next-image ray button switches directly from a finished portrait and wraps the album")
	check(photo.navigate(1) and photo.pending_index == 1 and photo.navigate(-1) and photo.pending_index == 0, "Rapid next/previous requests follow the pending image while retaining portrait continuation")
	new_id = photo._request
	photo._on_portrait(2,JSON.stringify(next_payload))
	photo._accept({"image":image,"thumbnail":image,"info":{},"depth_data":zero},{"id":new_id,"index":0})
	photo.finish_transition(); photo.gallery._process(1); photo._maybe_start_portrait()
	check(photo.portrait_requested and host.requests.back().id == new_id, "Only the final rapidly selected photo starts a new portrait inference")
	photo._on_portrait(new_id,JSON.stringify({"state":"error","error":"PHOTO_NO_PERSON","token":photo._portrait_epoch}))
	var failed_requests := host.requests.size()
	photo._maybe_start_portrait(); photo._maybe_start_portrait()
	check(not photo.portrait_requested and photo.auto_portrait and photo.portrait_error == "No person detected" and host.requests.size() == failed_requests, "A photo with no person remains readable without retrying and preserves continuation for later photos")
	check(app.display.applied_passthrough and app._person_passthrough(), "A no-person image keeps the album's chosen room background")
	check(photo.navigate(1), "A no-person result does not block navigation")
	new_id = photo._request
	photo._accept({"image":image,"thumbnail":image,"info":{"native_stereo":true,"stereo_sbs":true}},{"id":new_id,"index":1})
	photo.finish_transition(); photo.gallery._process(1); photo._maybe_start_portrait()
	check(not photo.portrait_presentation_active() and photo.auto_portrait and host.requests.size() == failed_requests, "An incompatible native stereo source restores the ordinary presentation without forgetting the album choice")
	check(photo.navigate(-1), "Previous image remains available from an incompatible source")
	new_id = photo._request
	photo._accept({"image":image,"thumbnail":image,"info":{},"depth_data":zero},{"id":new_id,"index":0})
	photo.finish_transition(); photo.gallery._process(1); photo._maybe_start_portrait()
	check(photo.portrait_requested and host.requests.back().id == new_id, "Returning to a compatible photo automatically resumes portrait after no-person and incompatible photos")
	photo.set_portrait(false)
	check(not app.display.applied_passthrough and not app._person_passthrough(), "Explicitly leaving portrait restores the photo backdrop")
	check(photo.navigate(1), "Explicitly exiting portrait still allows image navigation")
	new_id = photo._request
	photo._accept({"image":image,"thumbnail":image,"info":{},"depth_data":zero},{"id":new_id,"index":1})
	photo.finish_transition(); photo.gallery._process(1); photo._maybe_start_portrait()
	check(not photo.auto_portrait and not photo.portrait_requested, "An explicit exit prevents the next photo from automatically enabling portrait")
	photo.set_layout_mode(0); photo.set_portrait(true)
	check(photo.navigate(-1) and photo.loading, "Single-photo layout also permits navigation during portrait preparation")
	photo.set_portrait(false) # The request is already suspended for navigation; this still cancels the choice.
	check(not app.display.applied_passthrough and not app._person_passthrough(), "Explicit exit during loading updates the background immediately without waiting for IO")
	check(not photo.portrait_presentation_active() and not photo._placeholder_material.get_shader_parameter("portrait_loading"), "Explicit exit during loading restores the ordinary presentation immediately")
	new_id = photo._request
	photo._accept({"image":image,"thumbnail":image,"info":{},"depth_data":zero},{"id":new_id,"index":0})
	photo.finish_transition(); photo._maybe_start_portrait()
	check(not photo.portrait_requested and not photo.auto_portrait, "Turning portrait off during loading prevents delayed automatic activation")
	photo.set_portrait(true); photo.close_image()
	check(not photo.auto_portrait and not photo._portrait_auto_due and not photo.portrait_requested, "Closing the album clears automatic portrait continuation")
	var pending := Photo.new(); root.add_child(pending); pending.platform = host; pending.history_enabled = false
	pending.mode_memory = Memory.new(folder.path_join("pending-modes")); pending.auto_depth = false
	pending.queue.assign([{"uri":"file://"+ProjectSettings.globalize_path(source),"title":"source.png"}])
	pending._accept({"image":image,"thumbnail":image,"info":{}},{"id":99,"index":0}); pending.finish_transition()
	check(pending.set_portrait(true) and pending.depth_requested and not pending.portrait_enabled, "3D preparation can precede the initial portrait matte")
	var cancelled_epoch: int = pending._portrait_epoch
	pending.set_portrait(false); pending._finish_depth(99,depth_data,false)
	var cancelled_payload := payload.duplicate(); cancelled_payload.token = cancelled_epoch
	pending._on_portrait(99,JSON.stringify(cancelled_payload))
	check(not pending.portrait_requested and not pending.portrait_enabled and pending._portrait_next.is_empty(), "Exiting during initial 3D preparation prevents late portrait activation")
	pending.set_depth(false); pending._display_depth_data = {}; pending._depth_texture = null; pending._stereo_texture = null
	host.fail_depth = true
	check(not pending.set_portrait(true) and not pending.portrait_requested and pending.portrait_error == "3D unavailable", "Unavailable 3D returns to the photo instead of leaving portrait stuck preparing")
	host.fail_depth = false; pending.free()
	for layout in [0, 1, 2, 3, 4]:
		var switching := Photo.new(); switching.history_enabled = false; switching.platform = CacheHost.new()
		switching.mode_memory = Memory.new(folder.path_join("layout-%d" % layout))
		root.add_child(switching); switching.set_process(false); switching.gallery.set_process(false)
		switching.queue.assign([{"uri":"file://"+ProjectSettings.globalize_path(source),"title":"one"},{"uri":"file://"+ProjectSettings.globalize_path(source),"title":"two"}])
		switching._accept({"image":image,"info":{},"depth_data":depth_data},{"id":90,"index":0}); switching.finish_transition()
		switching.gallery.set_mode(layout)
		if layout in [2, 3]: switching.gallery.focus = 0; switching.gallery.progress = 1.0
		switching._portrait_texture = ImageTexture.create_from_image(mask); switching._portrait_strength = switching.depth_strength
		check(switching.set_portrait(true) and switching.portrait_enabled, "Layout %d begins with a complete portrait" % layout)
		var fixed: Transform3D = switching.flat_pose
		check(switching.select_image(1), "Layout %d allows direct portrait navigation" % layout)
		switching.gallery._process(0.2); switching.finish_transition()
		check(not switching.gallery.visible and switching.flat_pose.is_equal_approx(fixed), "Layout %d retains an isolated, stationary presentation during loading" % layout)
		check(switching.gallery.ray_hit(Vector3(0, 1.6, 0), Vector3.FORWARD).is_empty(), "Layout %d prevents interaction with hidden gallery cards while switching" % layout)
		if layout in [2, 3]: check(switching._texture == null and switching._display_depth_data.is_empty(), "Layout %d releases the old full source before loading its replacement" % layout)
		check(switching.select_image(0) and switching.portrait_presentation_active(), "Layout %d keeps a rapid return isolated" % layout)
		if switching._cache_supported():
			check(not switching.loading, "Layout %d restores the current source directly from cache" % layout)
		else:
			switching._accept({"image":image,"info":{},"depth_data":depth_data},{"id":switching._request,"index":0}); switching.finish_transition()
		check(switching._presentation_pending, "Layout %d covers the returned colour until its matte is ready" % layout)
		switching._maybe_start_portrait()
		check(switching.portrait_requested, "Layout %d automatically resumes portrait after a rapid return" % layout)
		switching.set_portrait(false); switching.gallery._process(0.2)
		check(switching.gallery.mode == layout and not switching.portrait_presentation_active(), "Layout %d restores its original presentation on explicit exit" % layout)
		switching.free()
	# The cutout switches 2D to 3D on. With the spatial view preferred, that view then follows every picture:
	# it must hand over to the cutout, not lock its button until the picture is opened again.
	for turned in [0, 90]:
		var space := Photo.new(); space.history_enabled = false; var space_host := TurnHost.new(); space.platform = space_host
		space.mode_memory = Memory.new(folder.path_join("space-%d" % turned))
		root.add_child(space); space.set_process(false); space.gallery.set_process(false)
		space.auto_depth = false; space.spatial_preferred = true; space.depth_strength = 1.0; space.set_screen_curve(30)
		var space_uri := "file://"+ProjectSettings.globalize_path(source)
		space.queue.assign([{"uri":space_uri,"title":"one"},{"uri":space_uri+"?2","title":"two"},{"uri":space_uri+"?3","title":"three"}])
		space._accept({"image":image,"info":{},"depth_data":depth_data},{"id":70,"index":0}); space.finish_transition()
		check(space.set_portrait(true) and space.portrait_requested, "A flat photo enters portrait while the spatial view is preferred")
		space.set_portrait(false); space._maybe_start_spatial()
		check(space.spatial_requested and space.snapshot().portrait_available, "The spatial view that follows a cutout keeps the portrait button available")
		if turned != 0: space._image_rotations[space_uri+"?2"] = float(turned)
		check(space.select_image(1), "The next photo can be chosen from the spatial view")
		space._accept({"image":image,"info":{},"depth_data":depth_data},{"id":space._request,"index":1}); space.finish_transition(); space._maybe_start_spatial()
		check(space.spatial_requested and space.snapshot().portrait_available, "The next photo's portrait button is available too")
		var asked := space_host.requests.size()
		check(space.set_portrait(true) and space.portrait_requested and not space.spatial_requested and space.spatial_preferred, "Portrait takes over from the spatial view without forgetting that choice")
		if turned != 0:
			check(space_host.requests.size() == asked and space_host.depth_requests.back().rotation == turned, "A turned photo first gets a pair of its own direction")
			var turned_depth := depth_data.duplicate(); turned_depth["rotation"] = turned
			space._finish_depth(space._display_request, turned_depth, false)
		check(space_host.requests.size() == asked+1 and space_host.requests.back().rotation == turned, "Its mask is requested from the finished pair")
		check(space.screen_curve == 0 and not space.can_spatial(), "The cutout is flat and the spatial view stays away")
		space.set_portrait(false); check(is_equal_approx(space.screen_curve, 30), "Leaving restores the screen's own curve, not the spatial view's flat one")
		if turned == 0:
			space._maybe_start_spatial(); check(space.spatial_requested, "The spatial view returns after the cutout")
			space.select_image(2); space._accept({"image":image,"info":{"native_stereo":true,"stereo_sbs":true}},{"id":space._request,"index":2}); space.finish_transition()
			check(not space.snapshot().portrait_available, "A native stereo photo still has no portrait")
		space.free()
	for bad in [{"width":8194},{"width":319},{"format":"rgba"},{"strength":3},{"height":5000}]:
		var invalid := payload.duplicate(); invalid.merge(bad,true)
		check(Photo._read_portrait(invalid).is_empty(), "Malformed mask metadata is rejected")
	FileAccess.open(path,FileAccess.WRITE).store_8(0)
	check(Photo._read_portrait(payload).is_empty(), "Truncated mask payload cannot become a texture")
	photo.close_image()
	photo.set_layout_mode(0)
	var single := SplatHost.new()
	photo.platform = single
	photo.auto_depth = false
	photo.depth_strength = 1.0
	photo.screen_rotation = 0
	photo.queue.assign([{"uri":"file://"+ProjectSettings.globalize_path(source),"title":"source.png"}])
	photo._accept({"image":image,"thumbnail":image,"info":{}}, {"id":19,"index":0})
	photo.finish_transition()
	var download = photo.portrait_model
	download.directory = folder.path_join("portrait_models")
	var detail_id: int = app.photo_menu.PHOTO_SPLAT_DETAIL
	check(download.BYTES > 0 and download.BYTES <= 150000000 and download.SHA.length()==64, "The download is pinned and fits the 150 MB budget")
	check(download.site_order().back()[3] == "/models/" and download.state() == "", "A clean install has no extra model")
	var hub: Array = download.HUB.map(func(site): return [site[0], site[1], site[2], str(site[3]) + "DAViD_Depth_MNN/resolve/main/", true])
	var cn_hub: Array = download.HUB_MAINLAND.map(func(site): return [site[0], site[1], site[2], str(site[3]) + "DAViD_Depth_MNN/resolve/main/", true])
	for locale in ["zh-Hans-CN", "zh_CN", "en_CN", "zh", "zh-Hans"]:
		check(download.model_sites(locale, "standard") == cn_hub + cn_sites, locale + " asks the hub's mainland mirror, then the mainland CDN, then R2")
	for locale in ["zh-Hant", "zh_TW", "zh_HK", "zh-MO", "zh-Hans-SG", "en_US", "ja_JP"]:
		check(download.model_sites(locale, "standard") == hub + global_sites, locale + " asks the hub, then R2 only")
	check(download.model_sites("en_US", "pico_cn_store") == cn_hub + cn_sites, "PICO China builds stay on the mainland even in English")
	check(download.site_order() == download.model_sites(OS.get_locale(), preload("res://scripts/distribution_channel.gd").current()), "Resolve device region when starting a transfer")
	app.photo_menu.refresh()
	var conversions: Array = menu._buttons.filter(func(b): return b.target in [detail_id, menu.PHOTO_SPLAT])
	check(conversions.size() == 2 and conversions.all(func(b): return b.node.get_child(0).text.is_empty()), "Conversion buttons stay icon-only")
	check(menu._tips[menu.PHOTO_SPLAT] == tr_text.t("Turn the whole photo into a 3D model without a download"), "Scene tooltip clarifies local conversion")
	check(menu._tips[detail_id].contains("115 MB") and menu._tips[detail_id].contains(tr_text.t("Create a 3D portrait with more depth and keep the background")), "Portrait tip explains the background and download size")
	app.photo_menu._activate(detail_id)
	check(app.photo_menu._confirm_detail and download.state() == "" and not photo.portrait_splat.requested, "Before downloading the user sees the actual size")
	check(menu._status.text == tr_text.t("Portrait model (%s MB) · Select the checkmark to download and convert") % 115 and menu._tips[menu.PHOTO_SPLAT_CONFIRM] == tr_text.t("Download & convert") and menu._tips[menu.PHOTO_SPLAT_CANCEL] == tr_text.t("Cancel"), "Visible download size and checkmark instructions with action tooltips")
	app.photo_menu._activate(menu.PHOTO_SPLAT_CANCEL)
	check(not app.photo_menu._confirm_detail and not photo.portrait_splat.requested, "Dismiss the download without starting a conversion")
	app.photo_menu._activate(detail_id)
	app.photo_menu._activate(menu.PHOTO_SPLAT_CONFIRM)
	check(download.state() == download.LOADING and photo.portrait_splat.requested, "Accepting queues a download for the active photo")
	check(menu._status.text == tr_text.t("Downloading portrait model… %s") % "0%", "Downloading and creating a model are distinct stages")
	app.photo_menu._activate(menu.PHOTO_SPLAT_CANCEL)
	check(download.state() == "" and not photo.portrait_splat.requested and single.scene_token == 0, "Cancel before network access")
	var bad_model := preload("res://scripts/photo_portrait_splat.gd").build(image, near, Vector4(0,0,1,1), "", Vector3(0,0,3), Vector2(2,1.25), 8000,
		{"path":source, "platform":single})
	check(bad_model.get("failure") == "Download failed" and single.detail_runs == 0, "Corrupt weights never reach the native interpreter")
	var human_field := Image.create(512,512,false,Image.FORMAT_RF)
	human_field.fill(Color(.6,0,0))
	human_field.fill_rect(Rect2i(128,0,128,512),Color(.2,0,0))
	var guide := Image.create(512,512,false,Image.FORMAT_R8)
	var packed := human_field.get_data()
	packed.append_array(guide.get_data())
	var builder = preload("res://scripts/photo_portrait_splat.gd")
	_test_splat_fill()
	var mip_source := image.duplicate() as Image
	mip_source.generate_mipmaps()
	var pixels: PackedByteArray = builder._detail_input(mip_source)
	check(pixels.size() == 512*512*3 and mip_source.has_mipmaps(), "Native portrait input excludes mip levels without mutating the displayed photo")
	var args := [image, near, Vector4(0,0,1,1), "", Vector3(0,0,3), Vector2(2,1.25), 8000]
	var no_person: Dictionary = builder.build.callv(args+[{"prediction":packed}])
	check(no_person.get("failure") == "No person detected", "No synthetic relief when the person guide is empty")
	guide.fill_rect(Rect2i(128,0,256,512),Color.WHITE)
	packed = human_field.get_data()
	packed.append_array(guide.get_data())
	var detailed: Dictionary = builder.build.callv(args+[{"prediction":packed}])
	var basic: Dictionary = builder.build.callv(args)
	var masked_args := args.duplicate()
	masked_args[3] = payload.source_mask
	var isolated: Dictionary = builder.build.callv(masked_args+[{"prediction":packed}])
	check(isolated.has("points") and isolated.bounds.size.x < 1.1 and isolated.bounds.size.y < 1.2, "Enhanced cutout drops background points outside the original silhouette")
	silhouette.fill_rect(Rect2i(0,0,20,100),Color(.22,.22,.22))
	check(preload("res://scripts/raw_image.gd").write(silhouette, payload.source_mask), "Add a faint false positive outside the person")
	var cleaned: Dictionary = builder.build.callv(masked_args+[{"prediction":packed}])
	check(cleaned.has("points") and cleaned.bounds.size.x < 1.1, "Weak background residue does not leave a floating patch beside the cutout")
	check(detailed.points.size() == basic.points.size() and detailed.points[0] == basic.points[0], "Enhancement preserves all points and background geometry")
	check(detailed.bounds.size.z > .1 and detailed.bounds.position.z < 0 and detailed.bounds.end.z > 0, "Portrait gains depth even if the scene map is flat")
	var left_depth := -1.0
	var right_depth := -1.0
	for point in detailed.points:
		if absf(point.y) > .04: continue
		if absf(point.x + .2) < .04: left_depth = point.z
		if absf(point.x - .2) < .04: right_depth = point.z
	check(left_depth > -.9 and right_depth > left_depth + .1, "Depth Base uses larger values toward the camera")
	app.photo_menu.refresh()
	app.photo_menu._activate(app.photo_menu.PHOTO_SPLAT)
	check(menu._status.text == tr_text.t("Creating 3D scene model…"), "Whole image progress names the 3D model")
	photo.portrait_splat.tick(photo)
	var token := single.scene_token
	check(token > 0 and single.requests.is_empty() and single.depth_requests.is_empty() and not photo.depth_requested, "Use raw scene depth, no stereo or matting job")
	var depth_path := folder.path_join("scene.bin")
	FileAccess.open(depth_path,FileAccess.WRITE).store_buffer(near.get_data())
	var scene := {"state":"ready","path":depth_path,"scene_token":token,"width":518,"height":518,"rect":[0,0,1,1]}
	photo._on_spatial_depth(18,JSON.stringify(scene))
	check(not photo.portrait_splat.worker, "No stale scene depth")
	photo._on_spatial_depth(19,JSON.stringify(scene))
	deadline = Time.get_ticks_msec()+6000
	var viewer = app.model_viewer
	while not viewer.active and Time.get_ticks_msec()<deadline: await create_timer(.01).timeout
	check(viewer.active and not app.photo_active and viewer.snapshot().gaussian and viewer.origin == "photo", "One click opens the model viewer")
	var count: int = viewer.item().get("splats", 0)
	check(count > 0 and count <= 8000 and not viewer.library.items.has(viewer.current), "Private generated model respects point budget")
	var holder: Node3D = viewer.item().node
	var head: Transform3D = viewer._head()
	var hand_position: Vector3 = head.origin + viewer._level(-head.basis.z) * viewer.HAND_AHEAD + Vector3.DOWN * viewer.HAND_DROP
	check(viewer.snapshot().scale_mode == "hand" and is_equal_approx(viewer.props.size_of(viewer.item()), viewer.HAND_SIZE), "A converted photo opens at hand size")
	check(holder.global_position.is_equal_approx(hand_position), "A converted photo floats within reach")
	viewer.command("hand", false)
	check(viewer.scale_mode == "chosen" and is_equal_approx(holder.global_basis.get_scale().x, minf(1.0, viewer.scale_range(viewer.item().longest).y)),
		"Let go of, a model that opened in the hand stands in the room")
	viewer.command("scale", {"source_uri": viewer.current, "value": viewer.Bar.scale_value(.5)})
	viewer.command("reset", null)
	check(viewer.scale_mode == "chosen" and is_equal_approx(holder.global_basis.get_scale().x, .5), "Reset respects a chosen size")
	holder.global_basis = holder.global_basis.scaled(Vector3.ONE * .6)
	await process_frame
	await process_frame
	viewer.command("reset", null)
	check(viewer.scale_mode == "hand" and holder.global_position.is_equal_approx(hand_position), "Reset after free resizing returns to hand size")
	check(single.saved.is_empty() and viewer.snapshot().can_export_photo, "No automatic export")
	var core: Image = viewer._photo_cpu_core
	check(core != null, "Keep the original float geometry until close")
	var invalid := Image.create(2048, 1, false, Image.FORMAT_RGBAF)
	invalid.fill(Color(0,0,0,0))
	check(builder.encode(invalid, 1, 1.0).is_empty(), "Never save a zero-scale splat")
	if viewer._photo_raster.material_override:
		viewer._photo_raster.material_override.set_shader_parameter("splat_core", ImageTexture.create_from_image(invalid))
	viewer.bar._activate(viewer.bar.EXPORT_SPLAT)
	deadline = Time.get_ticks_msec()+6000
	while viewer._photo_save and Time.get_ticks_msec()<deadline: await create_timer(.01).timeout
	check(viewer.snapshot().photo_saved and single.saved.size() == count * 32, "Export writes complete records")
	var exported := folder.path_join("portrait.splat")
	FileAccess.open(exported,FileAccess.WRITE).store_buffer(single.saved)
	var model := preload("res://scripts/model_viewer/gaussian_file.gd").new().read(exported, 300000)
	check(model.has("points") and model.points.size() == count, "Photo reopens as standard .splat")
	check(single.saved == builder.encode(core,count,1.0), "Export ignores lossy GPU readback")
	viewer.close()
	check(not viewer.active and not viewer._photo_raster and not viewer._photo_cpu_core, "Closing releases photo model")
	app.queue_free(); await process_frame
	call_deferred("finish")

func _test_splat_fill() -> void:
	const Builder := preload("res://scripts/photo_portrait_splat.gd")
	# A white square in front of a white wall isolates holes from dark artwork.
	var white := Image.create(96,96,false,Image.FORMAT_RGB8)
	white.fill(Color.WHITE)
	var depth := Image.create(96,96,false,Image.FORMAT_RF)
	depth.fill(Color.BLACK)
	depth.fill_rect(Rect2i(32,32,32,32), Color.WHITE)
	var eye := Vector3(0,0,3)
	var built := Builder.build(white,depth,Vector4(0,0,1,1),"",eye,Vector2(2,2),10000)
	var points: PackedVector3Array = built.points
	var core: PackedFloat32Array = built.image.get_data().to_float32_array()
	check(points.size() == 96*96, "The stretch keeps the original point budget")
	var edge := 40*96 + 31
	var at := edge*16
	check(points[edge].z > points[0].z and points[edge].z < points[edge+1].z and points[edge+1].z > .2, "Only the far side rises toward a depth step")
	check(is_equal_approx(points[edge].z, points[31*96+40].z), "Vertical and horizontal seams get the same fill")
	check(core[15] == 0 and core[at+15] > 0 and core[at+9] > core[at+4], "Stretch steep edges and leave flat regions alone")
	var axis := Vector3(core[at+6],core[at+8],core[at+9]-core[at+15])
	check(axis.normalized().dot((eye-points[edge]).normalized()) > .9999, "The long axis projects along the source ray")
	var path := folder.path_join("step.splat")
	FileAccess.open(path,FileAccess.WRITE).store_buffer(Builder.encode(built.image, points.size(), 1.0))
	var saved := preload("res://scripts/model_viewer/gaussian_file.gd").new().read(path,10000)
	var decoded: PackedFloat32Array = saved.image.get_data().to_float32_array()
	# SPLAT's Y and Z are reversed. Allow for its 8-bit quaternion components.
	var restored := Vector3(-decoded[at+6],decoded[at+8],decoded[at+9]-core[at+15])
	check(restored.distance_to(axis) < axis.length()*.025, "Export and reimport preserve the stretched covariance")
	var gap := PackedFloat32Array([0,0,0,1, 0,0,0,0])
	Builder._limit_gradient(gap,PackedByteArray([255,255,0,255, 255,255,0,255]),4,.1)
	check(gap[1] == 0 and gap[4] == 0 and is_equal_approx(gap[7],.9), "Do not stretch across a cutout or wrap to the next row")

func finish() -> void:
	for failure in failures: push_error(failure)
	print("Photo portrait: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

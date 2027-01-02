extends SceneTree
## ChromaKey passthrough: composition-layer primary + eye-buffer fallback, zero-pollution isolation,
## per-file memory / privacy lifecycle, state-machine recovery, and 4-language mode menu layout.

const Menu := preload("res://scripts/player_menu.gd")
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const ModeMemory := preload("res://scripts/file_mode_memory.gd")
const ChromaMemory := preload("res://scripts/file_chroma_key_memory.gd")
const PictureMemory := preload("res://scripts/file_picture_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const FavoriteStore := preload("res://scripts/favorite_store.gd")
const PassthroughWindow := preload("res://scripts/passthrough_window.gd")
const I18n := preload("res://scripts/i18n.gd")

var checks := 0
var failures: Array[String] = []

class ChromaHost extends RefCounted:
	var calls: Array = []
	var next_id := 10
	var open_fail := false
	var draw_chroma_ok := true
	var create_image_ok := true
	var max_image := Vector2i.ZERO # a runtime that refuses larger images without reporting its limit
	var draw_calls: Array = []
	var layer_submissions: Array = []
	func mpv_supported() -> bool: return true
	func open_mpv_video(uri: String, start: int, stereo: bool, profile: String, alpha: bool, _vulkan: bool, depth: bool = false, top_bottom: bool = false, _exact: bool = false) -> int:
		calls.append(["open", uri, start, stereo, profile, alpha, depth, top_bottom])
		if open_fail: return 0
		next_id += 1
		return next_id
	func close_mpv_video(id: int) -> void: calls.append(["close", id])
	func set_mpv_playing(id: int, playing: bool) -> void: calls.append(["play", id, playing])
	func revise_mpv_video(id: int, stereo: bool, alpha: bool, profile: String, position: int, depth: bool = false, top_bottom: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		calls.append(["revise", id, stereo, alpha, profile, position, depth, top_bottom])
		next_id += 1
		return next_id
	func detach_mpv_pair(id: int, token: int) -> void: calls.append(["detach", id, token])
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func set_mpv_video_layer(enabled: bool) -> void: calls.append(["set_layer", enabled])
	func create_layer_image(slot: int, w: int, h: int, _levels: int, _is_static: bool) -> bool:
		calls.append(["create_image", slot, w, h])
		if max_image.x > 0 and (w > max_image.x or h > max_image.y): return false
		return create_image_ok
	func destroy_layer_image(slot: int) -> void: calls.append(["destroy_image", slot])
	func acquire_layer_image(_slot: int) -> int: return 1
	func release_layer_image(_slot: int, _mipmaps: bool) -> bool: return true
	func copy_layer_texture(_slot: int, _tex: int) -> bool: return true
	func draw_layer_chroma(slot: int, texture: int, external: bool, params: PackedFloat32Array, grade: PackedFloat32Array) -> bool:
		draw_calls.append({"slot": slot, "texture": texture, "external": external, "params": params.duplicate(), "grade": grade.duplicate()})
		return draw_chroma_ok
	func remap_layer_fisheye(_slot: int, _texture: int, _external: bool, _params: PackedFloat32Array) -> bool: return true
	func set_video_layers(count: int, values: PackedFloat32Array) -> bool:
		layer_submissions.append({"count": count, "values": values.duplicate()})
		return true

class MockVideoLayer extends "res://scripts/video_layer.gd":
	var last_blend := -1
	var last_source := -1
	var last_extras_count := 0
	var last_baked := false
	var show_calls := 0
	var invalidations := 0
	func invalidate() -> void:
		invalidations += 1
		super()
	func _init(p: Object) -> void:
		super(p)
		bound = true
		_flip = true
		alpha_blend = true
		runtime_layers = 8
		runtime_image_size = Vector2i(8192, 4096)
		_types = {"quad": true, "cylinder": true, "equirect": true}
	func update_session() -> void: pass
	func available() -> bool: return true
	func supports(geometry: int, curved: bool) -> bool:
		if geometry == Geometry.Geometry.FLAT: return _types.get("cylinder" if curved else "quad", false)
		return geometry in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.EQUIRECT_360]
	func show(surface: Node3D, _origin: XROrigin3D, source: int = SURFACE, _size := Vector2(SURFACE_SIZE, SURFACE_SIZE),
			_stereo: int = -1, _inset := Vector2.ZERO, _pano := Vector4(0, 0, 1, 1), blend := OPAQUE, extras: Array = [], _processed := false) -> bool:
		show_calls += 1
		last_source = source
		last_blend = blend
		last_extras_count = extras.size()
		last_baked = surface.has_method("layer_picture_baked") and surface.layer_picture_baked(source)
		_owner = surface
		_sent_count = 1
		return true
	func hide(_owner_obj: Object = null) -> void:
		_sent_count = 0

class MockDisplay extends "res://scripts/xr_display.gd":
	func _init() -> void:
		environment = Environment.new()
	func supports_passthrough() -> bool: return true
	func set_keep_scenery(v: bool) -> void: keep_scenery = v
	func set_passthrough(v: bool) -> bool: requested_passthrough = v; applied_passthrough = v; return true
	func set_scenery(_sky: Sky, _yaw: float = 0.0, _backdrop: ShaderMaterial = null, _plain_color: Color = FALLBACK_COLOR) -> void: pass

class VaultMock extends RefCounted:
	func favorites_vault_save(_path: String, _data: String) -> bool: return true

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func button(menu: Node3D, target: int) -> Dictionary:
	for item in menu._buttons:
		if item.target == target: return item
	return {}

func tap(menu: Node3D, target: int) -> bool:
	var item := button(menu, target)
	if item.is_empty(): return false
	var centre: Vector2 = item.rect.get_center()
	var point: Vector3 = menu.to_global(Vector3(centre.x, centre.y, 1))
	menu.press_pointer("right_hand", point, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", point, -menu.global_basis.z, true)
	return true

func _bind_mock_frame(video: Node3D, session_id: int, token: int, w: int = 1920, h: int = 1080) -> void:
	var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 1.0, 0.0, 1.0))
	var tex := ImageTexture.create_from_image(img)
	video._binding.layer = false
	video._binding.warped = false
	video._binding.material = video.material
	video._binding.color_rid = tex.get_rid()
	video._binding.ticket = {
		"session_id": session_id,
		"slot_token": token,
		"width": w,
		"height": h,
		"color_target": "texture",
		"color_uv_scale": [1.0, 1.0],
		"rotation_degrees": 0,
		"pts_us": token * 1000000,
	}
	video.media.last_pair = video._binding.ticket.duplicate(true)
	video.media.frame_counter = maxi(1, video.media.frame_counter + 1)
	video.media.format = {"width": w, "height": h, "pixel_aspect": 1.0, "source_rotation_degrees": 0, "unapplied_rotation_degrees": 0}
	video._waiting_first = false
	video.media.state = "paused"
	video.panel.visible = true
	video.set_meta("_test_keep_tex", tex)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	I18n.use("en")
	var base := ProjectSettings.globalize_path("res://../../build/output/chroma-key-host/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(base)

	var origin := XROrigin3D.new()
	var cam := XRCamera3D.new()
	origin.add_child(cam)
	root.add_child(origin)

	var host := ChromaHost.new()
	var video := Video.new()
	video.mode_memory = ModeMemory.new(base.path_join("modes"))
	video.chroma_memory = ChromaMemory.new(base.path_join("chroma"))
	video.picture_memory = PictureMemory.new(base.path_join("pictures"))
	video.bookmark_store = preload("res://scripts/bookmark_store.gd").new(base.path_join("bookmarks"))
	video.recent_files = Catalog.new(base.path_join("recent"))
	video.view_camera = cam
	root.add_child(video)
	video.set_process(false)
	video.platform = host
	var vlayer := MockVideoLayer.new(host)
	video.video_layer = vlayer

	# 1. Manual-only default & zero filename auto-activation, zero disk files created when unused.
	for filename in ["clip_180_SBS_passthrough.mp4", "clip_FISHEYE190_alpha.mp4", "clip [GREEN] 180_SBS.mp4", "greenscreen_test.mp4"]:
		video.open_local("file:///" + filename, filename, 0, true)
		check(not video.chroma_wanted() and not video.chroma_active(), "Never auto-enables ChromaKey for " + filename)
	check(not video.chroma_memory.dirty and not FileAccess.file_exists(base.path_join("chroma/file_chroma_key_0.json")),
		"Never writes chroma memory files when ChromaKey was never turned on")

	# 2. Six-block packed Alpha coexistence: turning ChromaKey on then off restores packed Alpha & leaves mode_memory untouched.
	var packed_uri := "file:///SLR_Sample_4096p_FISHEYE190_alpha.mp4"
	video.open_local(packed_uri, "SLR_Sample_4096p_FISHEYE190_alpha.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 1, 7680, 3840)
	video._apply_packed()
	check(video.packed_mask_on() and video.material.get_shader_parameter("packed_alpha") == true, "Packed alpha starts active")
	var before_mode_entry := video.mode_memory.lookup(packed_uri)
	check(video.set_chroma_key(true), "Enable ChromaKey on packed Alpha file")
	check(video.chroma_wanted() and not video.packed_mask_on() and video.material.get_shader_parameter("packed_alpha") == false,
		"ChromaKey suspends packed Alpha in-memory")
	# Simulate _remember_mode firing while ChromaKey is on: mode_memory must preserve original packed_mask!
	video._remember_mode(false)
	check(bool(video.mode_memory.lookup(packed_uri).get("packed_mask", false)),
		"_remember_mode preserves suspended packed_mask while ChromaKey is active")
	check(not video.chroma_memory.lookup(packed_uri).is_empty(), "Enabled ChromaKey persisted to file_chroma_key store")
	# Composition layer primary routing on Fisheye:
	check(vlayer.last_source == VideoLayer.PICTURE and vlayer.last_blend == VideoLayer.SOURCE_ALPHA and vlayer.last_baked,
		"ChromaKey Fisheye uses PICTURE_SLOT + SOURCE_ALPHA with baked color grade")
	check(video.video_layer_shown and video.chroma_active() and video.panel.material_override == video._hole_material,
		"ChromaKey layer shows hole material on panel and activates passthrough")
	check(host.draw_calls.size() == 1 and int(host.draw_calls[0].params[0]) == 1 and int(host.draw_calls[0].params[10]) == 0,
		"Fisheye draw_layer_chroma invoked with fisheye mode=1 and default green preset=0")
	# Switching to Blue preset and adjusting similarity while PAUSED immediately redraws layer!
	check(video.set_chroma_preset("blue"), "Switch to Blue screen preset")
	check(host.draw_calls.size() == 2 and int(host.draw_calls[1].params[10]) == 1,
		"Paused preset switch immediately redraws PICTURE_SLOT with preset=1")
	check(video.preview_chroma_parameter("chroma_similarity", 70.0), "Paused similarity slider updates immediately")
	video.commit_chroma_key()
	check(host.draw_calls.size() == 3 and is_equal_approx(float(host.draw_calls[2].params[11]), 0.70),
		"Paused similarity drag redraws PICTURE_SLOT immediately with 0.70")
	check(video.chroma_memory.lookup(packed_uri).get("preset", "") == "blue" and is_equal_approx(float(video.chroma_memory.lookup(packed_uri).get("similarity", 0.0)), 0.70),
		"Committed preset and similarity saved to chroma_memory")
	# A paused VR flip leaves the baked layer and must reach the private keying shader.
	video.set_picture_mirror(Vector2i.RIGHT)
	video._update_layer()
	check(not video.video_layer_shown and video.chroma_active() and video.panel.material_override == video.chroma.material_or_null()
		and video.panel.material_override.get_shader_parameter("mirror_axes") == Vector2.RIGHT, "Mirrored fisheye keeps ChromaKey on the same frame")
	video.set_picture_mirror(Vector2i.ZERO)
	video._update_layer()
	check(video.video_layer_shown and video._chroma_picture, "Resetting VR flip restores the keyed layer")
	# Turning ChromaKey OFF deletes chroma_memory entry and immediately restores packed Alpha!
	check(video.set_chroma_key(false), "Disable ChromaKey")
	check(not video.chroma_wanted() and not video.chroma_active(), "ChromaKey fully cleared on off")
	check(video.chroma_memory.lookup(packed_uri).is_empty(), "Turning ChromaKey off deletes per-file chroma entry")
	check(video.packed_mask_on() and video.material.get_shader_parameter("packed_alpha") == true,
		"Turning ChromaKey off restores suspended packed Alpha immediately while paused")
	video.close_video()
	video.open_local(packed_uri, "SLR_Sample_4096p_FISHEYE190_alpha.mp4", 0, true)
	check(not video.chroma_wanted() and video.packed_mask_on(),
		"Reopening file after turning ChromaKey off restores original packed Alpha with zero residue")
	check(before_mode_entry == {} or video.mode_memory.lookup(packed_uri).get("packed_mask", false) == true,
		"mode_memory not corrupted by ChromaKey trial")

	# 3. Composition layer across Flat / Curved / 180 / 360 + automatic fallback on alpha_over_scenery & draw failure + PiP isolation.
	var flat_uri := "file:///studio_green_2d.mp4"
	video.open_local(flat_uri, "studio_green_2d.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 2, 1920, 1080)
	video.set_chroma_key(true)
	check(video.video_layer_shown and video._chroma_picture and int(host.draw_calls.back().params[0]) == 0,
		"Flat 2D ChromaKey draws direct frame (mode=0) on PICTURE_SLOT")
	# 3D scene retention (alpha_over_scenery = true) falls back to isolated eye-buffer chroma_material!
	var orig_shader := video.material.shader
	video.alpha_over_scenery = true
	video.set_cinema_alpha_overlay(true)
	video._update_layer()
	check(not video.video_layer_shown and video.chroma_active(), "alpha_over_scenery leaves composition layer and activates eye-buffer ChromaKey")
	check(video.panel.material_override == video.chroma.material_or_null() and video.panel.material_override != video.material,
		"Eye-buffer ChromaKey assigns private consumer material to panel.material_override")
	check("depth_test_disabled" in video.chroma.material_or_null().shader.code,
		"3D scene retention uses depth_test_disabled chroma shader variant")
	check(video.material.shader == orig_shader and Binding.source_shader(video.material.shader) == Binding.PAIR_SHADER,
		"ZERO POLLUTION: video.material.shader remains untouched PAIR_SHADER")
	# Verify PiP borrowing video._binding.share_with does NOT receive chroma shader!
	var pip_mat := ShaderMaterial.new()
	video._binding.share_with(pip_mat, video._binding.shared_parameters())
	check(Binding.source_shader(pip_mat.shader) == Binding.PAIR_SHADER and pip_mat.shader != video.chroma.material_or_null().shader,
		"ZERO POLLUTION: eye-buffer PiP consumer inherits clean PAIR_SHADER, never chroma shader")
	video._binding.unshare(pip_mat)
	# Verify paused toggle OFF in eye-buffer immediately restores panel.material_override == video.material!
	video.set_cinema_alpha_overlay(false)
	video.set_chroma_key(false)
	check(video.panel.material_override == video.material and not video.chroma_active(),
		"Paused eye-buffer toggle OFF restores video.material immediately in 0 frames")
	# Re-enable with draw_layer_chroma failure -> automatic eye-buffer fallback!
	video.alpha_over_scenery = false
	video.set_cinema_alpha_overlay(false)
	host.draw_chroma_ok = false
	video.set_chroma_key(true)
	check(video._chroma_failed and not video.video_layer_shown and video.chroma_active() and video.panel.material_override == video.chroma.material_or_null(),
		"Failed native draw_layer_chroma automatically falls back to eye-buffer chroma_material on same frame")
	host.draw_chroma_ok = true
	video.set_chroma_key(false)

	# 4. Reopen from SURFACE layer: no premature background switch, cancel before first frame, reopen failure, rapid switch + late frame, recording block, seek revision.
	var surf_uri := "file:///layer_green_180_SBS.mp4"
	video.open_local(surf_uri, "layer_green_180_SBS.mp4", 0, true)
	video._layer_session = true
	video._binding.layer = true
	video._binding.ticket = {"session_id": video.media.session_id, "slot_token": 1, "color_target": "layer", "width": 3840, "height": 1920}
	video.media.frame_counter = 1
	video._waiting_first = false
	# Active recording blocks toggling ChromaKey on SURFACE session!
	video.captures.recording = {"session": 1}
	check(video.chroma_recording_blocked() and not video.chroma_available() and not video.set_chroma_key(true),
		"Active native recording blocks enabling ChromaKey on SURFACE layer")
	video.captures.recording = {}
	# Enable ChromaKey from SURFACE layer -> reopens WITHOUT passing alpha=true to open_mpv_video!
	var calls_before := host.calls.size()
	check(video.set_chroma_key(true), "Enable ChromaKey from SURFACE layer triggers eye-buffer/bridge reopen")
	var reopen_calls := host.calls.slice(calls_before).filter(func(c): return c[0] == "open")
	check(reopen_calls.size() == 1 and reopen_calls[0][5] == false and reopen_calls[0][6] == false,
		"Reopen for ChromaKey passes alpha=false and depth=false (never launches RVM AI or depth model)")
	check(video.chroma_wanted() and not video.chroma_active(),
		"While waiting for reopened first frame, chroma_active is false (no premature passthrough cut)")
	# Cancel while waiting for first frame!
	check(video.set_chroma_key(false) and not video.chroma_wanted() and not video.chroma_active() and video.chroma_memory.lookup(surf_uri).is_empty(),
		"Cancelling ChromaKey while waiting for first frame clears state and memory cleanly")
	# Simulate reopen failure (open_mpv_video returns 0):
	video._layer_session = true
	video._binding.layer = true
	host.open_fail = true
	video.set_chroma_key(true)
	check(not video.chroma_wanted() and not video.chroma_active() and video.panel.material_override == video.material,
		"Reopen failure (id <= 0) aborts ChromaKey and restores original material")
	host.open_fail = false

	# Rapid file switch + late frame from old session:
	var file_a := "file:///rapid_a.mp4"
	var file_b := "file:///rapid_b.mp4"
	video.open_local(file_a, "rapid_a.mp4", 0, true)
	var session_a := video.media.session_id
	_bind_mock_frame(video, session_a, 10)
	video.alpha_over_scenery = true
	video.set_chroma_key(true)
	check(video.chroma_active(), "File A active in ChromaKey")
	video.open_local(file_b, "rapid_b.mp4", 0, true)
	var session_b := video.media.session_id
	check(not video.chroma_wanted() and not video.chroma_active() and video.panel.material_override == video.material,
		"Switching to File B resets ChromaKey and restores video.material")
	# Late frame from Session A must be rejected by both media and chroma:
	video._on_pair_now(session_a, JSON.stringify({"session_id": session_a, "slot_token": 99}))
	check(video._pending_pair.is_empty() and not video.chroma.accepts_frame(file_b, session_a),
		"Late frame from File A rejected and cannot alter File B material or background")
	# Seek revision keeps ChromaKey bound to revised session_id:
	_bind_mock_frame(video, session_b, 20)
	video.set_chroma_key(true)
	video._request_revision(5000)
	check(video.media.session_id != session_b and video.chroma.bound_session_id == video.media.session_id,
		"Seek revision rebinds ChromaKey to new session_id")

	# Window passthrough & VR pause passthrough mutual exclusion:
	var win := PassthroughWindow.new()
	win.begin(video, false)
	_bind_mock_frame(video, video.media.session_id, 21)
	video._sync_portrait()
	check(video.chroma_active() and not win.valid_for(video),
		"Active ChromaKey invalidates window passthrough cleanly")
	video.set_projection(Geometry.Geometry.HALF_EQUIRECT)
	check(not video.vr_passthrough.available(), "Active ChromaKey disables VR pause passthrough globe")
	video.alpha_over_scenery = false
	video.set_chroma_key(false)
	win.end()

	# 4b. Errors the player recovers from by reopening keep ChromaKey on; other errors still turn it off.
	var recover_uri := "file:///recover_green.mp4"
	video.open_local(recover_uri, "recover_green.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 40)
	video.alpha_over_scenery = true
	check(video.set_chroma_key(true) and video.chroma_active() and video.panel.material_override == video.chroma.material_or_null(),
		"Recovery file starts with eye-buffer ChromaKey")
	var recover_token := 41
	for report in [{"code": "MPV_GL_CONTEXT_RECREATED"}, {"code": "MPV_DECODE_FAILED", "reason": "source_format_changed"}]:
		var lost := video.media.session_id
		video._on_error(lost, JSON.stringify(report))
		check(video._recover and video.chroma_wanted() and not video.chroma_active() and bool(video.chroma.suspended_session.get("valid", false)),
			"%s: recoverable error keeps ChromaKey requested with its suspended modes" % report.code)
		check(video.panel.material_override != video.chroma.material_or_null(),
			"%s: recoverable error detaches the chroma material from the unbound frame" % report.code)
		var opens_before := host.calls.size()
		video._reopen_after_context_loss(recover_uri, "recover_green.mp4", 0, true, lost)
		video._recover = false
		var reopens := host.calls.slice(opens_before).filter(func(c): return c[0] == "open")
		check(reopens.size() == 1 and reopens[0][5] == false and reopens[0][6] == false and video.chroma_wanted()
			and video.chroma.bound_session_id == video.media.session_id and video.media.session_id != lost,
			"%s: reopen keeps ChromaKey, rebinds it, and starts neither AI portrait nor depth" % report.code)
		_bind_mock_frame(video, video.media.session_id, recover_token)
		recover_token += 1
		video._sync_portrait()
		video._update_layer()
		check(video.chroma_active() and video.panel.material_override == video.chroma.material_or_null(),
			"%s: first reopened frame shows ChromaKey again" % report.code)
	check(not video.chroma_memory.lookup(recover_uri).is_empty(), "Recoveries leave the saved ChromaKey entry in place")
	video._on_error(video.media.session_id, JSON.stringify({"code": "MPV_OPEN_FAILED"}))
	check(not video._recover and not video.chroma_wanted() and video.panel.material_override != video.chroma.material_or_null(),
		"A failure that does not reopen still turns ChromaKey off")
	video.alpha_over_scenery = false

	# A format failure after the reopen attempts ran out is fatal: ChromaKey turns off.
	video.open_local(recover_uri, "recover_green.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 45)
	check(video.chroma_wanted(), "Saved ChromaKey comes back on the next open")
	video._format_recovery = [recover_uri, video.control.observed_position_ms, Video.FORMAT_RECOVERY_STEPS_MS.size()]
	video._on_error(video.media.session_id, JSON.stringify({"code": "MPV_DECODE_FAILED", "reason": "source_format_changed"}))
	check(not video._recover and not video.chroma_wanted(), "Format failure with no reopen attempts left turns ChromaKey off")
	video._format_recovery = ["", 0, 0]

	# Recovery on the composition layer over suspended six-block Alpha (fisheye): the layer comes back,
	# the fisheye remap is not reported as a reduced picture, and turning the key off restores the mask.
	video.open_local(packed_uri, "SLR_Sample_4096p_FISHEYE190_alpha.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 46, 7680, 3840)
	video._apply_packed()
	check(video.packed_mask_on() and video.set_chroma_key(true) and video._chroma_picture and video.video_layer_shown,
		"Packed fisheye ChromaKey draws on the composition layer")
	check(not bool(video.shown_picture().reduced), "Fisheye ChromaKey remap is not reported as a reduced picture")
	var layer_lost := video.media.session_id
	video._on_error(layer_lost, JSON.stringify({"code": "MPV_GL_CONTEXT_RECREATED"}))
	check(video.chroma_wanted() and not video._chroma_picture and not video.packed_mask_on(),
		"Layer ChromaKey survives a context loss with packed Alpha still suspended")
	video._reopen_after_context_loss(packed_uri, "SLR_Sample_4096p_FISHEYE190_alpha.mp4", 0, true, layer_lost)
	video._recover = false
	_bind_mock_frame(video, video.media.session_id, 47, 7680, 3840)
	video._update_layer()
	check(video.chroma_active() and video._chroma_picture and video.video_layer_shown and not video.packed_mask_on(),
		"Reopened fisheye frame goes back to the ChromaKey layer")
	check(video.set_chroma_key(false) and video.packed_mask_on(), "Turning ChromaKey off after recovery restores packed Alpha")

	# Turning ChromaKey on from 2D to 3D starts a 2D/3D transition; when it refuses the switch and restores
	# 2D to 3D, ChromaKey is undone with it instead of forcing 2D to 3D back off on the rollback reopen.
	var depth_uri := "file:///rollback_depth.mp4"
	video.open_local(depth_uri, "rollback_depth.mp4", 0, true)
	video.set_projection(Geometry.Geometry.FLAT)
	_bind_mock_frame(video, video.media.session_id, 48)
	video.auto_depth = true
	video.depth_requested = true
	video._binding.ticket.depth_requested = true
	check(not video.set_chroma_key(true) and not video.chroma_wanted() and video.depth_requested and video.auto_depth,
		"Refused frame capture rolls back to 2D to 3D and drops ChromaKey")
	check(video.chroma_memory.lookup(depth_uri).is_empty() and video.chroma.suspended_session.is_empty(),
		"Rolled-back ChromaKey leaves no saved entry or suspended modes")
	video.auto_depth = false
	video.depth_requested = false
	video._binding.ticket.depth_requested = false
	check(video.set_chroma_key(true) and video.chroma_wanted(), "ChromaKey on a plain 2D frame")
	video.mode_transition.stage = "preparing"
	video.mode_transition.source_uri = depth_uri
	video.mode_transition.source_mode = {"depth": true, "alpha": false, "stereo": false, "top_bottom": false}
	video._on_error(video.media.session_id, JSON.stringify({"code": "MPV_OUTPUT_TIMEOUT", "stage": "output"}))
	check(not video.chroma_wanted() and video.depth_requested and video.chroma_memory.lookup(depth_uri).is_empty(),
		"Failed transition rollback restores 2D to 3D and drops ChromaKey with its saved entry")
	video.mode_transition.cancel()
	video.auto_depth = false
	video.depth_requested = false

	# 4c. A runtime that refuses a large picture without reporting its limit: fall back to 4096 once and stay there.
	vlayer.runtime_image_size = Vector2i.ZERO
	host.max_image = Vector2i(4096, 4096)
	var is_picture_create := func(c): return c[0] == "create_image" and c[1] == VideoLayer.PICTURE_SLOT
	var wide_uri := "file:///wide_green_8k.mp4"
	video.open_local(wide_uri, "wide_green_8k.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 60, 8192, 4096)
	var calls_mark := host.calls.size()
	vlayer.picture_size = Vector2(4096, 2048) # what an earlier session last sent
	var invalidations_mark := vlayer.invalidations
	check(video.set_chroma_key(true), "Enable ChromaKey on an 8K picture")
	check(vlayer.invalidations > invalidations_mark,
		"Fallback sends the layer again even when its size equals the last one sent (the refused create destroyed it)")
	var creates := host.calls.slice(calls_mark).filter(is_picture_create)
	check(creates.size() == 2 and creates[0][2] == 8192 and creates[1][2] == 4096 and creates[1][3] == 2048
		and video._chroma_picture and video.video_layer_shown and not video._chroma_failed,
		"Refused 8192x4096 falls back to 4096x2048 on the layer")
	calls_mark = host.calls.size()
	var draws_mark := host.draw_calls.size()
	for i in 3: video._update_layer()
	check(host.calls.slice(calls_mark).filter(is_picture_create).is_empty() and host.draw_calls.size() == draws_mark and video.video_layer_shown,
		"Refreshes of the same frame keep the fallback picture: no swapchain rebuild, no redraw")
	_bind_mock_frame(video, video.media.session_id, 61, 8192, 4096)
	video._update_layer()
	creates = host.calls.slice(calls_mark).filter(is_picture_create)
	check(creates.size() == 1 and creates[0][2] == 4096 and creates[0][3] == 2048 and host.draw_calls.size() == draws_mark + 1,
		"The next frame asks for the fallback size directly instead of retrying 8192")
	check(video.picture_quality_blocker() == "chroma" and Menu.PICTURE_QUALITY_BLOCKERS.has("chroma"),
		"Picture quality names ChromaKey, not AI portrait passthrough, as what keeps it off")
	for lang in I18n.translated_ids():
		I18n.use(lang)
		var text: String = Menu.PICTURE_QUALITY_BLOCKERS.chroma
		check(I18n.t(text) != text, "ChromaKey picture quality blocker is translated in " + lang)
	I18n.use("en")
	video.set_chroma_key(false)
	var tall_uri := "file:///tall_green_tb.mp4"
	video.open_local(tall_uri, "tall_green_tb.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 62, 4096, 8192)
	calls_mark = host.calls.size()
	check(video.set_chroma_key(true), "Enable ChromaKey on a 4096x8192 picture")
	creates = host.calls.slice(calls_mark).filter(is_picture_create)
	check(creates.size() == 2 and creates[1][2] == 2048 and creates[1][3] == 4096 and video._chroma_picture and not video._chroma_failed,
		"A picture too tall for the runtime falls back by height too")
	video.set_chroma_key(false)
	host.max_image = Vector2i.ZERO
	vlayer.runtime_image_size = Vector2i(8192, 4096)

	# 4c2. Black backdrop and the eyedropper's colour, beside the two screens.
	var black_uri := "file:///black_backdrop.mp4"
	video.open_local(black_uri, "black_backdrop.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 90)
	video.set_chroma_key(true); video.set_chroma_preset("green")
	var sent: PackedFloat32Array = host.draw_calls.back().params
	check(sent.size() == 17 and sent[10] == 0.0 and is_equal_approx(sent[11], video.chroma.similarity) and is_equal_approx(sent[13], video.chroma.despill), "The green screen goes to the layer as before")
	video.preview_chroma_parameter("chroma_similarity", 62.0); video.commit_chroma_key()
	check(not video.set_chroma_preset("picked"), "No picked colour to go to yet")
	check(video.set_chroma_preset("black"), "Switch to the black backdrop")
	sent = host.draw_calls.back().params
	check(sent[10] == 2.0 and is_equal_approx(sent[11], 0.06) and is_equal_approx(sent[13], 1.0) and sent[14] + sent[15] + sent[16] == 0.0, "Black goes to the layer as its own colour with its own narrow start")
	check(is_equal_approx(video.chroma.default_values().similarity, 0.06), "Its sliders go back to its own start")
	video.preview_chroma_parameter("chroma_similarity", 2.0); video.commit_chroma_key()
	check(is_equal_approx(video.chroma.similarity, 0.02), "Black can be narrower than a screen")
	video.set_chroma_preset("blue")
	check(is_equal_approx(video.chroma.similarity, 0.62), "The screens find their own sliders again")
	video.set_chroma_preset("black")
	check(is_equal_approx(video.chroma.similarity, 0.02) and video.chroma_memory.lookup(black_uri).get("preset", "") == "black", "and black its own")
	var before_pick: Dictionary = video.chroma.snapshot()
	check(video.begin_key_pick(), "The eyedropper comes out")
	sent = host.draw_calls.back().params
	check(sent[11] < 0.0 and sent[13] == 0.0, "The film shows whole while its backdrop is looked for")
	video.try_key_pick(Color(0.05, 0.5, 0.1), 0.0)
	sent = host.draw_calls.back().params
	check(sent[10] == 2.0 and is_equal_approx(sent[15], 0.5) and is_equal_approx(sent[11], 0.4), "A colour tried keys at once; a coloured one starts wide")
	check(video.chroma_memory.lookup(black_uri).get("preset", "") == "black", "but is not remembered while only tried")
	video.end_key_pick(false)
	check(video.chroma.snapshot() == before_pick and host.draw_calls.back().params[10] == 2.0 and host.draw_calls.back().params[15] == 0.0, "B puts everything back")
	video.begin_key_pick(); video.try_key_pick(Color(0.5, 0.5, 0.5), 0.12); video.end_key_pick(true)
	check(is_equal_approx(video.chroma.similarity, 0.24), "An uneven backdrop starts wider (%s)" % video.chroma.similarity)
	var held: Dictionary = video.chroma_memory.lookup(black_uri)
	check(held.get("preset", "") == "picked" and held.get("color", "") == Color(0.5, 0.5, 0.5).to_html(false), "A colour kept is remembered with the film")
	video.close_video()
	video.open_local(black_uri, "black_backdrop.mp4", 0, true)
	check(video.chroma_wanted() and video.chroma.preset == "picked" and video.chroma.picked.to_html(false) == Color(0.5, 0.5, 0.5).to_html(false) and is_equal_approx(video.chroma.similarity, 0.24),
		"and comes back with it")
	_bind_mock_frame(video, video.media.session_id, 91)
	video.begin_key_pick()
	video.set_chroma_key(false)
	check(not video.chroma.picking() and not video.chroma.raw, "Turning ChromaKey off puts the eyedropper away")
	check(video.chroma_memory._valid_value({"preset": "blue", "similarity": 0.5, "smoothness": 0.1, "despill": 0.5}) and not video.chroma_memory._valid_value({"preset": "picked", "similarity": 0.5, "smoothness": 0.1, "despill": 0.5}),
		"Entries saved before stay valid; a picked colour needs its colour")

	# 4d. The layer's GLSL and the eye-buffer shader carry the same keying arithmetic.
	var header := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../native/xr-layer/chroma_glsl.h"))
	var native_glsl := ""
	for line in header.split("\n"):
		var first := line.find("\"")
		var last := line.rfind("\"")
		if first >= 0 and last > first: native_glsl += line.substr(first + 1, last - first - 1).replace("\\n", "\n")
	var include := FileAccess.get_file_as_string("res://shaders/video_chroma.gdshaderinc")
	var eye_start := include.find("vec2 chroma_cbcr(")
	var eye_end := include.find("vec3 chroma_clarity_sample(")
	var native_start := native_glsl.find("vec2 chroma_cbcr(")
	check(native_start >= 0 and eye_start >= 0 and eye_end > eye_start, "Both keying sources are found")
	var squeeze := func(code: String) -> String:
		var out := ""
		for line in code.split("\n"):
			if line.strip_edges().begins_with("//"): continue
			for ch in line:
				if not ch in [" ", "\t", "\r"]: out += ch
		return out
	check(native_start >= 0 and eye_end > eye_start
		and squeeze.call(native_glsl.substr(native_start)) == squeeze.call(include.substr(eye_start, eye_end - eye_start)),
		"chroma_glsl.h and video_chroma.gdshaderinc key with the same arithmetic")

	# 5. All 7 privacy, vault migration, rename relocation, discard, and USB identity hooks!
	var main := Main.new()
	main.settings_path = base.path_join("settings.cfg")
	main.display = MockDisplay.new()
	main.video = video
	var photo := preload("res://scripts/photo_display.gd").new()
	photo.mode_memory = ModeMemory.new(base.path_join("photo_modes"))
	photo.grade_memory.directory = base.path_join("photo_grades")
	main.photo = photo
	main.atmosphere = preload("res://scripts/atmosphere/atmosphere_controller.gd").new()
	main.atmosphere.memory.directory = base.path_join("atmosphere")
	# Main stays outside the tree. Let the controller own its field and sound via _ready.
	root.add_child(main.atmosphere)
	main.book = preload("res://scripts/book_reader.gd").new()
	main.book.mark_memory.directory = base.path_join("book_marks")
	for m in [video.track_memory, video.subtitle_layout_memory, video.subtitle_timing, video.subtitle_encoding, video.audio_timing, video.whisper_memory, video.narration.memory, video.listening.memory]:
		m.directory = base.path_join(str(m.get_instance_id()))
	var fav := FavoriteStore.new(base.path_join("favorites"))
	fav.platform = VaultMock.new()
	main.favorites = fav
	Privacy.configure(Privacy.ALL)
	Privacy.configure_file_settings(Privacy.ALL)
	Privacy.vault = fav
	# Create local + network chroma entries:
	var local_file := "file:///local_green.mp4"
	var net_file := "smb://srv1/share/net_green.mp4"
	video.chroma_memory.remember(local_file, {"preset": "green", "similarity": 0.45, "smoothness": 0.12, "despill": 0.6})
	video.chroma_memory.remember(net_file, {"preset": "blue", "similarity": 0.60, "smoothness": 0.08, "despill": 0.4})
	video.chroma_memory.save()
	# Rename relocation:
	var renamed_local := "file:///local_green_renamed.mp4"
	video.chroma_memory.relocate(local_file, renamed_local)
	video.chroma_memory.save()
	check(video.chroma_memory.lookup(local_file).is_empty() and video.chroma_memory.lookup(renamed_local).get("preset", "") == "green",
		"Relocation moves chroma_memory entry to renamed URI")
	# A favorite and a ChromaKey preference keep independent lifetimes.
	fav.protected = true
	fav.locked = false
	fav.toggle(renamed_local, "Green", "video")
	main._import_legacy_history()
	check(video.chroma_memory.entries.has(ChromaMemory.key_for(renamed_local)) and fav.lookup(renamed_local).private.is_empty(),
		"Adding a favorite leaves ChromaKey in per-file settings")
	fav.locked = true
	check(video.chroma_memory.lookup(renamed_local).get("preset", "") == "green",
		"The same file keeps its ChromaKey setting with favorites locked")
	fav.locked = false
	# Privacy disallow guard:
	Privacy.configure_file_settings(Privacy.NONE)
	check(not video.chroma_memory.remember("file:///private_blocked.mp4", ChromaMemory.defaults()),
		"Privacy NONE blocks writing chroma_memory")
	Privacy.configure_file_settings(Privacy.ALL)
	# Network-only clear vs full clear + discard_file_settings:
	video.open_local(net_file, "net_green.mp4", 0, true)
	check(video.chroma_wanted() and video.chroma.preset == "blue", "Opening saved network file restores blue ChromaKey")
	main._clear_file_settings(true)
	check(not video.chroma_wanted() and video.chroma_memory.lookup(net_file).is_empty(),
		"Clear network file settings discards live network ChromaKey and purges network chroma_memory")
	# A film without its own key starts from the last one set, only once the user turns the key on.
	var kept: Array = []
	video.chroma_start_changed.connect(func(style: Dictionary): kept.append(style.duplicate()))
	video.open_local("file:///first_blue.mp4", "first_blue.mp4", 0, true)
	video.set_chroma_key(true); video.set_chroma_preset("blue")
	video.preview_chroma_parameter("chroma_similarity", 62.0); video.commit_chroma_key()
	check(not kept.is_empty() and kept.back().preset == "blue" and is_equal_approx(float(kept.back().similarity), 0.62), "The last colour and values are offered for keeping")
	var told := kept.size()
	video.commit_chroma_key()
	check(kept.size() == told, "An unchanged key is not written again")
	video.open_local("file:///second_blue.mp4", "second_blue.mp4", 0, true)
	check(not video.chroma_wanted(), "The next film does not turn the key on by itself")
	video.set_chroma_key(true)
	check(video.chroma.preset == "blue" and is_equal_approx(video.chroma.similarity, 0.62), "Turned on, it starts from the last colour and values")
	video.set_chroma_key(false)
	video.open_local(renamed_local, "green.mp4", 0, true)
	check(video.chroma_wanted() and video.chroma.preset == "green" and is_equal_approx(video.chroma.similarity, 0.45), "A film's own key still comes first")
	var config := ConfigFile.new()
	config.set_value("video", "chroma_start", kept.back())
	var restarted := Video.new()
	restarted.load_picture_preferences(config)
	check(restarted.chroma.preset == "blue" and is_equal_approx(restarted.chroma.similarity, 0.62), "The start is still there after a restart")
	config.set_value("video", "chroma_start", {"preset": 7, "similarity": "x"})
	restarted.load_picture_preferences(config)
	check(restarted.chroma.preset in ["green", "blue"] and restarted.chroma.similarity > 0.0, "A damaged value falls back safely")
	restarted.free()
	# USB stable identity restore:
	var usb_stable := "usb://stable/" + "a".repeat(64) + "/green.mp4"
	var usb_ephemeral := "usb://conn99/green.mp4"
	video.chroma_memory.remember(usb_stable, {"preset": "blue", "similarity": 0.50, "smoothness": 0.15, "despill": 0.7})
	video.chroma_memory.save()
	video.open_local(usb_ephemeral, "green.mp4", 0, true)
	check(not video.chroma_wanted(), "Ephemeral USB URI starts without ChromaKey before identity resolves")
	video._restore_usb_mode(usb_stable)
	check(video.chroma_wanted() and video.chroma.preset == "blue",
		"Resolving stable USB identity asynchronously restores saved ChromaKey")
	video.set_chroma_key(false)
	Privacy.vault = null

	# 6. 4-Language Video Mode Menu layout, slider clear-menu, hit-box non-overlap, and Photo exclusion!
	var menu := Menu.new()
	menu.state_provider = main._menu_state
	menu.action_requested.connect(main._on_menu_action)
	menu.setting_requested.connect(main._on_player_setting)
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	menu.adjustment_committed.connect(main._on_player_adjustment_committed)
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	menu.toggle()
	video.open_local(flat_uri, "studio_green_2d.mp4", 0, true)
	_bind_mock_frame(video, video.media.session_id, 30)
	for lang in I18n.ids():
		I18n.use(lang)
		for proj in [0, 1, 2, 3]:
			video.set_projection(proj)
			menu._mode_open = true
			menu.refresh()
			var toggle_btn := button(menu, Menu.MODE_CHROMA)
			check(not toggle_btn.is_empty() and toggle_btn.enabled, "MODE_CHROMA present on proj %d in %s" % [proj, lang])
			check(button(menu, Menu.MODE_CHROMA_GREEN).is_empty() and button(menu, Menu.MODE_CHROMA_SIMILARITY).is_empty(),
				"ChromaKey off adds nothing but its switch to the mode popup (proj %d, %s)" % [proj, lang])
			var packed_btn := button(menu, Menu.MODE_PACKED)
			check(not packed_btn.is_empty() and absf(toggle_btn.rect.get_center().y - packed_btn.rect.get_center().y) < 0.001
				and toggle_btn.rect.position.x >= packed_btn.rect.end.x and packed_btn.enabled == (proj in [1, 2] and video.packed_mask_available()),
				"Native passthrough offers Alpha then ChromaKey side by side on proj %d (%s)" % [proj, lang])
			var mode_right := -INF
			for b in menu._buttons:
				if b.target >= 130 and b.target <= 170: mode_right = maxf(mode_right, b.rect.end.x)
			if not video.chroma_wanted():
				check(tap(menu, Menu.MODE_CHROMA) and video.chroma_wanted() and menu._mode_open, "Tapping MODE_CHROMA enables ChromaKey and keeps popup open (%s)" % lang)
			menu.refresh()
			var side_targets := [Menu.MODE_CHROMA_GREEN, Menu.MODE_CHROMA_BLUE, Menu.MODE_CHROMA_SIMILARITY, Menu.MODE_CHROMA_SMOOTHNESS, Menu.MODE_CHROMA_DESPILL]
			var side_ok := true
			for t in side_targets:
				var b := button(menu, t)
				side_ok = side_ok and not b.is_empty() and b.rect.position.x > mode_right
			check(side_ok, "ChromaKey on opens its side panel right of the mode popup with colour and all three sliders (proj %d, %s)" % [proj, lang])
			# Verify zero overlapping hit boxes among all buttons inside mode popup!
			var mode_buttons: Array = menu._buttons.filter(func(b): return b.target >= 130 and b.target <= 178 or b.target >= Menu.SLIDER_RESET_BASE + 174 and b.target <= Menu.SLIDER_RESET_BASE + 176)
			var overlap_found := false
			for i in mode_buttons.size():
				for j in range(i + 1, mode_buttons.size()):
					var inter: Rect2 = mode_buttons[i].rect.intersection(mode_buttons[j].rect)
					if inter.size.x > 0.001 and inter.size.y > 0.001:
						overlap_found = true
			check(not overlap_found, "Zero overlapping mode popup hit rects on proj %d in %s" % [proj, lang])
			video.set_chroma_key(false)
	for key in ["chroma_similarity", "chroma_smoothness", "chroma_despill"]:
		check(menu._clears_menu(key), "Dragging %s hides menu for live preview" % key)
	var photo_menu := preload("res://scripts/photo_menu.gd").new()
	photo_menu.state_provider = func(): return {"geometry": 0, "stereo": false, "has_video": true, "chroma_available": true}
	root.add_child(photo_menu)
	photo_menu.set_process(false)
	photo_menu._mode_open = true
	photo_menu.visible = true
	photo_menu.refresh()
	check(button(photo_menu, Menu.MODE_CHROMA).is_empty(), "Photo mode does not show video ChromaKey controls")
	photo_menu.free()

	menu.free()
	photo.free()
	video.close_video()
	video.free()
	main.book.free()
	main.atmosphere.free()
	main.free()
	origin.free()
	I18n.use("en")

	print("ChromaKey: %d checks, %d failures" % [checks, failures.size()])
	for message in failures:
		push_error(message)
	quit(0 if failures.is_empty() else 1)

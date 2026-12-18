extends SceneTree
## Portrait cutout of a photo that already holds its eyes (a VR180 SBS screenshot) or a 360 panorama:
## no 2D->3D, the mask follows the photo's own packing.
const Main := preload("res://scripts/main.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo_portrait_native_%d" % Time.get_ticks_usec()

class SupportedDisplay extends XrDisplay:
	func supports_passthrough() -> bool: return true

class Host extends RefCounted:
	var native := []
	var generated := []
	var depth := []
	var next_id := 1
	func prepare_photo_portrait(id: int, token: int, strength: float) -> bool:
		generated.append({"id":id,"token":token,"strength":strength}); return true
	func prepare_photo_portrait_native(id: int, token: int, layout: int) -> bool:
		native.append({"id":id,"token":token,"layout":layout}); return true
	func cancel_photo_portrait(_token: int) -> void: pass
	func cancel_photo(_id: int) -> void: pass
	func release_photo(_id: int) -> void: pass
	func prepare_photo_3d(id: int, strength: float) -> bool:
		depth.append({"id":id,"strength":strength}); return true
	func open_photo(_uri: String) -> int:
		next_id += 1; return next_id

class OldHost extends RefCounted:
	func prepare_photo_portrait(_id: int, _token: int, _strength: float) -> bool: return true
	func prepare_photo_3d(_id: int, _strength: float) -> bool: return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _mask(width: int, height: int, value: float) -> String:
	var mask := Image.create(width, height, false, Image.FORMAT_R8); mask.fill(Color(value, value, value))
	var path := folder.path_join("native-%dx%d-%d.r8" % [width, height, Time.get_ticks_usec()])
	FileAccess.open(path, FileAccess.WRITE).store_buffer(mask.get_data())
	return path

func _deliver(photo: Node3D, payload: Dictionary) -> void:
	photo._on_portrait(1, JSON.stringify(payload))
	var deadline := Time.get_ticks_msec() + 4000
	while not photo._portrait_next.is_empty() or photo._portrait_thread != null:
		if Time.get_ticks_msec() > deadline: break
		await create_timer(0.01).timeout

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var app := Main.new(); app.display = SupportedDisplay.new(); app.settings_path = folder.path_join("app.cfg"); root.add_child(app); app.set_process(false)
	app.settings.set_value("alpha", "keep_background", false)
	app.recent_menu.dismiss(); app.photo_active = true; app.player_menu = app.photo_menu
	app._update_background()
	app.photo.history_enabled = false; app.photo.mode_memory = Memory.new(folder.path_join("modes"))
	var photo: Node3D = app.photo; var host := Host.new(); photo.platform = host
	var image := Image.create(400, 200, false, Image.FORMAT_RGBA8); image.fill(Color.WHITE)
	var source := folder.path_join("vr180.png"); image.save_png(source)
	photo.queue.assign([{"uri":"file://" + ProjectSettings.globalize_path(source), "title":"vr180.png"}])
	photo.auto_depth = false
	photo._accept({"image":image, "thumbnail":image, "info":{}}, {"id":1, "index":0})
	photo.finish_transition()
	photo.set_projection(1); photo.set_stereo_layout(1)
	check(photo.geometry == 1 and photo.stereo_sbs and photo.can_portrait(), "A VR180 side-by-side photo can enter portrait")
	app.photo_menu.toggle()
	var button: Dictionary = app.photo_menu._buttons.filter(func(b): return b.target == app.photo_menu.PHOTO_PORTRAIT)[0]
	check(button.enabled, "The portrait control is clickable on a VR180 photo")
	app.photo_menu.dismiss()
	photo.platform = OldHost.new()
	check(not photo.can_portrait(), "Without the native cutout the VR180 portrait control stays unavailable")
	photo.platform = host

	app._on_photo_action("photo_portrait")
	check(photo.portrait_requested and not photo.portrait_enabled and host.depth.is_empty() and host.generated.is_empty(), "A VR180 portrait never converts 2D to 3D")
	check(host.native.size() == 1 and host.native[0].layout == 1 and host.native[0].token == photo._portrait_epoch, "The native cutout is requested once in side-by-side packing")
	check(photo.geometry == 1 and photo.stereo_sbs, "The VR180 projection stays as it was")
	check(app._person_passthrough(), "The VR180 cutout shows over passthrough")
	photo._on_portrait(1, JSON.stringify({"state":"preparing", "token":photo._portrait_epoch,"matte_warmup":"first"}))
	check(photo.portrait_requested and photo.snapshot().portrait_warmup == "First use: warming up the portrait model", "Native portrait is still pending during GPU preparation")
	app.photo_menu.visible = false
	check(app._playback_status_caption().get("caption") == app.I18n.t("First use: warming up the portrait model"), "A hidden toolbar leaves the portrait HUD visible")
	var payload := {"state":"ready", "token":photo._portrait_epoch, "path":_mask(1024, 512, 1.0), "width":1024, "height":512, "format":"r8_native", "layout":1}
	var stale := payload.duplicate(); stale.token -= 1
	photo._on_portrait(1, JSON.stringify(stale)); check(photo._portrait_next.is_empty(), "An old request cannot supply the VR180 mask")
	check(photo._full_image == null, "Without a compositor layer the full photo is not kept")
	photo._full_image = image # as when the compositor layer shows the photo
	await _deliver(photo, payload)
	check(photo.portrait_warmup_caption().is_empty(), "Native cutout completion clears preparation")
	check(photo.portrait_enabled and photo._portrait_texture != null and photo._portrait_texture.get_width() == 1024, "The VR180 mask enables the cutout")
	check(photo._portrait_mask.size() == 400 * 200, "The compositor mask matches the full photo")
	photo._full_image = null
	check(photo.material.get_shader_parameter("portrait_enabled") and photo.material.get_shader_parameter("portrait_native"), "The shader samples the mask in the photo's own packing")
	check(not photo.material.get_shader_parameter("photo_stereo"), "The photo's own eyes are shown, not a generated pair")
	check(photo.autoplay_ready() or not photo.layer_shown, "Autoplay does not wait for a 3D strength the native cutout never has")
	check(photo.snapshot().get("portrait_requested") and photo.snapshot().get("portrait_enabled"), "The menu reads the VR180 portrait as active")
	app._on_photo_action("photo_portrait")
	check(not photo.portrait_requested and not photo._portrait_native and photo._portrait_texture == null, "Leaving the VR180 portrait drops its mask")
	check(not photo.material.get_shader_parameter("portrait_native"), "The shader returns to its normal mask packing")

	# A mono 360 panorama: one eye, its own packing.
	photo.set_stereo_layout(0); photo.set_projection(3)
	check(photo.geometry == 3 and not photo.stereo_sbs and photo.can_portrait(), "A 360 panorama can enter portrait")
	app._on_photo_action("photo_portrait")
	check(host.native.size() == 2 and host.native[1].layout == 0 and host.depth.is_empty(), "A mono panorama asks for a one-eye native cutout")
	var wrong := {"state":"ready", "token":photo._portrait_epoch, "path":_mask(1024, 512, 1.0), "width":1024, "height":512, "format":"r8_native", "layout":1}
	await _deliver(photo, wrong)
	check(not photo.portrait_requested and photo.portrait_error == "Portrait unavailable", "A mask in another packing is refused")
	app._on_photo_action("photo_portrait")
	var none := {"state":"error", "token":photo._portrait_epoch, "error":"PHOTO_NO_PERSON"}
	photo._on_portrait(1, JSON.stringify(none))
	check(not photo.portrait_requested and photo.portrait_error == "No person detected", "A panorama without a person says so")

	# An ordinary flat photo still uses the generated 3D portrait.
	photo.set_projection(0)
	app._on_photo_action("photo_portrait")
	check(host.depth.size() == 1 and host.native.size() == 3, "A flat mono photo keeps the 2D->3D portrait")
	app._on_photo_action("photo_portrait")

	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	print("photo portrait native checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if failures else 0)

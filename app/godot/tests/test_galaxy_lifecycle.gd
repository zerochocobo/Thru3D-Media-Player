extends SceneTree
## Full player routes with synthetic tracked hands and a recording OpenXR bridge.
## Keep the concert and its large resources out of this script's dependencies:
## the cache checks below must observe only what a scene selection itself loads.
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const Records := preload("res://tests/test_galaxy_screens.gd")
const Palm := preload("res://scripts/hand_pointer.gd")
const Playback := preload("res://tests/test_player_menu.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Diagnostics := preload("res://scripts/playback_diagnostics.gd")
const ID := "galaxy_concert"
const ROOT := "res://environments/galaxy_concert/"
const RGB := "#f75a81"
const HEAVY := ["assets.tres", "stage.scn", "garden.scn", "eclipse.png", "grandstand.png",
	"audio/stands.ogg", "audio/ovation.ogg", "audio/sparks.ogg", "audio/vapour.ogg", "audio/flame.ogg",
	"people/ensemble.scn", "people/costumes.webp", "mid/rows.scn", "mid/bodies.webp", "mid/arms.webp",
	"cosmos/firmament.scn", "res://backgrounds/eso0932a.jpg"]

class Display extends XrDisplay:
	func supports_passthrough() -> bool: return true

class ReportPlugin extends RefCounted:
	var response := 1
	var snapshot := ""
	var calls: Array[String] = []
	func queue_capability_refresh(encoded: String) -> int:
		snapshot = encoded
		calls.append("queue")
		return response
	func cancel_capability_refresh() -> void:
		calls.append("cancel")

class Player extends "res://scripts/main.gd":
	var desk_rays := {}
	func _ray(hand: String) -> Variant:
		if desk_rays.has(hand): return desk_rays[hand]
		return super._ray(hand)
	var synchronous_reports := 0
	func _write_capability_report(_encoded: String) -> void:
		synchronous_reports += 1
	var grip := XRPositionalTracker.new()
	var left_grip := XRPositionalTracker.new()
	var joints := XRHandTracker.new()
	var focus := true
	func _hand_action_tracker(hand: String) -> XRPositionalTracker: return grip if hand == "right_hand" else left_grip
	func _hand_tracker(hand: String) -> XRHandTracker: return joints if hand == "right_hand" else null
	func _input_focused() -> bool: return focus
	func _head_tracked() -> bool: return true

var app: Player
var host: Node3D
var directory: String
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("FAIL: " + label)

func _start() -> void:
	app = Player.new()
	app.settings_path = directory.path_join("settings.cfg")
	app.display = Display.new()
	root.add_child(app)
	# Advance the input and presentation owners explicitly. The scene loader
	# and the scenery controller still receive ordinary process callbacks.
	app.set_process(false)
	app.video.set_process(false)
	app.photo.set_process(false)
	app.report_timer.stop()
	app.video.history_enabled = false
	app.photo.history_enabled = false
	app.video.mode_memory = Playback.Memory.new(directory.path_join("modes.cfg"))
	app.video.recent_files = Playback.Catalog.new(directory.path_join("recent.cfg"))
	app.video.platform = Playback.Host.new()
	app._late.need("scenery")
	_close_menus()

func _close_menus() -> void:
	if app.scenery_menu.visible: app.scenery_menu.dismiss()
	for menu in [app.recent_menu, app.video_menu, app.photo_menu, app.music_menu]:
		if menu: menu.dismiss()
	app.player_menu = app.video_menu

func _settle(id: String) -> bool:
	var deadline := Time.get_ticks_msec() + 62000
	while Time.get_ticks_msec() < deadline:
		if not app.scenery.global_background_pending() and (not host or not host.loading): break
		await process_frame
	app._update_background()
	_close_menus()
	await process_frame
	var ready: bool = app.background.choice == id and not app.scenery.global_background_pending() \
		and (id != ID or app._concert_active())
	check(ready, "settled in " + id + " " + app.scenery._error)
	return ready

func _empty_cache(label: String) -> void:
	var retained: Array[String] = []
	for key: String in HEAVY:
		if ResourceLoader.has_cached(key if key.begins_with("res://") else ROOT + key):
			retained.append(key)
	check(retained.is_empty(), label + " releases the asset bundle " + str(retained))

func _active(label: String) -> void:
	check(host.active and host._model and host.sticks, label + " active")
	check(app.xr_camera.global_position.is_equal_approx(Layout.EYE), label + " seat")
	check(app.display.environment.sky == host.cosmos().sky, label + " sky")
	check(app.cinema_environment == host and app._cinema_scene_active(), label + " active cinema")
	check(host.fan == Color(RGB) and not host.wave_enabled and not host.lights, label + " saved cheering settings")
	check(ResourceLoader.has_cached(ROOT + "eclipse.png"), label + " poster in use")
	var model: Node3D = host._model
	var time: Variant = model._surfaces.Poster.get_shader_parameter("clock")
	check(time is float and is_equal_approx(time, model._surfaces.Returns.get_shader_parameter("clock"))
		and is_equal_approx(time, model.clock), label + " matching poster clocks")

func _run() -> void:
	directory = ProjectSettings.globalize_path("res://../../build/galaxy-concert/lifecycle-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(directory)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.set_value("ui", "layout", "classic" if "classic" in OS.get_cmdline_user_args() else "modern")
	check(config.save(directory.path_join("settings.cfg")) == OK, "isolated settings")
	_start()
	var before := app.xr_origin.global_transform
	_empty_cache("startup")
	app.scenery.select("global", ID)
	host = app.concert_environment
	app.scenery.select("global", "dark")
	await _settle("dark")
	_empty_cache("cancel")
	app.scenery.select("global", ID)
	if not await _settle(ID): return _finish()
	app._on_setting_changed("concert_color", RGB)
	app._on_setting_changed("concert_lights", false)
	app._on_setting_changed("concert_wave", false)
	for i in 3:
		var label := "visit " + str(i)
		_active(label)
		var model: WeakRef = weakref(host._model)
		var sky: WeakRef = weakref(host.cosmos().sky)
		app.scenery.select("global", "dark")
		await _settle("dark")
		check(not host._model and not host.active and not host.sticks and not app._concert_active(), label + " released")
		check(app.xr_origin.global_transform.is_equal_approx(before), label + " original rig")
		check(model.get_ref() == null and sky.get_ref() == null, label + " dropped nodes")
		_empty_cache(label)
		app.scenery.select("global", ID)
		if not await _settle(ID): return _finish()
	_active("reopen")
	app.free()
	host = null
	for i in 3: await process_frame
	_empty_cache("player closed inside the concert")
	_start()
	host = app.concert_environment
	if not await _settle(ID): return _finish()
	_active("restart")
	await _desk()
	_house_audio()
	app._on_setting_changed("concert_lights", true)
	_own_stick()
	_grip_taps()
	await _streaming()
	app._on_setting_changed("concert_wave", true)
	_controller_axes()
	_hands(false)
	_hands(true)
	await _movies()
	app.scenery.select("global", "dark")
	await _settle("dark")
	_empty_cache("after films")
	app.scenery.select("global", ID)
	# A strong reference to the Thread also retains its returned bundle.
	var pending: WeakRef = weakref(host._thread)
	check(host.loading and pending.get_ref() != null, "Final visit starts a background read")
	app.free()
	host = null
	check(pending.get_ref() == null, "Exit joins and releases the pending read")
	for i in 3: await process_frame
	_empty_cache("player closed while the concert was loading")
	_finish()

func _finish() -> void:
	if is_instance_valid(app): app.free()
	print("Galaxy lifecycle: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _aim(hand: String, key: int) -> void:
	var eye := app.xr_camera.global_position
	var direction := Vector3.FORWARD if key < 0 else eye.direction_to(host._model.desk.button_center(key))
	app.desk_rays[hand] = [eye,direction]

func _desk() -> void:
	var deadline := Time.get_ticks_msec() + 12000
	while host._warming and Time.get_ticks_msec() < deadline: await process_frame
	var bank: Node3D = host._model.show_fx
	var side := "right_hand"
	for i in 4:
		check(not bank.get_child(i).visible,"No stray cue after shader warmup")
		_aim(side,i)
		app._on_controller_button("trigger_click",side)
		check(host.console_presses.get(side,-1) == i and bank.remaining(i) == 0.,"Cue waits for release %d" % i)
		app._on_controller_release("trigger_click",side)
		check(bank.remaining(i) == 1. and not app._active_menu(),"Key %d fires without opening a menu" % i)
	check(not host.lights and not host.follow_active() and host.console_presses.is_empty(),"Desk is independent of cheering")
	bank.advance(.3,Color.BLACK)
	var remaining: float = bank.remaining(3)
	app._on_controller_button("trigger_click",side)
	app._on_controller_release("trigger_click",side)
	check(remaining < 1. and bank.remaining(3) == remaining,"Repeat ignored while busy")
	bank.clear()
	_aim(side,0)
	app._on_controller_button("trigger_click",side)
	_aim(side,1)
	app._on_controller_release("trigger_click",side)
	check(bank.remaining(0) == 0. and bank.remaining(1) == 0. and not app._active_menu(),"No slip to another key")
	app._on_controller_button("trigger_click",side)
	_aim(side,-1)
	app._update_controller_feedback(.02)
	_aim(side,1)
	app._on_controller_release("trigger_click",side)
	check(bank.remaining(1) == 0.,"Sliding off cancels a press even if the ray returns")
	app._on_pointer_button("trigger_click",side)
	app._cancel_pointer(side)
	check(host.console_presses.is_empty() and bank.remaining(1) == 0.,"Lost hand cancels cue")
	app._on_pointer_button("trigger_click",side)
	app._on_pointer_release("trigger_click",side)
	check(bank.remaining(1) == 1. and not app._active_menu(),"Hand pointer path")
	app._on_session_control("scene_settings")
	check(app.scenery_menu.visible and not app._concert_press(side),"Settings own the pointer")
	_close_menus()
	bank.advance(6.,Color.BLACK)
	for i in 4: check(not bank.get_child(i).visible,"Auto stop %d" % i)
	host.cancel_console()
	app.desk_rays.clear()

func _house_audio() -> void:
	var sound: Node = host._model.sound
	var fx: Node3D = host._model.show_fx
	fx.clear()
	host.sound_available = true
	host.preview_volume(25.)
	host._process(2.)
	check(sound.bed.playing and sound.bed.stream.loop and absf(sound.level-.25)<.001,"Ambient loop at selected volume")
	for i in 4:
		check(fx.fire(i) and sound.effects[i].playing == (i != 0),"Cue starts audio %d" % i)
	var heard := 0.
	while heard < .3 and not sound.effects[0].playing:
		host._process(1./72.)
		heard += 1./72.
	check(heard > .04 and heard < .1,"The sharp crackle waits to cross the pit, %.3f s" % heard)
	for i in 3:
		var voice: Node = sound.effects[i]
		check(voice is AudioStreamPlayer3D and voice.playing and voice.global_position.is_equal_approx(host._model.global_transform*sound.STAGE),"Cue sounds from the stage %d" % i)
	host.film_playing = true
	host._process(.5)
	check(absf(sound.level-.0875)<.001 and sound.bed.playing,"Movie ducks the crowd")
	for i in 4:
		check(absf(sound.effects[i].volume_linear-.0875*(1. if i == 3 else sound.CENTRE_GAIN))<.001,"Effects duck with film")
	host.preview_volume(0.)
	check(not sound.bed.playing,"Zero is silent immediately")
	for voice in sound.effects: check(not voice.playing,"Mute ongoing effects")
	host.film_playing = false
	host.preview_volume(100.)
	host._process(3.)
	check(sound.bed.playing and is_equal_approx(sound.level,1.),"Full range, resume with no stale cue")
	check(not sound.effects[3].playing,"No replay on unmute")
	sound.play_cue(0)
	host.preview_volume(0.)
	host.preview_volume(100.)
	host._process(.3)
	check(not sound.effects[0].playing,"Muting drops a sound still on its way")
	sound.mix_scene(.1,100.,false,host.lead.rounds+1)
	check(sound.effects[3].playing,"A new wave gets one response")
	host.sound_available = false
	host._process(.1)
	check(not sound.bed.playing and not sound.effects[3].playing,"Lost focus or competing audio")
	host.preview_volume(25.)
	fx.clear()

# Leading is off here, as it is on a first visit. Both hands still hold a stick
# that follows them, while nobody in the arena reacts to the strokes.
func _own_stick() -> void:
	_close_menus()
	host.suspend()
	var rounds: int = host.lead.rounds
	var held := true
	for i in 216:
		for side in 2:
			var tracker := app.left_grip if side == 0 else app.grip
			var p := app.xr_camera.position + Vector3((-.3 if side == 0 else .3) + .14 * sin(TAU * i / 72.), -.14, -.39)
			tracker.set_pose(&"grip", Transform3D(Basis.looking_at(Vector3.UP, Vector3.FORWARD), p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		app._update_concert_hands(1. / 72.)
		for side in 2:
			var stick: Node3D = host.sticks.get_child(side)
			var at: Vector3 = app.xr_origin.global_transform * (app.left_grip if side == 0 else app.grip).get_pose("grip").transform.origin
			held = held and stick.visible and stick.global_position.is_equal_approx(at)
	check(held and not host.wave_enabled, "Both hands keep a stick with leading off")
	check(host.lead.leader == -1 and host.lead.follow == 0. and host.lead.rounds == rounds, "Nobody follows while leading is off")
	app._show_player_menu()
	app._update_concert_hands(1. / 72.)
	check(not host.sticks.get_child(0).visible and not host.sticks.get_child(1).visible, "Controls put both sticks away")
	_close_menus()
	app.left_grip.invalidate_pose(&"grip")
	app.grip.invalidate_pose(&"grip")
	host.suspend()

func _raise(hand: String) -> void:
	var tracker := app.left_grip if hand == "left_hand" else app.grip
	var p := app.xr_camera.position + Vector3(-.3 if hand == "left_hand" else .3, -.14, -.39)
	tracker.set_pose(&"grip", Transform3D(Basis.looking_at(Vector3.UP, Vector3.FORWARD), p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)

func _frames(count: int) -> void:
	for i in count:
		app._update_concert_hands(1. / 72.)
		app._update_controller_feedback(1. / 72.)

func _tap(action: String, hand: String) -> void:
	app._on_controller_button(action, hand)
	_frames(1)
	app._on_controller_release(action, hand)
	_frames(1)

# A grip over a film shows the ray in the stick's place, and the next grip has to bring the stick back
# (user, 2027-01-01: gone at the first grip, and gripping again never returned it).
func _grip_taps() -> void:
	_close_menus()
	host.suspend()
	var video: Node3D = app.video
	var uri: String = video.local_uri
	video.local_uri = "file:///concert-grip.mp4"
	var eye := app.xr_camera.global_position
	for hand in ["left_hand", "right_hand"]:
		var stick: Node3D = host.sticks.get_child(0 if hand == "left_hand" else 1)
		app.desk_rays[hand] = [eye, Vector3.UP]
		_raise(hand)
		_frames(2)
		check(stick.visible and app._ray_reveal_allowed(), hand + " holds a stick over a film")
		for turn in 2:
			_tap("grip_click", hand)
			check(not stick.visible and app._ray_reveal.has(hand), hand + " grip shows the ray instead")
			_tap("grip_click", hand)
			check(stick.visible and not app._ray_reveal.has(hand), hand + " next grip brings the stick back")
		_tap("grip_click", hand)
		app._on_setting_changed("concert_lights", false)
		_tap("grip_click", hand)
		check(app._ray_reveal.has(hand), hand + " keeps the ray where no stick waits")
		app._ray_reveal.clear()
		app._on_setting_changed("concert_lights", true)
	app.interface_move.cancel()
	app.controller_bindings.reset_inputs()
	app.desk_rays.clear()
	video.local_uri = uri
	host.suspend()

class Stream extends RefCounted:
	var sent := []
	func pc_input(_id: int, kind: int, x: int, y: int, _text: String) -> void: sent.append([kind, x, y])

# A computer on the big screen leaves the sticks and the desk to the hands that are not aiming at it
# (user, 2027-01-01: neither worked while connected to a PC).
func _streaming() -> void:
	_close_menus()
	host.suspend()
	app._late.need("pc")
	var pc: Node3D = app.pc_desktop
	var screen: Node3D = pc.screen
	var link := Stream.new()
	pc.platform = link
	pc.active = true
	pc._poll_due = Time.get_ticks_msec() + 600000
	screen.pixels = Vector2i(1920, 1080)
	screen.desktop = preload("res://scripts/web_browser_page.gd").new()
	screen.ready_for_input = true
	screen.show()
	pc._project()
	pc._live()
	check(app._active_menu() == null and pc.leaves_scene(), "A live stream is on the concert screen")
	var eye := app.xr_camera.global_position
	var picture := [eye, eye.direction_to(screen.global_position)]
	var away := [eye, Vector3.UP]
	var bank: Node3D = host._model.show_fx
	bank.clear()
	check(screen.hit(picture).is_finite() and not screen.hit(away).is_finite(), "One ray on the picture, one off it")
	for hand in ["left_hand", "right_hand"]: _raise(hand)
	var left: Node3D = host.sticks.get_child(0)
	var right: Node3D = host.sticks.get_child(1)
	app.desk_rays = {"left_hand": away, "right_hand": picture}
	_frames(40)
	check(left.visible and not right.visible, "The hand off the picture holds a stick, the mouse hand none")
	app.desk_rays.left_hand = picture
	_frames(10)
	check(left.visible, "A stick waved across the picture stays in the hand")
	_frames(20)
	check(not left.visible, "A hand that stays on the picture works the computer")
	app.desk_rays = {"left_hand": away, "right_hand": away}
	_frames(40)
	check(left.visible and right.visible, "Both sticks return")
	for i in 4:
		link.sent.clear()
		_aim("right_hand", i)
		_frames(2)
		check(host.console_hover.get("right_hand", -1) == i and not right.visible, "Desk key %d is pointed at" % i)
		app._on_controller_button("trigger_click", "right_hand")
		app._on_controller_release("trigger_click", "right_hand")
		check(bank.remaining(i) == 1. and pc.state == "live" and app._active_menu() == null, "Desk key %d fires over a stream" % i)
		check(not link.sent.any(func(event): return event[0] == 1), "Desk key %d clicks nothing on the computer" % i)
	bank.clear()
	# The computer keeps its own clicks, and a key held from the desk cannot fire over the picture.
	app.desk_rays.right_hand = picture
	link.sent.clear()
	app._on_controller_button("trigger_click", "right_hand")
	app._on_controller_release("trigger_click", "right_hand")
	check(link.sent.filter(func(event): return event[0] == 1).size() == 2 and host.console_presses.is_empty(), "A click on the picture is the computer's")
	_aim("right_hand", 1)
	app._on_controller_button("trigger_click", "right_hand")
	app.desk_rays.right_hand = picture
	app._on_controller_release("trigger_click", "right_hand")
	check(bank.remaining(1) == 0. and host.console_presses.is_empty() and pc._buttons_down.is_empty(), "Sliding onto the picture cancels the key")
	# A window floating before the desk takes the press meant for it.
	_aim("right_hand", 2)
	var ray: Array = app.desk_rays.right_hand
	screen.cinema = {}
	screen.global_transform = Transform3D(Basis.looking_at(ray[1], Vector3.UP), ray[0] + ray[1] * .3)
	check(app._concert_key("right_hand", ray).is_empty() == screen.hit(ray).is_finite() and screen.hit(ray).is_finite(), "A window in front covers the desk")
	pc._project()
	# The whole frame, as the player runs it while streaming.
	app.desk_rays = {"left_hand": away, "right_hand": away}
	pc._aiming.clear()
	for i in 40: app._process(1. / 72.)
	check(pc.state == "live" and left.visible and right.visible, "Sticks stay up through the streaming frame, state " + str(pc.state))
	pc.ps_player = pc.Player.VR
	_frames(1)
	check(not left.visible and not right.visible and app._concert_key("right_hand", ray).is_empty(), "Controllers playing the game hold no sticks")
	pc.ps_player = pc.Player.NONE
	pc._controls()
	_frames(40)
	check(not left.visible and not right.visible and app._concert_key("right_hand", ray).is_empty(), "The stream's page owns the hands")
	pc.dismiss()
	pc.state = "list"
	pc.active = false
	screen.cinema = {}
	screen.desktop = null
	screen.hide()
	app.desk_rays.clear()
	app.left_grip.invalidate_pose(&"grip")
	app.grip.invalidate_pose(&"grip")
	app.controller_bindings.reset_inputs()
	bank.clear()
	host.cancel_console()
	host.suspend()
	await process_frame

func _controller_axes() -> void:
	_close_menus()
	host.suspend()
	# OpenXR grip -Z goes through the curled fingers towards the thumb.
	# Twist about that axis without moving the hand. The luminous end must
	# stay put even though grip +Y sweeps through a semicircle.
	for side in 2:
		var tracker := app.left_grip if side == 0 else app.grip
		var p := app.xr_camera.position + Vector3(-.26 if side == 0 else .26,-.14,-.44)
		var stick: Node3D = host.sticks.get_child(side)
		for direction in [Vector3.UP, Vector3(.5,.8,-.3).normalized(), Vector3(-.6,.8,0.)]:
			for twist in [0., PI*.5, PI]:
				var axes := Basis.looking_at(direction,Vector3.FORWARD) * Basis(Vector3.FORWARD,twist)
				tracker.set_pose(&"grip",Transform3D(axes,p),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
				app._update_concert_hands(1./72.)
				var target: Vector3 = app.xr_origin.global_transform * (p + direction * .344)
				check(stick.visible and stick.global_position.is_equal_approx(app.xr_origin.global_transform*p)
					and stick.to_global(Vector3.UP*.344).is_equal_approx(target),
					"Controller %d tip toward thumb at twist %.2f" % [side,twist])
		tracker.invalidate_pose(&"grip")
		host.suspend()

func _hands(optical: bool) -> void:
	_close_menus()
	host.suspend()
	var label := "optical" if optical else "controller"
	app.joints.has_tracking_data = optical
	app.joints.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	var eye := app.xr_camera.position
	var flags := Palm.POSITION_FLAGS | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_VALID | XRHandTracker.HAND_JOINT_FLAG_ORIENTATION_TRACKED
	var joints := {XRHandTracker.HAND_JOINT_WRIST: Vector3(0, 0, .085),
		XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL: Vector3(0, .03, 0),
		XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL: Vector3(0, -.03, 0)}
	var rounds: int = host.lead.rounds
	for i in 272:
		var p := eye + Vector3(.24 + .14 * sin(TAU * i / 72.), -.14, -.39)
		if optical:
			for joint in joints:
				app.joints.set_hand_joint_flags(joint, flags)
				app.joints.set_hand_joint_transform(joint, Transform3D(Basis.IDENTITY, p + joints[joint]))
		else:
			app.grip.set_pose(&"grip", Transform3D(Basis.looking_at(Vector3.UP, Vector3.FORWARD), p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		app._update_concert_hands(1. / 72.)
	var stick: Node3D = host.sticks.get_child(1)
	check(host.lead.leader == 1 and host.lead.rounds == rounds + 1 and stick.visible, label + " leads a wave")
	check(stick.global_basis.y.is_equal_approx(app.xr_origin.global_basis.y), label + " upright baton")
	if optical:
		# A tracked palm triangle carries its own orientation. Losing wrist
		# rotation alone must not reset a wave. Inferred positions still fail.
		var wrist := XRHandTracker.HAND_JOINT_WRIST
		app.joints.set_hand_joint_flags(wrist, Palm.POSITION_FLAGS)
		app._update_concert_hands(1. / 72.)
		check(stick.visible and host.lead.follow > .9, "Tracked joints without wrist rotation")
		app.joints.set_hand_joint_flags(wrist, XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)
		app._update_concert_hands(1. / 72.)
		check(not stick.visible and host.lead.leader == -1 and not host.lead.hands[1].valid, "Wrist position must be tracked")
		app.joints.set_hand_joint_flags(wrist, flags)
		app._update_concert_hands(1. / 72.)
		check(stick.visible and host.lead.leader == -1 and host.lead.rounds == rounds + 1, "Recovered wrist has no previous stroke")
	app._show_player_menu()
	app._update_concert_hands(1. / 72.)
	check(app._active_menu() != null and not stick.visible and host.lead.leader == -1 and host.lead.follow < 1., label + " opens player controls")
	for i in 24: app._update_concert_hands(1. / 72.)
	check(host.lead.follow == 0., label + " crowd settles behind the controls")
	_close_menus()
	app._update_concert_hands(1. / 72.)
	check(stick.visible and host.lead.follow == 0., label + " closing controls does not restart a wave")
	app.focus = false
	app._sync_scene_tracking_pause()
	app._update_concert_hands(1. / 72.)
	check(not stick.visible, label + " focus loss")
	app.focus = true
	app._sync_scene_tracking_pause()
	if optical: app.joints.set_hand_joint_flags(XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL, 0)
	else: app.grip.invalidate_pose(&"grip")
	app._update_concert_hands(1. / 72.)
	check(not stick.visible, label + " tracking loss")
	app.joints.has_tracking_data = false

func _refresh_timer() -> void:
	app._report_saved_ms = Time.get_ticks_msec() - Diagnostics.STEADY_REPORT_MS
	app._report_due_ms = 0
	app._on_report_timer()

func _flush_report() -> void:
	var deadline := Time.get_ticks_msec() + 12000
	while app._report_encoder and Time.get_ticks_msec() < deadline:
		await process_frame
	check(app._report_encoder == null, "Encoder reclaimed on the player thread")

func _reports(in_field: bool) -> void:
	var prior := [app.platform_plugin, Privacy.mode, app._report_tooling_until, app.status_label.visible]
	var plugin := ReportPlugin.new()
	app.platform_plugin = plugin
	Privacy.mode = Privacy.ALL
	app._report_tooling_until = -1
	app.status_label.visible = false
	app.synchronous_reports = 0
	app._reported_playback = []
	_refresh_timer()
	check(app.synchronous_reports == 1 and plugin.calls.is_empty(), "A playback transition is synchronous")
	app._report_due_ms = 0
	app._on_report_timer()
	check(app.synchronous_reports == 1 and plugin.calls.is_empty(), "Frame delivery cannot advance a refresh")
	_refresh_timer()
	if in_field:
		check(app._report_encoder != null and plugin.calls.is_empty(), "Encoding can leave the playback frame")
		await _flush_report()
		check(app.synchronous_reports == 1 and plugin.calls == ["queue"], "Only a steady film can queue a refresh")
		var data: Variant = JSON.parse_string(plugin.snapshot)
		check(data is Dictionary and data.background == ID and data.media.state == "playing"
			and data.gaze_pinch.has("permission") and data.controller_input.has("recent"), "Full diagnostic schema")
		app._save_report()
		check(plugin.calls == ["queue","cancel"] and app.synchronous_reports == 2, "Explicit report invalidates late writes")
		plugin.response = 0
		_refresh_timer()
		await _flush_report()
		check(not app._queued_capability_refresh and app.synchronous_reports == 3, "Queue rejection retries immediately")
		plugin.response = -1
		_refresh_timer()
		await _flush_report()
		check(not app._queued_capability_refresh and app.synchronous_reports == 3, "Disabled storage cannot retry")
		plugin.response = 1
		_refresh_timer()
		await _flush_report()
		check(app._queued_capability_refresh, "A later refresh still works")
		app.video.media.state = "paused"
		app.video.requested_play = false
		_refresh_timer()
		await _flush_report()
		check(not app._queued_capability_refresh and app.synchronous_reports == 4, "Pause is a synchronous transition")
		app.video.media.state = "playing"
		app.video.requested_play = true
		_refresh_timer()
		await _flush_report()
		check(not app._queued_capability_refresh and app.synchronous_reports == 5, "Resume is a synchronous transition")
		_refresh_timer()
		await _flush_report()
		check(app._queued_capability_refresh, "Steady playback after resume")
		Privacy.mode = Privacy.NONE
		app._save_report()
		check(not app._queued_capability_refresh and plugin.calls.back() == "cancel"
			and app.synchronous_reports == 5, "Private mode discards an older pending refresh")
		Privacy.mode = Privacy.ALL
		app._reported_playback = app._report_playback()
		var calls := plugin.calls.size()
		var saved := app.android_report
		app.android_report = {"nested": [{"counter": 12}]}
		_refresh_timer()
		app.android_report.nested[0].counter = 57
		await _flush_report()
		check(plugin.calls.size() == calls + 1 and JSON.parse_string(plugin.snapshot).android.nested[0].counter == 12,
			"The worker never reads mutable state from subsequent frames")
		app.android_report = saved
		_refresh_timer()
		calls = plugin.calls.size()
		Privacy.mode = Privacy.NONE
		await _flush_report()
		check(plugin.calls.size() == calls and not app._queued_capability_refresh, "Privacy can change during encoding")
		Privacy.mode = Privacy.ALL
		_refresh_timer()
		app._cancel_capability_refresh()
		await process_frame
		check(plugin.calls.size() == calls and not app._report_encoder and not process_frame.is_connected(app._finish_concert_report),
			"Clearing a refresh reclaims its task and callback")
		_refresh_timer()
		app._save_report()
		await process_frame
		check(plugin.calls.size() == calls and not app._report_encoder and app.synchronous_reports == 6,
			"A fresh synchronous capture takes priority over in-flight JSON")
		_refresh_timer()
		app.video.requested_play = false
		await _flush_report()
		check(plugin.calls.size() == calls, "A playback change during encoding invalidates the result")
		app.video.requested_play = true
		app.platform_plugin = RefCounted.new()
		app._reported_playback = app._report_playback()
		_refresh_timer()
		await _flush_report()
		check(app.synchronous_reports == 7, "An older plugin keeps the original report path")
	else:
		check(plugin.calls.is_empty() and app.synchronous_reports == 2, "Immersive video uses the original report path")
	app._cancel_capability_refresh()
	app.platform_plugin = prior[0]
	Privacy.mode = prior[1]
	app._report_tooling_until = prior[2]
	app.status_label.visible = prior[3]

func _movies() -> void:
	var video: Node3D = app.video
	var idle := host._model.stage.get_node("MainPoster") as MeshInstance3D
	var wings: Node3D = host._model.screens
	var old: Records.Layers = video.video_layer
	var recording := Records.Layers.new(Records.Bridge.new())
	Records.configure_recording(recording)
	video.video_layer = recording
	var hole := ShaderMaterial.new()
	hole.shader = Records.Hole
	hole.render_priority = -128
	for i in 2:
		var size := Vector2i(1920, 1080) if i == 0 else Vector2i(1080, 1920)
		var label := str(size)
		video.local_uri = "file:///fixture%d.mp4" % i
		video.media.begin(101 + i)
		video.media.state = "playing"
		video.media.format.width = size.x
		video.media.format.height = size.y
		video._waiting_first = false
		video.requested_play = true
		video.geometry = 0
		video.stereo_sbs = false
		video._apply_geometry()
		app._update_background()
		app._sync_cinema_screen()
		video.panel.visible = true
		video.video_layer_shown = recording.show(video, app.xr_origin, Records.Layers.SURFACE, Vector2(size))
		video.panel.material_override = hole
		wings._process(0.)
		check(not idle.visible and wings.showing and recording._sent_count == 3, label + " playing")
		if i == 0:
			await _reports(true)
			_window_gestures()
			_aim("left_hand",2)
			app._on_controller_button("trigger_click","left_hand")
			app._on_controller_release("trigger_click","left_hand")
			check(host._model.show_fx.remaining(2) == 1. and not app._active_menu() and video.requested_play,
				"Playing film and trigger release stay independent")
			app.desk_rays.clear()
			host.cancel_console()
		video.media.state = "paused"
		video.requested_play = false
		app._sync_cinema_screen()
		wings._process(0.)
		check(wings.showing and not idle.visible and recording._sent_count == 3, label + " paused")
		if i == 0:
			host.suspend()
			_sweep(true, "Ordinary pause still permits cheering")
			app.grip.invalidate_pose(&"grip")
		app._on_session_control("scene_settings")
		app._update_concert_hands(.02)
		check(app.scenery_menu.visible and wings.showing, label + " scene controls while paused")
		_close_menus()
		app.temporary_passthrough = true
		app._update_background()
		check(not host.active and not wings.showing and not wings.is_processing() and recording._sent_count == 1, label + " passthrough withdraws wings")
		app.temporary_passthrough = false
		app._update_background()
		check(host.active and wings.is_processing(), label + " return from passthrough")
		check(host._model.show_fx.remaining(2) == 0. and host.console_presses.is_empty(),label + " no stale cues")
		video.video_layer_shown = recording.show(video, app.xr_origin, Records.Layers.SURFACE, Vector2(size))
		wings._process(0.)
		check(wings.showing and recording._sent_count == 3, label + " wings back after resubmission")
		video.geometry = 3
		video._apply_geometry()
		app._update_background()
		check(not host.active and not wings.showing and not wings.is_processing() and recording._sent_count <= 1, label + " immersive switch")
		if i == 0:
			video.media.state = "playing"
			video.requested_play = true
			await _reports(false)
			video.media.state = "paused"
			video.requested_play = false
		video.geometry = 0
		video._apply_geometry()
		app._update_background()
		check(host.active and not idle.visible and wings.is_processing(), label + " return to flat")
		video.video_layer_shown = false
		recording.hide(video)
		video.panel.material_override = video.material
		video.media.state = "closed"
		video.local_uri = ""
		app._update_background()
		check(idle.visible and not wings.showing and not wings.is_processing(), label + " close film")
	video.video_layer = old
	recording._provider.free()


# Use the same horizontal movement during editing and ordinary viewing.
# A window edit must immediately end a lead, with no pending stroke on release.
func _sweep(allowed: bool, label: String) -> void:
	var rod: Node3D = host.sticks.get_child(1)
	var eye := app.xr_camera.position
	var clean := true
	for i in 36:
		var p := eye + Vector3(.12+.007*i,-.14,-.39)
		app.grip.set_pose(&"grip",Transform3D(Basis.looking_at(Vector3.UP,Vector3.FORWARD),p),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		app._update_concert_hands(1./72.)
		if i == 0 or not allowed:
			# The arms may still be easing out of the last stroke for .3 s.
			clean = clean and rod.visible == allowed and host.lead.leader == -1 and (host.lead.follow == 0. or (not allowed and i < 24))
	check(clean and host.active and app._active_menu() == null and (not allowed or host.lead.follow>.9), label)

func _window_gestures() -> void:
	var head := app.xr_camera.global_transform
	for pip: RefCounted in [app.video.pip,app.airplay_session.pip]:
		var label := "Movie" if pip == app.video.pip else "AirPlay"
		pip.set_count(1,head)
		var window: Node3D = pip.windows[1]
		_sweep(true,label+" idle window permits cheering")
		var ray := [head.origin,head.origin.direction_to(window.global_position)]
		var pose := Transform3D(Basis.looking_at(ray[1]),head.origin)
		check(pip.press("right_hand","grip_click",ray,pose,head) and pip.capturing(), label+" grip")
		_sweep(false,label+" move suppresses cheering")
		check(pip.release("right_hand","grip_click"),label+" grip release")
		_sweep(true,label+" cheering after move")
		var corner: Vector2 = window.corner_point(3)
		ray[1] = head.origin.direction_to(window.to_global(Vector3(corner.x,corner.y,0.)))
		check(pip.press("right_hand","trigger_click",ray,null,head) and not pip.resize.is_empty(),label+" resize")
		_sweep(false,label+" resize suppresses cheering")
		check(pip.release("right_hand","trigger_click"),label+" resize release")
		if pip == app.video.pip:
			window.requested.emit(1,"select",0.)
			check(pip.selecting == 1,label+" selecting")
			_sweep(false,label+" selection suppresses cheering")
			pip.cancel_interaction()
		pip.clear()
	var frame := app.passthrough_window
	app._show_player_menu()
	app._begin_window_passthrough(true)
	check(frame.drawing() and frame.surface == app.video and app._active_menu() == null,"Draw on movie without controls")
	_sweep(false,"Passthrough outline owns input before first press")
	var panel: Vector3 = app.video.panel.global_position
	check(frame.press("right_hand",head.origin,head.origin.direction_to(panel)), "Start passthrough outline")
	frame.drag(head.origin,head.origin.direction_to(panel+Vector3(4.,2.,0.)))
	_sweep(false,"Passthrough outline suppresses cheering")
	app._finish_window_draw("right_hand")
	check(frame.shown() and app._active_menu() == app.player_menu,"Finish outline")
	_close_menus()
	_sweep(true,"A fixed passthrough window permits cheering")
	app._end_window_passthrough()
	# These input owners also operate without a visible application menu.
	app.video.disc.menu_session = true
	_sweep(false,"Disc menu keeps the pointer without starting a wave")
	app.video.disc.menu_session = false
	_sweep(true,"Cheering resumes in the feature")
	app.book.active = true
	app.book.bar.hide()
	_sweep(false,"Page turns do not start a wave with book controls hidden")
	app.book.active = false
	_sweep(true,"Cheering resumes after the book closes")
	app.grip.invalidate_pose(&"grip")
	host.suspend()

extends SceneTree
## Exercise the real player entry, controller and pinch routing, music, draft,
## export thread and scene catalog together. Only physical poses are synthetic.
const R := "right_hand"
const L := "left_hand"
var app: Node
var d: Node
var samples := {}
var failures := 0
var checks := 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error("drawing: " + label)

func _initialize() -> void:
	_run.call_deferred()

func _sample(hand: String) -> Dictionary:
	return samples.get(hand, {})

func point(at: Vector3, hand: String = R, source: String = "controller") -> void:
	samples[hand] = {"pose":Transform3D(Basis.IDENTITY, at), "source":source}

func down() -> void:
	app._on_controller_button("trigger_click", R)

func up() -> void:
	app._on_controller_release("trigger_click", R)

func button(target: int) -> Vector3:
	for b in d.panel._buttons:
		if b.target == target: return b.node.global_position
	check(false, "missing wrist button " + str(target))
	return Vector3.ZERO

func click(target: int) -> void:
	var hand: String = d.pen
	var pointer: RefCounted = app.hand_pointers[hand]
	var eye: Vector3 = app.xr_camera.global_position
	var aim := button(target)
	var at := eye + Vector3(.15 if hand == R else -.15,-.08,-.15)
	pointer.source = "hand"
	pointer.ray = [at, (aim - at).normalized()]
	app._dispatch_hand_input({hand:{"pressed":true}})
	pointer.ray = null
	d.tick(.01)
	app._dispatch_hand_input({hand:{"released":true}})
	pointer.source = "none"

func _grab_both(center: Vector3) -> void:
	var old: Transform3D = d.space.world()
	var count := strokes()
	point(center + Vector3.LEFT * .10,L)
	point(center + Vector3.RIGHT * .10,R)
	app._on_controller_button("grip_click", L)
	var shift := Vector3(0,.04,0)
	point(center + Vector3.LEFT * .10 + shift,L)
	d.tick(.016)
	check(d.space.world().origin.is_equal_approx(old.origin+shift) and not d.panel.presented(), "a grip moves the work directly during painting")
	app._on_controller_button("grip_click", R)
	down()
	up()
	check(d.grab.held.size() == 2 and strokes() == count, "unrelated trigger cannot paint or release a grip")
	point(center + Vector3(-.15,-.03,0),L)
	point(center + Vector3(.15,.07,0),R)
	d.tick(.016)
	var both: Transform3D = d.space.world()
	check(both.basis.get_scale().x > old.basis.get_scale().x*1.5 and both.basis.x.normalized().y > .2, "grips resize and rotate")
	app._on_controller_release("grip_click", R)
	d.tick(.016)
	check(d.space.world().is_equal_approx(both), "letting go of one grip causes no jump")
	point(center + Vector3(-.15,-.03,.05),L)
	d.tick(.016)
	var last: Transform3D = d.space.world()
	check(last.origin.is_equal_approx(both.origin + Vector3.BACK*.05), "remaining grip continues from updated pose")
	samples.erase(L)
	d.tick(.016)
	app._on_controller_release("grip_click",L)
	check(not d.grab.active() and d.space.world().is_equal_approx(last), "grip tracking loss freezes the drawing")
	check(d.store.read().local.is_equal_approx(d.space.local), "grip placement persisted on tracking loss")

func _assist(at: Vector3, raised: Vector3) -> void:
	point(raised,L)
	point(at)
	d.tick(.2)
	click(d.panel.BRUSH+1)
	click(d.panel.PICK)
	check(d.picking, "eyedropper armed")
	down()
	up()
	check(not d.picking and d.canvas.brush == "round" and strokes() == 1, "sampling a stroke takes the brush without drawing")
	click(d.panel.MIRROR)
	click(d.panel.STRAIGHT)
	d.tick(.015)
	check(d.canvas.mirror and d.canvas.straight and d.guides.visible, "straight edge and mirror work together")
	point(at+Vector3(0,.04,0))
	down()
	point(at+Vector3(.05,.10,0))
	d.tick(.015)
	point(at+Vector3(.12,.04,0))
	d.tick(.015)
	up()
	check(strokes() == 3, "a mirrored pair committed")
	app._on_controller_button("ax_button",R)
	app._on_controller_release("ax_button",R)
	check(strokes() == 1, "pen A undoes both mirrored strokes")
	app._on_controller_button("ax_button",L)
	app._on_controller_release("ax_button",L)
	check(strokes() == 3, "palette X restores both")
	d.panel._activate(d.panel.UNDO)
	d.panel._activate(d.panel.MIRROR)
	d.panel._activate(d.panel.STRAIGHT)

func strokes() -> int:
	return d.canvas.snapshot().strokes.size()

func wait_output() -> void:
	for i in 500:
		if not d.output.busy: break
		await process_frame
	check(not d.output.busy, "output completed")

func _brush_entry() -> void:
	point(Vector3(.1,.1,-.4))
	app._open_toolbox("doodle")
	check(d.active and not d.panel.visible and not d.canvas.visible, "palette waits for first draw")
	down()
	d.tick(.016)
	check(d._owner.is_empty() and d.canvas.is_empty(), "no invisible ink during preparation")
	up()
	app._navigate_back()
	await process_frame
	check(not d.active and not d._brushes_ready and not d._brush_samples, "back cancels preparation")
	app.shader_warmup.settings.set_value("shader_warm", "doodle", app.shader_warmup.signature())
	app._open_toolbox("doodle")
	var samples: Node3D = d._brush_samples
	check(is_instance_valid(samples) and samples.get_child_count() == 6, "disk cache still primes six live brushes")
	var drawn := {}
	var until := Time.get_ticks_msec() + 30000
	while not d.panel.visible and Time.get_ticks_msec() < until:
		if is_instance_valid(samples):
			for item in samples.get_children():
				if item.is_visible_in_tree() and item.layers != 0:
					check(app.shader_warmup._alpha == 1.0, "sample only visible behind the veil")
					drawn[item.name] = true
		await process_frame
	check(d.panel.visible and d._brushes_ready and drawn.size() == 6, "all brush groups drawn before palette opens")
	check(d.canvas.is_empty() and not d.canvas.can_undo() and not d.canvas.triangles() and d.store.read().is_empty(), "samples leave no edits")
	var programs := {}
	for key in d.canvas._materials:
		if d.canvas._materials[key] is Shader: programs[key] = d.canvas._materials[key]
	check(programs.size() == 9, "include both glow passes and star glints")
	d.panel.request_close()
	await process_frame
	check(not is_instance_valid(samples), "sample meshes released")
	app._open_toolbox("doodle")
	check(d.panel.visible and not d._brush_samples, "second visit needs no warm-up")
	d.canvas.color = d.panel.COLORS[3]
	for kind in d.canvas.Ink.BRUSHES:
		d.canvas.brush = kind
		check(d.canvas.begin_stroke(Vector3.ZERO), "first dab " + kind)
		d.canvas.end_stroke()
		var snapshot: Dictionary = d.canvas.snapshot()
		check(d.canvas.restore(snapshot), "restore " + kind)
		for key in programs:
			check(d.canvas._materials.get(key) == programs[key], "same shader after restore " + key)
	d.panel.request_close()

func _flight(at: Vector3) -> void:
	# Keep real main input, SceneImportController and motion. Only the room
	# content is a stand-in for a scan without reconstructed ground.
	var scene: Node = app.scene_import
	var room := Node3D.new()
	scene.add_child(room)
	scene._root = room
	scene.active_id = "drawing-test"
	scene.motion.attach(room,AABB(Vector3(-1,-1,-1),Vector3(2,2,2)),true)
	scene.present(true)
	scene.set_interaction("watch")
	app.scene_decor.present(false,false)
	app._open_toolbox("doodle")
	check(d.space.key == "scene:drawing-test" and d.space.can_move(), "imported room ready")
	point(at)
	down()
	up()
	var before: Transform3D = d.canvas.global_transform
	d.panel._activate(d.panel.MOVE)
	d.tick(.01)
	check(d.space.fly() and not app._cinema_input_blocked(), "movement can own input with palette visible")
	down()
	d.tick(.1)
	up()
	check(strokes() == 1 and not d.canvas.global_transform.is_equal_approx(before), "held trigger flies without painting")
	check(d.canvas.global_transform.is_equal_approx(room.global_transform * d.space.local), "same-frame canvas while flying")
	d.panel.request_close()
	check(not d.space.moving and scene.interaction == "watch" and app._cinema_input_blocked(), "back from flight restores input and stance")
	var after := room.transform
	point(at+Vector3(.05,0,0))
	down()
	d.tick(.01)
	up()
	check(strokes() == 2 and room.transform == after, "resume drawing at new viewpoint")
	d.panel._activate(d.panel.NEW)
	d.panel._activate(d.panel.CONFIRM_NEW)
	d.panel.request_close()
	scene.motion.detach()
	scene._root = null
	scene.active_id = ""
	scene.present(false)
	room.queue_free()
	app._update_background()

func _run() -> void:
	app = load("res://scenes/main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var logo: MeshInstance3D = app.xr_camera.get_node_or_null("StartupLogo")
	if logo:
		logo.ready_to_present = func(): return true
		await logo.finished
	await process_frame
	d = app.doodle
	app.settings_path = ProjectSettings.globalize_path("res://../../build/output/drawing/test-%d.cfg" % Time.get_ticks_usec()).simplify_path()
	app.settings.set_value("drawing", "left_handed", false)
	var folder := ProjectSettings.globalize_path("res://../../build/output/drawing/test-" + str(Time.get_ticks_usec())).simplify_path()
	DirAccess.make_dir_recursive_absolute(folder)
	d.store.directory = folder.path_join("private")
	d.store.desktop_downloads = folder.path_join("Download")
	d.sample_source = _sample
	var lib: Node = app.scene_decor.library
	lib.directory = folder.path_join("items")
	lib.load_catalog()
	app.background.choice = "dark"
	app._update_background()
	await _brush_entry()
	_flight(Vector3(.1,.1,-.4))
	var audio: Node = app.background_audio
	var wav := AudioStreamWAV.new()
	wav.mix_rate = 22050
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	var data := PackedByteArray()
	data.resize(22050 * 2 * 15)
	for i in 22050: data.encode_s16(i * 2, roundi(sin(i * TAU * 220.0 / 22050) * 3000))
	wav.data = data
	var track := folder.path_join("drawing.wav")
	check(wav.save_to_wav(track) == OK and audio.play_directory_file(track, "Drawing"), "play a WAV")
	var id: String = audio.current
	var rig: Transform3D = app.xr_origin.global_transform
	var eyes: RefCounted = app.gaze_pinch
	eyes.state = eyes.ON
	eyes._minute = eyes._fresh_minute()
	eyes.space_pro = true
	eyes._gaze_reported = true
	eyes._driving[L] = true
	app.RayMenuScript.eye_rays[L] = [Vector3.ZERO, Vector3.FORWARD]
	# Start this wrist test with both hands, not the previous flight's lone controller.
	var a := Vector3(.14, .1, -.54)
	var raised: Vector3 = app.xr_camera.global_position + Vector3(-.22,-.23,-.44)
	point(raised,L,"hand")
	point(a,R,"hand")
	app._open_toolbox("doodle")
	await process_frame
	check(eyes.paused and not eyes.owns_hands() and not eyes.drives(L) and not app.RayMenuScript.eye_rays.has(L), "drawing suppresses stale eye rays")
	check(d.active and d.space.ready and d.space.can_place(), "ready in the dark background " + str(d.space.key))
	check(app.xr_origin.global_transform == rig and not app.toolbox.visible, "scene and rig retained")
	# Real menu hit testing, then leave the button while the pinch is still held.
	d.tick(.2)
	check(d.panel.presented() and d.panel.composition_visible() and app.menu_composition.menus.has(d.panel), "raised wrist uses the shared layer")
	check(d.pen == R and d.wrist == L and d._tips[R].visible and not d._tips[L].visible, "one pen and one wrist")
	var pen_ray := [a, Vector3.RIGHT]
	var origin: Vector3 = app.xr_camera.global_position + Vector3(.15,-.08,-.15)
	var button_ray := [origin, origin.direction_to(button(d.panel.BRUSH+1))]
	check(app.hand_pointers[R].allow_quick_pinch.call(pen_ray) and not app.hand_pointers[L].allow_quick_pinch.call(pen_ray), "only the pen may repeat")
	check(not app.hand_pointers[R].allow_quick_pinch.call(button_ray), "no fast re-press on wrist buttons")
	d.panel._activate(d.panel.BRUSH+4)
	check(not app.hand_pointers[R].allow_quick_pinch.call(pen_ray), "no fast re-press with eraser")
	click(d.panel.BRUSH+1)
	check(d.canvas.brush == "neon" and strokes() == 0, "pinch captured by palette until release")
	app._dispatch_hand_input({L:{"pressed":true}})
	check(d._owner.is_empty(), "palette hand never inks")
	app._dispatch_hand_input({L:{"released":true}})
	d.panel._activate(d.panel.BRUSH)
	point(a)
	down()
	check(d._owner == R, "controller owns the pen")
	point(a + Vector3(.1, .02, 0))
	d.tick(.01)
	check(not d.panel.presented() and not d.panel.composition_visible(), "drawing tucks the menu away")
	point(a,L,"hand")
	app._dispatch_hand_input({L:{"pressed":true}})
	check(d._owner == R, "two presses do not start two pens")
	app._dispatch_hand_input({L:{"released":true}})
	up()
	check(strokes() == 1, "controller drew")
	check(d.canvas.global_transform.origin.is_equal_approx(a), "canvas starts at tip")
	var first: Transform3D = d.canvas.global_transform
	_assist(a, raised)
	point(raised,L,"hand")
	d.tick(.2)
	click(d.panel.SWAP)
	check(d.pen == L and d.wrist == R and app.settings.get_value("drawing","left_handed",false), "swap both roles from the wrist")
	point(app.xr_camera.global_position + Vector3(.22,-.23,-.44),R)
	d.tick(.2)
	click(d.panel.BRUSH+1)
	check(d.canvas.brush == "neon", "left hand selects from the right wrist")
	point(a,L,"hand")
	app._dispatch_hand_input({L:{"pressed":true}})
	point(a + Vector3(.01, .1, .02),L,"hand")
	d.tick(.01)
	samples.erase(L)
	d.tick(.01)
	check(d._owner.is_empty() and strokes() == 2, "lost joints finish the pinch")
	point(a,L,"hand")
	d.tick(.01)
	app._dispatch_hand_input({L:{"released":true}})
	check(strokes() == 2 and d.canvas.global_transform == first, "no bridging on reacquisition")
	d.tick(.2)
	click(d.panel.SWAP)
	check(d.pen == R and d.wrist == L, "swap back from the second wrist")
	for brush in [2,3]:
		d.panel._activate(d.panel.BRUSH+brush)
		point(a + Vector3(.02 * brush,.06,0))
		down()
		point(a + Vector3(.1,.09,0))
		d.tick(.01)
		if brush == 2: app._on_system_recentered()
		else: d.suspend()
		check(d._owner.is_empty(), "recenter or focus loss ends stroke")
		up()
	check(strokes() == 4, "four brushes")
	d.panel._activate(d.panel.BRUSH + 4)
	point(a)
	down()
	up()
	check(strokes() == 3, "eraser hits a stroke")
	d.panel._activate(d.panel.UNDO)
	check(strokes() == 4, "undo erase")
	d.panel._activate(d.panel.REDO)
	check(strokes() == 3, "redo erase")
	d.panel._activate(d.panel.UNDO)
	_grab_both(a)
	point(raised,L)
	d.tick(.2)
	click(d.panel.ADJUST)
	check(d.space.adjusting, "adjust via a real ray hit")
	d.panel._activate(d.panel.RESET_POSE)
	check(d.space.world().is_equal_approx(first), "reset restores pose before grabbing")
	point(a+Vector3.LEFT*.1,L,"hand")
	point(a+Vector3.RIGHT*.1,R,"hand")
	for hand in [L,R]: app._dispatch_hand_input({hand:{"pressed":true}})
	point(a+Vector3.LEFT*.15,L,"hand")
	point(a+Vector3.RIGHT*.15,R,"hand")
	d.tick(.016)
	check(d.grab.held.size()==2 and is_equal_approx(d.space.world().basis.get_scale().x,1.5), "two bare pinches resize without adding strokes")
	for hand in [L,R]: app._dispatch_hand_input({hand:{"released":true}})
	check(not d.grab.active() and strokes()==4, "both pinch releases consumed")
	point(a)
	d.panel._activate(d.panel.LARGER)
	check(d.space.world().basis.get_scale().x > 1, "resize in seated space")
	down()
	point(a+Vector3(.08,0,0))
	d.tick(.02)
	up()
	var before_bring: Basis = d.space.world().basis
	d.panel._activate(d.panel.BRING)
	d.tick(.01)
	check(before_bring.is_equal_approx(d.space.world().basis), "bring keeps scale and rotation")
	check((d.canvas.global_transform * d.canvas.bounds().get_center()).distance_to(app._head_pose().origin) < .61, "bring drawing to user")
	d.panel.request_close()
	var local: Transform3D = d.space.local
	d.panel._activate(d.panel.MUSIC)
	check(d.music_open and app.music_menu.visible and not d.panel.visible, "open playlist")
	app._on_session_control("toggle_eye_pointing")
	check(eyes.paused and eyes.startup_on, "music cannot re-enable eye pointing during drawing")
	await process_frame
	down()
	d.tick(.01)
	up()
	check(d._owner.is_empty() and strokes() == 4, "playlist never draws")
	app._navigate_back()
	check(d.active and d.panel.visible and not d.music_open and d.space.local == local, "playlist returns to same drawing")
	for i in 120:
		if audio.player.playing: break
		await process_frame
	check(audio.current == id and not audio.paused and audio.player.playing, "existing track still playing")
	d.panel.action.emit("music_toggle",null)
	check(audio.paused, "pause from drawing")
	d.panel.action.emit("music_toggle",null)
	check(not audio.paused, "resume from drawing")
	d.panel.request_close()
	check(not d.active and app.recent_menu.visible, "exit to library")
	check(eyes.active() and eyes.startup_on, "restore active eyes after drawing")
	eyes.choose(false, false)
	app.scenery.open()
	app._open_toolbox("doodle")
	check(d.panel.blocked() and not d.canvas.can_undo() and not app.scenery_menu.visible, "draft choice and fresh history")
	d.panel._activate(d.panel.RESUME)
	check(strokes() == 4 and d.space.local.is_equal_approx(local), "restore strokes and location")
	d.panel._activate(d.panel.FINISH)
	app.room_scene_locked = true
	d.tick(.01)
	check(not d.panel._state.can_place, "room lock keeps save and export")
	d.panel._activate(d.panel.PLACE)
	check(not d.output.busy and lib.items.is_empty(), "blocked placement does not submit")
	d.panel._activate(d.panel.EXPORT)
	d.panel._activate(d.panel.SAVE)
	await wait_output()
	var exports := DirAccess.get_files_at(d.store.desktop_downloads.path_join("Thru3D/Drawings"))
	check(exports.size() == 1 and exports[0].ends_with(".glb") and lib.items.is_empty(), "one public copy, no private item")
	var exports_dir: String = d.store.desktop_downloads
	d.store.desktop_downloads = track
	d.panel._activate(d.panel.EXPORT)
	await wait_output()
	check(d._status == "Could not export drawing" and strokes() == 4, "failed export keeps draft")
	d.store.desktop_downloads = exports_dir
	lib.busy = true
	d.panel._activate(d.panel.SAVE)
	check(not d.output.busy and lib.items.is_empty() and strokes() == 4, "busy library does not discard art")
	lib.busy = false
	d.panel._activate(d.panel.SAVE)
	await wait_output()
	check(lib.items.size() == 1 and lib.placed("dark").is_empty(), "private item only")
	app.room_scene_locked = false
	d.tick(.01)
	var expected: Vector3 = d.space.local * d.canvas.bounds().get_center()
	d.panel._activate(d.panel.PLACE)
	await wait_output()
	check(not d.active and app.scene_decor.decorating and lib.items.size() == 1, "reuse saved model on placement")
	check(eyes.paused and eyes.startup_on, "keep existing temporary eye pause after placement")
	var rows: Array = lib.placed("dark")
	check(rows.size() == 1, "placed exactly once")
	if rows.size() == 1:
		var transform: Transform3D = lib.unpack(rows[0].at)
		check(transform.origin.distance_to(expected) < .0001 and transform.basis.is_equal_approx(local.basis), "original scale and position")
	app.scene_decor.set_decorating(false)
	if d.active: d._close(false)
	app._open_toolbox("doodle")
	d.panel._activate(d.panel.NEW)
	d.panel._activate(d.panel.CONFIRM_NEW)
	check(not d.canvas.can_undo() and d.canvas.is_empty(), "new draft cannot undo into previous work")
	check(d.store.read().is_empty(), "new draft stays empty")
	d.panel._activate(d.panel.MIRROR)
	var anchor: Transform3D = d.space.world() * d.guides.mirror_pose
	var view: Transform3D = app._head_pose()
	d.head_provider = func(): return view.translated(Vector3.RIGHT*.23)
	point(a)
	down()
	check((d.space.world() * d.guides.mirror_pose).is_equal_approx(anchor), "moving the head before first stroke preserves the mirror")
	up()
	d.head_provider = app._head_pose
	d.panel._activate(d.panel.NEW)
	d.panel._activate(d.panel.CONFIRM_NEW)
	point(a)
	down()
	point(a+Vector3.ONE)
	d.tick(.01)
	check(d._owner.is_empty() and strokes() == 1, "tracking jump cannot draw a bridge")
	check(d._interruptions.get("tracking_jump") == 1, "cancelled jump counted for diagnostics")
	up()
	app.scene_decor.present(false,true)
	d.tick(.01)
	check(not d.space.ready and not d.canvas.visible, "switch places hides preview")
	check(d.store.flush(), "new draft written")
	var path: String = d.store._path()
	check(DirAccess.rename_absolute(path, path + ".bak") == OK, "simulate interrupted replacement")
	var bad := FileAccess.open(path,FileAccess.WRITE)
	bad.store_64(0xffffffff)
	bad.close()
	check(d.store.read().has("data"), "recover interrupted draft from backup")
	d.panel.request_close()
	app.scene_decor.present(false,false)
	for i in 300:
		await process_frame
		if not app.scene_props.busy and app.scene_decor._queue.is_empty(): break
	check(app.scene_props.items.size() == 1, "leave the scene and return to the saved model")
	app.scenery.open()
	app._open_toolbox("doodle")
	d.panel.request_close()
	check(app.scenery_menu.visible and not d.active, "return to scene menu")
	app._open_toolbox("doodle")
	d.panel._activate(d.panel.RESUME)
	check(strokes() == 1, "resume after backup recovery")
	# The first failed close offers a chance to export. Explicitly choosing
	# to close a second time must still work on a full / read-only device.
	d.store.directory = track
	d._dirty = true
	d.panel.request_close()
	check(d.active and d._status == d.DISCARD, "draft write failure requires confirmation")
	d.panel.request_close()
	check(not d.active, "can still exit when draft write fails")
	audio.release_directory_source()
	app.queue_free()
	await process_frame
	print("Spatial drawing session: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

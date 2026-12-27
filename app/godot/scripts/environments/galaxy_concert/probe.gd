extends RefCounted
## perf_tune companion for a stationary device. Only the existing Debug receiver
## can enter here. No changes to XR tracking, the input map, or the user's files.
# A one-shot stopwatch for selection through the first fully assembled draw.
# This measures app-side readiness, including any waits on the loading thread.
class Visit extends Node:
	var start := Time.get_ticks_usec()
	var last := start
	var gap := 0
	func _process(_delta: float) -> void:
		var app := get_parent()
		var now := Time.get_ticks_usec()
		gap = maxi(gap,now-last)
		last=now
		if now-start>60000000:
			queue_free()
			return
		if not app._concert_active() or not app.concert_environment._position_applied:
			return
		if app.concert_environment._warming or (app.shader_warmup and app.shader_warmup.busy()):
			return
		set_process(false)
		await RenderingServer.frame_post_draw
		if is_inside_tree() and app._concert_active():
			var end := Time.get_ticks_usec()
			app.set_meta(&"concert_visit",{"ms":(end-start)*.001,"largest_gap_ms":maxi(gap,end-now)*.001})
		queue_free()

# A fixed-duration rotation exercises all visibility transitions without commands
# being sent during a performance sample. Only used in the separate unattended test.
class Sweep extends Node:
	var duration: float
	var elapsed := 0.
	var initial: Transform3D
	var rig: Node3D
	var app: Node
	var eye: Vector3
	func _process(delta: float) -> void:
		elapsed += delta
		if not app._concert_active():
			queue_free()
			return
		if elapsed>=duration or not app._input_focused() or app._active_menu()!=null:
			rig.global_transform = initial
			queue_free()
			return
		rotate_seat(elapsed/duration)

	func rotate_seat(portion: float) -> void:
		var turn := Transform3D(Basis(Vector3.UP,-TAU*portion),Vector3.ZERO)
		turn.origin = eye-turn.basis*eye
		rig.global_transform = turn*initial

static func run(app: Node, args: Dictionary) -> void:
	if not OS.is_debug_build(): return
	if args.get("select","") in ["galaxy_concert","dark","cinema","private_beach"]:
		if str(args.select)=="galaxy_concert" and not app._concert_active():
			var previous := app.get_node_or_null("TestConcertVisit")
			if not previous:
				var visit := Visit.new()
				visit.name = "TestConcertVisit"
				visit.process_priority = 210
				app.add_child(visit)
				app.set_meta(&"concert_visit",{})
		app.scenery.select("global",str(args.select))
	var host: Node3D = app.concert_environment
	if app._concert_active() and args.has("ui"):
		match str(args.ui):
			"adjust": app._on_session_control("scene_settings")
			"scenes": app.scenery.open()
			"dismiss":
				if app.scenery_menu.visible: app.scenery_menu.dismiss()
	var data := {"choice":app.background.choice,"menu":app._active_menu()!=null,"active":app._concert_active(),
		"video":app.video.has_active_presentation(),"layer":app.video.video_layer_shown,
		"focused":app._input_focused(),"loading":host!=null and host.loading}
	data.visit = app.get_meta(&"concert_visit",{})
	data.refresh = app.get_meta(&"concert_refresh",{})
	data.warming = host!=null and (host._warming or (app.shader_warmup and app.shader_warmup.busy()))
	var layer: Variant = app.video.video_layer
	var xr: Variant = app.display.xr
	data.merge({"xr":str(xr.get_render_target_size()) if xr and xr.is_initialized() else "",
		"fraction":app.display.render_fraction(), "foveation":app.display.wanted_foveation(),
		"fixed":not app.display.dynamic_resolution,"video_info":app._fps_sample(),
		"pose":app._head_tracked(), "blocked":app._cinema_input_blocked(),
		"mode":app.video.stereo_layout()})
	if layer:
		data.merge({"max_layers":layer.runtime_layers,"capacity":layer.capacity(),
			"sent":layer._sent_count,"copies":layer._side_count})
	if args.has("fixed"): app.display.dynamic_resolution = not bool(args.fixed)
	if host and host.active:
		var model: Node3D = host._model
		if args.has("yaw") or args.has("pitch"):
			var yaw := clampf(float(args.get("yaw",0.)),-180.,180.)
			var pitch := clampf(float(args.get("pitch",0.)),-70.,85.)
			var camera: Camera3D = app.xr_camera
			var view := Basis.from_euler(Vector3(deg_to_rad(pitch),deg_to_rad(-yaw),0.))
			var pos := camera.global_position
			var rig: Node3D = app.xr_origin
			rig.global_basis = view*camera.global_basis.orthonormalized().transposed()*rig.global_basis
			rig.global_position += pos-camera.global_position
		if args.has("scan") and not host.has_node("TestSweep"):
			var sweep := Sweep.new()
			sweep.app = app
			sweep.rig = app.xr_origin
			sweep.initial = sweep.rig.global_transform
			sweep.eye = app.xr_camera.global_position
			sweep.duration = clampf(float(args.scan),12.,180.)
			sweep.name = "TestSweep"
			host.add_child(sweep)
		if args.has("cues"): host.set_debug_cues(bool(args.cues))
		if args.has("cue"): model.show_fx.fire(int(args.cue))
		data.cues = host.debug_cues
		data.house_audio = {"volume":host.volume,"playing":model.sound.bed.playing,
			"level":model.sound.level,"ducked":host.film_playing,"voices":0}
		for voice in model.sound.effects:
			if voice.playing: data.house_audio.voices += 1
		data.cue_count = host._cue_count
		data.fx_live = []
		for i in 4: data.fx_live.append(model.show_fx.remaining(i))
		if args.has("single"): host.debug_single = bool(args.single)
		if args.has("wave"): host.debug_beat = bool(args.wave)
		if args.has("color"): host.preview_color(str(args.color))
		if args.has("empty"): model.bowl.visible = not bool(args.empty)
		if args.has("near"): model.people.visible = bool(args.near)
		if args.has("middle"): model.middle.visible = bool(args.middle)
		if args.has("sky_only"): model.cosmos.set_sky_only(bool(args.sky_only))
		if args.has("beams"): model.stage.get_node("Spots").visible = bool(args.beams)
		data.merge({"wings":model.screens.showing,"single":host.debug_single,"motion":host.debug_beat,
			"applied":host._position_applied,"color":host.fan.to_html(false),"secondary":model.stage.get_node("WingPosters").visible,
			"tiers":model.bowl.get_meta("tier_count"),"full_bowl":model.bowl.visible and model.people.visible and model.middle.visible,
			"fx":model.stage.get_node("Spots").visible,"animated_sky":model.cosmos._rig.visible,
			"hot_clock":model.clock,"selected_lights":host.lights,"follow_enabled":host.wave_enabled,
			"scan":host.has_node("TestSweep"),"scenery_menu":app.scenery_menu!=null and app.scenery_menu.visible,
			"follow_active":host.follow_active(),"follow":host.lead.follow,"shows":host.lead.rounds,"near":model.people.count,"mid":model.middle.count,
			"floor":model.bowl.get_meta("floor_count"),"view":str(app.xr_camera.global_transform),
			"main":str(app.video._flat.size),"position_ms":app.video.control.display_position_ms(),
			"fps":Engine.get_frames_per_second(),"frame":app.video.media.state,"light":str(host._spill),
			"shader":str(app.video.panel.material_override),"drive":model._last_drive})
		if data.video and model.screens.showing and app.video.panel.is_visible_in_tree() and app.video.panel.mesh == app.video._flat:
			var eye: Vector3 = app.xr_camera.global_position
			data.sightlines = {"main": _sightline(eye, app.video.panel),
				"left": _sightline(eye, model.screens.get_node("Left")),
				"right": _sightline(eye, model.screens.get_node("Right"))}
		data["menu_view"] = app.scenery_menu.view if data.scenery_menu else ""
		if args.get("ui") == "sample": data["palette"] = _sample_palette(app)
	_output(data,str(args.get("_ticket","")))

# World-space pitch to the rendered panel centre, independent of head rotation.
static func _sightline(eye: Vector3, panel: Node3D) -> Dictionary:
	var offset := panel.global_position - eye
	return {"height_m": offset.y, "pitch_deg": rad_to_deg(atan2(offset.y, Vector2(offset.x, offset.z).length()))}

# Debug only. Read the actual ray hits and live preview, then cancel each
# drag in the same frame. Neither the palette nor the user's settings change.
static func _sample_palette(app: Node) -> Dictionary:
	var menu: Node3D = app.scenery_menu
	if not menu or not menu.visible or menu.view != "adjust" or not menu.modal.is_empty() or menu.has_pointer_capture() or menu.text_entry_active(): return {}
	var pair: Dictionary = menu.choices.color_fields.get(menu.concert_colors.PICKER_KEY, {})
	if pair.is_empty(): return {}
	var host: Node3D = app.concert_environment
	var origin: Vector3 = app.xr_camera.global_position
	if menu.concert_colors.current != "#" + host.fan.to_html(false): return {}
	var snapshot := {"before":host.fan.to_html(false)}
	for name in ["field", "strip"]:
		var face: MeshInstance3D = pair[name]
		var uv := Vector2(.731, .824) if name == "field" else Vector2(.141, .5)
		var offset: Vector2 = (uv - Vector2(.5, .5)) * face.mesh.size
		var direction := origin.direction_to(face.to_global(Vector3(offset.x, offset.y, 0)))
		var hit: Dictionary = menu.ray_hit(origin, direction)
		var control: Dictionary = menu.choices.targets.get(hit.get("target", -1), {})
		if control.get("kind") != "color_field" or control.strip != (name == "strip"): break
		menu.press_pointer("right_hand", origin, direction, true)
		snapshot[name] = host.fan.to_html(false)
		menu.cancel_pointer("right_hand")
	snapshot["after"] = host.fan.to_html(false)
	return snapshot


# Android's Godot logger truncates individual messages to 1023 bytes. A playing
# movie plus a displaced XR pose already exceeds this limit. Each fragment is
# ASCII and belongs to exactly one query, even with overlapping logcat windows.
static func _output(data: Dictionary, ticket: String) -> void:
	var payload := JSON.stringify(data)
	if ticket.length()!=16 or not ticket.is_valid_hex_number():
		print("VP_CONCERT ",payload)
		return
	var encoded := Marshalls.utf8_to_base64(payload)
	var parts := ceili(encoded.length()/720.)
	for i in parts:
		print("VP_CONCERT_PART %s %d/%d %s" % [ticket,i+1,parts,encoded.substr(i*720,720)])

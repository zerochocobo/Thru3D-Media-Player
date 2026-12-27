extends SceneTree
## Full player integration and deterministic input tests. No headset or media library needed.
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const Screens := preload("res://scripts/environments/galaxy_concert/screens.gd")
const Lead := preload("res://scripts/environments/galaxy_concert/cheer.gd")
const Probe := preload("res://scripts/environments/galaxy_concert/probe.gd")
const Baton := preload("res://scripts/environments/galaxy_concert/baton.gd")
const Web := preload("res://tests/test_web_browser_windows.gd")
const FilmShape := preload("res://scripts/video_geometry.gd").Geometry
const ID := "galaxy_concert"
const VENUE := "res://environments/galaxy_concert/venue.gd"
const CONFIG := "user://galaxy_test/concert.cfg"

var failures: Array[String] = []
var checks := 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("FAIL: "+label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	test_layout()
	test_lead()
	test_side_strokes()
	test_turns()
	if not "input_only" in OS.get_cmdline_user_args(): await test_player()
	print("test_galaxy_concert: %d checks, %d failed %s" % [checks,failures.size(),failures])
	quit(1 if failures else 0)

func test_layout() -> void:
	var spots := Layout.floor_spots()
	check(spots.size()==19113,"floor count")
	check(Layout.floor_spots(0.,4.).size()==61,"nearest occupancy")
	check(Layout.floor_spots(4.,14.).size()==665,"middle rows")
	check(Layout.floor_spots(14.).size()==18387,"far floor")
	var min_range := 999.
	var clear := true
	var bottom := Layout.MAIN.y-Layout.SIZE.y*.5
	check(is_equal_approx(Layout.MAIN.y, Layout.EYE.y),"main screen centre at eye height")
	for p in spots:
		if p.z>=Layout.EYE.z or p in Layout.STEP_GUESTS: continue
		if absf(p.x)<=5.1: min_range=minf(min_range,Layout.EYE.z-p.z)
		# Both eye positions, lean, recline and an allowance for raised hands.
		var eye := Layout.EYE + Vector3(0.,-.29,.31)
		for side in [-1,1]:
			eye.x = float(side)*.282
			var sight := (p-eye).dot(Vector3.FORWARD)
			var distance := eye.z-Layout.MAIN.z-Screens.LIFT
			if sight<0. or sight>distance: continue
			var t := minf(1.,(sight+.45)/distance)
			if absf(p.x-lerpf(eye.x,Layout.MAIN.x,t))>.35+Layout.SIZE.x*.5*t: continue
			if lerpf(eye.y,bottom,t)<p.y+2.5: clear=false
	check(clear,"full swing clears the main screen")
	check(is_equal_approx(min_range,4.6),"front cross aisle")
	check(bottom < Layout.EYE.y,"lower half of the screen below the seat")
	for side: int in [-1,1]:
		var transform := Layout.wing(side)
		check(is_equal_approx(transform.origin.y,Layout.EYE.y),"wing at eye height %d" % side)
		var normal := (Layout.EYE-transform.origin).normalized()
		check(normal.dot(transform.basis.z)>.91,"side screen faces the pit %d" % side)
		check(is_equal_approx(Layout.SIZE.aspect(),Layout.WING_SIZE.aspect()),"screen ratios")

func test_lead() -> void:
	for rate: int in [36,72,90,120]:
		var lead := Lead.new()
		var dt := 1./rate
		for k in rate*2: lead.advance(dt, .015*sin(k*.18), .025*sin(k*.29))
		check(lead.leader==-1 and lead.follow==0.,"noise at %d" % rate)
		lead.reset()
		var measures := 0
		var matched := 0
		var peak := 0.
		var stages := 0
		for k in rate*8:
			var x := sin(k*dt*TAU)
			lead.advance(dt,.124*x,-.169*x if k>=rate else INF)
			if k>rate*2 and absf(x)>.55:
				measures+=1
				if signf(x)==signf(lead.wave): matched+=1
			peak=maxf(peak,lead.response)
			if lead.chase>=.01 and lead.chase<=.21: stages |= 1
			if lead.chase>.22 and lead.chase<.5: stages |= 2
			if lead.chase>.5 and lead.chase<.9: stages |= 4
		check(lead.leader==0 and lead.follow>.999,"first hand stays in charge")
		check(matched==measures and measures>10,"same direction across the arena")
		check(lead.rounds==1 and peak>.95 and stages==7,"one complete answer per lead")
		for k in rate*3: lead.advance(dt,0.,INF)
		check(lead.leader==-1 and lead.follow==0. and lead.chase<0.,"stop at rest")
		for k in rate*4: lead.advance(dt,INF,.068*sin(k*dt*TAU*1.25))
		check(lead.leader==1 and lead.rounds==2,"soft opposite wrist and rearm")
		for k in rate: lead.advance(dt)
		check(lead.leader==-1 and lead.wave==0. and lead.follow==0.,"lost pose")
		lead.reset()
		for k in rate*2: lead.advance(dt,-.6 if k%2==0 else .6,INF)
		check(lead.leader==-1 and lead.rounds==2,"discontinuous tracker cannot start a show")

# Flames and sparks light the venue through the uniforms the film already uses.
# A page takes the main screen whatever film was open before it. A closed VR film
# keeps its projection until the next file replaces it.
func test_web_page(main: Node, host: Node) -> void:
	var platform := Web.Platform.new()
	main.tree_exited.connect(func(): platform.free(),CONNECT_ONE_SHOT)
	var menu: Node3D = main.recent_menu
	menu.attach_platform(platform)
	var browser: RefCounted = menu.web_browser
	var poster: Node3D = host._model.stage.get_node("MainPoster")
	var performers: Node3D = host._model.stage.get_node("Performers")
	var returns: ShaderMaterial = host._model._surfaces.Returns
	var before: int = main.video.geometry
	menu.visible = true
	menu.section = menu.Section.WEB
	browser.open("https://example.invalid/video")
	browser.tick()
	var page: Node3D = browser.windows[1]
	for last: int in [FilmShape.FLAT,FilmShape.HALF_EQUIRECT,FilmShape.EQUIRECT_360]:
		var label := " after film projection %d" % last
		main.video.geometry = last
		page.set_mode("floating")
		main._sync_cinema_screen()
		check(not page.on_screen() and poster.visible and performers.visible,"floating page leaves the idle show"+label)
		browser.action(browser.BASE+8)
		main._sync_cinema_screen()
		var area: Dictionary = page.page_layout()
		check(page.on_screen() and main.video.browser_screen_owned and is_equal_approx(area.size.y,Layout.SIZE.y) \
			and area.size.x<=Layout.SIZE.x and area.pose.origin.distance_to(Layout.MAIN)<.1,"page fills the main screen"+label)
		check(not poster.visible and not performers.visible and not host._model.screens.is_processing() \
			and returns.get_shader_parameter("wings_idle")==true,"idle show leaves for the page"+label)
	browser.close()
	main._sync_cinema_screen()
	check(not main.video.browser_screen_owned and poster.visible and performers.visible,"idle show returns with the page closed")
	main.video.geometry = before
	menu.visible = false

func test_show_light(host: Node) -> void:
	var venue: Node3D = host._model
	var house := Vector3(venue.HOUSE.r,venue.HOUSE.g,venue.HOUSE.b)
	var steel: ShaderMaterial = venue._surfaces.Steel
	var read := func() -> Array:
		var zones: Basis = steel.get_shader_parameter("film_zones")
		return [zones.y,zones.x,steel.get_shader_parameter("spill"),
			venue._surfaces.Bodies.get_shader_parameter("spill"),venue.middle.material.get_shader_parameter("screen")]
	venue.show_fx.clear()
	venue.advance(0.,0.,0.,host.fan,-1.,0.)
	check(read.call().all(func(c): return c.is_equal_approx(house)),"steady house light")
	for cue: int in [0,2]:
		venue.show_fx.fire(cue)
		var peak := Vector3.ZERO
		var last := Vector3.ZERO
		var step := 0.
		for k in int(6.*72.):
			venue.advance(1./72.,0.,0.,host.fan,-1.,0.)
			var now: Array = read.call()
			var gain: Vector3 = now[0]-house
			check_quiet(gain.x>=-.0001 and gain.x<=1. and now[2].x<=house.x+1.,"bounded flash")
			if k: step = maxf(step,absf(gain.x-last.x))
			last = gain
			peak = peak.max(gain)
			check_quiet(venue._surfaces.Returns.get_shader_parameter("spill").is_equal_approx(house),"wing fill untouched")
		check(peak.x>.4 and peak.x>peak.z*4. and step<.22,"warm light from cue %d" % cue)
		check(read.call().all(func(c): return c.is_equal_approx(house)) and venue._spill==venue.HOUSE,"light ends with cue %d" % cue)
	for cue: int in [1,3]:
		venue.show_fx.fire(cue)
		venue.advance(.7,0.,0.,host.fan,-1.,0.)
		check(read.call().all(func(c): return c.is_equal_approx(house)),"cue %d casts no light" % cue)
	venue.show_fx.clear()
	# The shared tempo is written out in three shaders. Keep them in step.
	var beat := {"baton_motion.gdshaderinc":"clock*2.455", "people/motion.gdshaderinc":"clock * 2.455", "performers.gdshader":"clock*9.82"}
	for file: String in beat:
		check(FileAccess.get_file_as_string("res://environments/galaxy_concert/"+file).contains(beat[file]),"tempo in "+file)
	check(is_equal_approx(9.82/4.,2.455),"one sway to four drum strokes")

var _quiet := {}
func check_quiet(ok: bool, message: String) -> void:
	# One line per rule, not one per frame.
	if ok or _quiet.has(message): return
	_quiet[message] = true
	check(false,message)

func test_side_strokes() -> void:
	var sticks := Baton.new()
	root.add_child(sticks)
	var lead := Lead.new()
	var fixed := Transform3D(Basis.IDENTITY,Layout.EYE+Vector3(.25,-.21,-.5))
	var dt := 1./72.
	for k in 370:
		var yaw := sin(k*dt*TAU)*1.55
		var axis := Basis(Vector3.UP,yaw).x
		lead.advance(dt,INF,sticks.place(1,fixed,Layout.EYE,axis))
	check(lead.follow==0. and lead.rounds==0,"turning the head alone cannot conduct")
	for angle: int in [90,-90,43,163,0]:
		sticks.clear()
		lead.reset()
		var basis := Basis(Vector3.UP,deg_to_rad(angle))
		var before := lead.rounds
		for k in 320:
			var offset := Vector3(.24+.11*sin(k*dt*TAU),-.19,-.5)
			var grip := Transform3D(basis,Layout.EYE+basis*offset)
			lead.advance(dt,sticks.place(0,grip,Layout.EYE,basis.x))
		check(lead.rounds==before+1 and lead.follow>.999,"wave at yaw %d" % angle)
	check(Baton.horizontal(Vector3.UP)==Vector3.RIGHT,"degenerate horizontal")
	var crossing := Transform3D(Basis(Vector3.RIGHT,PI*.5),Layout.EYE+Vector3(.04,0.,-.17))
	check(is_inf(sticks.place(1,crossing,Layout.EYE)) and not sticks.get_child(1).visible,"shaft crosses eye even with both ends clear")
	# Rest a hand around the height where the stick is taken up and put away.
	var rod: Node3D = sticks.get_child(1)
	var changes := 0
	var last := false
	sticks.clear()
	for k in 400:
		var tip := lerpf(-.62,-.30,minf(k/200.,1.)) if k<200 else lerpf(-.30,-.62,(k-200)/199.)
		sticks.place(1,Transform3D(Basis.IDENTITY,Layout.EYE+Vector3(.2,tip+.02*sin(k*1.7)-Baton.TIP,-.35)),Layout.EYE)
		if rod.visible!=last: changes+=1
		last=rod.visible
	check(changes==2 and not rod.visible,"one appearance and one departure for a hand that trembles")
	var mesh: ArrayMesh = sticks.get_child(1).mesh
	var normals: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]
	var caps := Vector2.ZERO
	for n in normals:
		caps.x=minf(caps.x,n.y)
		caps.y=maxf(caps.y,n.y)
	check(caps.x<-.99 and caps.y>.99,"turned grip has both axial normals")
	sticks.free()


# Keep one baton up through the turn. At the far end raise the other one
# from rest. The same hand movement must drive the same world-space stroke.
func test_turns() -> void:
	var sticks := Baton.new()
	root.add_child(sticks)
	var dt := 1. / 72.
	var centre := Transform3D(Basis.IDENTITY, Layout.EYE + Vector3(.17,-.16,-.41))
	for degrees: int in [180, -180, 151, -147, 360, -360]:
		var held := Lead.new()
		var fresh := Lead.new()
		sticks.clear()
		var yaw := deg_to_rad(degrees)
		for step in 217:
			var view := Basis(Vector3.UP, yaw * step / 216.)
			held.advance(dt, INF, sticks.place(1, centre, Layout.EYE, view.x))
		check(held.follow == 0. and held.rounds == 0, "stationary baton across yaw %d" % degrees)
		var across := Basis(Vector3.UP, yaw).x
		var error := 0.
		var rightward := true
		for step in 280:
			var grip := centre.translated(across * (.15 * sin(TAU*step*dt)))
			held.advance(dt, INF, sticks.place(1, grip, Layout.EYE, across))
			fresh.advance(dt, sticks.place(0, grip, Layout.EYE, across))
			error = maxf(error, absf(held.wave - fresh.wave))
			if step % 72 == 18: rightward = rightward and held.wave * across.x > .63
		check(error < .002 and rightward and held.rounds == 1, "held and newly raised batons agree after yaw %d" % degrees)
	# Small movements around an aisle must not alternate the signed axis.
	for side in [-1., 1.]:
		sticks.clear()
		var stable := true
		var last := 0.
		for step in 41:
			var across := Basis(Vector3.UP, side * deg_to_rad(86. if step%2 == 0 else 94.)).x
			var grip := centre.translated(Vector3.FORWARD * (side * .004 * step))
			var distance := sticks.place(1, grip, Layout.EYE, across)
			if step > 0: stable = stable and distance > last + .003
			last = distance
		check(stable, "steady stroke across side-facing jitter")
	sticks.free()

func player(background: String, restore := false) -> Node3D:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://galaxy_test"))
	var app: Node3D=load("res://scenes/main.tscn").instantiate()
	app.settings_path=CONFIG
	var config := ConfigFile.new()
	if restore: check(config.load(CONFIG) == OK, "restore saved preferences")
	config.set_value("appearance","background",background)
	config.set_value("appearance","cinema_curve_degrees",25.)
	config.set_value("appearance","cinema_picture_size",.67)
	config.save(CONFIG)
	app._late.staged = true
	root.add_child(app)
	app._late._rest = 1<<30
	return app

func wait_choice(app: Node3D, current: String) -> void:
	var until := Time.get_ticks_msec()+45000
	while Time.get_ticks_msec()<until:
		if app.background.choice==current and (current!=ID or app._concert_active()) and app.scenery._pending.is_empty():
			break
		await process_frame
	app._update_background()
	check(app.background.choice==current,"expected "+current+", received "+app.background.choice+" "+app.scenery._error)

# Inspect the meshes actually bound in the player. A stale baked stage or
# ensemble would still satisfy the actor counts and the material warmup.
func test_costumes(people: Node3D, band: Mesh) -> void:
	var guests := 0
	var checked := {}
	for child in people.get_children():
		if not child is MultiMeshInstance3D: continue
		var batch: MultiMesh = child.multimesh
		if not batch.mesh is ArrayMesh: continue # Glow quads.
		guests += batch.instance_count
		if checked.has(batch.mesh): continue
		checked[batch.mesh] = true
		var parts := 0
		var tint: PackedColorArray = batch.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		for shade in tint:
			var part := roundi(255.*shade.a)
			if part >= 21 and part <= 23:
				parts |= 1 << (part-21)
				if parts == 7: break
		check(parts==7, "plush, seams and inlays on "+str(child.name))
	check(guests==61, "all close seats have animal hoods")
	var arrays := band.surface_get_arrays(0)
	var tints: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var controls: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var hands: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var counts := [0,0,0]
	for i in controls.size():
		if controls[i].is_equal_approx(Vector2.ONE) and hands[i].is_zero_approx():
			counts[roundi(2.*tints[i].a)] += 1
	for i in 3:
		check(counts[i]>=95, "stage hood follows the musician "+str(i))

func test_player() -> void:
	var main := player("dark")
	# Only one venue worker can own the large scene. Selecting again before it
	# has finished and cancelling preparation must neither move the rig nor leak the load.
	check(main.concert_environment==null and not ResourceLoader.has_cached(VENUE),"no stage at launch")
	main._late.need("scenery")
	var start: Transform3D = main.xr_origin.global_transform
	var old_sky: Variant = main.display.environment.sky
	var old_reflections: int = main.display.environment.reflected_light_source
	var old_base: Color = main.display.environment.ambient_light_color
	main.scenery.select("global",ID)
	var host: Node3D = main.concert_environment
	check(host and not host.active and host.loading and main.background.choice=="dark","preparation under previous scene")
	main.scenery.select("global","dark")
	await wait_choice(main,"dark")
	var wait := Time.get_ticks_msec()+10000
	while host.loading and Time.get_ticks_msec()<wait: await process_frame
	check(not host.is_ready and not host._model and main.xr_origin.global_transform==start,"cancelled before commit")
	Probe.run(main,{"select":ID})
	await wait_choice(main,ID)
	check(main._concert_active() and main.cinema_environment==host and host.active and host.is_ready,"late choice is active")
	if DisplayServer.get_name()!="headless":
		var until := Time.get_ticks_msec()+60000
		while main.has_node("TestConcertVisit") and Time.get_ticks_msec()<until:
			await RenderingServer.frame_post_draw
		check(main.get_meta(&"concert_visit",{}).get("ms",0.)>0.,"first draw stopwatch")
		check(not main.has_node("TestConcertVisit"),"first draw stopwatch retired")
	if not host.active:
		main.queue_free()
		await process_frame
		return
	check(main.xr_camera.global_position.is_equal_approx(Layout.EYE),"seat placement")
	check(host._model.people.count==61 and host._model.middle.count==665,"near and mid count at runtime")
	var row_counts: PackedInt32Array = host._model.bowl.get_meta("tier_count")
	check(row_counts==PackedInt32Array([10846,12610,14372]),"three tiers at runtime")
	check(int(host._model.bowl.get_meta("floor_count"))==19113,"bake agrees with seats")
	check(host._model.people.get_node("StepGlow").multimesh.instance_count==8,"lower row")
	check(main.display.environment.sky==host.cosmos().sky and main.display.environment.reflected_light_source==Environment.REFLECTION_SOURCE_DISABLED,"sky is displayed")
	check(not host.set_interaction("move") and host.interaction=="watch","keep fixed position")
	var state: Dictionary = main._session_controls_state()
	check(state.attic_settings and not state.cinema_visible and not state.cinema_seats,"adjust shortcut with no movement")
	check(main._cinema_curve()==0. and main._cinema_picture_size()==1. and main.video.screen_curve==0.,"isolated screen size")
	main._set_cinema_curve(14.)
	main._set_cinema_picture_size(.8)
	main._on_setting_changed("concert_color","#f07f11")
	check(host.fan==Color("f07f11") and main._scenery_settings().concert_color=="#f07f11","custom colour")
	host.preview_color("#aaf7ff")
	check(host.fan==Color("aaf7ff") and main._scenery_settings().concert_color=="#f07f11","preview is temporary")
	main._on_setting_changed("concert_lights",false)
	check(not host.lights and host.fan==Color("f07f11"),"lights off retains tint")
	main._on_setting_changed("concert_lights",true)
	check(not main._scenery_settings().concert_wave and not host.wave_enabled and host.lights,
		"changing colour or crowd lighting does not opt into leading")
	var own: Node3D = host.sticks.get_child(1)
	var led := false
	var travelled := 0.
	for k in 300:
		var from := own.global_position
		var pos := Layout.EYE+Vector3(.28+.24*sin(TAU*k/75.),-.18,-.43)
		host.cheer(1./72.,null,Transform3D(Basis.IDENTITY,pos),false)
		host._process(1./72.)
		if k: travelled += from.distance_to(own.global_position)
		led = led or host.lead.follow>0. or host.lead.hands[1].valid or not own.visible
	check(not led and travelled>3. and host.lead.rounds==0,"hold and wave a stick by default without leading anyone")
	check(host._model._surfaces.Lights.get_shader_parameter("follow")==0.,"the arena keeps its own time")
	host.cheer(1./72.,null,null,true)
	check(not own.visible,"put the stick away for controls")
	main._on_setting_changed("concert_lights",false)
	host.cheer(1./72.,null,Transform3D(Basis.IDENTITY,Layout.EYE+Vector3(.26,-.17,-.31)),false)
	check(not own.visible,"no lit stick in a dark arena")
	main._on_setting_changed("concert_lights",true)
	if OS.is_debug_build():
		Probe.run(main,{"wave":true})
		check(host.follow_active() and not host.wave_enabled,"diagnostic gestures leave the switch off")
		Probe.run(main,{"wave":false})
		check(not host.follow_active() and not main.settings.has_section_key(ID,"wave"),"no change to saved settings after diagnostics")
	main._on_setting_changed("concert_wave",true)
	for k in 300:
		var pos := Layout.EYE+Vector3(.28+.24*sin(TAU*k/75.),-.18,-.43)
		host.cheer(1./72.,null,Transform3D(Basis.IDENTITY,pos),false)
	check(host.lead.follow>.9 and host.lead.rounds==1 and own.visible,"real grip input path")
	host.cheer(1./72.,null,null,true)
	check(host.lead.leader==-1 and host.lead.follow>.9 and not own.visible,"hide for UI without snapping the arms")
	for k in 30: host.cheer(1./72.,null,null,true)
	check(host.lead.follow==0. and host.lead.wave==0.,"the crowd settles within half a second")
	test_show_light(host)
	main._on_setting_changed("concert_wave",false)
	host.cheer(1./72.,null,Transform3D(Basis.IDENTITY,Layout.EYE+Vector3(.26,-.17,-.31)),false)
	check(own.visible and not host.wave_enabled and not host.lead.hands[1].valid,"opting out keeps the stick")
	main._on_setting_changed("concert_wave",true)
	check(host._model.stage.get_node("MainPoster").visible,"idle main visual")
	var performers: MeshInstance3D = host._model.stage.get_node("Performers")
	check(performers.visible and performers.mesh.get_surface_count()==1 and performers.mesh.resource_path.begins_with("res://environments/galaxy_concert/stage.scn::"),"one embedded concert trio")
	test_costumes(host._model.people,performers.mesh)
	host._model.advance(.1,0.,0.,host.fan,-1.,0.)
	var musician_clock: float = performers.get_surface_override_material(0).get_shader_parameter("clock")
	check(musician_clock>0.,"idle trio playing")
	main._late.need("pc")
	var desktop: Node = main.pc_desktop
	var old_panel: Dictionary = desktop.screen.cinema
	var shown: bool = desktop.screen.visible
	desktop.active=true
	desktop.screen.cinema=main.pc_projection()
	desktop.screen.visible=true
	main._sync_concert_film()
	check(not desktop.screen.cinema.is_empty() and not host._model.stage.get_node("MainPoster").visible and not host._model.screens.is_processing(),"blank backing behind a projected desktop")
	check(not performers.visible,"trio leaves during projection")
	desktop.screen.cinema={}
	main._sync_concert_film()
	check(host._model.stage.get_node("MainPoster").visible,"floating desktop releases projection")
	desktop.active=false
	desktop.screen.cinema=old_panel
	desktop.screen.visible=shown
	host.sync_movie(main.video,true)
	check(not host._model.stage.get_node("MainPoster").visible and host._model.screens.is_processing(),"offer flat picture")
	check(not performers.visible,"trio leaves during flat playback")
	var sway: ShaderMaterial = host._model._surfaces.Lights
	var spread: float = sway.get_shader_parameter("loose")
	for k in 200:
		host._model.advance(1./72.,0.,0.,host.fan,-1.,0.)
		var next: float = sway.get_shader_parameter("loose")
		check_quiet(next>=spread and next-spread<.02,"guests drift apart gradually")
		spread = next
	check(spread==host._model.OVER_FILM and host._model.people.glow.get_shader_parameter("loose")==spread \
		and host._model.middle.material.get_shader_parameter("loose")==spread,"looser timing over a film")
	host.set_film_light([Color.RED,Color.RED,Color.RED])
	check(host._model._spill.r>.9 and host._model._spill.g<.03,"coloured spill")
	host.set_film_light([Color.RED,Color.GREEN,Color.BLUE])
	host._model.advance(0.,0.,0.,host.fan,-1.,0.)
	var regions: Basis = host._model._surfaces.Steel.get_shader_parameter("film_zones")
	check(regions.x.x>.9 and regions.y.y>.9 and regions.z.z>.9,"distinct left, centre, right spill")
	check(regions.x.y==0. and regions.y.z==0. and regions.z.x==0.,"strip order preserved")
	host.set_screen_light(0.)
	check(host._model._zones.x==Vector3.ZERO and host._model._spill==Color.BLACK,"dark paused frame")
	host.set_screen_light(1.)
	check(host._model._zones.y.y>.95,"recover original sample on gain change")
	main.temporary_passthrough = true
	main._update_background()
	check(not host.active and not host._model.screens.is_processing() and not host._model.visible,"hide for immersive playback")
	main.temporary_passthrough = false
	main._update_background()
	host.sync_movie(null,false)
	check(host._model.stage.get_node("MainPoster").visible and not host._model.screens.showing,"restore idle")
	check(performers.visible,"trio returns on stop")
	check(host._model._zones.x==host._model._zones.z and host._model._spill==host._model.HOUSE,"clear local colours on stop")
	Probe.run(main,{"wave":true,"yaw":105.})
	check(host.debug_beat and main.xr_camera.global_position.is_equal_approx(Layout.EYE),"diagnostic view keeps the same seat")
	var zero: Transform3D = main.xr_origin.global_transform
	Probe.run(main,{"scan":1.})
	var sweep: Node = host.get_node("TestSweep")
	check(sweep.duration==12.,"limit diagnostic turn speed")
	sweep.rotate_seat(.25)
	check(main.xr_camera.global_position.is_equal_approx(Layout.EYE) and absf(zero.basis.x.dot(main.xr_origin.global_basis.x))<.001,"diagnostic turn pivots on the seat")
	sweep._process(20.)
	check(sweep.is_queued_for_deletion() and main.xr_origin.global_transform.is_equal_approx(zero),"temporary test sweep restores the rig")
	Probe.run(main,{"ui":"adjust","_ticket":"12345678abcdef09"})
	check(main.scenery_menu.visible and main.scenery_menu.view=="adjust","probe opens actual scene controls")
	Probe.run(main,{"ui":"dismiss"})
	check(not main.scenery_menu.visible,"return to concert after adjusting")
	test_web_page(main,host)
	var saved:=ConfigFile.new()
	saved.load(CONFIG)
	check(saved.get_value("galaxy_concert","color","")=="#f07f11","saved colour")
	main.scenery.select("global","dark")
	await wait_choice(main,"dark")
	await process_frame
	check(main.xr_origin.global_transform.is_equal_approx(start),"release original rig")
	check(not host.active and not host.is_ready and not host._model and not host.sticks,"entire scene freed")
	check(main.display.environment.sky==old_sky and main.display.environment.reflected_light_source==old_reflections and main.display.environment.ambient_light_color==old_base,"restore lighting")
	check(main.settings.get_value("appearance","cinema_curve_degrees")==25. and main.settings.get_value("appearance","cinema_picture_size")==.67,"preserve cinema")
	main.queue_free()
	for frame in 3: await process_frame
	main=player(ID,true)
	main._late.need("scenery")
	await wait_choice(main,ID)
	check(main._concert_active() and main.cinema_environment==main.concert_environment,"restore concert on launch")
	check(main.concert_environment.wave_enabled and main._scenery_settings().concert_wave,"restore explicit opt-in on launch")
	main.queue_free()
	for frame in 4: await process_frame

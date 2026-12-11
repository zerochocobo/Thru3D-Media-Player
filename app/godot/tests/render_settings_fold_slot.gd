extends SceneTree
## A full-width playback settings panel grown tall by its open groups stays in the panel slot:
## the 0.5 m side-column slot halved its capture density and blurred the text (2026-12-10).
const Player := preload("res://scripts/player_menu.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const Display := preload("res://scripts/xr_display.gd")
var checks := 0
var failures: Array[String] = []
func _initialize() -> void: call_deferred("run")
func frames(n := 1) -> void:
	for i in n: await process_frame; await RenderingServer.frame_post_draw
func run() -> void:
	var viewport := SubViewport.new(); viewport.size = Vector2i(800, 600); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var origin := Node3D.new(); viewport.add_child(origin)
	var camera := Camera3D.new(); camera.position = Vector3(0, 0, 1.6); origin.add_child(camera)
	var world := WorldEnvironment.new(); world.environment = Environment.new(); viewport.add_child(world)
	var display := Display.new(); display.configure(viewport, world.environment, null, true)
	var state := {"has_video":true,"geometry":0,"stereo":false,"title":"a.mp4","source_uri":"file:///a.mp4","playing":true,
		"duration_ms":100000,"position_ms":1000,"seekable":true,
		"depth_requested":true,"depth_enabled":true,"depth_available":true,"depth_strength":0.5,"depth_position":0,
		"alpha_requested":true,"portrait_requested":true,"flat_passthrough_requested":true,"alpha_fps":30}
	var player := Player.new(); origin.add_child(player); player.set_process(false); player.state_provider = func(): return state
	var capture := Capture.new(); viewport.add_child(capture)
	capture.configure(origin, camera, display, [player], false, true); capture.set_process(false)
	player.visible = true; player._reset_navigation(); player.section = 1
	# The fold buttons keep one group open at a time, so the panel stays dense enough to read.
	for target in [Player.DEPTH_GROUP, Player.ALPHA_GROUP, Player.DEPTH_GROUP]:
		player._activate(target)
		await frames(2); capture.update(); await frames(1); capture.update()
		checks += 1
		if player._depth_expanded == player._alpha_expanded: failures.append("Fold %d left both groups %s" % [target, player._depth_expanded])
		for slot in capture.slots.filter(func(s): return s.used):
			var density := minf(slot.raw.size.x / slot.rect.size.x, slot.raw.size.y / slot.rect.size.y)
			checks += 1
			if density < 700.0: failures.append("One open group captures at %.0f px/m" % density)
	player._activate(Player.DEPTH_GROUP)
	checks += 1
	if player._depth_expanded or player._alpha_expanded: failures.append("Folding the open group leaves a group open")
	for combo in [[false,false],[true,false],[false,true],[true,true]]:
		player._depth_expanded = combo[0]; player._alpha_expanded = combo[1]; player.refresh()
		await frames(2); capture.update(); await frames(1); capture.update()
		for slot in capture.slots.filter(func(s): return s.used):
			checks += 1
			if slot.index != 0: failures.append("Playback settings (depth %s, alpha %s) left the panel slot for slot %d" % [combo[0], combo[1], slot.index])
	print("Settings fold slot: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit()

extends SceneTree
## From the real scan button through local repair, cropping and export.
## No device: exercise the existing synthetic stereo packet and camera adapter.
const Fixture := preload("res://tests/test_toolbox.gd")
const Session := preload("res://scripts/toolbox/tool_session.gd")
const HEAD := Transform3D.IDENTITY
const HAND := "right_hand"
class CropInput extends "res://scripts/main.gd":
	var aim: Variant
	func _ready() -> void: pass
	func _process(_delta: float) -> void: pass
	func _notification(_what: int) -> void: pass
	func _controller_allowed(_hand: String) -> bool: return true
	func _ray(_hand: String) -> Variant: return aim

var panel: Node3D
var output := {}
var checks := 0
var failures := 0

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)
	return ok

func _until(condition: Callable, label: String, ms := 8000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		panel.tick(HEAD, {})
		if condition.call(): return _check(true, label)
		if not panel.visible or panel._phase == "error": break
		await process_frame
	return _check(false, label + " (phase " + panel._phase + ")")

func _preview() -> bool:
	return await _until(func(): return panel._phase == "review" and panel._mini.visible and not panel._mini._thread,
		"Review appears on the scan panel")

func _press(target: int) -> bool:
	for button: Dictionary in panel._buttons:
		if button.target != target or not button.enabled: continue
		var aim := (button.node as Node3D).global_position.normalized()
		var hit: Dictionary = panel.ray_hit(Vector3.ZERO, aim)
		if not _check(hit.get("target") == target, "Ray hits button %d, got %s" % [target, hit.get("target")]): return false
		var handled: bool = panel.press_pointer(HAND, Vector3.ZERO, aim, true)
		panel.release_pointer(HAND, Vector3.ZERO, aim, true)
		panel.update_pointer(HAND, Vector3.ZERO, aim, false)
		return _check(handled, "Panel consumes button %d" % target)
	return _check(false,"Missing enabled button %d in %s" % [target,panel._phase])

func _crop_ready() -> bool:
	return await _until(func(): return panel._phase=="crop" and panel._mini.visible and not panel._mini._thread and panel._crop_frame.visible,
		"Crop frame overlays the current projection")

func _drag(start: Vector2, end: Vector2) -> bool:
	var first: Vector3 = panel._mini.to_global(Vector3(start.x,start.y,0)).normalized()
	var last: Vector3 = panel._mini.to_global(Vector3(end.x,end.y,0)).normalized()
	if not _check(panel.ray_hit(Vector3.ZERO,first).get("target")==panel.PICK_PATCH, "The model receives the drag"): return false
	panel.press_pointer(HAND,Vector3.ZERO,first,true)
	if not _check(panel.has_pointer_capture(), "Crop captures the pressed hand"): return false
	panel.update_pointer(HAND,Vector3.ZERO,last,true)
	panel.release_pointer(HAND,Vector3.ZERO,last,true)
	return _check(not panel.has_pointer_capture(), "Release ends the drag")

## Run through the same input router as the headset. Calling release_pointer
## directly in _drag bypasses the controller's consumed-button bookkeeping.
func _routed_drag(full: Rect2) -> void:
	var main := CropInput.new()
	root.add_child(main)
	main.toolbox = panel
	var original: AABB = panel._box
	var start := Vector2(full.end.x,full.get_center().y)
	var stop := start-Vector2(full.size.x*.20,0)
	var edge := [Vector3.ZERO,panel._mini.to_global(Vector3(start.x,start.y,0)).normalized()]
	var inset := [Vector3.ZERO,panel._mini.to_global(Vector3(stop.x,stop.y,0)).normalized()]
	for mode in ["trigger","pinch","cancel","tracking"]:
		main.aim = edge
		main._update_menu_pointer(HAND)
		_check(not panel.has_pointer_capture() and panel._box.is_equal_approx(original), "Hover leaves crop unchanged")
		if mode=="trigger":
			main._route_controller_button("trigger_click",HAND)
		else:
			main._dispatch_hand_input({HAND:{"pressed":true}})
		_check(panel.has_pointer_capture(),mode+" captures the edge")
		main._dispatch_hand_input({"left_hand":{"released":true}})
		main.aim = inset
		main._update_menu_pointer(HAND)
		var held: AABB = panel._box
		_check(panel.has_pointer_capture() and held.end.x<original.end.x,mode+" moves while held by the owner")
		main.aim = edge
		match mode:
			"trigger": main._route_controller_release("trigger_click",HAND)
			"pinch": main._dispatch_hand_input({HAND:{"released":true}})
			"cancel": main._dispatch_hand_input({HAND:{"cancelled":true}})
			"tracking":
				main.aim = null
				main._update_menu_pointer(HAND)
				main.aim = edge
		main._update_menu_pointer(HAND)
		_check(not panel.has_pointer_capture() and panel._box.is_equal_approx(held),mode+" freezes the last held crop, including after hover")
		panel.cancel_pointer(HAND)
		panel._box = original
		panel._show_box()
	main.toolbox = null
	main.free()

func _exercise() -> void:
	var fixture := Fixture.new()
	var device := Fixture.Device.new()
	device.packet = fixture._packet(true, true)
	fixture.free()
	panel.begin("scan", device, HEAD)
	device.phase = "ready"
	panel.tick(HEAD,{})
	panel.action(HAND)
	if not await _until(func(): return panel._phase == "scanning", "A stereo frame starts scanning"): return
	var scanner: RefCounted = panel.capture._scanner
	# Keep the actual model and the real controls. Inject only the guide
	# statistics for a full ring with unreliable surface observations.
	var view: Dictionary = panel.capture.snapshot.duplicate()
	view.sphere_pct = 37
	var result := {"matched_pct":7,"added":70,"snapshot":view,"evidence":{"measured":80,"area":10,"bottom":true}}
	for i in 55:
		result.direction = Vector3.UP if i==0 else Vector3.BACK.rotated(Vector3.UP,i*PI/4)
		panel.capture._accept_scan(result,0)
	panel._sync()
	_check(panel.capture.guide.ready and not panel._notified and (panel._scan_map._last & 2048)==0,
		"A full ring with weak surfaces does not trigger a completion tick or vibration")
	_check(panel._hint.text==panel.I18n.t("Surface unclear · Move closer and add light"),"Give an actionable quality hint")
	view.sphere_pct = 29
	panel.capture._accept_scan(result,0)
	panel._sync()
	_check(panel._notified and (panel._scan_map._last & 2048)!=0,"A quality-only improvement repaints the dial")
	view.sphere_pct = 37
	panel.capture._accept_scan(result,0)
	panel._sync()
	_check((panel._scan_map._last & 2048)==0,"A later drop in surface quality hides the completion check")
	if not _press(panel.PRIMARY) or not await _preview(): return
	_check(panel._hint.text==panel.I18n.t("Surface unclear · Tap an area to rescan"),"Point to the available repair tool")
	var mini: Node3D = panel._mini
	for pair in [[panel.TURN_LEFT,11,0],[panel.TIP_UP,11,1],[panel.TURN_RIGHT,0,1],[panel.TIP_DOWN,0,0]]:
		if not _press(pair[0]): return
		_check(mini._step == pair[1] and mini._tilt == pair[2], "Review rotates by one step")
	if not await _preview(): return
	if not _press(panel.PICK_PATCH): return
	if not _check(not panel._region.is_empty() and panel._region.uv.length()<.001, "A ray at the centre selects a patch"): return
	var region: Dictionary = panel._region
	var expected: Vector3 = scanner.focus_world(region.point)
	_check(mini._region.point.is_equal_approx(region.point), "The selected marker refers to the picked point")
	if not _press(panel.PICK_PATCH): return
	_check(panel._region.is_empty() and mini._region.is_empty(), "Tapping the same spot again clears the selection")
	if not _press(panel.PICK_PATCH) or not _press(panel.PRIMARY): return
	panel.tick(HEAD,{})
	_check(panel._phase == "scanning" and panel.capture._scanner == scanner and not mini.visible, "Repair resumes the same scan")
	_check(panel._marker.is_visible_in_tree() and panel._marker.global_position.is_equal_approx(expected*XRServer.world_scale),
		"The physical target stays at the selected world-space position")
	if not await _until(func(): return panel.capture.focus_hits > 0, "Local stereo measurements reach the selected patch"): return
	if not await _until(func(): return panel.capture.focus_passes >= panel.capture.PASSES, "Repair completes all local passes"): return
	_check(panel._marker.visible and panel._marker._success and panel._marker.global_position.is_equal_approx(expected*XRServer.world_scale),
		"The marker turns green in place when the area is complete")
	print("Local repair samples: ",panel.capture.focus_hits)
	if not _press(panel.PRIMARY) or not await _preview(): return
	_check(not panel._marker.visible and panel._region.is_empty(), "The previous target is cleared on returning to review")
	if not _press(panel.CROP_MODEL): return
	if not _check(panel._phase == "crop" and panel._box is AABB, "Crop opens with the scan bounds"): return
	if not await _crop_ready(): return
	var bounds: AABB = panel._box
	var full: Rect2 = mini.projection_rect(bounds)
	_routed_drag(full)
	if not _drag(full.position+full.size*.15,full.position+full.size*.85): return
	_check(panel._box.size.x<bounds.size.x and panel._box.size.y<bounds.size.y and is_equal_approx(panel._box.size.z,bounds.size.z),
		"A freehand rectangle in front view adjusts only XY")
	if not _press(panel.UNDO_CROP): return
	_check(panel._box.is_equal_approx(bounds),"Undo restores the whole scan")
	if not _drag(full.end, full.end-full.size*.18): return
	var front: AABB = panel._box
	_check(front.position.is_equal_approx(bounds.position) and front.end.x<bounds.end.x and front.end.y<bounds.end.y,
		"The upper right corner moves independently of the lower left")
	if not _press(panel.TIP_UP): return
	_check(panel._crop_top and mini._tilt==3, "The top view adjusts depth")
	if not await _crop_ready(): return
	var top: Rect2 = mini.projection_rect(front)
	var edge := Vector2(top.get_center().x,top.end.y)
	if not _drag(edge,edge-Vector2(0,top.size.y*.09)): return
	var cropped: AABB = panel._box
	_check(is_equal_approx(cropped.size.y,front.size.y) and is_equal_approx(cropped.end.z,front.end.z),
		"Top projection leaves height and the near Z face alone")
	_check(cropped.position.z>front.position.z,"Pulling the upper edge down cuts off far Z, including a thin target")
	if not _press(panel.TIP_DOWN): return
	_check(not panel._crop_top and mini._tilt==0, "The front view adjusts height")
	if not await _crop_ready(): return
	_check(cropped.is_equal_approx(panel._box), "View changes preserve all three bounds")
	var expected_count: int = scanner.count_in_crop(cropped)
	_check(expected_count >= scanner.MIN_VALID and expected_count < scanner.count_in_crop(bounds),"The chosen crop removes points and retains a model")
	panel._activate(panel.PRIMARY)
	if not await _preview(): return
	_check(panel.capture.crop is AABB and panel.capture.crop.is_equal_approx(cropped) and not panel._crop_frame.visible, "Apply updates review with the cropped volume")
	if not _press(panel.CROP_MODEL) or not await _crop_ready(): return
	_check(panel._box.is_equal_approx(cropped), "Reopening the tool preserves the last applied frame")
	if not _press(panel.UNDO_CROP) or not _press(panel.SECONDARY) or not await _preview(): return
	_check(panel.capture.crop.is_equal_approx(cropped), "Cancelling a crop edit preserves the applied bounds")
	panel._activate(panel.SECONDARY)
	if not await _until(func(): return not panel.visible, "Finish closes review"): return
	if not _check(output.has("generated") and not output.generated.points.is_empty(), "The repaired model reaches the viewer"): return
	var outside := 0
	for point in output.generated.points:
		if not cropped.has_point(point): outside += 1
	_check(outside==0 and output.generated.points.size()==expected_count, "Export includes exactly the retained points")
	_check(device.starts==1 and device.stops==1, "A single camera session covers the entire flow")

## The original test pair is nearly planar. Make a second textured subject
## varying in depth so that a user can move the far edge in the top view.
func _depth_crop() -> void:
	var fixture := Fixture.new()
	var device := Fixture.Device.new()
	var data := fixture._packet(true,true)
	fixture.free()
	var left := data.decode_u32(0)+4
	var right := left+256*192*3
	for y in 192:
		var disparity := clampi(12+roundi((y-95)/16.0),9,15)
		for x in 256-disparity:
			var i := (y*256+x)*3
			var c := data[left+i+disparity*3]
			for channel in 3: data[right+i+channel] = c
	device.packet = data
	panel.begin("scan",device,HEAD)
	device.phase = "ready"
	panel.tick(HEAD,{})
	panel.action(HAND)
	if not await _until(func(): return panel._phase=="scanning","Subject with depth was captured"): return
	if not _press(panel.PRIMARY) or not await _preview() or not _press(panel.CROP_MODEL) or not await _crop_ready(): return
	if not _press(panel.TIP_UP) or not await _crop_ready(): return
	var bounds: AABB = panel._box
	var rect: Rect2 = panel._mini.projection_rect(bounds)
	if not _check(rect.size.y>.035, "Top projection has enough depth to crop"): return
	var high := Vector2(rect.get_center().x,rect.end.y)
	if not _drag(high, high-Vector2(0,rect.size.y*.14)): return
	var cut: AABB = panel._box
	_check(cut.position.z > bounds.position.z and is_equal_approx(cut.end.z,bounds.end.z)
		and is_equal_approx(cut.size.y,bounds.size.y), "Dragging the top edge down removes far Z without changing height")
	var low := Vector2(rect.get_center().x,rect.position.y)
	if not _drag(low,low+Vector2(0,rect.size.y*.14)): return
	var far_z := cut.position.z
	cut = panel._box
	_check(is_equal_approx(cut.position.z,far_z) and cut.end.z<bounds.end.z,
		"Dragging the bottom edge up removes near Z and preserves the previous cut")
	var scanner: RefCounted = panel.capture._scanner
	var keep: int = scanner.count_in_crop(cut)
	_check(keep < scanner.count_in_crop(bounds) and keep>=scanner.MIN_VALID, "The Z crop removes only part of the model")
	if not _press(panel.PRIMARY) or not await _preview(): return
	_check(panel.capture.miniature.points.size()==keep,"The top crop updates the model proof")
	output = {}
	if not _press(panel.SECONDARY) or not await _until(func(): return not panel.visible,"Finish after a depth crop"): return
	_check(output.has("generated") and output.generated.points.size()==keep and output.generated.bounds.position.z>=cut.position.z
		and output.generated.bounds.end.z<=cut.end.z, "The exported model respects both Z cuts")

func _run() -> void:
	panel = Session.new()
	root.add_child(panel)
	panel.completed.connect(func(value: Dictionary): output=value)
	await _exercise()
	_check(output.has("generated"), "The end-to-end exercise completes")
	if not failures:
		await _depth_crop()
		_check(not panel.visible and output.has("generated"), "The depth crop exercise completes")
	if panel.visible: panel.leave()
	panel.free()
	print("Scan review: ",checks," checks, ",failures," failures")
	quit(0 if failures==0 else 1)

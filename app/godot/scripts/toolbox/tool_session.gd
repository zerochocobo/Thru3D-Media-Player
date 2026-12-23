extends "res://scripts/ray_menu.gd"
## Use the shared menu compositor. The same controls and picking surfaces
## stay visible in the eye buffer when native quads are unavailable.
signal completed(result: Dictionary)
signal confirmed(hand: String)
## The camera's own choices changed and should be kept for next time.
signal camera_settings_changed(values: Dictionary)
const Capture := preload("res://scripts/toolbox/tool_capture.gd")
const Quality := Capture.Scan.Quality
const Ruler := preload("res://scripts/toolbox/tool_ruler.gd")
const Finder := preload("res://scripts/toolbox/tool_finder.gd")
const Preview := preload("res://scripts/toolbox/tool_scan_preview.gd")
const PanoramaMap := preload("res://scripts/toolbox/tool_panorama_map.gd")
# The shared choice controls take the selected fill from their menu.
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const TITLES := {"scan":"3D object scanner","ruler":"Spatial ruler","stereo":"Spatial camera","panorama":"Panorama camera","doodle":"Spatial drawing"}
const ICONS := {"scan":"tool_scan","ruler":"tool_rule","stereo":"tool_stereo","panorama":"tool_panorama","doodle":"tool_doodle"}
const PRIMARY := 401
const SECONDARY := 402
const EXIT_TOOL := 403
const THIRD := 404
const FILL_PANORAMA := 405
const TURN_LEFT := 406
const TURN_RIGHT := 407
const TIP_UP := 408
const TIP_DOWN := 409
const PICK_PATCH := 410
const CLEAR_PATCH := 411
const CROP_MODEL := 412
const UNDO_CROP := 413
const RULER_SIZE := Vector2(.736, .126)
const RULER_SPOTS := [Vector3(0,.35,-1.21), Vector3(-.44,.32,-1.21),
	Vector3(.44,.32,-1.21), Vector3(0,-.36,-1.21)]
var kind := ""
var capture: RefCounted
var ruler: Ruler
var _platform: Object
var _head: Variant
var _anchor: Variant
var _phase := ""
var camera_controller_hint := false
## Follows the player's layout. Only the camera has been drawn for it so far.
var modern := false
var _hint: Label3D
var _unavailable := ""
var _locations := {}
var _reticle := Finder.new()
var _camera := preload("res://scripts/toolbox/camera_panel.gd").new()
var _preview := Preview.new()
var _map := PanoramaMap.new()
var _scan_map := preload("res://scripts/toolbox/tool_scan_map.gd").new()
var _mini := preload("res://scripts/toolbox/tool_scan_mini.gd").new()
var _marker := preload("res://scripts/toolbox/tool_scan_focus.gd").new()
var _region := {}
var _focus_notified := false
var _crop_frame := preload("res://scripts/toolbox/tool_scan_crop.gd").new()
var _cropping := false
var _crop_top := false
var _box := AABB()
var _extent := AABB()
var _box_drag := {}
var _empty_box := false
var _ring_state := -1
var _notified := false
var _stats: Label3D
var _shown := 0
var _discard := false
var _was_paused := false
var _last_hand := ""
var _show_fill := false
var _aim_until := 0
var _aim_when_ready := false
var _map_due := 0
var _map_direction := Vector3.ZERO

func _ready() -> void:
	super._ready()
	set_meta("menu_capture_tight", true)
	ruler = Ruler.new()
	# Actual depths, changing geometry and the camera's optical axis must
	# never be projected onto the flat menu or enter its capture bounds.
	for spatial in [ruler, _reticle, _preview, _marker]:
		spatial.set_meta("menu_eye_buffer", true)
		add_child(spatial)
	add_child(_map)
	_map.position = Vector3(-.282,-.03,.006)
	add_child(_scan_map)
	_scan_map.position = Vector3(-.405,-.042,.006)
	add_child(_mini)
	_mini.position = Vector3(0,.005,.007)
	add_child(_crop_frame)
	_crop_frame.position = _mini.position
	_mini.preview_changed.connect(func(): composition_changed.emit())

# Tools own the view until dismissed. Keep the media library footer out of it.
func _place_device_status(_centre: Vector2) -> void: pass

func _modern_finish() -> bool:
	return modern and kind == "stereo"

func restore_camera(saved: Variant) -> void:
	if saved is Dictionary: _camera.restore(saved)

func begin(mode: String, platform: Object, head: Variant, unavailable: String = "", resume_camera := false, resume_video := false) -> void:
	# The drawing tool uses its own session. Only show its recording lock here.
	if not TITLES.has(mode) or (mode == "doodle" and unavailable.is_empty()): return
	kind = mode
	_platform = platform
	_anchor = null
	_unavailable = unavailable
	_phase = ""
	visible = true
	_restart(false,resume_camera,resume_video)
	tick(head,{})

func _restart(start_panorama: bool = false, resume_camera := false, resume_video := false) -> void:
	_clear_tool()
	if kind=="stereo" and resume_camera: _camera.mode = "finder"
	_camera.video = kind=="stereo" and resume_video and _camera.records(_platform)
	if kind in ["scan","stereo","panorama"] and _unavailable.is_empty() and (kind != "panorama" or start_panorama):
		capture = Capture.new()
		if _camera.video: capture.clip = _camera.clip_options()
		capture.begin(_platform,kind)
	_sync()

func _exit_tree() -> void:
	if capture: capture.close()

func _clear_tool() -> void:
	_camera.reset()
	_aim_until = 0
	_aim_when_ready = false
	_discard = false
	_last_hand = ""
	_shown = 0
	_map_due = 0
	_map_direction = Vector3.ZERO
	if capture: capture.close()
	capture = null
	ruler.reset()
	_preview.reset()
	_map.reset()
	_scan_map.reset()
	_mini.reset()
	_crop_frame.reset()
	_box_drag = {}
	_cropping = false
	_marker.hide()
	_region = {}
	_focus_notified = false
	_ring_state = -1
	_notified = false
	_reticle.hide()

func request_close() -> void:
	if _phase in ["finder","album"]:
		_camera.back(self)
		return
	if _phase=="crop":
		_cropping = false
		_sync()
		return
	if _phase in ["finishing","refining"] and capture.quality != 0:
		capture.stop_build()
	elif capture and capture.state in ["quality","proof"]:
		_discard = not _discard
	elif _phase == "aim":
		_aim_until = 0
	elif _discard:
		_discard = false
		capture.set_paused(_was_paused)
	elif capture and capture.state in ["capture","interrupted"] and capture.views > 0:
		_was_paused = capture.paused
		_discard = true
		capture.set_paused(true)
	else:
		leave()
		return
	_sync()

func leave(result: Dictionary = {}) -> void:
	if not visible: return
	_clear_tool()
	dismiss()
	completed.emit(result)

func _sync() -> void:
	var next := "blocked"
	if _unavailable.is_empty():
		next = capture.state if capture else ("choose" if kind == "panorama" else "ruler")
	# A permission dialog or losing tracking cancels a pending shutter.
	if next in ["permission","error"] or _head == null: _aim_when_ready = false
	if next == "ready" and _aim_when_ready:
		_aim_when_ready = false
		_aim_until = Time.get_ticks_msec()+2000
	if next == "ready" and _aim_until > 0: next = "aim"
	if next == "ready" and not capture.photo.is_empty(): next = _camera.mode
	if next == "capture" and kind == "scan" and capture.views > 0: next = "scanning"
	if next in ["capture","scanning"] and capture.paused: next = "paused"
	if next == "finishing" and capture.model_quality != 0: next = "refining"
	if next in ["paused","interrupted","quality","proof"] and _discard: next = "discard"
	if next == "paused" and kind == "scan" and capture.reviewing:
		next = "building_preview" if capture.miniature.is_empty() else "review"
		if _cropping and next=="review": next = "crop"
	var offer: bool = kind == "panorama" and next in ["capture","paused","interrupted"] and capture.ring_ready
	if next != _phase or offer != _show_fill:
		if offer and not _show_fill and not _discard and not _last_hand.is_empty(): confirmed.emit(_last_hand)
		_show_fill = offer
		# During refinement the last completed result remains inspectable.
		var preserve := _phase in ["proof","refining"] and next in ["proof","refining"]
		if not preserve and _phase in ["review","crop","proof","refining"]:
			_mini.reset()
			_crop_frame.reset()
			_box_drag = {}
		_phase = next
		if next in ["finder","album"]: _anchor = null
		if next=="crop":
			var source: Dictionary = capture.original_mini if not capture.original_mini.is_empty() else capture.miniature
			_extent = (source.bounds as AABB).grow(.0001)
			_box = capture.crop if capture.crop is AABB else _extent
			_mini.show_model(source,_box)
			_crop_top = false
			_empty_box = false
			_show_box()
		if next == "review":
			_region = {}
			_mini.show_model(capture.miniature)
			_anchor = null
		if next == "proof" and not is_same(_mini._model,capture.model):
			_mini.show_model(capture.model,null,_platform,preserve)
		if next in ["quality","proof","error"]: _preview.reset()
		if not preserve and (next in ["quality","proof"] or (next == "finishing" and capture.quality != 0)):
			_anchor = null
		if _phase == "saved" and not _last_hand.is_empty(): confirmed.emit(_last_hand)
		refresh()
	var changed := false
	if kind == "scan" and _phase in ["scanning","paused","review"]:
		var g = capture.guide
		var ready: bool = capture.scan_ready
		var state: int = g.mask | ((g.current+1)<<8) | (int(g.top)<<12) | (int(g.bottom)<<13) | (int(_phase=="review")<<14)
		state |= int(ready)<<15
		if capture.photo_mode:
			state |= (int(capture.can_build)<<16) | (int(not capture.snapshot.is_empty())<<17)
			if _ring_state >= 0 and (state ^ _ring_state) & (3<<16): refresh()
		if state != _ring_state:
			_ring_state = state
			_scan_map.position = Vector3(-.36,.145,.006) if _phase=="review" else Vector3(-.405,-.042,.006)
			_scan_map.update_map(g.mask,g.current,g.top,g.bottom,ready)
			changed = true
		if ready and not _notified:
			_notified = true
			if not _last_hand.is_empty(): confirmed.emit(_last_hand)
		if capture.focus_passes>=capture.PASSES and not _focus_notified:
			_focus_notified = true
			if not _last_hand.is_empty(): confirmed.emit(_last_hand)
	elif _ring_state != -1:
		_scan_map.hide()
		_ring_state = -1
		changed = true
	if is_instance_valid(_hint):
		var text := _message()
		if _hint.text != text:
			_hint.text = text
			changed = true
	if is_instance_valid(_stats):
		var stats := ""
		if kind == "scan" and capture and capture.views and _phase in ["scanning","paused","review","building_preview"]:
			var g = capture.guide
			stats = I18n.t("Sides %d/8   Top %s   Base %s") % [g.count,"✓" if g.top else "○","✓" if g.bottom else "○"]
			if capture.photo_mode: stats = I18n.t("%d photos") % capture.views
		elif _phase == "refining":
			stats = "→ " + I18n.t(_quality_name(capture.quality))
		if _stats.text != stats:
			_stats.text = stats
			changed = true
	if changed: composition_changed.emit()

func _message() -> String:
	match _phase:
		"blocked": return I18n.t(_unavailable)
		"ruler":
			if ruler.marks.size() == 2: return ruler.readout.text
			if _locations.is_empty(): return I18n.t("Bring a hand or controller into view")
			return I18n.t("Place the yellow dot and pinch or pull the trigger") if ruler.marks.is_empty() else I18n.t("Mark the other end")
		"error": return I18n.t(capture.problem)
		"interrupted": return I18n.t("Camera stopped") if kind == "panorama" else I18n.t("Camera stopped · Your scan is still available")
		"discard": return I18n.t("Discard this scan?") if kind == "scan" else I18n.t("Discard this panorama?")
		"paused": return I18n.t("Paused") + ("   "+capture.progress if kind == "panorama" and not _show_fill else "")
		"permission": return I18n.t("Allow camera access to continue")
		"starting": return I18n.t("Starting camera…")
		"building_preview": return I18n.t("Preparing preview…")
		"quality":
			if capture.build_failed: return I18n.t("Could not build model · Retry or change quality")
			return I18n.t("Check the shape first or go straight to full detail")
		"proof":
			if capture.build_failed: return I18n.t("Processing failed · Previous model kept")
			if _mini.render_failed: return I18n.t("Preview unavailable · You can still open the model")
			if not _mini.visible: return I18n.t("Preparing preview…")
			return I18n.t("Opening ends processing · Save in the viewer")
		"crop":
			if _empty_box: return I18n.t("Too few points · Widen the frame")
			return I18n.t("Drag the frame to set width and depth" if _crop_top else "Drag the frame to set width and height")
		"review":
			if not _mini.visible: return I18n.t("Preparing preview…")
			if _region.is_empty() and capture.guide.ready and not capture.scan_ready:
				return I18n.t("Surface unclear · Tap an area to rescan")
			return I18n.t("Tap a gap to rescan it") if _region.is_empty() else I18n.t("Area selected · Tap again to clear")
		"choose": return I18n.t("First turn · Rotate slowly without looking up or down")
		"aim": return I18n.t("Keep your head level · %d" if kind == "panorama" else "Look at the subject · %d") % maxi(1,ceili((_aim_until-Time.get_ticks_msec())/1000.0))
		"saving": return I18n.t("Saving…")
		"saved": return I18n.t("Saved to %s") % capture.saved.directory
		"finishing","refining":
			if kind=="panorama": return I18n.t("Finishing panorama…")
			if capture.stopping: return I18n.t("Stopping…")
			if capture.quality != 0:
				var stage := "Refining surface detail · %d%%"
				if capture.quality != Quality.CONTINUE and capture.fit_percent < 35:
					stage = "Matching photos · %d%%"
				elif capture.quality == Quality.DRAFT: stage = "Building preview · %d%%"
				return I18n.t(stage) % capture.fit_percent
			if capture.fit_percent>0: return I18n.t("Refining surface detail · %d%%") % capture.fit_percent
			return I18n.t("Building 3D model…")
		"ready":
			match kind:
				"scan":
					if capture.approximate_scale: return I18n.t("Centre a still subject · Model scale is approximate")
					return I18n.t("Centre the object with its base in view")
				"stereo": return I18n.t("Look at the subject and pull the trigger or pinch")
				"panorama": return I18n.t("First turn · Rotate slowly without looking up or down")
		"capture","scanning":
			if kind == "stereo": return I18n.t("Hold still")
			if _show_fill: return I18n.t("Full circle captured")
			if _head == null: return I18n.t("Waiting for tracking…")
			if kind == "scan" and capture.photo_mode and capture.focus.is_empty():
				if capture.moving_fast: return I18n.t("Slow down and hold still")
				if not capture.can_build: return I18n.t("Move around the object · %d/%d photos") % [capture.views,capture.MIN_PHOTOS]
				if capture.views < 36: return I18n.t("Capture more angles for better detail")
				return I18n.t("Finish or add more angles")
			if kind == "scan" and not capture.focus.is_empty():
				if capture.focus_passes>=capture.PASSES: return I18n.t("Area rescanned · Check the preview")
				if capture.moving_fast: return I18n.t("Slow down and hold still")
				if capture.poor_match: return I18n.t("Aim at the ring from a different angle")
				return I18n.t("Aim at the ring and hold still · %d/3") % capture.focus_passes
			if kind == "scan" and capture.guide.ready: return _scan_message()
			if capture.moving_fast: return I18n.t("Slow down and hold still")
			if capture.tilted: return I18n.t("Level your headset")
			if kind == "panorama": return capture.progress if not capture.progress.is_empty() else I18n.t("Hold still")
			if capture.too_far: return I18n.t("Too far away · Move within 2 m of the object")
			if kind == "scan":
				if capture.guide.lower_camera: return I18n.t("Lower your view to see the side")
				if capture.scan_reason == "outside": return I18n.t("Aim back at the object")
				if capture.scan_reason in ["no_target","few_depth","weak_area"]:
					return I18n.t("Include an edge or seam and hold still")
			if capture.poor_match: return I18n.t("No usable depth. Try a textured object in better light.")
			if not capture.views: return I18n.t("Hold still")
			return _scan_message()
	return ""

func _scan_message() -> String:
	var g = capture.guide
	if capture.scan_ready: return I18n.t("All angles captured · Check the model")
	if g.ready: return I18n.t("Surface unclear · Move closer and add light")
	if _phase != "review" and g.weak: return I18n.t("Few details · Move closer and hold still")
	if g.top and g.count == 0: return I18n.t("Only the top so far · Scan from the side")
	if g.count >= 2 and not g.bottom: return I18n.t("Scan the base from a lower angle")
	if g.count < 8: return I18n.t("Move around the object to fill the ring")
	return I18n.t("Scan the top from above")

func _quality_name(level: int) -> String:
	if level == Quality.DRAFT: return "Quick preview"
	if level == Quality.STANDARD: return "Standard"
	return "Full detail"

func _draw_quality_buttons() -> void:
	var actions := [PRIMARY,SECONDARY,THIRD]
	var levels := [Quality.DRAFT,Quality.STANDARD,Quality.FULL]
	var times := ["About 30–60 s","About 5–10 min","10+ minutes"]
	for i in 3:
		var x := (i-1)*.31
		_button(actions[i],I18n.t(_quality_name(levels[i])),Vector2(x,-.047),Vector2(.29,.08),true,"",i==0)
		_label(I18n.t(times[i]),Vector3(x,-.113,.006),16).modulate = MUTED
	set_scene_overlay(true)

func _draw_review() -> void:
	_set_backdrop(Vector2(1.0,.64))
	var proof := _phase in ["proof","refining"]
	var caption := _quality_name(capture.model_quality) if proof else "Preview model"
	var title := _label(I18n.t(caption),Vector3(-.445,.261,.006),22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.font = ui_bold_font()
	_stats = _label("",Vector3(.344,.261,.006),17)
	_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats.modulate = ACCENT
	_round(EXIT_TOOL,"close",Vector2(.429,.261),.078,true,false,I18n.t("Back"))
	_hint = _label(_message(),Vector3(0,-.199,.006),17)
	if not proof: _text_button(PICK_PATCH," ",Vector2(0,.005),_mini.SIZE)
	_round(TURN_LEFT,"previous",Vector2(-.36,.015),.095,true,false,I18n.t("Turn left"))
	_round(TURN_RIGHT,"next",Vector2(.36,.015),.095,true,false,I18n.t("Turn right"))
	_round(TIP_UP,"chevron_up",Vector2(.36,.139),.095,true,false,I18n.t("View from above"))
	_round(TIP_DOWN,"chevron_down",Vector2(.36,-.109),.095,true,false,I18n.t("View from below"))
	if _phase == "refining":
		_button(PRIMARY,I18n.t("Stop"),Vector2(0,-.261),Vector2(.29,.08),not capture.stopping)
		set_scene_overlay(true)
		return
	if proof:
		var draft: bool = capture.model_quality == Quality.DRAFT
		var shift := .31 if draft else .16
		_button(PRIMARY,I18n.t("Use this model"),Vector2(-shift,-.261),Vector2(.29,.08),true,"",true)
		if draft: _button(SECONDARY,I18n.t("Standard"),Vector2(0,-.261),Vector2(.29,.08))
		_button(THIRD,I18n.t("Full detail" if draft else "Continue refining"),Vector2(shift,-.261),Vector2(.29,.08))
		set_scene_overlay(true)
		return
	if not _region.is_empty():
		_round(CLEAR_PATCH,"undo",Vector2(-.36,-.109),.095,true,false,I18n.t("Clear selection"))
	else:
		_button(CROP_MODEL,I18n.t("Crop model"),Vector2(-.371,-.109),Vector2(.194,.074))
	var done: bool = capture.scan_ready and _region.is_empty()
	_button(PRIMARY,I18n.t("Continue scanning" if _region.is_empty() else "Rescan area"),Vector2(-.17,-.261),Vector2(.32,.08),true,"",not done)
	_button(SECONDARY,I18n.t("Finish scan"),Vector2(.17,-.261),Vector2(.32,.08),capture.can_build,"",done)
	set_scene_overlay(true)

func _draw_crop() -> void:
	_set_backdrop(Vector2(1.0,.64))
	_stats = null
	_label(I18n.t("Crop model"),Vector3(-.32,.261,.006),22).font = ui_bold_font()
	_round(EXIT_TOOL,"close",Vector2(.429,.261),.078,true,false,I18n.t("Back"))
	_text_button(PICK_PATCH," ",Vector2(0,.005),_mini.SIZE + Vector2(.022,.022))
	_button(TIP_DOWN,I18n.t("Front view"),Vector2(.363,.08),Vector2(.17,.079),true,"",not _crop_top)
	_button(TIP_UP,I18n.t("Top view"),Vector2(.363,-.025),Vector2(.17,.079),true,"",_crop_top)
	_round(UNDO_CROP,"undo",Vector2(-.36,.015),.095,true,false,I18n.t("Undo crop"))
	_hint = _label(_message(),Vector3(0,-.199,.006),17)
	_button(SECONDARY,I18n.t("Cancel"),Vector2(-.17,-.261),Vector2(.32,.08))
	_button(PRIMARY,I18n.t("Apply crop"),Vector2(.17,-.261),Vector2(.32,.08),true,"",true)
	set_scene_overlay(true)

func _show_box() -> void:
	var rect := _mini.projection_rect(_box)
	_crop_frame.draw_box(rect.position,rect.end)
	composition_changed.emit()

func _start_box(pos: Vector2, hand: String) -> void:
	if not _mini.visible or _mini._thread != null or not _box_drag.is_empty(): return
	var rect := _mini.projection_rect(_box)
	var edges := Vector2i.ZERO
	for axis in 2:
		var a := absf(pos[axis]-rect.position[axis])
		var b := absf(pos[axis]-rect.end[axis])
		if minf(a,b)<.025: edges[axis] = -1 if a<b else 1
	_box_drag = {"hand":hand,"start":pos,"rect":rect,"edges":edges}

func _drag_box(pos: Vector2) -> void:
	var full := _mini.projection_rect(_extent)
	var rect: Rect2 = _box_drag.rect
	var start: Vector2 = _box_drag.start
	var edges: Vector2i = _box_drag.edges
	var low := rect.position
	var high := rect.end
	if edges==Vector2i.ZERO:
		if start.distance_to(pos)<.012: return
		low = start.min(pos)
		high = start.max(pos)
	else:
		for axis in 2:
			if edges[axis]<0: low[axis] += pos[axis]-start[axis]
			if edges[axis]>0: high[axis] += pos[axis]-start[axis]
	for axis in 2:
		# A thin object seen edge-on may be smaller than a handle.
		var span := minf(.03,full.size[axis]*.12)
		var cap := clampf(high[axis],full.position[axis]+span,full.end[axis])
		low[axis] = clampf(low[axis],full.position[axis],cap-span)
		high[axis] = cap
	var a := (low-full.position)/full.size.max(Vector2.ONE*.000001)
	var b := (high-full.position)/full.size.max(Vector2.ONE*.000001)
	var p := _box.position
	var q := _box.end
	p.x = _extent.position.x+a.x*_extent.size.x
	q.x = _extent.position.x+b.x*_extent.size.x
	if _crop_top:
		p.z = _extent.end.z-b.y*_extent.size.z
		q.z = _extent.end.z-a.y*_extent.size.z
	else:
		p.y = _extent.position.y+a.y*_extent.size.y
		q.y = _extent.position.y+b.y*_extent.size.y
	_box = AABB(p,q-p)
	_empty_box = false
	_show_box()

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	super.update_pointer(hand,origin,direction,tracked)
	if _camera.fields: _camera.fields.update(hand,origin,direction,tracked)
	if _box_drag.get("hand","")!=hand or _box_drag.is_empty(): return
	if not tracked:
		_box_drag = {}
		return
	var ray := _interaction_ray(origin,direction)
	var inv := _mini.global_transform.affine_inverse()
	var start := inv*ray[0]
	var delta := inv.basis*ray[1]
	if delta.z>=-.001: return
	var hit := start-delta*(start.z/delta.z)
	_drag_box(Vector2(hit.x,hit.y))

func release_pointer(hand: String, _origin: Vector3, _direction: Vector3, _tracked: bool) -> void:
	if _camera.fields: _camera.fields.release(hand,_origin,_direction,_tracked)
	# Keep the last held position. A release can arrive after the ray has
	# already jumped to a different control or tracking source.
	if _box_drag.get("hand","")==hand:
		_box_drag = {}

## Keep actions at fixed positions between points, including while tracking is lost.
func _draw_ruler() -> void:
	var done := ruler.marks.size() == 2
	_set_backdrop(RULER_SIZE)
	_icon(ICONS.ruler, Vector3(-.313,0,.005), .052, ACCENT)
	_stats = null
	_hint = _label(_message(), Vector3(-.225 if done else -.118,0,.006), 18)
	if done:
		_hint.font = ui_bold_font()
		_hint.modulate = ACCENT
		_button(PRIMARY, I18n.t("Measure another"), Vector2(-.056,0), Vector2(.214,.078), true, "", true)
	else:
		_hint.width = .319 / _hint.pixel_size
		_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_round(SECONDARY, "undo", Vector2(.108,0), .082, ruler.can_undo(), false, I18n.t("Undo"))
	_round(THIRD, "trash", Vector2(.208,0), .082, done or ruler.history_count() > 0, false, I18n.t("Clear"))
	_round(EXIT_TOOL, "close", Vector2(.308,0), .082, true, false, I18n.t("Back"))
	set_scene_overlay(true)

func _draw() -> void:
	if kind.is_empty(): return
	_clear_layout()
	if _phase in ["finder","album"]:
		_camera.draw(self)
		return
	if _phase == "ruler":
		_draw_ruler()
		return
	if _phase in ["review","proof","refining"]:
		_draw_review()
		return
	if _phase == "crop":
		_draw_crop()
		return
	_set_backdrop(Vector2(1.0,.29))
	_icon(ICONS[kind],Vector3(-.43,.083,.005),.059,ACCENT)
	var heading: String = TITLES[kind]
	if kind == "panorama" and capture:
		heading = "2D panorama"
	elif _phase == "quality": heading = "Model quality"
	elif _phase == "finishing" and capture.quality != 0: heading = _quality_name(capture.quality)
	var title := _label(I18n.t(heading),Vector3(-.382,.083,.005),22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.font = ui_bold_font()
	_stats = _label("",Vector3(.344,.083,.005),17)
	_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats.modulate = ACCENT
	_round(EXIT_TOOL,"close",Vector2(.429,.082),.078,true,false,I18n.t("Back"))
	var guide := kind == "panorama" and _phase in ["capture","paused","interrupted"]
	var centre := .175 if guide else 0.0
	if guide:
		var instruction := "Fill softens gaps above and below" if _show_fill else "Turn slowly · Don’t look up or down"
		_label(I18n.t(instruction),Vector3(centre,.035,.006),16).modulate = MUTED if _show_fill else ACCENT
	var ring := kind == "scan" and _phase in ["scanning","paused"]
	_hint = _label(_message(),Vector3(.041 if ring else centre,-.007 if guide else .009,.006),23 if guide else (18 if ring else 19))
	if _phase == "quality":
		_hint.position.y = .028
		_draw_quality_buttons()
		return
	if guide: _hint.font = ui_bold_font()
	var first := ""
	var second := ""
	var third := ""
	match _phase:
		"blocked": first = "Back"
		"finishing":
			if capture.quality != 0 and not capture.stopping: first = "Stop"
		"error": first = "Retry"
		"choose":
			first = "2D panorama"
			second = "3D panorama · In development"
		"interrupted":
			first = "Finish scan" if capture.photo_mode else "View model"
			second = "Rescan"
		"aim": first = "Cancel"
		"discard":
			first = "Cancel"
			second = "Discard"
		"paused":
			first = "Resume"
			if kind == "scan" and capture.views > 0: second = "Preview model"
		"capture":
			if kind == "panorama": first = "Pause"
		"saved":
			first = "Open"
			second = "Take another"
		"ready":
			match kind:
				"scan":
					first = "Scan object"
				"panorama": first = "Start"
				"stereo": first = "Take photo"
		"scanning":
			first = "Preview model"
			second = "Pause"
	if _phase in ["scanning","paused"] and kind == "scan" and capture.photo_mode:
		first = "Finish scan"
		second = "Pause" if _phase == "scanning" else "Resume"
		third = "Preview model"
	var labels := [first,second,third]
	var actions := [PRIMARY,SECONDARY,THIRD]
	if _show_fill:
		labels = ["Fill & save","" if _phase == "interrupted" else first,""]
		actions = [FILL_PANORAMA,PRIMARY,THIRD]
	var n := 3-labels.count("")
	var width := .385 if _phase == "choose" else (.241 if guide and n == 2 else (.276 if n == 3 else .32))
	var x := centre-(width+.02)*(n-1)*.5
	for i in 3:
		if labels[i] == "": continue
		var primary := i == 0 and (_show_fill or _phase not in ["aim","capture"])
		var enabled: bool = _phase != "choose" or actions[i] == PRIMARY
		if _phase in ["scanning","paused"] and kind == "scan" and capture.photo_mode:
			if i == 0: enabled = capture.can_build
			if i == 2: enabled = not capture.snapshot.is_empty()
		_button(actions[i],I18n.t(labels[i]),Vector2(x,-.081),Vector2(width,.08),enabled,"",primary)
		x += width+.02
	set_scene_overlay(true)

func _activate_hit(hit: Dictionary) -> void:
	if _phase in ["finder","album"]:
		if not hit.get("enabled",true): return
		_last_hand = hit.get("hand","")
		if _camera.fields.press_hit(_last_hand,hit): return
		if hit.target == _camera.FOCUS:
			var pos := control_point(hit)
			_camera.focus(self,Vector2(pos.x,pos.y))
		else:
			_camera.press(self,hit.target,eye_rays.has(_last_hand) or head_pointers.get(_last_hand,false))
		return
	if _phase == "crop" and not _box_drag.is_empty(): return
	if _phase == "crop" and hit.target == PICK_PATCH:
		var pos := control_point(hit)
		_start_box(Vector2(pos.x,pos.y),hit.get("hand",""))
		return
	if _phase == "review" and hit.target == PICK_PATCH:
		var pos := control_point(hit)
		var selection := _mini.pick(Vector2(pos.x,pos.y))
		if selection.is_empty(): return
		_last_hand = hit.get("hand",_last_hand)
		if not _region.is_empty() and selection.point.distance_to(_region.point)<_region.radius*.65:
			selection = {}
		if not selection.is_empty(): selection.radius = clampf(selection.radius,.02,.10)
		_region = selection
		_mini.select_region(_region)
		refresh()
		_sync()
		return
	# Looking at a button can aim the camera down at the panel. Give users
	# time to look back up. A trigger or pinch outside the panel is instant.
	if _phase == "choose" and hit.target == PRIMARY:
		_activate(hit.target)
		_last_hand = hit.get("hand","")
		_aim_when_ready = _head != null
		return
	if _phase == "ready" and hit.target == PRIMARY and _head != null:
		_last_hand = hit.get("hand","")
		_aim_until = Time.get_ticks_msec()+2000
		_sync()
		return
	super._activate_hit(hit)

func _activate(target: int) -> void:
	if _phase in ["finder","album"]:
		_camera.press(self,target)
		return
	if _phase=="review" and target==CROP_MODEL:
		_cropping = true
		_sync()
		return
	if _phase=="crop":
		_box_drag = {}
		if target in [TIP_UP,TIP_DOWN]:
			_crop_top = target==TIP_UP
			_mini.set_view(0,3 if _crop_top else 0,_box)
			_show_box()
			refresh()
		elif target==UNDO_CROP:
			_box = _extent
			_empty_box = false
			_mini.set_view(0,3 if _crop_top else 0,_box)
			_show_box()
		elif target==PRIMARY:
			if capture.apply_crop(null if _box.is_equal_approx(_extent) else _box):
				_cropping = false
			else: _empty_box = true
		elif target in [SECONDARY,EXIT_TOOL]:
			_cropping = false
		_sync()
		return
	if _phase in ["review","proof","refining"] and target in [TIP_UP,TIP_DOWN]:
		_mini.tilt(1 if target == TIP_UP else -1)
		return
	if _phase == "review" and target == CLEAR_PATCH:
		_region = {}
		_mini.select_region({})
		refresh()
		_sync()
		return
	if _phase in ["review","proof","refining"] and target in [TURN_LEFT,TURN_RIGHT]:
		_mini.turn(-1 if target == TURN_LEFT else 1)
		return
	if target == EXIT_TOOL or _phase == "blocked":
		request_close()
		return
	if target == FILL_PANORAMA:
		if _show_fill:
			capture.finish_panorama()
			_sync()
		return
	if target not in [PRIMARY,SECONDARY,THIRD]: return
	if _phase in ["scanning","paused"] and kind == "scan" and capture.photo_mode:
		if target == PRIMARY: capture.finish_scan()
		elif target == SECONDARY: capture.set_paused(_phase == "scanning")
		else: capture.review_scan()
		_sync()
		return
	match _phase:
		"choose","error":
			# Taking the headset off ends the camera. Carry on where it stopped, but do not
			# insist on a video mode that never came up.
			if target == PRIMARY: _restart(kind == "panorama",false,
				_camera.video and capture != null and not capture.photo.is_empty())
		"quality":
			if target == PRIMARY: capture.build_scan(Quality.DRAFT)
			elif target == SECONDARY: capture.build_scan(Quality.STANDARD)
			else: capture.build_scan(Quality.FULL)
		"finishing","refining":
			if target == PRIMARY: capture.stop_build()
		"proof":
			if target == PRIMARY: capture.use_model()
			elif target == SECONDARY: capture.build_scan(Quality.STANDARD)
			elif capture.model_quality == Quality.STANDARD: capture.build_scan(Quality.CONTINUE)
			else: capture.build_scan(Quality.FULL)
		"interrupted":
			if kind == "panorama": return
			if target == PRIMARY: capture.finish_scan()
			else: _restart()
		"ruler":
			if target == PRIMARY: ruler.begin_next()
			elif target == SECONDARY: ruler.undo()
			else: ruler.reset()
			refresh()
		"aim": _aim_until = 0
		"discard":
			if target == SECONDARY: leave()
			else: request_close()
			return
		"paused":
			if target == PRIMARY: capture.set_paused(false)
			elif kind == "scan" and target == SECONDARY: capture.review_scan()
		"review":
			if target == PRIMARY:
				capture.resume_scan(_region)
				_focus_notified = false
				_anchor = null
			elif target == SECONDARY: capture.finish_scan()
		"capture":
			if kind == "panorama": capture.set_paused(true)
		"saved":
			if target == PRIMARY:
				leave({"photo":capture.saved,"panorama":kind == "panorama"})
				return
			_restart()
		"ready":
			if target == PRIMARY and _head != null: capture.start(_head)
		"scanning":
			if target == PRIMARY: capture.review_scan()
			else: capture.set_paused(true)
	_sync()

func action(hand: String) -> void:
	if _phase == "ruler":
		if not ruler.place(hand): return
		confirmed.emit(hand)
		refresh()
		_sync()
	elif _phase == "finder":
		_last_hand = hand
		_camera.trigger(self)
	elif _phase == "ready":
		_last_hand = hand
		_activate(PRIMARY)

func _place_ruler(head: Transform3D, unit: float) -> void:
	# Hold still for pointing, including when the hand itself crosses the strip.
	var from_eye := head.basis.inverse() * (global_position - head.origin)
	var outside: bool = _anchor == null or _anchor.origin.distance_to(head.origin) > .38 * unit \
		or -from_eye.normalized().z < .80 or not is_equal_approx(global_basis.get_scale().x, unit)
	if not outside:
		for target in _hover.values():
			if target != NONE: return
		if not ruler.overlaps_panel(global_transform,head.origin,RULER_SIZE): return
	for spot: Vector3 in RULER_SPOTS:
		var pose := head * Transform3D(Basis.looking_at(spot).scaled(Vector3.ONE * unit),spot * unit)
		if not ruler.overlaps_panel(pose,head.origin,RULER_SIZE):
			_anchor = head
			global_transform = pose
			return
	if outside:
		_anchor = head
		global_transform = head * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * unit),RULER_SPOTS[0] * unit)

func tick(head: Variant, tips: Dictionary) -> void:
	_head = head
	_locations = tips
	var unit := XRServer.world_scale
	var optical: Variant = head
	if _phase == "ruler": ruler.update_tips(tips,unit)
	if head != null:
		if capture:
			var offset: Transform3D = capture.finder
			offset.origin *= unit
			optical = head*offset
		if _phase == "ruler":
			_place_ruler(head,unit)
		elif _phase == "finder":
			global_transform = head*Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*unit),Vector3.FORWARD*unit)
		elif _anchor == null or (_box_drag.is_empty() and (_anchor.basis.z.dot(head.basis.z) < .78 or _anchor.origin.distance_to(head.origin) > .45*unit)):
			_anchor = head
			if _phase in ["album","review","crop","proof","quality","refining"] or (_phase == "finishing" and capture.quality != 0):
				global_transform = head*Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*unit),Vector3(0,-.08,-1.21)*unit)
			else:
				global_transform = optical*Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*unit),Vector3(0,-.39,-1.21)*unit)
		_head = Transform3D(head.basis,head.origin/unit)
	if capture:
		if _phase == "aim":
			if _head == null: _aim_until = 0
			elif Time.get_ticks_msec() >= _aim_until:
				_aim_until = 0
				# Re-anchor below the real subject after looking up from the controls.
				_anchor = null
				capture.start(_head)
		var previous_finder: Transform3D = capture.finder
		capture.tick(_head)
		if capture.finder != previous_finder: _anchor = null
		if capture.state == "model":
			leave({"generated":capture.model,"title":I18n.t("3D object scanner")+".splat"})
			return
	_sync()
	if _phase in ["finder","album"]: _camera.tick(self)
	if head != null and _phase == "finder":
		_reticle.aim(optical,unit,"stereo",0,0 if _camera.video else int(capture.photo.accepted),
			false,capture.frame_size,_camera.values.grid==1,2000,capture.photo.get("recording",false))
	elif head != null and (_phase == "aim" or (kind in ["scan","stereo"] and _phase in ["ready","capture","scanning"])):
		_reticle.aim(optical,unit,kind,_aim_until,capture.views,capture.poor_match or capture.moving_fast)
	else: _reticle.hide()
	if head != null and _phase == "scanning" and not capture.focus.is_empty():
		_marker.mark(optical,capture.focus.point,capture.focus.radius,unit,capture.focus_passes>=capture.PASSES)
	else: _marker.hide()
	if kind == "scan" and capture and capture.views != _shown and not capture.snapshot.is_empty():
		_shown = capture.views
		_preview.apply_snapshot(capture.snapshot,unit)
	if kind == "panorama" and _phase in ["capture","paused","interrupted"]:
		_map.update_grid(capture.coverage,capture.to_head)
		# Texture updates keep the same resource ID. Request a repaint only
		# on new coverage or an appreciable change of the direction indicator.
		var now := Time.get_ticks_msec()
		var forward: Vector3 = capture.to_head.transposed() * Vector3.FORWARD
		if _map.visible and (capture.views != _shown or (now >= _map_due and _map_direction.distance_squared_to(forward) > .0001)):
			_shown = capture.views
			_map_direction = forward
			_map_due = now + 90
			composition_changed.emit()
	else: _map.hide()

func has_pointer_capture() -> bool: return not _box_drag.is_empty()
func grab_hit(origin: Vector3, direction: Vector3) -> Dictionary: return ray_hit(origin,direction)
func composition_root() -> Node3D: return self
func composition_visible() -> bool: return visible

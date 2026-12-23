extends RefCounted
## Camera lifecycle on the Godot thread. At most one packet is in flight. A
## worker owns the scan volume and sphere until it hands its result back.
const Methods := preload("res://scripts/platform_methods.gd")
const Frames := preload("res://scripts/toolbox/tool_frames.gd")
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Log := preload("res://scripts/diagnostic_log.gd")

var kind := ""
var state := ""
var problem := ""
var views := 0
const MIN_PHOTOS := 12 # scan::Session minimum, independent of stereo depth hits.
var photo_mode := false
var can_build: bool:
	get: return views >= (MIN_PHOTOS if photo_mode else 1)
var snapshot := {}
var paused := false
var coverage := PackedByteArray()
var ring_ready := false
var stereo_sphere := false
var tilted := false
var to_head := Basis.IDENTITY
var poor_match := false
var too_far := false
var matched_pct := 0
var moving_fast := false
var top_only := false
var guide := preload("res://scripts/toolbox/tool_scan_guide.gd").new()
var scan_reason := ""
var _subject: Variant
var _reason_counts := {}
var _overhead_frames := 0
var _stale_frames := 0
var _reported := false
var reviewing := false
var miniature := {}
var original_mini := {}
var crop: Variant
var _crop_basis := Basis.IDENTITY
var focus := {}
var focus_passes := 0
var focus_hits := 0
const PASSES := 3
var _mini_worker := false
var _side_views := 0
var _fast_frames := 0
var _poor_frames := 0
var _matched_total := 0
var _normal_views := 0
var _normal_matched := 0
var _sphere_pct := -1
var _outside_stages := {"volume":0,"support":0,"silhouette":0}
var _object_measured := 0
var _object_kept := 0
var _recent_weak: Array[bool] = []
const QUALITY_WINDOW := 18
## A small subject alone can give a low frame-wide match rate. Also
## look for missing surface normals or repeated failures to isolate a
## usable object. Keep the angle ring and let the user finish either way.
var scan_ready: bool:
	get:
		if not guide.ready: return false
		if _normal_matched>=12*_normal_views: return true
		return _sphere_pct<30 and (_recent_weak.size()<QUALITY_WINDOW or _recent_weak.count(true)*3<QUALITY_WINDOW)
var approximate_scale := false
var finder := Transform3D.IDENTITY
var progress := ""
var saved := {}
var model := {}
var _platform: Object
var _worker: Thread
var _scanner: RefCounted
var _last: Variant
var _poses := []
var _centre := Basis.IDENTITY
var _guide_due := 0
var _wait := 0
var _next := 0
var _finishing := false
var _fit_control := false
var fit_percent := 0
var quality := 0
var model_quality := 0
var stopping := false
var build_failed := false
var _poll_fit := 0
var _started := false
var _direct_photo := false
var photo := {}
var photo_config := {}
var frame_size := Vector2(1.41,1.41)
## Recording options while the camera is open for video, empty for stills. Changing over keeps
## the last status, so the viewfinder and its controls stay where they are.
var clip := {}
var switching := false
var switch_failed := false
var awaiting_permission := false
var _switch_by := 0

func switch_camera(options: Dictionary = {}) -> void:
	clip = options
	switching = true
	switch_failed = false
	awaiting_permission = false
	_switch_by = Time.get_ticks_msec()+20000
	photo_config = {}
	_open_stereo()

func _open_stereo() -> void:
	if not clip.is_empty(): _platform.toolbox_camera_start_video(JSON.stringify(clip))
	elif Methods.supports(_platform,"toolbox_camera_start_photo"): _platform.toolbox_camera_start_photo()
	else: _platform.toolbox_camera_start(true)

## True once the camera has settled one way or the other.
func _switched(status: Dictionary) -> bool:
	var now := Time.get_ticks_msec()
	awaiting_permission = status.get("state","")=="permission"
	if awaiting_permission: _switch_by = now+20000
	if status.get("state","") in ["permission","starting"] and now<=_switch_by: return false
	switching = false
	if status.get("state","")=="ready":
		if status.get("finder") is Dictionary: finder = Frames.finder_pose(status.finder)
		return true
	if clip.is_empty(): return true
	# Stills may well work where a video mode does not. The panel goes back to them.
	switch_failed = true
	return false

func record(sound: bool) -> bool:
	if state != "ready" or switching or photo.get("recording",false) or photo.pending > 0: return false
	var request := photo_config.duplicate()
	request.sound = sound
	if not _platform.toolbox_video_record(JSON.stringify(request)): return false
	photo.recording = true
	return true

func finish_recording() -> void:
	if photo.get("recording",false) and _platform.toolbox_video_finish(): photo.recording = false

func shutter(options: Dictionary) -> bool:
	if photo.is_empty() or switching or state != "ready" or photo.exposing or photo.pending >= photo.limit: return false
	var request := options.duplicate()
	request.merge(photo_config)
	if not _platform.toolbox_photo_shoot(JSON.stringify(request)): return false
	photo.exposing = true
	return true

func _photo_ready(status: Dictionary) -> void:
	if photo_config.is_empty() and not status.get("direct_photo",false):
		# Share the scanner's exact optical axes and common crop. Only the
		# calibration travels to Godot, not multi-megabyte photo buffers.
		var cfg: Dictionary = status.get("finder",{}).duplicate()
		cfg.w = int(status.eye_width)
		cfg.h = int(status.eye_height)
		var lenses := Frames.camera_lenses(cfg,cfg.w,cfg.h,2)
		var frame := Frames.rectification({"w":cfg.w,"h":cfg.h,"lenses":lenses},cfg.w)
		if frame.is_empty():
			fail("Could not read the camera")
			return
		photo_config = {"configs":frame.configs,"focal":frame.fx,"baseline":frame.baseline}
		frame_size = Vector2(cfg.w,cfg.h)/frame.fx
	photo = status

func begin(plugin: Object, mode: String, stereo_panorama: bool = false) -> void:
	_platform = plugin
	kind = mode
	stereo_sphere = kind == "panorama" and stereo_panorama
	if not Methods.supports(plugin,"toolbox_camera_status"):
		fail("Camera unavailable on this headset")
		return
	# Physical Android scans must never fall through to the old voxel exporter.
	# Desktop synthetic stereo tests can still exercise the guide independently.
	if kind == "scan" and (OS.has_feature("android") or Methods.supports(plugin,"toolbox_photo_scan_enabled")):
		photo_mode = Methods.supports(plugin,"toolbox_photo_scan_enabled") and Methods.supports(plugin,"toolbox_photo_scan") \
			and Methods.supports(plugin,"toolbox_photo_scan_control") and plugin.toolbox_photo_scan_enabled()
		if not photo_mode:
			fail("3D reconstruction unavailable on this headset")
			return
	_started = true
	state = "starting"
	_wait = Time.get_ticks_msec()+20000
	if mode == "stereo": _open_stereo()
	elif mode == "panorama" and Methods.supports(plugin,"toolbox_camera_start_panorama"):
		_platform.toolbox_camera_start_panorama(stereo_sphere)
	else:
		_platform.toolbox_camera_start(mode != "panorama" or stereo_sphere)

func close() -> void:
	if _started: _platform.toolbox_camera_stop()
	_started = false
	if _finishing and _worker and kind=="scan":
		_scanner.cancel_fit()
		if _fit_control: _control(-1)
	if _worker:
		var last_result: Variant = _worker.wait_to_finish()
		_worker = null
		if kind == "scan" and last_result is Dictionary and last_result.has("added"):
			_accept_scan(last_result,Time.get_ticks_msec())
	if kind == "scan" and _scanner:
		if _scanner.photo_scan:
			_platform.toolbox_photo_scan(0,PackedByteArray(),PackedByteArray())
		_report_scan("abandoned" if problem.is_empty() else "failed")
	if kind == "panorama" and Methods.supports(_platform,"toolbox_sphere"):
		_platform.toolbox_sphere(PackedByteArray(),"clear")
	_scanner = null
	_poses.clear()
	coverage.clear()
	ring_ready = false
	snapshot = {}

func fail(message: String) -> void:
	# A system interruption may close the camera while the user looks away.
	# Keep completed views available even if live capture can no longer resume.
	if state == "capture" and ((kind == "scan" and can_build and _scanner) or (kind == "panorama" and ring_ready)):
		if _started: _platform.toolbox_camera_stop()
		_started = false
		state = "interrupted"
		problem = message
		return
	problem = message
	close()
	state = "error"

func start(head: Transform3D) -> void:
	if state != "ready": return
	if kind == "scan":
		_scanner = Scan.new()
		_scanner.photo_scan = photo_mode
		if _scanner.photo_scan:
			_platform.toolbox_photo_scan(0,PackedByteArray(),PackedByteArray())
	_centre = Basis(Vector3.UP,head.basis.get_euler().y)
	state = "capture"
	_next = Time.get_ticks_msec()
	_wait = 0

func finish_scan() -> void:
	if state not in ["capture","interrupted"] or kind != "scan" or not can_build: return
	if _mini_worker: return
	reviewing = false
	miniature = {}
	original_mini = {}
	state = "quality" if _scanner.photo_scan else "finishing"
	if _started: _platform.toolbox_camera_stop()
	_started = false

# The camera stays off from here on. A draft can be replaced by either
# full-data option. Only a standard result has an optimizer checkpoint.
func build_scan(level: int) -> void:
	if state not in ["quality","proof"] or stopping: return
	if model_quality == Scan.Quality.STANDARD:
		if level != Scan.Quality.CONTINUE: return
	elif level == Scan.Quality.DRAFT:
		if model_quality != 0: return
	elif level not in [Scan.Quality.FULL,Scan.Quality.STANDARD]: return
	quality = level
	fit_percent = 0
	_poll_fit = 0
	build_failed = false
	state = "finishing"

func _control(action: int) -> int:
	if photo_mode: return _platform.toolbox_photo_scan_control(action)
	return _platform.toolbox_scan_control(action)

func stop_build() -> void:
	if state != "finishing" or quality == 0 or stopping: return
	if not _finishing:
		_return_to_choices(false)
	elif _fit_control:
		stopping = true
		_control(-1)

func _return_to_choices(failed: bool) -> void:
	_finishing = false
	_fit_control = false
	stopping = false
	build_failed = failed
	state = "quality" if model.is_empty() else "proof"

func use_model() -> void:
	if state != "proof" or model.is_empty(): return
	_report_scan("model",model.points.size(),model.fit_stats)
	state = "model"

func finish_panorama() -> void:
	if state not in ["capture","interrupted"] or kind != "panorama" or not ring_ready: return
	# Wait for any in-flight view before filling. It may contribute real pixels
	# above and below the horizon, or even complete the whole sphere.
	state = "finishing"
	if _started: _platform.toolbox_camera_stop()
	_started = false

func review_scan() -> void:
	if kind != "scan" or state != "capture" or views == 0 or reviewing: return
	if photo_mode and snapshot.is_empty(): return
	set_paused(true)
	reviewing = true

func apply_crop(box: Variant) -> bool:
	if not reviewing or _worker or not _scanner: return false
	if box is AABB and _scanner.count_in_crop(box)<Scan.MIN_VALID: return false
	crop = box
	_crop_basis = _scanner._object_export
	miniature = {}
	return true

## Only read the coordinate transform after the preview job has yielded
## ownership of the volume. Selected points use the exported model axes.
func resume_scan(region: Dictionary) -> void:
	if not reviewing or miniature.is_empty() or _worker or state != "capture": return
	focus = {}
	focus_passes = 0
	if not region.is_empty():
		focus = {"point":_scanner.focus_world(region.point),"radius":clampf(region.radius,.02,.10)}
	poor_match = false
	too_far = false
	set_paused(false)

func set_paused(value: bool) -> void:
	paused = value
	if not value:
		reviewing = false
		miniature = {}
		original_mini = {}
		# The subject may be unchanged, but a new exposure can fill a hole.
		if kind == "scan": _last = null
	moving_fast = false
	_wait = 0

func _accept_scan(result: Dictionary, now: int) -> void:
	if photo_mode: views = result.retained
	matched_pct = result.matched_pct
	poor_match = result.added == 0
	too_far = poor_match and result.get("too_far",false)
	scan_reason = str(result.get("reason",""))
	if scan_reason not in ["few_depth","too_far","no_target","outside","focus_miss","weak_area"]:
		scan_reason = ""
	if poor_match and scan_reason.is_empty():
		scan_reason = "too_far" if too_far else ("few_depth" if focus.is_empty() else "focus_miss")
	if focus.is_empty() and result.has("direction"):
		if result.get("target") is Vector3 and result.target.is_finite():
			_subject = result.target
		# Only observed samples from a successfully fused frame may fill a
		# sector. A rejected view can still tell us where the wearer stands.
		guide.accept(result.direction,result.get("evidence",{}) if scan_reason.is_empty() else {})
		if guide.overhead: _overhead_frames += 1
		if not poor_match:
			if guide.weak: scan_reason = "weak_area"
			if guide.current >= 0: _side_views += 1
			top_only = _side_views == 0
	if not scan_reason.is_empty():
		_reason_counts[scan_reason] = _reason_counts.get(scan_reason,0)+1
	if focus.is_empty() and not result.has("focus_hits"):
		if scan_reason=="outside":
			var stage: String = result.get("outside_stage","")
			if _outside_stages.has(stage): _outside_stages[stage] += 1
		if result.has("direction"):
			_recent_weak.append(poor_match or scan_reason=="weak_area")
			if _recent_weak.size()>QUALITY_WINDOW: _recent_weak.pop_front()
		if not poor_match and result.has("evidence"):
			var kept: int = result.evidence.get("kept",0)
			_object_kept += kept
			_object_measured += clampi(result.evidence.get("measured",0),0,kept)
	# A few fused points do not necessarily cover the side. Re-expose
	# without requiring a 25 mm step or a 5 degree turn to unlock it.
	if poor_match or (scan_reason=="weak_area" and not guide.ready):
		_last = null
		_next = now+180
	if poor_match:
		_poor_frames += 1
		return
	if not photo_mode: views += 1
	if result.get("focus_hits",0)>0:
		focus_hits += int(result.focus_hits)
		focus_passes += 1
	_matched_total += matched_pct
	snapshot = result.snapshot
	# The close-up grid covers only the chosen patch. Its match rate
	# cannot vouch for the rest of the model or clear a global warning.
	if focus.is_empty() and not result.has("focus_hits"):
		_normal_views += 1
		_normal_matched += matched_pct
		_sphere_pct = snapshot.get("sphere_pct",-1)

func _report_scan(outcome: String, points: int = 0, fit_stats: Dictionary = {}) -> void:
	if _reported: return
	_reported = true
	Log.record("toolbox_scan",{"outcome":outcome,"views":views,"side_views":_side_views,
		"directions":guide.count,"top":guide.top,"base":guide.bottom,"focus_hits":focus_hits,
		"fast_frames":_fast_frames,"poor_frames":_poor_frames,"overhead_frames":_overhead_frames,
		"stale_frames":_stale_frames,"reasons":_reason_counts,
		"sphere_pct":_sphere_pct,"refinement":fit_stats,
		"outside_stages":_outside_stages,"object_measured_cells":_object_measured,"object_kept_cells":_object_kept,
		"recent_weak":_recent_weak.count(true),"recent_frames":_recent_weak.size(),
		"mean_depth_pct":roundi(float(_matched_total)/maxi(views,1)),"points":points})

func _collect(now: int) -> void:
	var result: Dictionary = _worker.wait_to_finish()
	_worker = null
	if result.has("mini"):
		_mini_worker = false
		if reviewing:
			miniature = result.mini
			if result.has("original"): original_mini = result.original
			if result.get("full",false):
				crop = null
				original_mini = miniature
			if miniature.is_empty(): reviewing = false
	elif _finishing and kind == "scan":
		if quality != 0:
			# A stop can arrive while Godot is decoding a finished native result.
			if stopping:
				_return_to_choices(false)
				return
			if not result.is_empty():
				model = result
				model_quality = quality
			_return_to_choices(result.is_empty())
			if not result.is_empty() and quality in [Scan.Quality.FULL,Scan.Quality.CONTINUE]:
				use_model()
			return
		_report_scan("failed" if result.is_empty() else "model",result.get("points",PackedVector3Array()).size(),result.get("fit_stats",{}))
		if result.is_empty(): fail("No usable depth. Try a textured object in better light.")
		else:
			model = result
			state = "model"
	elif result.has("photo_error"):
		fail("Could not read the camera")
	elif result.has("added"):
		_accept_scan(result,now)
	elif result.has("tilted"):
		tilted = true
		_last = null
		_next = now+180
	elif result.has("grid"):
		tilted = false
		coverage = result.grid
		ring_ready = Frames.ring_complete(coverage)
		_guide_due = 0
		views += 1
	elif result.has("rgb") and result.rgb.size() == result.w*result.h*3:
		_platform.toolbox_camera_save(result.rgb,result.w,result.h,kind == "panorama")
		state = "saving"
		_wait = now+30000
	else: fail("Could not save photo" if _finishing else "Camera calibration unavailable")

func _status(now: int) -> void:
	var status: Variant = JSON.parse_string(_platform.toolbox_camera_status())
	if not status is Dictionary:
		fail("Camera unavailable on this headset")
		return
	if switching and not _switched(status): return
	match status.get("state",""):
		"permission":
			state = "permission"
			_wait = now+20000
		"starting":
			# Android can suspend the render loop while the permission dialog is open.
			if state == "permission": _wait = now+20000
			state = "starting"
			if now > _wait: fail("Camera timed out")
		"ready":
			approximate_scale = status.get("baseline_estimated",false)
			if kind == "stereo" and status.get("studio",false):
				_photo_ready(status)
				if state == "error": return
			if state in ["starting","permission"]:
				_direct_photo = kind == "stereo" and status.get("direct_photo",false)
				if kind != "panorama" and status.get("finder") is Dictionary:
					finder = Frames.finder_pose(status.finder)
				state = "ready"
				_wait = 0
		"saving":
			if now > _wait: fail("Could not save photo")
		"saved":
			saved = status
			state = "saved"
		"denied": fail("Allow camera access in system settings")
		"unsupported": fail("Camera unavailable on this headset")
		"idle": fail("Camera stopped")
		_: fail("Could not save photo" if state == "saving" else "Could not read the camera")

func _at(stamp: int) -> Variant:
	if _poses.is_empty() or stamp < _poses.front().time-20: return null
	for i in range(1,_poses.size()):
		var b: Dictionary = _poses[i]
		if b.time >= stamp:
			var a: Dictionary = _poses[i-1]
			if b.time-a.time > 120: return null
			return a.pose.interpolate_with(b.pose,clampf(float(stamp-a.time)/maxi(1,b.time-a.time),0,1))
	return _poses.back().pose

func _moved(head: Transform3D) -> bool:
	if not focus.is_empty(): return focus_passes < PASSES
	if _last == null: return true
	if kind == "scan":
		return head.origin.distance_to(_last.origin) > .025 or head.basis.z.dot(_last.basis.z) < cos(deg_to_rad(5))
	# A small level correction can cover the last sliver when earlier turns
	# were tilted. Do not require a second large turn to refresh the view.
	if stereo_sphere:
		# Turning under the zenith changes the baseline even if gaze barely moves.
		return minf(head.basis.x.dot(_last.basis.x),head.basis.z.dot(_last.basis.z)) < cos(deg_to_rad(5))
	return head.basis.z.dot(_last.basis.z) < cos(deg_to_rad(5))

## Compare poses around exposure time. Two views can be far apart and
## still sharp if the wearer stopped before the second exposure.
func _too_fast(stamp: int, pose: Transform3D) -> bool:
	if kind not in ["scan","panorama"] or _poses.is_empty() or stamp-45 < _poses.front().time: return false
	var earlier: Variant = _at(stamp-45)
	if earlier == null: return false
	var turn: float = earlier.basis.get_rotation_quaternion().angle_to(pose.basis.get_rotation_quaternion())
	var speed := 30.0 if kind == "panorama" else 45.0
	return turn > deg_to_rad(speed)*.045 or earlier.origin.distance_to(pose.origin) > .45*.045

func tick(head: Variant) -> void:
	if state in ["saved","error","model"]: return
	var now := Time.get_ticks_msec()
	if head != null:
		_poses.append({"time":now,"pose":head})
		while _poses.size() > 1 and _poses[1].time < now-500: _poses.pop_front()
	else: _poses.clear()
	if _worker and not _worker.is_alive(): _collect(now)
	if state == "finishing" and not _worker:
		if kind == "scan" and crop is AABB and not _scanner._object_export.is_equal_approx(_crop_basis): crop = null
		_finishing = true
		_worker = Thread.new()
		var fitter := _platform if kind=="scan" and (quality != 0 or Methods.supports(_platform,"toolbox_scan_refine")) else null
		_fit_control = photo_mode or (fitter!=null and Methods.supports(fitter,"toolbox_scan_control"))
		if _fit_control: _control(1)
		var job: Callable = Frames.finish_sphere.bind(_platform,true,stereo_sphere) if kind == "panorama" else _scanner.finalize_scan.bind(crop,fitter,quality)
		if _worker.start(job) != OK:
			_worker = null
			if quality != 0: _return_to_choices(true)
			else: fail("Could not save photo" if kind == "panorama" else "Could not build model")
		return
	if state=="finishing" and _fit_control and now>=_poll_fit:
		fit_percent = clampi(_control(0),0,99)
		_poll_fit = now+200
	if state in ["finishing","model","saved","error","interrupted","quality","proof"]: return
	_status(now)
	if state != "capture": return
	# A pending add must finish before reading the same scan volume. Keep
	# the camera session and volume alive so the wearer can resume in place.
	if reviewing and not _worker and miniature.is_empty():
		if crop is AABB and not _scanner._object_export.is_equal_approx(_crop_basis): crop = null
		_worker = Thread.new()
		_mini_worker = true
		if _worker.start(Frames.scan_preview.bind(_scanner,crop,original_mini.is_empty())) != OK:
			_worker = null
			_mini_worker = false
			reviewing = false
		return
	if head == null:
		moving_fast = false
		_wait = 0
		return
	if not paused and _subject != null and focus.is_empty():
		guide.observe((head*finder.origin)-_subject)
	if not coverage.is_empty():
		to_head = head.basis.inverse()*_centre
		if now >= _guide_due:
			progress = Frames.guide(coverage,to_head)
			_guide_due = now+110
	if paused or _worker or now < _next: return
	if not _moved(head):
		moving_fast = false
		_wait = 0
		return
	if _wait == 0: _wait = now+6500
	if now > _wait:
		fail("Camera timed out")
		return
	_next = now+35
	if _direct_photo:
		if _platform.toolbox_camera_save_photo():
			state = "saving"
			_wait = now+30000
		return
	var data: PackedByteArray = _platform.toolbox_camera_take()
	if data.is_empty(): return
	var packet := Frames.unpack(data)
	if packet.is_empty():
		fail("Camera calibration unavailable")
		return
	var pose: Variant = _at(now-packet.age)
	if pose == null or packet.age > 400:
		if kind == "scan": _stale_frames += 1
		return
	if not _moved(pose): return
	moving_fast = _too_fast(now-packet.age,pose)
	if moving_fast:
		_fast_frames += 1
		_wait = 0
		return
	_last = pose
	_wait = 0
	_worker = Thread.new()
	if _worker.start(Frames.process.bind(_platform,packet,pose,_centre,_scanner,false,kind == "panorama",stereo_sphere,focus)) != OK:
		_worker = null
		fail("Could not read the camera")

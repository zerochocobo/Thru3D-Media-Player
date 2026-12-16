extends SceneTree

const Guide := preload("res://scripts/toolbox/tool_scan_guide.gd")
const Capture := preload("res://scripts/toolbox/tool_capture.gd")
const Device := preload("res://tests/test_toolbox.gd").Device
const Log := preload("res://scripts/diagnostic_log.gd")
const GOOD := {"measured":40,"area":6,"bottom":false}
const BASE := {"measured":120,"area":11,"bottom":true}
var _failures := 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		_failures += 1

static func _view(azimuth: float, elevation: float=0.0) -> Vector3:
	var yaw := deg_to_rad(azimuth)
	var pitch := deg_to_rad(elevation)
	return Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))

func _initialize() -> void:
	var guide := Guide.new()
	_check(not guide.ready and guide.mask==0 and guide.current==-1,"No measured sides yet")
	guide.accept(Vector3.UP,{"measured":39,"area":16})
	_check(guide.weak and not guide.top,"Weak top is not progress")
	guide.accept(Vector3.RIGHT,{"measured":120,"area":5,"bottom":true})
	_check(guide.weak and guide.count==0 and not guide.bottom,"Narrow strip cannot set the front or bottom")
	guide.accept(Vector3.ZERO,BASE)
	_check(guide.weak and guide.mask==0,"Missing direction has no sector")
	guide.accept(_view(167,48),GOOD)
	_check(guide.top and guide.current==-1 and guide.count==0,"Top threshold does not anchor a side")
	for sector in 8:
		guide.accept(_view(167+sector*45,47),GOOD)
		_check(guide.current==sector and guide.count==sector+1 and not guide.weak,"Rightward progression crosses yaw wrap")
		guide.accept(_view(167+sector*45-21,5),GOOD)
		_check(guide.current==sector and guide.count==sector+1,"Same view does not increase progress")
	_check(guide.mask==255 and not guide.ready,"Full ring and top still lack bottom evidence")
	guide.accept(_view(167-45),BASE)
	_check(guide.current==7 and guide.count==8 and guide.bottom and guide.ready,"Lower pass within a completed sector")
	guide.accept(_view(167+90),{})
	_check(guide.current==2 and guide.weak and guide.ready,"Weak views do not erase previous progress")
	guide = Guide.new()
	guide.accept(Vector3.BACK,BASE)
	guide.accept(_view(45),{"area":5,"measured":250})
	_check(guide.weak and guide.current==1 and guide.mask==1,"Show current sector even with weak evidence")
	guide.accept(Vector3.RIGHT,GOOD)
	_check(guide.current==2 and guide.mask==5,"+X lies two sectors right of +Z")
	for sector in 8: guide.accept(_view(-sector*45),GOOD)
	_check(guide.count==8 and not guide.ready,"Full ring and bottom still lack top evidence")
	guide.accept(Vector3.UP,GOOD)
	_check(guide.current==-1 and guide.ready,"Completion is independent of order")
	_retries()
	_quality()
	print("Scan guide: ",_failures," failures")
	quit(1 if _failures else 0)

func _start() -> Capture:
	var capture := Capture.new()
	var camera := Device.new()
	capture.begin(camera,"scan")
	camera.phase = "ready"
	capture.tick(Transform3D.IDENTITY)
	capture.start(Transform3D.IDENTITY)
	return capture

func _result(direction: Vector3, evidence: Dictionary = GOOD) -> Dictionary:
	return {"added":70,"target":Vector3.ZERO,"direction":direction,"matched_pct":43,
		"evidence":evidence,"snapshot":{"count":120}}

func _quality() -> void:
	# A small object can fill the direction ring but lose many views
	# during selection. The warning must clear with better observations.
	var small := Capture.new()
	for i in 18:
		var frame := _result(Vector3.UP if i==0 else _view(i*45),{"measured":64,"kept":80,"area":9,"bottom":true})
		frame.matched_pct = 7
		frame.snapshot.sphere_pct = 18
		if i>=12:
			frame.added = 0
			frame.reason = "outside"
			frame.outside_stage = ["volume","support","silhouette"][i%3]
		small._accept_scan(frame,i)
	_check(small.guide.ready and not small.scan_ready,"Weak views prevent a misleading completion tick")
	_check(small._outside_stages=={"volume":2,"support":2,"silhouette":2},"Record only the first filter to drop below the threshold")
	_check(small._object_measured==12*64 and small._object_kept==12*80,"Rejected views never inflate retained-cell counts")
	for i in 13:
		var better := _result(_view(i*45),BASE)
		better.matched_pct = 7
		better.snapshot.sphere_pct = 18
		small._accept_scan(better,100+i)
	_check(small.scan_ready,"A small object with reliable recent observations still qualifies")
	# Two aggregate field examples, followed by the independent thresholds
	# and the compatibility path for snapshots without a surface estimate.
	for sample in [[56,7,37,false],[44,8,41,false],[9,11,30,false],[9,12,40,true],[9,5,29,true],[9,5,-1,true]]:
		var capture := Capture.new()
		for i in sample[0]:
			var frame := _result(Vector3.UP if i==0 else _view(i*45),BASE)
			frame.matched_pct = sample[1]
			if sample[2]>=0: frame.snapshot.sphere_pct = sample[2]
			capture._accept_scan(frame,i)
		_check(capture.guide.ready and capture.scan_ready==sample[3],"Surface quality and angle coverage %s" % str(sample))
		if sample[3]: continue
		var patch := _result(Vector3.UP)
		patch.matched_pct = 100
		patch.focus_hits = 70
		capture.focus = {"radius":.02}
		for i in Capture.PASSES: capture._accept_scan(patch,70+i)
		_check(not capture.scan_ready and capture.focus_passes==Capture.PASSES,"A small repair is not whole-object evidence")
		capture.focus = {}
		var better := _result(Vector3.UP)
		better.matched_pct = 90
		better.snapshot.sphere_pct = 29
		better.added = 0
		capture._accept_scan(better,80)
		_check(not capture.scan_ready,"Rejected observations cannot clear the warning")
		better.added = 70
		capture._accept_scan(better,90)
		_check(capture.scan_ready,"New whole-object measurements can recover without a change of angle")

func _retries() -> void:
	var previous := Log.path
	Log.path = ProjectSettings.globalize_path("res://../../build/toolbox/scan-guide-%d.jsonl" % OS.get_process_id())
	var capture := _start()
	var g := capture.guide
	# A high pass all the way around the subject is still only a top view.
	for i in 8:
		capture._accept_scan(_result(_view(45*i,64),BASE),0)
	_check(g.lower_camera and g.top and not g.bottom and g.mask==0,"Ask for a lower viewpoint, without claiming any sides")
	for i in [0,1,2,4,5,7]:
		capture._accept_scan(_result(_view(45*i),BASE),10)
	_check(g.count==6 and not g.lower_camera,"Six real sides acquired")
	# A live pose moves the arrow even before an exposure arrives.
	var pose := Transform3D(Basis.IDENTITY,_view(135))
	capture._next = Time.get_ticks_msec()+5000
	capture.tick(pose)
	_check(g.current==3 and g.count==6,"Aiming at a gap never fills it")
	capture._last = pose
	capture._accept_scan(_result(_view(135),{"measured":38,"area":9}),100)
	_check(capture._moved(pose) and capture._next>100 and capture.scan_reason=="weak_area","Weak but fused frame unlocks a stationary retry")
	_check(g.count==6 and g.current==3 and g.weak,"Weak depth alone never counts")
	capture._last = pose
	capture._accept_scan(_result(_view(135)),300)
	_check(g.count==7 and not capture._moved(pose) and capture.scan_reason.is_empty(),"A better exposure at the same pose can fill the gap")
	var miss := _result(_view(270),BASE)
	miss.added = 0
	miss.reason = "outside"
	miss.outside_stage = "private text"
	capture._accept_scan(miss,400)
	_check(g.count==7 and g.current==6 and not g.ready and capture.poor_match,"A failed shot updates orientation only")
	_check(capture.scan_reason=="outside" and capture._last==null,"Next exposure is allowed after a failed match")
	capture._accept_scan(_result(_view(270)),600)
	_check(g.ready and g.mask==255 and not capture.poor_match,"Only the final measured side completes coverage")
	capture.close()
	capture.close()
	var failed := _start()
	miss.reason = "private text"
	failed._accept_scan(miss,0)
	failed.fail("Camera stopped")
	failed.close()
	var finished := _start()
	finished._report_scan("model",80)
	finished.close()
	var events := FileAccess.get_file_as_string(Log.path)
	Log.path = previous
	_check(events.count("toolbox_scan")==3 and events.count("abandoned")==1 and events.count("failed")==1 and events.count("model")==1,
		"One report for each abandoned, failed or completed session")
	_check(events.contains("weak_area") and events.contains("outside") and not events.contains("private text") and not events.contains("target"),
		"Only fixed issue counters and no arbitrary labels or world locations in the report")

extends Node3D
## A real two-view test, separate from the normal desktop path. Never simulate a pass.
const Display := preload("res://scripts/xr_display.gd")
var display := Display.new()
var deadline := 0
var focused_frames := 0
var camera := XRCamera3D.new()

func _ready() -> void:
	var origin := XROrigin3D.new()
	add_child(origin)
	origin.add_child(camera)
	for hand in ["left_hand", "right_hand"]:
		var controller := XRController3D.new()
		controller.tracker = hand
		controller.pose = "aim"
		origin.add_child(controller)
		controller.button_pressed.connect(func(action): print("PCVR_ACTION ", hand, " ", action))
	var xr := XRServer.find_interface("OpenXR")
	var world := Environment.new()
	get_viewport().world_3d.environment = world
	if not display.configure(get_viewport(), world, xr, false) or xr.get_view_count() != 2:
		print("PCVR_PROBE unavailable ", display.error_code)
		get_tree().quit(2)
		return
	print("PCVR_PROBE ", xr.get_system_info(), " views=", xr.get_view_count())
	var grid := MeshInstance3D.new()
	grid.mesh = QuadMesh.new()
	grid.position = Vector3(0, 0, -1.5)
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = """
shader_type spatial;
render_mode unshaded;
void fragment(){
	vec2 line = step(fract(UV * 10.0), vec2(0.025));
	vec3 tint = VIEW_INDEX == VIEW_LEFT ? vec3(1.,0.,0.) : vec3(0.,0.,1.);
	ALBEDO = mix(tint, vec3(1.), max(line.x, line.y));
}"""
	grid.material_override = material
	camera.add_child(grid)
	deadline = Time.get_ticks_msec() + 20000

func _process(_delta: float) -> void:
	if not deadline: return
	var head := XRServer.get_tracker("head") as XRPositionalTracker
	var pose := head.get_pose("default") if head and head.has_pose("default") else null
	if display.session_state == "session_focussed" and pose and pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE:
		focused_frames += 1
		if focused_frames >= 180:
			print("PCVR_PROBE tracked ", focused_frames)
			get_tree().quit()
	if Time.get_ticks_msec() > deadline:
		print("PCVR_PROBE timeout ", display.session_state)
		get_tree().quit(3)

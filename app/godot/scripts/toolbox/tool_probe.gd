extends Node
## Debug APK only. A one-shot marker in the app's private directory can only
## be created by the developer with run-as. Never call the save/scan pipeline.
const Frames := preload("res://scripts/toolbox/tool_frames.gd")
var plugin: Object
var deadline := 0
var count := 0
var phase := ""
var both := true
var restart_after := 0

func _ready() -> void:
	if not OS.is_debug_build() or not FileAccess.file_exists("user://test_toolbox_camera"):
		queue_free()
		return
	if DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_toolbox_camera")) != OK:
		queue_free()
		return
	plugin = get_parent().platform_plugin
	deadline = Time.get_ticks_msec()+20000

func _process(_delta: float) -> void:
	if not plugin: return
	if Time.get_ticks_msec() >= deadline:
		_finish()
		return
	if phase.is_empty():
		if Time.get_ticks_msec() < restart_after or not get_parent()._input_focused(): return
		plugin.toolbox_camera_start(both)
		phase = "request"
	var status: Dictionary = JSON.parse_string(plugin.toolbox_camera_status())
	if phase != status.state:
		phase = status.state
		print("ToolboxProbe ",phase," ",status.get("detail","")," stereo=",both)
	if phase in ["unsupported","error","denied","idle"]:
		_finish()
		return
	if phase != "ready": return
	var data: PackedByteArray = plugin.toolbox_camera_take()
	if data.is_empty(): return
	var packet := Frames.unpack(data)
	if packet.is_empty():
		print("ToolboxProbe invalid packet")
		_finish()
		return
	if count == 0:
		var rect := Frames.rectification(packet,512)
		if both and status.get("finder") is Dictionary and not rect.is_empty():
			var aim := Frames.finder_pose(status.finder)
			var centre: Vector3 = (packet.lenses[0].pose.origin+packet.lenses[1].pose.origin)*.5
			print("ToolboxProbe optical_match=",aim.basis.is_equal_approx(rect.pose.basis) and aim.origin.is_equal_approx(centre)," pitch_deg=",rad_to_deg(aim.basis.get_euler().x))
		if status.get("baseline_estimated",false):
			print("ToolboxProbe calibration ",packet.w,"x",packet.h," ",packet.lenses[0].lens," baseline=unknown")
		else:
			print("ToolboxProbe calibration ",packet.w,"x",packet.h," ",packet.lenses," baseline=",rect.get("baseline",0)," f=",rect.get("fx",0))
	count += 1
	if count >= 5: _finish()

func _finish() -> void:
	plugin.toolbox_camera_stop()
	print("ToolboxProbe frames=",count," stereo=",both)
	if both and (count > 0 or phase in ["unsupported","error"]):
		both = false
		phase = ""
		count = 0
		# Camera2 closes its sessions on the camera handler.
		restart_after = Time.get_ticks_msec()+750
		deadline = restart_after+15000
	else:
		queue_free()

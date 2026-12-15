extends SceneTree

const Map := preload("res://scripts/toolbox/tool_scan_map.gd")
var checks := 0
var errors := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		push_error(description)
		errors += 1

func _run() -> void:
	var map := Map.new()
	root.add_child(map)
	check(not map.visible and map.get_child_count() == 0, "hidden until capture")
	map.update_map(0, 0, false, false, false)
	check(map.visible and map.get_child_count() == 1, "single panel surface")
	var plane := map.get_child(0) as MeshInstance3D
	check(plane != null and plane.mesh.size == Vector2(.13,.118), "fits panel")
	check(map.has_meta("menu_overlay_own") and plane.get_child_count() == 0, "no ray target")
	var material := plane.material_override as ShaderMaterial
	check(material.render_priority == 13, "same order as panorama map")
	for heading in 8:
		for relative in 8:
			var view := (heading+relative)%8
			map.update_map(1 << view, heading, false, false, false)
			check(material.get_shader_parameter("state") == 1 << relative, "clockwise sector %s from %s" % [view,heading])
	map.update_map(1, 7, false, false, false)
	map.update_map(1, -1, false, false, false)
	check(material.get_shader_parameter("state") == 258, "overhead holds last heading across seam")
	map.update_map(255, -1, true, true, false)
	check(material.get_shader_parameter("state") == 2047, "all sectors do not imply ready")
	map.update_map(15, 0, false, false, true)
	check(material.get_shader_parameter("state") == (2048 | 15), "ready does not fill missing sectors")
	map.update_map(255, 4, true, true, true)
	map.reset()
	check(not map.visible, "hidden on reset")
	map.update_map(1, -1, false, false, false)
	check(material.get_shader_parameter("state") == 257, "reset clears heading and completion")
	check(plane.material_override == material and map.get_child_count() == 1, "reuse after reset")
	map.free()
	print("Scan map checks=",checks," errors=",errors)
	quit(1 if errors else 0)

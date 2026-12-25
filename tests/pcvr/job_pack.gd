extends SceneTree

func _initialize() -> void:
	var dest := OS.get_cmdline_user_args()[0].replace("\\", "/")
	if not dest.contains("/build/pcvr/job-package-") or FileAccess.file_exists(dest):
		quit(2)
		return
	var pack := PCKPacker.new()
	if pack.pck_start(dest) != OK:
		quit(3)
		return
	for file in ["project.godot", "job.tscn", "job.gd", ".godot/global_script_class_cache.cfg", "pcvr/portable.gd", "pcvr/vault.gd", "pcvr/children.gd"]:
		if pack.add_file("res://" + file, ProjectSettings.globalize_path("res://" + file)) != OK:
			quit(4)
			return
	quit(0 if pack.flush() == OK else 5)

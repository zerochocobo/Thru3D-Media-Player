extends SceneTree
## Puts build_studio_light.py's output into the resource scene_surface.gd makes its cubemap from.
## (A Cubemap itself cannot be saved: the Compatibility renderer reads its faces back black.)
##   godot --headless --path app/godot --xr-mode off \
##     --script <repo>/tools/scene_import/pack_studio_light.gd -- <repo>/build/scene_import/studio
const TARGET := "res://environments/model_light/studio.res"

func _initialize() -> void:
	var from := OS.get_cmdline_user_args()[0]
	var light := Resource.new()
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(from.path_join("studio.json")))
	light.set_meta("size", int(about.size))
	light.set_meta("levels", int(about.levels))
	light.set_meta("diffuse", PackedFloat32Array(about.diffuse))
	light.set_meta("faces", FileAccess.get_file_as_bytes(from.path_join("studio.bin")))
	var result := ResourceSaver.save(light, TARGET, ResourceSaver.FLAG_COMPRESS)
	print("studio light: ", error_string(result), ", ", FileAccess.get_size(TARGET), " bytes")
	quit(0 if result == OK else 1)

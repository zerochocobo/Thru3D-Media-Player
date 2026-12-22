extends RefCounted
## The installed launcher owns portable data. Editor fixtures run flat in their own sandbox.
static func install_dir(program: String) -> String:
	var folder := program.replace("\\", "/").get_base_dir().simplify_path()
	return folder.get_base_dir() if folder.get_file().nocasecmp_to("runtime") == 0 else folder

static func data_dir(program: String) -> String:
	var root := install_dir(program)
	return root.path_join("user_data") if program.replace("\\","/").get_base_dir().get_file().to_lower()=="runtime" else root

static func valid_launch(program: String, user_dir: String) -> bool:
	var folder := program.get_base_dir().simplify_path()
	var root := data_dir(program)
	return folder.get_file().nocasecmp_to("runtime") == 0 \
		and user_dir.simplify_path().trim_suffix("/").nocasecmp_to(root.trim_suffix("/")) == 0 \
		and FileAccess.file_exists(install_dir(program).path_join("Thru3D-PCVR.exe"))

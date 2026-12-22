extends RefCounted
## Same decisions for toolbar, overflow, direct commands and the video backend.
const LAYOUT := ["projection", "projection_0", "projection_1", "projection_2", "projection_3",
	"stereo", "stereo_view", "stereo_2d", "stereo_sbs", "stereo_tb", "stereo_half_sbs", "stereo_half_tb",
	"eyes", "fov_180", "fov_190", "fov_200", "fov_220"]
const UNAVAILABLE := ["clone_voice", "lock_mode",
	"seek_mode", "capabilities", "calibration",
	"usb_takeover", "usb_reconnect"]

static func allows(operation: String) -> bool:
	if operation == "alpha_keep_background": return true
	if operation in ["alpha","depth","depth_strength","depth_position","depth_foreground","depth_render","depth_edge_fade","depth_full_size","depth_backend","video_auto_3d"]: return preload("res://pcvr/inference.gd").available()
	if operation in LAYOUT or operation in ["audio", "subtitles", "subtitle_next", "subtitle_browse", "subtitle_delay"]: return true
	for prefix in ["alpha", "depth", "subtitle", "stereo", "projection", "fov"]:
		if operation.begins_with(prefix): return false
	return operation not in UNAVAILABLE

# Shared settings use choice, slider, switch and action rows. Apply the
# same policy before hit targets are generated in either menu layout.
const PC_UNAVAILABLE := ["scene_foveation","refresh_cap","supersampling","output_width",
	"memory_mode","alpha_mask_blend","alpha_profile","alpha_precision",
	"depth_edge_steady","depth_motion","depth_text_protection","seek_mode"]

static func supports_row(row: Dictionary) -> bool:
	var request: Array = row.setting if row.get("setting") is Array else []
	var key := str(row.get("key",request[0] if not request.is_empty() else ""))
	if key=="diagnostic_log": return request.size()>1 and request[1] in ["save","recent","upload"]
	return key not in PC_UNAVAILABLE and key not in UNAVAILABLE

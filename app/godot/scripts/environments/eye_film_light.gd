extends RefCounted
## Tiny left-eye copy of a displayed MPV frame. The GL owner stages and collects it,
## without a second viewport or holding the decoder pair while the CPU waits.
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const SIZE := Vector2i(16, 9)
const TIMEOUT_MS := 250

static func supported(video: Node) -> bool:
	var platform: Object = video.get("platform") if is_instance_valid(video) else null
	return PlatformMethods.supports(platform, "request_mpv_eye_light") and PlatformMethods.supports(platform, "take_mpv_eye_light")

static func capture(owner: Node, video: Node, pair: Dictionary) -> Image:
	if not supported(video) or not owner.is_inside_tree(): return null
	var platform: Object = video.platform
	var session := int(pair.get("session_id", 0))
	var token := int(pair.get("slot_token", 0))
	if session <= 0 or token <= 0: return null
	var request: int = platform.request_mpv_eye_light(session, token)
	if request == 0: return null
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while Time.get_ticks_msec() < deadline:
		await owner.get_tree().process_frame
		if not is_instance_valid(owner) or not owner.is_inside_tree() or not is_instance_valid(video) or not is_instance_valid(platform): return null
		var current: Dictionary = video.media.last_pair
		if int(current.get("session_id", 0)) != session or current.get("source_epoch") != pair.get("source_epoch") or current.get("generation") != pair.get("generation"): return null
		# The previous scene may still own the session's single GPU readback.
		# Retry on a fresh display claim without extending the original deadline.
		if request < 0:
			request = platform.request_mpv_eye_light(session, int(current.get("slot_token", 0)))
			if request == 0: return null
			continue
		var pixels: PackedByteArray = platform.take_mpv_eye_light(session, request)
		if pixels.is_empty(): continue
		if pixels.size() != SIZE.x * SIZE.y * 4: return null
		return Image.create_from_data(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8, pixels)
	return null

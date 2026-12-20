extends RefCounted
## Only explicit system controls write to Android. File audio never touches the device.
const Methods := preload("res://scripts/platform_methods.gd")
var video: Node
var observed := false
var writable := false
var last_nonzero := 50.0
var _poll_at := 0
## One-time cleanup for an interrupted boost on an older build.
var restore_path := "user://settings/volume_before_boost.json"
var _recovered := false

func _init(owner_video: Node) -> void: video = owner_video

func supported() -> bool:
	return Methods.supports(video.platform, "system_media_volume") and Methods.supports(video.platform, "set_system_media_volume")

func poll(force: bool = false) -> void:
	if not supported() or (not force and Time.get_ticks_msec() < _poll_at): return
	_poll_at = Time.get_ticks_msec() + 75
	var state: Variant = JSON.parse_string(str(video.platform.system_media_volume()))
	if not state is Dictionary: return
	var previous := [observed, writable, video.audio_volume, video.audio_muted]
	observed = bool(state.get("available", false))
	writable = observed and bool(state.get("writable", false))
	if not observed:
		if previous != [observed, writable, video.audio_volume, video.audio_muted]: video.changed.emit()
		return
	var percent := float(state.get("percent", 0))
	if not is_finite(percent) or percent < 0 or percent > 100: return
	video.audio_volume = percent
	video.audio_muted = bool(state.get("muted", false)) or percent == 0
	if percent > 0: last_nonzero = percent
	if not _recovered: _recover(percent)
	if previous != [observed, writable, video.audio_volume, video.audio_muted]: video.changed.emit()

func request(value: float) -> bool:
	if not is_finite(value) or value < 0 or value > 100: return false
	poll(true)
	return writable and video.platform.set_system_media_volume(value, true) > 0

func _recover(percent: float) -> void:
	_recovered = true
	if not FileAccess.file_exists(restore_path): return
	var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(restore_path))
	DirAccess.remove_absolute(restore_path)
	var target := float(stored.get("percent", -1)) if stored is Dictionary else -1.0
	# An old crash may have left the headset at maximum. Never raise or unmute.
	if percent == 100 and writable and not video.audio_muted and is_finite(target) and target >= 0 and target < 100:
		if Methods.supports(video.platform, "restore_legacy_media_volume"):
			video.platform.restore_legacy_media_volume(target)

func level() -> float:
	return 0.0 if video.audio_muted else video.audio_volume

func toggle_mute() -> bool:
	return request(last_nonzero if video.audio_muted or video.audio_volume == 0 else 0)

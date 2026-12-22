extends "res://scripts/xr_display.gd"
## Keep SteamVR timing. Size the actual swapchain once, before the first submit.
## Shrinking only the active region still submits a full-sized texture to SteamVR.
var automatic: Callable
var recommended := Vector2.ZERO

static func startup_scale(size: Vector2, adaptive: bool) -> float:
	if not adaptive or size.x <= 0.0 or size.y <= 0.0: return 1.0
	# 2400x2500 per eye. Keep at least 80% on each axis even at high supersampling.
	return clampf(sqrt(6000000.0 / (size.x * size.y)),0.8,1.0)

var wearer_present := true

func _on_presence_changed(present: bool) -> void:
	wearer_present = present
	super._on_presence_changed(present)
	status_changed.emit()

func configure(target_viewport: Viewport, target_environment: Environment, interface: XRInterface, desktop_preview: bool) -> bool:
	if not desktop_preview and interface and interface.is_initialized():
		recommended = interface.get_render_target_size()
	if not automatic.is_valid() or automatic.call():
		render_scale = startup_scale(recommended, dynamic_resolution)
	eye_msaa = Viewport.MSAA_DISABLED
	scene_foveation = false
	scale_allowed = true
	return super.configure(target_viewport, target_environment, interface, desktop_preview)

func on_wrong_package() -> bool: return false
func supports_passthrough() -> bool: return false
func apply_performance_levels() -> void: pass
func _apply_refresh() -> void: pass
func check_refresh() -> void: pass
func set_refresh_rate(_rate: float) -> bool: return false
func _apply_foveation() -> void: pass
# Use the shared eye-buffer guard for video, photos and streamed windows.
func set_scale_allowed(allowed: bool) -> void:
	super.set_scale_allowed(allowed and (not automatic.is_valid() or automatic.call()))

func note_frame(now_usec: int,refresh: float,steady: bool) -> void:
	# A SteamVR overlay can leave the scene visible without input focus.
	super.note_frame(now_usec,refresh,steady or session_state=="session_visible")

func _lower_scale(now_usec: int, fps: float) -> void:
	# Do not compound the startup limit. Never reduce a manual scale.
	if (automatic.is_valid() and not automatic.call()) or not scale_allowed or _scale_step+1>=SCALE_STEPS.size() \
			or SCALE_STEPS[_scale_step+1]*render_scale < 0.7999:
		_scale_since = now_usec
		_scale_raised = false
		return
	super._lower_scale(now_usec, fps)

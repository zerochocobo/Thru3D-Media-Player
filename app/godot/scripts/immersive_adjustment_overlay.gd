extends Node3D
## Passive gauges using the existing seek HUD's materials and text. No pointer targets.
const Controls := preload("res://scripts/immersive_adjustments.gd")
var source: Callable
var rows: Array[Node3D] = []

class Gauge extends "res://scripts/seek_overlay.gd":
	const I18n := preload("res://scripts/i18n.gd")
	var sample := {}
	var minimum: Label3D
	var maximum: Label3D
	var lock: MeshInstance3D
	var lock_backing: MeshInstance3D

	func _ready() -> void:
		super()
		for fraction in [0.0, 0.25, 0.5, 0.75, 1.0]:
			_quad(Vector2(0.002, 0.010), Vector3(WIDTH * (fraction - 0.5), 0, 0.003), UiTheme.color("gauge_tick"), 122, "gauge_tick")
		clock.font_size = 30; detail.font_size = 22
		minimum = _label(-0.036, 22); minimum.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		maximum = _label(-0.036, 22); maximum.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		minimum.position.x = -WIDTH * 0.5; maximum.position.x = WIDTH * 0.5
		# Space lock: a lock sits on the zero mark, where the paused value now holds.
		lock_backing = _quad(Vector2(0.030, 0.034), Vector3(0, 0, 0.0045), UiTheme.color("seek_panel"), 125, "seek_panel")
		lock = _quad(Vector2.ONE * 0.032, Vector3(0, 0, 0.005), UiTheme.playback_color("accent"), 126, "accent")
		lock.material_override.albedo_texture = preload("res://scripts/menu_icons.gd").texture("lock")
		refresh()

	func refresh() -> void:
		if not is_instance_valid(minimum): return
		visible = not sample.is_empty()
		if not visible: return
		var span: Vector2 = sample.span
		var fraction := clampf(inverse_lerp(span.x, span.y, float(sample.value)), 0.0, 1.0)
		var zero := inverse_lerp(span.x, span.y, 0.0)
		fill.mesh.size.x = maxf(0.001, WIDTH * absf(fraction - zero))
		fill.position.x = WIDTH * ((fraction + zero) * 0.5 - 0.5)
		fill.visible = not is_equal_approx(fraction, zero)
		origin.position.x = WIDTH * (zero - 0.5); detail.position.x = origin.position.x
		thumb.position.x = WIDTH * (fraction - 0.5)
		var locked: bool = sample.get("locked", false)
		clock.text = I18n.t(sample.title) + "  " + (I18n.t("Space lock") if locked else Controls.value_text(sample.key, sample.value))
		fill.visible = fill.visible and not locked
		thumb.visible = not locked
		lock.visible = locked; lock.position.x = origin.position.x
		lock_backing.visible = locked; lock_backing.position.x = origin.position.x; origin.visible = not locked
		var endpoint := "%+.0f" if sample.key == "stereo_size" else "%+.0f%%"
		minimum.text = endpoint % span.x; maximum.text = endpoint % span.y; detail.text = "0"
		var alpha: float = sample.alpha
		for i in _surfaces.size():
			var tint := _colors[i]; tint.a *= alpha
			if _surfaces[i].material_override is ShaderMaterial: _surfaces[i].material_override.set_shader_parameter("tint", tint)
			else: _surfaces[i].material_override.albedo_color = tint
		for label in [clock, detail, minimum, maximum]:
			label.font = Ui.ui_font()
			label.modulate = Color(UiTheme.color("hud_text"), alpha)
			label.outline_modulate = Color(UiTheme.color("hud_outline"), alpha * 0.7)
		clock.pixel_size = minf(0.0008, WIDTH / maxf(1.0, clock.font.get_string_size(clock.text, HORIZONTAL_ALIGNMENT_LEFT, -1, clock.font_size).x))

func _ready() -> void:
	# Above the gaze leaves the transport, seek strip and subtitles available below.
	position = Vector3(0, 0.23, -1.2)
	basis = Basis.looking_at(position.normalized(), Vector3.UP)
	for index in 2:
		var gauge := Gauge.new(); add_child(gauge); gauge.set_process(false); rows.append(gauge)
	refresh()

func _process(_delta: float) -> void: refresh()

func refresh() -> void:
	var samples: Array = source.call() if source.is_valid() else []
	visible = not samples.is_empty()
	for index in rows.size():
		rows[index].sample = samples[index] if index < samples.size() else {}
		rows[index].position.y = (float(mini(samples.size(), 2) - 1) * 0.5 - index) * 0.155
		rows[index].refresh()

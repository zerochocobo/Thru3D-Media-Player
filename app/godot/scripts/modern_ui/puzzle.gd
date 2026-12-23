extends "res://scripts/puzzle/puzzle_panel.gd"
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
## One primary action. Use the same selection treatment as the library tabs.
func _button(target: int, text: String, centre: Vector2, size: Vector2, enabled: bool = true,
		icon: String = "", primary: bool = false, parent: Node3D = null) -> void:
	var choice := (mode == "setup" and target in [10, 11, 50, 51, 52, 60, 61]) or (mode == "hub" and target in [12, 13])
	super._button(target, text, centre, size, enabled, icon, primary and not choice, parent)
	if choice:
		_tab_face(primary)
		if primary: _buttons.back().base_color = UiTheme.color("selected")
	if not text.is_empty(): Chrome.action(self, _buttons.back(), [])

func _modern_finish() -> bool:
	return true

func _confirmation_title(title: String) -> String:
	return _fit_title(title, "", 0.73, 18)

func _draw() -> void:
	set_meta("ui_rendered", "modern")
	set_meta("ui_page", "puzzle")
	super._draw()

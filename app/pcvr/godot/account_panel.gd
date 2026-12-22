extends "res://scripts/account_panel.gd"
## A Windows helper may close after it has already drawn a login page.
## Preserve all shared providers, rows, hit targets and form commands.
func poll() -> void:
	super.poll()
	if view=="web" and data.get("state")=="form":
		web_cancel()
		web_texture = null
		web_node = null
		view = "form"
		menu.refresh()

func draw_web() -> void:
	super.draw_web()
	if data.get("busy",false) and is_instance_valid(web_node):
		# Keep the shared back/close controls and the connecting indicator.
		# An untextured white rectangle looks like a failed page load.
		web_node.visible = false

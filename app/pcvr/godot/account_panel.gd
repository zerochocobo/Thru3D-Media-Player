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

## The shared one measures a line again for every letter. Some notices here have half a million.
func show_license(name: String, text: String) -> void:
	close()
	view = "license"
	title = name
	for original in text.replace("\r","").split("\n"): _wrap(original.replace("\t","    "))
	menu._reset_navigation()
	menu.refresh()

func _wrap(line: String) -> void:
	while line.length()>40 and menu.text_width(line,19)>1.12:
		var fits := 40
		var over := mini(line.length(),400)
		while over-fits>1:
			var middle := (fits+over)/2
			if menu.text_width(line.left(middle),19)>1.12: over = middle
			else: fits = middle
		var space := line.left(fits+1).rfind(" ")
		if space>fits/2: fits = space
		license_lines.append(line.left(fits))
		line = line.substr(fits).strip_edges(true,false)
	license_lines.append(line)

extends SceneTree
## Stash and XBVR on the pages first drawn for Emby (2026-12-31): landscape stills on the wall, a
## large picture and readable words on the detail and info pages, in both layouts.
const Menu := preload("res://scripts/modern_ui/library.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Render := preload("res://tests/render_media_server_details.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")

func labels(node: Node, found: Array = []) -> Array:
	if node is Label3D and not node.text.is_empty(): found.append(node)
	for child in node.get_children(): labels(child, found)
	return found
func pictures(node: Node, texture: Texture2D, found: Array = []) -> Array:
	if node is MeshInstance3D and node.material_override is StandardMaterial3D and node.material_override.albedo_texture == texture: found.append(node)
	for child in node.get_children(): pictures(child, texture, found)
	return found
## The box a label covers, in the menu's space.
func box(menu: Node3D, label: Label3D) -> Rect2:
	var area := label.get_aabb(); var at := menu.to_local(label.to_global(area.position))
	return Rect2(at.x, at.y, area.size.x, area.size.y)

func _run() -> void:
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	var wide := {"facets": ["tags"], "navigation": ["tags"], "sorts": ["created_at"], "favorite_scope": "local", "home_layout": "libraries", "artwork": true, "cover_shape": "wide"}
	b.server = {"id": "preview", "name": "Stash", "provider": "stash"}; b.query = {"page": 1, "q": "", "sort": "created_at", "direction": "DESC"}
	for layout in ["modern", "classic"]:
		menu.ui_prefs.layout = layout; b.capabilities = wide
		check(b.wide_covers() and b.scene_view() == "thumb", layout + ": a wall of landscape stills is the start")
		b.capabilities = {"home_layout": "libraries", "artwork": true}
		check(not b.wide_covers() and b.scene_view() == "poster" and b.gallery.detail_page.cover_area() == b.gallery.detail_page.POSTER, layout + ": Emby keeps posters")
		b.capabilities = wide
		# A favorite kept on the headset has no picture named; the server is still asked for its still.
		var kept: Dictionary = b.display_node({"id": "4", "title": "Kept", "uri": "medialib://preview/scene/4"})
		check(kept.has_cover, layout + ": rows saved on the headset still ask for their picture")
		check(not b.display_node({"id": "5", "title": "None", "has_cover": false}).has_cover, layout + ": a scene known to have none does not")

		for title in ["山川与湖泊", "Letters from the Northern Mountains, extended director's cut with every deleted scene and the crew's own commentary ".repeat(2)]:
			b.textures.clear(); b.covers.clear(); b.view = "detail"; b.detail = Render.film("stash").merged({"title": title}, true)
			var page: RefCounted = b.gallery.detail_page; page.reset()
			var still := Render.picture(Vector2i(256, 144), 0.4)
			b.textures[b._request_image_key({"scene_id": "1"}.merged(page.cover_node().cover_image))] = still
			menu.refresh()
			var area: Vector2 = page.cover_area(); var name: String = layout + " " + title.left(4)
			check(area.x * area.y > 3.0 * 0.32 * 0.18, name + ": the picture is over three times the old one")
			var shown := pictures(page.column, still)
			check(shown.size() == 1 and absf(shown[0].mesh.size.x - area.x) < 0.005, name + ": the still fills its frame")
			var text: Array = labels(page.column).filter(func(label): return label.get_parent() == page.column.get_child(0) and label.vertical_alignment == VERTICAL_ALIGNMENT_TOP)
			check(text.size() == 3, name + ": title, facts and synopsis (%d)" % text.size())
			for i in text.size():
				var here := box(menu, text[i])
				check(here.position.x >= page.edge_left() + area.x, name + ": words stay right of the picture")
				check(here.end.x <= page.edge_right() + 0.01, name + ": words stay on the board")
				if i > 0: check(here.end.y <= box(menu, text[i - 1]).position.y + 0.006, name + ": lines %d do not overlap" % i)
			var play: Array = menu._buttons.filter(func(button): return button.target == b.ACTION + 30)
			check(play.size() == 1 and box(menu, text[-1]).position.y >= menu.to_local(play[0].node.global_position).y + 0.0375, name + ": the synopsis ends above the actions")
			check(text[-1].text.contains("\n") and text[-1].font_size >= menu.TEXT_TITLE, name + ": the synopsis is set large")

			b.view = "metadata"; menu.refresh()
			check(not pictures(menu, still).is_empty(), name + ": the info page shows the same file large")
			var rows: Array = menu._buttons.filter(func(button): return button.target >= 0 and button.target < 64 and button.node.is_visible_in_tree())
			check(b.visible_lines() == 8, name + ": eight rows of info at a time")
			for label in labels(menu):
				var here := box(menu, label)
				if label.is_visible_in_tree() and label.text.length() > 60: check(here.position.y >= page.BOTTOM - 0.02, name + ": the info text stays on the board")
		# XBVR cue points: words only. Stash markers: stills.
		b.view = "detail"
		for provider in ["stash", "xbvr"]:
			b.server.provider = provider; b.detail = Render.film(provider); menu.refresh()
			var strip: Dictionary = b.gallery.detail_page.strips.get("chapters", {})
			check(not strip.is_empty() and strip.cards.any(func(card): return not card.picture.is_empty()) == (provider == "stash"), layout + " " + provider + ": chapter pictures only where there are any")
		b.server.provider = "stash"
		# No synopsis, no picture, no facts: the page still stands.
		b.detail = {"id": "9", "title": "Bare", "uri": "medialib://preview/scene/9", "has_cover": false}; b.view = "detail"; menu.refresh()
		check(menu._buttons.any(func(button): return button.target == b.ACTION + 30), layout + ": a bare scene can be played")
		b.view = "metadata"; menu.refresh()
	menu.free(); platform.free(); await process_frame
	print("media server wide covers: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)

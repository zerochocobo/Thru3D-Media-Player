extends RefCounted
const I18n := preload("res://scripts/i18n.gd")
const Collection := preload("res://scripts/scene_collection.gd")
const FILTER := 13200
const TAGS := 13201
const EDIT_TAGS := 13202
const NEW_TAG := 13203
const RENAME_TAG := 13204
const DELETE_TAG := 13205
const FAVORITE := 13206
const OPTION := 13210
const PAGE_SIZE := 6
const STARS := 900000
const MORE := 1200000
var sheet_page := 0
var options: Array = []
var selection: Array = [] # Stable collection keys, also when selection spans several pages.
var item := {}
var edit_id := ""
var tag_return := ""
var stars: Array = []

func filter_name(menu: Node, id: String) -> String:
	match id:
		"": return I18n.t("My scenes")
		"favorites": return "★ " + I18n.t("Favorite scenes")
		"untagged": return I18n.t("Untagged")
	return str(menu.library.collection.tags.get(id, {}).get("name", ""))

func filtered(menu: Node, rows: Array, builtins: Array) -> Array:
	var collection: RefCounted = menu.library.collection
	var filter: String = menu.personal_filter()
	if filter.is_empty(): return rows
	var result := []
	var seen := {}
	for row in (builtins + rows if filter == "favorites" else rows):
		var key := Collection.key(row)
		if row.id != menu.ADDING_CARD and not seen.has(key) and collection.matches(key, filter):
			seen[key] = true
			result.append(row)
	if filter == "favorites":
		var order := {}
		for i in collection.favorites.size(): order[collection.favorites[i]] = i
		result.sort_custom(func(a,b): return order[Collection.key(a)] < order[Collection.key(b)])
	return result

func draw_star(menu: Node, index: int, centre: Vector2, size: Vector2, caption_y: float, key: String) -> void:
	var on: bool = menu.library.collection.favorites.has(key)
	var target := STARS + index
	menu._glyph(target, "star_filled" if on else "star", centre + Vector2(size.x*.5-.029, caption_y), .054, true,
		I18n.t("Remove from favorites" if on else "Add to favorites"))
	var button: Dictionary = menu._buttons.back()
	button.node.position.z = .018
	button.node.material_override.render_priority = 14
	button.node.material_override.set_shader_parameter("surface_color", Color(menu.TILE, 0))
	for child in button.node.get_children():
		if child is MeshInstance3D:
			child.material_override.render_priority = 16
			child.visible = on
			stars.append({"node": child, "card": menu.CARD + index, "target": target, "key": key, "on": on})

func highlight(menu: Node) -> void:
	var changed := []
	var hovered: Array = menu.highlighted_targets()
	for star in stars:
		var show: bool = star.on or hovered.has(star.card) or hovered.has(star.target)
		if star.node.visible != show:
			star.node.visible = show
			changed.append(star.node)
	if not changed.is_empty(): menu._repainted(changed)

func draw_more(menu: Node, index: int, point: Vector2) -> void:
	menu._glyph(MORE + index, "more", point, .064, true, I18n.t("More"))
	var node: Node3D = menu._buttons.back().node
	node.position.z = .018
	node.material_override.render_priority = 14
	for child in node.get_children():
		if child is MeshInstance3D: child.material_override.render_priority = 16

func title(menu: Node) -> String:
	match menu.modal:
		"collection_filter": return I18n.t("My scenes")
		"collection_more": return str(item.get("title", ""))
		"collection_tags": return I18n.t("Tags")
		"collection_edit": return I18n.t("Edit tags")
		"collection_tag": return str(menu.library.collection.tags.get(edit_id, {}).get("name", ""))
		"collection_name": return I18n.t("New tag" if edit_id.is_empty() else "Rename tag")
		"collection_delete": return I18n.t("Delete tag")
	return ""

func _options(menu: Node) -> void:
	var collection: RefCounted = menu.library.collection
	var ids: Array = collection.tags.keys()
	ids.sort_custom(func(a,b): return str(collection.tags[a].name).naturalnocasecmp_to(collection.tags[b].name) < 0)
	options = ["", "favorites"] + ids + ["untagged"] if menu.modal == "collection_filter" else ids
	var pages := maxi(1, ceili(options.size()/float(PAGE_SIZE)))
	sheet_page = clampi(sheet_page, 0, pages-1)
	for i in mini(PAGE_SIZE, options.size() - sheet_page*PAGE_SIZE):
		var id: String = options[sheet_page*PAGE_SIZE+i]
		var label := filter_name(menu, id) if not id.is_empty() else I18n.t("All")
		var active: bool = menu.personal_filter() == id if menu.modal == "collection_filter" else false
		if menu.modal == "collection_tags":
			var members: Array = collection.tags[id].members
			active = selection.all(func(key): return members.has(key))
			if not active and selection.any(func(key): return members.has(key)): label = "−  " + label
		var pos := Vector2((i%2 - .5)*.66, menu._top-.235-(i/2)*.102)
		menu._button(OPTION+i, menu._fit_title(label, "", .57, menu.TEXT_BODY), pos, Vector2(.63,.083), true, "", active)
		menu._tips[OPTION+i] = label
	if pages > 1:
		var y: float = menu._bottom+.115
		menu._glyph(menu.PREVIOUS,"previous",Vector2(-.62,y),.060,sheet_page>0)
		menu._glyph(menu.NEXT,"next",Vector2(-.40,y),.060,sheet_page<pages-1)
		menu._label("%d / %d"%[sheet_page+1,pages],Vector3(-.51,y,.009),menu.TEXT_AUX)
	var foot_y: float = menu._bottom+.115
	if menu.modal in ["collection_tags","collection_edit"]:
		menu._button(NEW_TAG,I18n.t("New tag"),Vector2(.47,foot_y),Vector2(.38,.075))
	if menu.modal=="collection_filter" or (menu.modal=="collection_tags" and not ids.is_empty()):
		menu._button(EDIT_TAGS,I18n.t("Edit tags"),Vector2(.06 if menu.modal=="collection_tags" else .46,foot_y),Vector2(.38,.075))

func draw(menu: Node) -> void:
	match menu.modal:
		"collection_filter", "collection_edit", "collection_tags": _options(menu)
		"collection_more":
			var on: bool = menu.library.collection.favorites.has(selection[0])
			var labels := [I18n.t("Remove from favorites" if on else "Add to favorites"), I18n.t("Tags"), I18n.t("Rename"), I18n.t("Remove")]
			var targets := [FAVORITE,TAGS,menu.RENAME,menu.REMOVE]
			for i in targets.size():
				menu._button(targets[i],labels[i],Vector2((i%2-.5)*.60,menu._top-.23-(i/2)*.11),Vector2(.56,.085))
		"collection_tag":
			menu._button(RENAME_TAG,I18n.t("Rename tag"),Vector2(-.30,0),Vector2(.55,.085))
			menu._danger(DELETE_TAG,I18n.t("Delete tag"),Vector2(.30,0),Vector2(.55,.085),true)
		"collection_name":
			menu._button(menu.EDIT,"",Vector2(0,menu._top-.25),Vector2(1.30,.09))
			menu._left(menu.draft,Vector2(-.61,menu._top-.25),menu.TEXT_BODY,1.18)
			menu._button(menu.SAVE,I18n.t("Save"),Vector2(.46,menu._bottom+.11),Vector2(.39,.08),not menu.draft.strip_edges().is_empty(),"",true)
		"collection_delete":
			menu._left(I18n.t("Delete this tag?") + "  " + str(menu.library.collection.tags[edit_id].name),Vector2(-.64,menu._top-.26),menu.TEXT_BODY,1.28)
			menu._danger(menu.CONFIRM,I18n.t("Delete tag"),Vector2(.45,menu._bottom+.11),Vector2(.40,.08),true)
			menu._button(menu.BACK,I18n.t("Cancel"),Vector2(.00,menu._bottom+.11),Vector2(.38,.08))

func _edit_name(menu: Node) -> void:
	menu.editor.begin("scene_tag",menu.draft,40,func(value): menu.draft=value; menu.refresh(),
		func(value): menu.draft=value; _save_name(menu); menu.refresh(), Callable(), func(): return menu.visible and menu.modal=="collection_name")
	if menu.editor.custom: menu.editor.editor.select_all()

func _save_name(menu: Node) -> void:
	var label: String = menu.editor.finish("scene_tag",menu.draft).strip_edges()
	if label.is_empty(): return
	var other: String = menu.library.collection.tag_named(label)
	if not other.is_empty() and other!=edit_id:
		menu._notice = I18n.t("Tag already exists")
		return
	if menu.library.collection.name_tag(edit_id,label,selection if tag_return=="collection_tags" else []):
		menu.modal = tag_return if edit_id.is_empty() else "collection_edit"
		menu._notice = ""
	else: menu._notice = I18n.t("Could not save background")

func back(menu: Node) -> bool:
	match menu.modal:
		"collection_tag": menu.modal = "collection_edit"
		"collection_name": menu.modal = tag_return if edit_id.is_empty() else "collection_tag"
		"collection_delete": menu.modal = "collection_tag"
		"collection_edit": menu.modal = "collection_tags" if not selection.is_empty() else "collection_filter"
		"collection_tags": menu.modal = "collection_more" if not item.is_empty() else ""
		"collection_filter", "collection_more": menu.modal = ""
		_: return false
	menu._notice = ""
	return true

func action(menu: Node, target: int) -> bool:
	var collection: RefCounted = menu.library.collection
	var ok := true
	if target == FILTER:
		menu.modal = "collection_filter"; sheet_page = 0; item = {}; selection = []
	elif target >= STARS and target < STARS+menu._cards.size():
		for star in stars:
			if star.target == target: ok = collection.toggle_favorite(star.key); break
	elif target >= MORE and target < MORE+menu._cards.size():
		item = menu._cards[target-MORE]; selection = [Collection.key(item)]; menu.modal = "collection_more"
	elif target == FAVORITE and menu.modal == "collection_more":
		ok = collection.toggle_favorite(selection[0]); menu.modal = ""
	elif target == TAGS:
		if menu.modal != "collection_more":
			item = {}; selection = []
			for row in menu._cards:
				var key := Collection.key(row)
				if menu.selected.has(str(row.id)) and not selection.has(key): selection.append(key)
		if selection.is_empty(): return true
		menu.modal = "collection_tags"; sheet_page = 0
	elif target == menu.RENAME and menu.modal == "collection_more":
		menu.rename_id = str(item.id); menu.draft = str(item.title); menu.modal = "rename"; menu._edit_name()
	elif target == menu.REMOVE and menu.modal == "collection_more":
		menu.selected = [str(item.id)]; menu.modal = "delete"
	elif menu.modal in ["collection_tags","collection_filter","collection_edit"] and target in [menu.NEXT,menu.PREVIOUS]:
		sheet_page += 1 if target==menu.NEXT else -1
	elif target >= OPTION and target < OPTION+PAGE_SIZE and menu.modal in ["collection_tags","collection_filter","collection_edit"]:
		var idx := sheet_page*PAGE_SIZE+target-OPTION
		if idx >= options.size(): return true
		var id: String = options[idx]
		match menu.modal:
			"collection_filter":
				ok = collection.set_filter(menu.mode,id)
				if ok: menu.reveal_import_mode = ""; menu.modal = ""; menu.page = 0; menu._locate = false
			"collection_tags": ok = collection.toggle_members(id,selection)
			"collection_edit": edit_id = id; menu.modal = "collection_tag"
	elif target == EDIT_TAGS:
		menu.modal = "collection_edit"; sheet_page = 0
	elif target in [NEW_TAG,RENAME_TAG]:
		tag_return = menu.modal
		if target == NEW_TAG: edit_id = ""
		menu.draft = str(collection.tags[edit_id].name) if not edit_id.is_empty() else ""
		menu.modal = "collection_name"; menu._notice = ""; _edit_name(menu)
	elif target == DELETE_TAG: menu.modal = "collection_delete"
	elif target == menu.CONFIRM and menu.modal == "collection_delete":
		ok = collection.delete_tag(edit_id)
		if ok: menu.modal = "collection_edit"
	elif target == menu.SAVE and menu.modal == "collection_name": _save_name(menu)
	elif target == menu.EDIT and menu.modal == "collection_name": _edit_name(menu)
	else: return false
	if not ok: menu._notice = I18n.t("Could not save background")
	menu.refresh()
	return true

extends SceneTree
## Renders the scene gallery page and the scene-settings shortcut to build/output/scene-gallery/menu
## for review, and checks that presses turn into the right commands and the page is remembered.
const Menu := preload("res://scripts/scenery_menu.gd")
const Library := preload("res://scripts/background_library.gd")
const Gallery := preload("res://scripts/scene_import/scene_gallery.gd")
const GalleryView := preload("res://scripts/scene_import/scene_gallery_view.gd")
const I18n := preload("res://scripts/i18n.gd")
var commands: Array = []
var controls: Array = []
var failures: Array[String] = []
var checks := 0

class Pictures extends Node:
	## Stands in for the controller: the pictures that ship with the catalogue.
	var gallery := Gallery.new()
	func gallery_preview(slug: String) -> Texture2D: return gallery.preview(slug)
	func thumbnail(_id: String) -> Texture2D: return null

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func save_frame(viewport: SubViewport, camera: Camera3D, menu: Node3D, path: String, below: float = 0.06) -> void:
	await create_timer(.15).timeout
	await RenderingServer.frame_post_draw
	var a := camera.unproject_position(menu.to_global(Vector3(-.80, menu._top + .055, 0)))
	var b := camera.unproject_position(menu.to_global(Vector3(.80, menu._bottom - below, 0)))
	var rectangle := Rect2i(Vector2i(a.floor()), Vector2i((b - a).ceil())).intersection(Rect2i(Vector2i.ZERO, viewport.size))
	viewport.get_texture().get_image().get_region(rectangle).save_png(path)

func _press(menu: Node, slug: String) -> void:
	menu._activate(menu.CARD + menu._cards.find_custom(func(card): return card.get("slug") == slug))

func _run() -> void:
	I18n.use("zh")
	var output := ProjectSettings.globalize_path("res://../../build/output/scene-gallery/menu")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1500, 1500)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.current = true
	viewport.add_child(camera)
	var library := Library.new()
	library.directory = output.path_join("library-" + str(Time.get_ticks_usec()))
	viewport.add_child(library)
	var pictures := Pictures.new()
	pictures.add_child(pictures.gallery)
	pictures.gallery.load_catalog()
	viewport.add_child(pictures)
	var gallery: Node = pictures.gallery
	_check(gallery.rows.size() >= 9, "The catalogue that ships with the app loads")
	var newest_first: Array = gallery.rows.duplicate()
	newest_first.reverse()
	var installed := {}
	var scenes := {"rows": [], "active": "", "pending": "", "busy": false, "error": "", "tier": "high", "baked": false, "screen_light": 0.7,
		"movement": "fixed", "floor_ready": true, "stage": "", "stage_progress": -1.0, "own_sky": false, "backdrop": "", "play_dim": 1.0}
	var anchor := [""]
	var selected_background := ["dark"]
	var menu := Menu.new()
	menu.library = library
	menu.scene_import = pictures
	menu.state_provider = func(_mode):
		var state: Dictionary = scenes.duplicate(true)
		state["gallery"] = {"rows": gallery.snapshot(installed), "anchor": anchor[0]}
		return {"selected": selected_background[0], "choice": selected_background[0], "status": "", "busy": false, "scene_import": state}
	menu.command.connect(func(operation, value): commands.append([operation, value]))
	menu.session_control_requested.connect(func(operation): controls.append(operation))
	viewport.add_child(menu)
	menu.position = Vector3(0, 0, -2.2)
	menu.open("global")
	await save_frame(viewport, camera, menu, output.path_join("scene-page.png"))
	_check(menu._buttons.any(func(button): return button.target == menu.GALLERY), "The scene page offers the gallery")
	menu._activate(menu.GALLERY)
	_check(menu.view == "gallery" and menu._cards.size() == GalleryView.PER_PAGE, "The gallery shows eight scenes a page")
	_check(commands.back() == ["gallery_anchor", str(newest_first[0].slug)], "Where the viewer is in the gallery is noted by its first scene")
	await save_frame(viewport, camera, menu, output.path_join("gallery.png"))
	_check(gallery.rows.all(func(row): return row.category != "" and GalleryView.CATEGORIES.has(row.category)), "Every shipped scene has a browse category")
	for film in GalleryView.FILMS:
		_check(not GalleryView.film_rows(gallery.rows,film).is_empty(), "Movie collection has scenes: " + film)
	menu._activate(GalleryView.CATEGORY)
	await save_frame(viewport,camera,menu,output.path_join("categories.png"))
	menu._activate(GalleryView.OPTION+1)
	_check(menu._cards.all(func(card): return card.category=="home"), "The home filter only shows home interiors")
	menu._activate(menu.NEXT)
	menu._activate(GalleryView.FILM_PICKS)
	await save_frame(viewport, camera, menu, output.path_join("movie-picks.png"))
	menu._activate(GalleryView.OPTION+5)
	_check(menu._cards.size()==3 and menu._cards[0].slug=="backrooms_vr", "Horror picks use editorial order across browse categories")
	_press(menu,"backrooms_vr")
	_check(commands.back()==["gallery_get","backrooms_vr"], "A movie pick uses the same download action")
	menu.navigate_back(); menu.navigate_back()
	_check(menu.view=="gallery" and menu.gallery_category=="home" and menu.page==1, "Back from a film restores category and page")
	for language in ["zh_Hant","en","ja"]:
		I18n.use(language); menu.refresh()
		var category: Dictionary = menu._buttons.filter(func(button): return button.target==GalleryView.CATEGORY)[0]
		var picks: Dictionary = menu._buttons.filter(func(button): return button.target==GalleryView.FILM_PICKS)[0]
		_check(not category.rect.intersects(picks.rect) and menu._tips[GalleryView.CATEGORY]==I18n.t("Home interiors"), "The translated category and film selectors fit: "+language)
		await save_frame(viewport,camera,menu,output.path_join("gallery-%s.png"%language))
	I18n.use("zh")
	menu._activate(GalleryView.CATEGORY); menu._activate(GalleryView.OPTION)

	var first := str(newest_first[0].slug)
	var second := str(newest_first[1].slug)
	var third := str(newest_first[2].slug)
	var fourth := str(newest_first[3].slug)
	var fifth := str(newest_first[4].slug)
	_press(menu, first)
	_check(commands.back() == ["gallery_get", first], "Pressing a scene asks for it")
	# One on show, one here, one coming down, one waiting, one that failed, one withdrawn.
	installed[first] = "a1"
	installed[second] = "b2"
	scenes.rows = [{"id": "a1", "origin": first, "title": "x", "added": 1, "summary": {}}, {"id": "b2", "origin": second, "title": "y", "added": 2, "summary": {}}]
	scenes.active = "a1"
	gallery.states[third] = {"state": Gallery.QUEUED}
	gallery.states[fourth] = {"state": Gallery.FAILED, "error": "No connection"}
	gallery.states[fifth] = {"state": Gallery.WITHDRAWN}
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("gallery-states.png"))
	var personal: RefCounted = menu.collection_view
	var star: Dictionary = menu._buttons.filter(func(button): return button.target==personal.STARS+1)[0]
	var origin: Vector3 = star.node.global_position + Vector3.BACK*.5
	var direction := Vector3.FORWARD
	menu.update_pointer("left_hand",origin,direction,true)
	_check(menu.ray_hit(origin,direction).get("target")==personal.STARS+1 and personal.stars[1].node.visible, "Hover reveals a separately hittable star")
	var sent_before_star := commands.size()
	menu.press_pointer("left_hand",origin,direction,true); menu.release_pointer("left_hand",origin,direction,true)
	_check(library.collection.favorites==["gallery:"+second] and sent_before_star==commands.size(), "Pressing the star only favorites the scene")
	menu.navigate_back(); menu._activate(personal.FILTER); menu._activate(personal.OPTION+1)
	_check(menu.personal_filter()=="favorites" and menu._cards.back().id=="b2", "The local favorites filter sees the same gallery scene")
	menu._activate(menu.CARD+menu._cards.size()-1)
	_check(commands.back()==["scene_select","b2"], "A favorited scene opens its local copy")
	var cinema := menu._cards.find_custom(func(row): return row.get("builtin",false) and row.id=="cinema")
	menu._activate(personal.STARS+cinema)
	var favorite_cards: Array = menu._cards.filter(func(row): return row.id=="cinema")
	_check(favorite_cards.size()==2 and library.collection.favorites.front()=="builtin:cinema", "A built-in favorite is also available in the personal row")
	await save_frame(viewport,camera,menu,output.path_join("my-favorites.png"))
	menu._activate(personal.STARS+cinema)
	menu._activate(menu.MANAGE); menu._activate(menu.BULK); menu._activate(menu.SELECT_ALL); menu._activate(personal.TAGS)
	menu._activate(personal.NEW_TAG); menu.editor.cancel(); menu.draft="睡前"; menu._activate(menu.SAVE)
	var tag: String = library.collection.tag_named("睡前")
	_check(not tag.is_empty() and library.collection.tags[tag].members.size()==2, "Creating a tag for a batch tags both scenes")
	_check(library.collection.name_tag("","客厅",["gallery:"+second]),"One scene can belong to another personal tag")
	menu.refresh()
	var option: int=personal.OPTION+personal.options.find(tag)
	menu._activate(option); menu._activate(option)
	_check(library.collection.tags[tag].members.size()==2, "Batch removal and assignment can be repeated")
	_check(library.collection.tags[library.collection.tag_named("客厅")].members==["gallery:"+second],"Bulk tagging leaves other memberships intact")
	await save_frame(viewport,camera,menu,output.path_join("personal-tags.png"))
	menu._activate(personal.EDIT_TAGS); menu._activate(personal.OPTION+personal.options.find(tag)); menu._activate(personal.RENAME_TAG)
	menu.editor.cancel(); menu.draft="晚间"; menu._activate(menu.SAVE)
	var restored := Library.new()
	restored.directory=library.directory; restored.load_catalog()
	_check(restored.collection.tag_named("晚间")==tag and restored.collection.tags[tag].members.size()==2 and restored.collection.filters.global=="favorites" and restored.collection.favorites==["gallery:"+second], "Tags, members, favorite order and filter survive a restart")
	restored.collection.persist = func(): return true
	restored.collection.toggle_favorite("scene:one")
	restored.collection.toggle_members(tag,["scene:one"])
	restored.collection.sync_scenes({"one":{"origin":second}})
	_check(restored.collection.favorites==["gallery:"+second] and restored.collection.tags[tag].members==["gallery:"+second],"Reconciles a previously imported gallery copy and removes deleted memberships")
	restored.collection.persist = func(): return false
	_check(not restored.collection.toggle_favorite("builtin:cinema") and not restored.collection.favorites.has("builtin:cinema"),"Failed save rolls back the favorite")
	restored.free()
	menu._activate(personal.OPTION+personal.options.find(tag)); menu._activate(personal.DELETE_TAG); menu._activate(menu.CONFIRM)
	_check(not library.collection.tags.has(tag) and library.collection.tags.size()==1 and scenes.rows.size()==2, "Deleting one tag keeps the scenes and other tags")
	menu.open("global"); menu._activate(personal.FILTER)
	var home_tag: String = library.collection.tag_named("客厅")
	menu._activate(personal.OPTION+personal.options.find(home_tag))
	_check(menu.personal_filter()==home_tag and menu._cards.back().id=="b2","Picking a custom tag shows just its members in My scenes")
	menu.show_added_scene()
	_check(menu.personal_filter()=="" and menu._cards.back().id=="a1","Import temporarily reveals the unfiltered list")
	menu.open("global")
	_check(menu.personal_filter()==home_tag,"Reopening restores the user's chosen tag after import")
	menu.open("global"); menu._activate(personal.FILTER); menu._activate(personal.OPTION); menu._activate(menu.GALLERY)
	_press(menu, second)
	_check(commands.back() == ["scene_select", "b2"], "A scene already here opens")
	_press(menu, third)
	_check(commands.back() == ["gallery_cancel", third], "A scene that is waiting can be given up")
	_press(menu, fourth)
	_check(commands.back() == ["gallery_get", fourth], "A scene that failed is asked for again")
	var sent := commands.size()
	_press(menu, fifth)
	_check(commands.size() == sent and menu._tips[menu.CARD + 4] == I18n.t("Withdrawn for copyright or other reasons"), "A withdrawn scene says so and does nothing")
	_check(menu._tips[menu.CARD + 1].contains(str(newest_first[1].author)) and menu._tips[menu.CARD + 1].contains(str(newest_first[1].license)), "Each card credits the work, its author and the licence")

	# The page is kept: across leaving the gallery, closing the menu, and restarting the app.
	menu._activate(menu.NEXT)
	_check(menu.page == 1 and commands.back() == ["gallery_anchor", str(newest_first[GalleryView.PER_PAGE].slug)], "Turning the page moves the noted place")
	await save_frame(viewport, camera, menu, output.path_join("gallery-page-2.png"))
	menu.navigate_back()
	_check(menu.view == "scene", "Back returns to the scene page")
	menu._activate(menu.GALLERY)
	_check(menu.page == 1, "Coming back lands on the page that was left")
	menu.dismiss()
	menu.open("global")
	menu._activate(menu.GALLERY)
	_check(menu.page == 1, "Reopening the menu keeps the gallery's page too")
	var later := Menu.new()
	later.library = library
	later.scene_import = pictures
	anchor[0] = str(newest_first[GalleryView.PER_PAGE * 2 + 1].slug)
	later.state_provider = menu.state_provider
	viewport.add_child(later)
	later.open("global")
	later._activate(later.GALLERY)
	_check(later.page == 2, "After a restart the gallery opens on the page holding the scene last noted")
	later.queue_free()

	# Every scene is named in each language the app speaks.
	for language in ["en", "zh_Hant", "ja"]:
		I18n.use(language)
		menu.page = 0
		menu.refresh()
		await save_frame(viewport, camera, menu, output.path_join("gallery-%s.png" % language))
		var named: Array = gallery.snapshot({}).map(func(card): return GalleryView.title(card))
		_check(not named.has("") and (language == "en" or named != newest_first.map(func(row): return row.title)), "Scenes have names in " + language)
	I18n.use("zh")
	_check(gallery.rows.all(func(row): return not str(row.title_zh).is_empty() and not str(row.title_zh_hant).is_empty() and not str(row.title_ja).is_empty()), "No scene is missing a name in any language")

	# In the viewer's own scene the footer carries a shortcut to that scene's settings.
	menu.session_controls_provider = func(): return {"scene_move": "stand", "passthrough_visible": true}
	menu.navigate_back()
	menu.refresh()
	_check(menu._buttons.any(func(button): return button.target == menu.SCENE_SETTINGS), "A scene of the viewer's own puts its settings in the footer")
	await save_frame(viewport, camera, menu, output.path_join("footer-settings.png"), 0.2)
	menu._activate_footer(menu.SCENE_SETTINGS)
	_check(controls.back() == "scene_settings", "Pressing it asks for the scene's settings")
	menu.show_adjust()
	_check(menu.view == "adjust" and menu.modal.is_empty(), "Which opens straight on the adjust page")
	await save_frame(viewport, camera, menu, output.path_join("adjust.png"), 0.2)
	menu.session_controls_provider = func(): return {"cinema_visible": true, "cinema_lights": "auto"}
	menu.refresh()
	_check(not menu._buttons.any(func(button): return button.target == menu.SCENE_SETTINGS), "The built-in cinema keeps its own two shortcuts")

	# With many scenes of the viewer's own, the scene page opens on the one in use.
	menu.session_controls_provider = Callable()
	scenes.rows = []
	for index in 8: scenes.rows.append({"id": "s%d" % index, "title": "Scene %d" % index, "added": index, "summary": {}})
	scenes.active = "s1"
	installed.clear()
	menu.dismiss()
	menu.open("global")
	_check(menu.page == 2 and menu._cards.any(func(card): return card.get("id") == "s1"), "The scene page opens on the page holding the scene in use")
	await save_frame(viewport, camera, menu, output.path_join("scene-page-located.png"))
	var gallery_button: Dictionary = menu._buttons.filter(func(button): return button.target == menu.GALLERY)[0]
	var manage_button: Dictionary = menu._buttons.filter(func(button): return button.target == menu.MANAGE)[0]
	_check(is_equal_approx(gallery_button.rect.get_center().y, manage_button.rect.get_center().y), "The gallery's way in sits in the row of the viewer's own scenes")
	_check(not menu._buttons.any(func(button): return button.target != menu.GALLERY and button.target > 0 and button.rect.intersects(gallery_button.rect)), "And overlaps nothing there, paging included")
	menu._activate(menu.PREVIOUS)
	menu._activate(menu.GALLERY)
	menu.navigate_back()
	_check(menu.page == 2, "Coming back from the gallery lands on that page again")

	# The corner line credits whoever made the scene in use, and changes with it.
	var corner := func() -> String:
		var found := ""
		for node in menu.get_children():
			if node is Label3D and is_equal_approx(node.position.y, menu._bottom + 0.018): found = node.text
		return found
	var credited: Dictionary = gallery.rows[5]
	var other: Dictionary = gallery.rows[9]
	installed[credited.slug] = "s1"
	installed[other.slug] = "s4"
	menu.mode = "global"
	menu.view = "scene"
	menu.refresh()
	_check(corner.call().contains(str(credited.author)) and corner.call().contains(str(credited.work)) and corner.call().contains(str(credited.license)), "Using a gallery scene puts its author, title and licence in the corner")
	await save_frame(viewport, camera, menu, output.path_join("scene-page-credit.png"))
	menu._activate(menu.ADJUST)
	_check(menu.view == "adjust" and corner.call().contains(str(credited.author)), "The credit stays on that scene's own page")
	menu.navigate_back()
	scenes.active = "s4"
	menu.refresh()
	_check(corner.call().contains(str(other.author)) and not corner.call().contains(str(credited.work)), "Choosing another gallery scene changes the credit to its author")
	scenes.active = "s6"
	menu.refresh()
	_check(corner.call().is_empty(), "A scene the viewer brought in themselves carries no credit line")
	scenes.active = ""
	selected_background[0] = "night"
	menu.open("global")  # Reopens the built-in row on the Milky Way card.
	_check(corner.call().begins_with("ESO/S. Brunier"), "The Milky Way panorama in use credits its source")
	_check(str(menu._tips.get(menu.CARD + menu._cards.find_custom(func(card): return card.get("id") == "night"), "")).contains("ESO/S. Brunier"), "And its card always does, in its tooltip")
	selected_background[0] = "dark"
	menu.refresh()
	_check(corner.call().is_empty(), "With neither in use the corner is empty")
	scenes.active = "s1"
	installed.clear()

	# Image mode shows panoramas only: none of the viewer's 3D scenes, on the page or when managing, and no gallery.
	menu.mode = "image"
	menu.view = "scene"
	menu.refresh()
	_check(not menu._cards.any(func(card): return card.get("scene", false)) and not menu._buttons.any(func(button): return button.target == menu.GALLERY), "Image mode offers no 3D scenes and no gallery")
	menu._activate(menu.MANAGE)
	_check(menu.view == "manage" and not menu._cards.any(func(card): return card.get("scene", false)), "Nor are 3D scenes listed when managing in image mode")
	menu.mode = "global"
	menu.refresh()
	_check(menu._cards.filter(func(card): return card.get("scene", false)).size() == 8, "In global mode managing lists them all")

	for failure in failures: print("FAIL ", failure)
	print("Scene gallery menu: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)

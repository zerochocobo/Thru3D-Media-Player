extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
var checks := 0
var failures: Array[String] = []
const CAPS := {"navigation": ["genres", "tags", "folders"], "facets": ["genres", "tags", "performers", "studios"], "filters": ["watched", "min_rating"], "sorts": ["created_at", "title"], "favorite_scope": "server", "search": true, "unclassified": ["genres", "tags"]}
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")
func page(start: int, count: int) -> Array:
	var result: Array = []
	for i in range(start, start + count): result.append({"id": str(i), "title": "Film %d" % i, "uri": "medialib://profile/scene/%d" % i, "duration_ms": 60000, "has_cover": false})
	return result
func request_id(browser: RefCounted, action_name: String) -> int:
	for id in browser.pending:
		if browser.pending[id].action == action_name: return int(id)
	return -1
func check_favorite_face(menu: Node, selected: bool, enabled: bool = true) -> void:
	var button: Dictionary = menu._buttons.filter(func(item): return item.target == Browser.ACTION + 31)[0]
	var icon: MeshInstance3D = button.node.get_child(1)
	check(button.enabled == enabled, "favorite input follows pending request")
	check(icon.material_override.albedo_texture == menu.Icons.texture("heart_filled" if selected else "heart"), "confirmed favorite selects filled or outline heart")
	# Under the ray the red moves towards the text colour as far as the hover fill asks.
	var ink: Color = icon.material_override.albedo_color
	check((icon.get_meta("rest_ink", [ink])[0] == menu.server_browser.gallery.FAVORITE_COLOR) == selected and (ink.r > ink.g * 1.2) == selected, "favorite heart visibly changes color")
	check(button.node.get_children().any(func(node): return node is Label3D and node.text == "Favorited") == selected, "favorite caption follows confirmed state")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	var b: RefCounted = menu.server_browser
	platform.answer(request_id(b, "servers"), {"servers": [{"id": "profile", "name": "NAS", "provider": "unknown"}]})
	check(b.backdrop.mode == "slideshow", "Media background defaults to slideshow")
	check(menu._buttons.any(func(button): return button.target == Browser.ACTION + 180 and button.enabled), "Server landing page exposes settings")
	var changes: Array = []
	menu.setting_changed.connect(func(key, value): changes.append([key, value]))
	b.action(Browser.ACTION + 180)
	check(b.modal_open() and b.view == "servers" and b.history.is_empty(), "Settings opens over landing page without changing navigation")
	check(menu._buttons.all(func(button): return not button.enabled or button.target >= Browser.ACTION + 181), "Settings blocks underlying actions")
	check(not menu._in_list(Vector3(0, 0, 0)), "Settings blocks list dragging")
	check(not b.artwork.auto_covers and menu._buttons.any(func(button): return button.target == Browser.AUTO_COVERS and button.enabled), "Autoplay is off by default and available in global server settings")
	for enabled in [true, false]:
		menu._activate(Browser.AUTO_COVERS)
		check(b.artwork.auto_covers == enabled and changes.back() == ["autoplay_animated_covers", enabled], "Global artwork toggle saves the new state")
	for i in 3:
		b.action(Browser.ACTION + 182 + i)
		check(b.backdrop.mode == ["off", "static", "slideshow"][i] and changes.back() == ["library_backdrop", b.backdrop.mode], "Background selection immediately emits persistent setting")
	b.action(Browser.ACTION + 13)
	check(b.view == "servers" and b.settings_open, "Modal ignores underlying remove-server action")
	b.back(); check(not b.modal_open() and b.view == "servers", "Back closes only settings")
	b.action(Browser.ACTION + 180); b.action(Browser.ACTION + 181)
	check(not b.settings_open, "Close and outside-dismiss action close settings")
	b.action(Browser.ACTION + 180); b.cancel(); menu.refresh()
	check(not b.settings_open, "Leaving server browser clears settings state")
	menu._choose(menu.rows[0])
	check(platform.requests[request_id(b, "home")].action == "home", "server opens home")
	platform.answer(request_id(b, "home"), {"capabilities": CAPS, "total": 250, "library_id": "lib1", "libraries": [{"id": "lib1", "title": "Movies"}], "recent": page(1, 4), "resume": page(5, 1)})
	check(b.view == "home" and menu.rows.size() == 5, "home combines one resume with four recent")
	check(b.library_id == "lib1", "single library auto-selected")
	check(b._navigation() == ["home", "all", "genres", "tags", "folders"], "capabilities generate navigation without provider checks")
	check(menu._max_scroll() == 0, "home does not paginate card rows")
	b._navigate("all")
	platform.answer(request_id(b, "browse"), {"entries": page(1, 48), "total": 250})
	check(b.entries.size() == 48 and b.loaded_page == 1, "initial batch")
	for number in range(2, 7):
		b.more(); var id := request_id(b, "browse"); var before: int = platform.next; b.more()
		check(platform.next == before, "busy append cannot duplicate request")
		check(platform.requests[id].page == number and platform.requests[id].library_id == "lib1", "append scope and offset")
		platform.answer(id, {"entries": page((number - 1) * 48 + 1, 10 if number == 6 else 48), "total": 250})
	check(b.entries.size() == 250 and b.total == 250 and b.end_reached, "250 items reachable without page controls")
	var last: int = platform.next; b.more(); check(platform.next == last, "no seventh empty page")
	menu._set_scroll(20); var before_detail: float = menu.scroll
	b.choose({"scene": b.entries[85]})
	platform.answer(request_id(b, "detail"), {"detail": b.entries[85].merged({"tags": [{"id": "a", "name": "Tag A"}], "genres": [], "markers": []})})
	check(b.view == "detail" and menu.rows.any(func(row): return row.has("detail_filter")), "detail has clickable facets")
	var detail_tag: Dictionary = menu.rows.filter(func(row): return row.has("detail_filter"))[0]
	menu._choose(detail_tag); var tag_request := request_id(b, "browse")
	check(b.view == "scenes" and platform.requests[tag_request].tags == ["a"], "detail tag opens corresponding video query")
	platform.answer(tag_request, {"entries": page(1, 2), "total": 2})
	check(b.entries.size() == 2 and b.total == 2, "detail tag displays matching videos")
	b.back(); check(b.view == "detail" and b.detail.id == "86", "tag results return to original video detail")
	b.back()
	check(b.view == "scenes" and b.entries.size() == 250 and is_equal_approx(menu.scroll, before_detail), "detail back restores loaded list and scroll")
	b._navigate("folders")
	platform.answer(request_id(b, "browse"), {"entries": [{"id": "folder1", "title": "Folder", "container": true, "has_cover": false}, page(1, 1)[0]], "total": 2})
	check(menu.rows[0].has("container_node") and not menu.rows[0].has("scene"), "container is distinct from playable media")
	check(menu.video_queue().size() == 1, "containers never enter video queue")
	menu._choose(menu.rows[0]); var child := request_id(b, "browse")
	check(platform.requests[child].parent_id == "folder1" and platform.requests[child].mode == "folders", "child query uses normalized container ID")
	platform.answer(child, {"entries": page(10, 2), "total": 2}); b.back()
	check(b.entries.size() == 2 and b.folder_path.is_empty(), "container back restores parent")
	b._navigate("genres"); platform.answer(request_id(b, "candidates"), {"entries": [{"id": "Drama", "name": "Drama"}], "total": 1})
	check(menu.rows[0].has("unclassified"), "unclassified entry remains accessible")
	menu._choose(menu.rows[1]); var facet := request_id(b, "browse")
	check(platform.requests[facet].genres == ["Drama"], "facet navigation translates to common query")
	platform.answer(facet, {"entries": page(1, 2), "total": 2}); b.back()
	check(b.view == "facets" and b.candidates.size() == 1, "facet back restores categories")
	menu._choose(menu.rows[0]); check(platform.requests[request_id(b, "browse")].unclassified == "genres", "unclassified query")
	var stale := request_id(b, "browse"); b._navigate("all")
	platform.answer(stale, {"entries": page(250, 1), "total": 1})
	check(b.entries.is_empty(), "stale branch query cannot replace new view")
	platform.answer(request_id(b, "browse"), {"entries": page(1, 48), "total": 250})
	menu._set_scroll(menu._max_scroll())
	check(request_id(b, "browse") > 0, "scroll near end requests next batch")
	var append := request_id(b, "browse")
	platform.answer(append, {"state": "error", "error": "Server unavailable"})
	check(b.entries.size() == 48 and not b.busy, "append failure keeps already loaded media")
	b.action(Browser.ACTION + 12); check(platform.requests[request_id(b, "browse")].page == 2, "retry does not skip failed batch")
	platform.answer(request_id(b, "browse"), {"entries": page(49, 48), "total": 250})
	check(b.entries.size() == 96, "retry appends correct batch")
	b.choose({"scene": b.entries[0]}); platform.answer(request_id(b, "detail"), {"detail": b.entries[0].merged({"favorite": false, "markers": []})})
	b.choose({"favorite": true}); var favorite := request_id(b, "favorite")
	check(platform.requests[favorite].favorite, "server favorite mutation is explicit")
	platform.answer(favorite, {"scene_id": "1", "favorite": true}); check(b.detail.favorite, "favorite reflects confirmed response")
	b.capabilities = CAPS.merged({"artwork": true}); menu.refresh()
	check_favorite_face(menu, true)
	menu._activate(Browser.ACTION + 31)
	check_favorite_face(menu, true, false)
	platform.answer(request_id(b, "favorite"), {"state": "error", "error": "Server unavailable"})
	check_favorite_face(menu, true)
	menu._activate(Browser.ACTION + 31)
	platform.answer(request_id(b, "favorite"), {"scene_id": "1", "favorite": false})
	check_favorite_face(menu, false)
	menu._activate(Browser.ACTION + 31)
	platform.answer(request_id(b, "favorite"), {"scene_id": "1", "favorite": true})
	menu._hover["test"] = Browser.ACTION + 31; menu._update_highlights()
	check_favorite_face(menu, true)
	menu.set_scene_overlay(true); menu.refresh()
	var play_button: Dictionary = menu._buttons.filter(func(item): return item.target == Browser.ACTION + 30)[0]
	check("depth_test_disabled" in play_button.node.material_override.shader.code, "play outline follows cinema overlay depth policy")
	menu.set_scene_overlay(false)
	check(play_button.node.material_override.shader == b.gallery.BUTTON_OUTLINE, "leaving cinema preserves hollow play outline")
	menu._hover.clear(); b.capabilities = CAPS
	b._navigate("favorites"); check(platform.requests[request_id(b, "browse")].favorites, "server favorite navigation")
	platform.answer(request_id(b, "browse"), {"entries": [], "total": 0})
	check(b.entries.is_empty() and b.end_reached, "empty favorites do not keep loading")
	b.capabilities = {"navigation": ["tags"], "facets": ["tags"], "filters": ["watched"], "favorite_scope": "local", "search": false, "sorts": ["created_at"]}
	check(not b._navigation().has("folders") and not b._navigation().has("genres"), "unavailable features absent")
	b.favorites["profile"] = []
	b.detail = page(1, 1)[0]
	b.choose({"favorite": true})
	check(b._is_favorite(b.detail), "local favorite can be added")
	var restored: RefCounted = Browser.new(menu); restored.server = b.server; restored.capabilities = b.capabilities
	check(restored._is_favorite(b.detail), "local favorite survives browser recreation")
	b._navigate("favorites"); check(b.entries.size() == 1, "local favorites list")
	b.query.q = "missing"; b.browse(); check(b.entries.is_empty(), "local favorite search stays local")
	b.query.q = ""; b.browse(); b.choose({"scene": b.entries[0]})
	platform.answer(request_id(b, "detail"), {"detail": page(1, 1)[0]})
	b.choose({"favorite": true}); b.back(); check(b.entries.is_empty(), "removing local favorite updates restored list")

	b.capabilities = CAPS.merged({"artwork": true}); b.view = "detail"
	b.detail = {"id": "stills", "title": "Film stills", "images": [
		{"id": "stills", "image_type": "Backdrop", "image_index": 0},
		{"id": "stills", "image_type": "Backdrop", "image_index": 1},
		{"id": "stills", "image_type": "Backdrop", "image_index": 2}]}
	menu.refresh(); b.gallery.action(b.gallery.PHOTO)
	check(b.view == "picture" and b.gallery.selected_image == 0, "Opening a still enters the full picture viewer")
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 1, "Picture viewer right stick direction selects next still")
	menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 1, "Held picture navigation is rate limited")
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 2, "Holding past repeat interval selects another still")
	var last_node: Node = menu._buttons.back().node
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 2 and is_instance_valid(last_node), "Last still does not wrap or repeatedly rebuild the page")
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(-0.99, 0.016)
	check(b.gallery.selected_image == 1, "Picture viewer left direction selects previous still")
	for axis in [0.0, 0.3, NAN, INF]:
		b.gallery.stick_at = 0; menu.stick_scroll_horizontal(axis, 0.016)
	check(b.gallery.selected_image == 1, "Deadzone and invalid axes cannot change stills")
	menu._drag = {"hand": "right_hand"}; menu.stick_scroll_horizontal(0.99, 0.016); menu._drag.clear()
	check(b.gallery.selected_image == 1, "Pointer capture blocks picture switching")
	menu._activate(Browser.ACTION + 39)
	check(b.gallery.selected_image == 0, "Previous on-screen button remains available")
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(-0.99, 0.016)
	check(b.gallery.selected_image == 0, "First still clamps backward navigation")
	b.detail.images = b.detail.images.slice(0, 1); menu.refresh()
	b.gallery.stick_at = 0; menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 0, "Single-still viewer safely ignores navigation")
	b.detail.images = []; menu.refresh(); menu.stick_scroll_horizontal(0.99, 0.016)
	check(b.gallery.selected_image == 0, "Empty still list safely ignores navigation")
	b.back(); check(b.view == "detail", "Back from still viewer restores film detail")
	b.view = "home"; b.capabilities.home_layout = "libraries"; b.home_data.libraries = page(1, 8); menu.refresh()
	check(menu._buttons.any(func(button): return button.target == Browser.ACTION + 180 and button.enabled), "Artwork server home exposes settings at top right")
	b.action(Browser.ACTION + 180); b.gallery.library_start = 0; b.gallery.stick_at = 0
	menu.stick_scroll_horizontal(0.99, 1.0); menu.stick_scroll(-0.99, 1.0)
	check(b.gallery.library_start == 0 and menu.scroll == 0, "Settings blocks both stick axes from moving the underlying home")
	check(not b.gallery.press("right_hand", Vector3.ZERO, Vector3.FORWARD, true), "Settings cannot capture a gallery drag")
	b.back(); check(b.view == "home" and not b.settings_open, "Closing home settings preserves the page")
	# Photo rows enter the existing image viewer directly, including extensionless server titles.
	b.cancel(); b.server = {"id":"profile", "provider":"emby"}; b.view = "scenes"
	b.library_id = "photos"; b.query = {"mode":"folders", "parent_id":"album", "sort":"title", "direction":"ASC"}
	var photos: Array[Dictionary] = []
	for i in 91: photos.append({"id":"p%d" % i, "kind":"image", "title":"Photo %d" % i, "uri":"medialib://profile/photo/p%d" % i})
	b.entries = photos.slice(0,48); b.loaded_page = 1; b.total = 91; b.end_reached = false; menu.show(); menu.refresh()
	check(menu.is_image_uri(photos[0].uri), "Photo rows retain explicit image kind")
	check(preload("res://scripts/image_info.gd").is_image(photos[0].uri, photos[0].title), "Saved photo URI remains identifiable without a file extension")
	check(menu.image_queue().size() == 48 and menu.video_queue().is_empty(), "Photo queue is independent of video queue")
	var photo_context := menu.photo_directory_context()
	check(photo_context.type == "server" and photo_context.query.parent_id == "album" and photo_context.query.library_id == "photos", "Photo directory captures server and album")
	var opened_photos: Array = []
	menu.chosen.connect(func(uri, title): opened_photos.append([uri,title]))
	b.choose(b._node_row(photos[0]))
	check(opened_photos == [[photos[0].uri,photos[0].title]] and b.view == "scenes", "Selecting a photo bypasses video details and emits image identity")
	check(b.selection.kind == "image", "Photo selection preserves its metadata")
	var directory := preload("res://scripts/photo_directory.gd").new(); root.add_child(directory); directory.platform = platform
	var albums: Array = []
	directory.completed.connect(func(items, complete, error): albums.append({"items":items,"complete":complete,"error":error}))
	directory.start(photo_context)
	var photo_request: int = platform.next
	check(platform.requests[photo_request].page == 1 and platform.requests[photo_request].sort == "title", "Album starts at first page with captured order")
	b.query.parent_id = "another-album"
	platform.answer(photo_request, {"entries":photos.slice(0,48),"total":91,"page":1})
	check(platform.requests[platform.next].page == 2 and platform.requests[platform.next].parent_id == "album", "Hidden browser changes cannot retarget photo paging")
	platform.answer(platform.next, {"entries":photos.slice(48),"total":91,"page":2})
	check(albums.size() == 1 and albums[0].complete and albums[0].items.size() == 91, "Photo navigation includes all 91 images across page boundary")
	check(directory.cursor(photos[0].uri).is_empty(), "Server photo paging does not manufacture a cloud cursor")
	directory.start(photo_context); var cancelled_photo: int = platform.next; directory.cancel()
	platform.answer(cancelled_photo, {"entries":photos,"total":91,"page":1})
	check(platform.cancelled.has(cancelled_photo) and albums.size() == 1, "Cancelled album request cannot replace active photo queue")
	directory.start(photo_context)
	platform.answer(platform.next, {"entries":[],"total":91,"page":1})
	check(not albums.back().complete and not str(albums.back().error).is_empty(), "Unexpected empty page is incomplete rather than a successful empty album")
	directory.free()
	menu.free(); platform.free()
	check_assigned_folder_covers()
	check_skipped_items()
	for failure in failures: push_error(failure)
	print("common server browser checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func check_skipped_items() -> void:
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	b.cancel(); b.server = {"id": "profile", "provider": "emby"}; b.capabilities = CAPS
	b.query = {"mode": "folders", "parent_id": "dir_1"}
	b.browse()
	platform.answer(request_id(b, "browse"), {"entries": page(1, 47), "total": 98, "skipped": 1})
	check(b.entries.size() == 47 and b.total == 97 and not b.end_reached, "A skipped item does not truncate a full server page")
	var saved: Dictionary = b.context_state()
	b.browse()
	platform.answer(request_id(b, "browse"), {"entries": page(1, 1), "total": 1})
	check(b.total == 1 and b.end_reached, "A fresh query clears skipped counts")
	b.restore_context(saved)
	b.more()
	var id := request_id(b, "browse")
	check(id > 0 and platform.requests[id].start_index == 48, "Restoring the list keeps the server offset")
	platform.answer(id, {"entries": page(49, 46), "total": 98, "skipped": 2})
	check(b.total == 95 and not b.end_reached, "Skipped counts accumulate over server pages")
	b.more()
	id = request_id(b, "browse")
	check(id > 0 and platform.requests[id].start_index == 96, "Subsequent pages advance past all skipped items")
	platform.answer(id, {"entries": page(97, 2), "total": 98})
	check(b.total == 95 and b.entries.size() == 95 and b.end_reached, "The final page counts visible entries only")
	b.server = {"id": "profile", "provider": "plex"}; b.query = {}
	b.browse()
	platform.answer(request_id(b, "browse"), {"entries": [], "total": 98, "filtered_out": 48})
	check(b.total == 50 and not b.end_reached and b.entries.is_empty(), "A full Plex page of other types keeps More available")
	b.more()
	id = request_id(b, "browse")
	check(id > 0 and platform.requests[id].page == 2, "Plex continues by page after filtering")
	platform.answer(id, {"entries": page(49, 46), "total": 98, "skipped": 1, "filtered_out": 1})
	check(b.total == 48 and not b.end_reached, "Filtered and malformed items both occupy server positions")
	b.more()
	platform.answer(request_id(b, "browse"), {"entries": [], "total": 98, "filtered_out": 2})
	check(b.entries.size() == 46 and b.total == 46 and b.end_reached, "A final filtered page keeps the previous videos")
	menu.free(); platform.free()

func check_assigned_folder_covers() -> void:
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	b.cancel(); b.server = {"id": "cover-test", "provider": "emby"}; b.capabilities = {"artwork": true}
	b.library_id = "homevideos"; b.display_preferences_path = "user://settings/assigned-cover-test.cfg"
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8); image.fill(Color.RED)
	var image_path := ProjectSettings.globalize_path("user://assigned-cover-test.png"); image.save_png(image_path)
	for count in [1, 9]:
		for mode in ["library", "folders"]:
			for display in ["poster", "thumb", "list"]:
				b.cancel(); b.covers.clear(); b.textures.clear(); b.failed_covers.clear(); b.history.clear(); b.folder_path.clear()
				b.view = "scenes"; b.query = {"mode": mode, "collection_type": "homevideos"}
				var cover := {"id": "server-selected-image", "image_type": "Primary", "image_tag": "assigned-tag"}
				var folder := {"id": "parent-folder", "title": "Album", "container": true, "kind": "container", "type": "Folder", "child_count": count,
					"has_cover": true, "cover_image": cover, "image_variants": {"Primary": cover}}
				b.entries = [folder]; b.total = 1; menu.show(); menu._reset_navigation(); b.set_display(display)
				var id := request_id(b, "cover")
				check(id > 0, "Assigned folder cover is requested for %d children in %s/%s" % [count, mode, display])
				if id <= 0: continue
				var req: Dictionary = platform.requests[id]
				check(req.scene_id == cover.id and req.image_type == "Primary" and req.image_tag == cover.image_tag, "Folder requests the server-assigned image identity")
				check(req.max_width == (128 if display == "list" else 512), "Assigned cover follows the view's image resolution")
				menu.refresh()
				check(b.pending.has(id) and not platform.cancelled.has(id), "Visible folder keeps an image request whose identity differs from the folder")
				platform.answer(id, {"path": image_path})
				var texture: Texture2D = b.cover(menu.rows[0])
				check(texture != null and texture.get_width() == 2, "Assigned image loads into the existing folder-cover texture cache")
				check(menu.video_queue().is_empty() and b.entries[0].id == folder.id, "Folder artwork never turns the container into a playable child")
				b.choose(menu.rows[0]); id = request_id(b, "browse")
				check(id > 0 and platform.requests[id].parent_id == folder.id and platform.requests[id].mode == "folders", "Opening a decorated folder browses the parent identity")
	menu.free(); platform.free()

extends SceneTree

const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const PlayerMenu := preload("res://scripts/player_menu.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func settle() -> void:
	await process_frame; await process_frame; await process_frame

func _initialize() -> void: _run.call_deferred()

func check_mannequin(selection: Array) -> void:
	var library := preload("res://scripts/scene_import/scene_props_library.gd").new()
	library.directory = "user://test-mannequin-%d" % Time.get_ticks_usec()
	root.add_child(library)
	library.load_catalog()
	var viewer := preload("res://scripts/model_viewer/model_viewer.gd").new()
	root.add_child(viewer)
	viewer.setup(null, library, null)
	viewer.props.cache_dir = library.directory.path_join("cache")
	viewer.open({"uri": selection[0], "title": selection[1], "bytes": selection[2]})
	var deadline := Time.get_ticks_msec() + 10000
	while viewer.item().is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(viewer.animation.player != null, "Bundled mannequin imports through View with its skin and clips")
	if viewer.animation.player:
		var clips := PackedStringArray(["01 Hello", "02 March", "03 Balance"])
		check(viewer.animation.snapshot().clips == clips and viewer.animation.clip == &"01 Hello" and not viewer.animation.playing(), "Mannequin opens at its greeting")
		for index in clips.size():
			viewer.animation.select(clips[index])
			check(is_equal_approx(viewer.animation.duration(), [3.0, 2.0, 5.0][index]), "Duration of " + clips[index])
		viewer.animation.select(clips[0])
		viewer.command("joint_edit", null)
		var found := {}
		var eye := viewer._head().origin
		for joint in viewer.joints.snapshot().choices:
			if joint.label in ["Shoulder_R", "Elbow_R", "Wrist_R"]:
				var p := viewer.joints.point_at(int(joint.value))
				check(viewer.joints.hit(eye, eye.direction_to(p)) == joint.value, "Greeting joint is separately pickable: " + str(joint.label))
				found[joint.label] = p
		check(found.size() == 3, "Right arm exposes shoulder, elbow and wrist")
		if found.size() == 3:
			check(found.Wrist_R.y > found.Shoulder_R.y, "The hand is already raised in the opening frame")
	viewer.close()
	viewer.queue_free()
	library.queue_free()
	await settle()

func _run() -> void:
	var menu := Menu.new()
	var platform := Fixture.FakePlatform.new()
	var progress := "user://test-experience-%d.cfg" % Time.get_ticks_usec()
	var config := ConfigFile.new()
	config.set_value("library", "restore_position", true) # Existing install without an experience mark.
	menu.bind_experience_guide(config, progress)
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	I18n.use("zh")
	menu._activate(Menu.NAV_BASE + Menu.Section.LOCAL)
	check(menu.rows.front().title == "体验内容", "Folder is available before the device replies")
	await settle()
	# Debug builds list the media library right after the experience content (2026-12-04).
	var order: Array = menu.rows.map(func(row): return "library" if row.has("local_library_open") else row.container.id)
	check(order == [Menu.Experience.FOLDER, "library", "/storage/emulated/0", "/storage/1234-5678"], "Experience, internal storage and USB retain their order")
	check(menu.rows.front().experience_guide and not FileAccess.file_exists(progress), "Viewing the root alone does not acknowledge the guide")
	var opens: Array = []
	menu.chosen.connect(func(uri, title): opens.append([uri, title]))
	var reads := platform.calls.size()
	menu._activate(Menu.ROW_BASE)
	var saved := ConfigFile.new()
	check(saved.load(progress) == OK and saved.get_value("library", "experience_seen_version", -1) == Menu.Experience.GUIDE_VERSION, "Opening persists the guide revision before media selection")
	check(opens.is_empty() and platform.calls.size() == reads and not menu._local_grant_needed(), "Opening offline requests neither playback nor shared storage")
	check(not menu.file_actions.sortable() and not menu.file_actions.folder(), "The curated folder is read-only")
	var books := {"zh": "tao-zh-hans.epub", "zh_Hant": "tao-zh-hant.epub", "en": "peter-rabbit-en.epub", "ja": "yamanashi-ja.epub"}
	var model_titles := {"zh": "星灯小鸮", "zh_Hant": "星燈小鴞", "en": "Star-Lantern Owl", "ja": "星灯りのフクロウ"}
	var splat_titles := {"zh": "白熊百货", "zh_Hant": "白熊百貨", "en": "White Bear Store", "ja": "白熊百貨店"}
	var mannequin_titles := {"zh": "画室木偶", "zh_Hant": "畫室木偶", "en": "Studio Mannequin", "ja": "アトリエの木製人形"}
	var video_uri: String = menu.rows.front().uri
	var model_uri := ""
	var splat_uri := ""
	for language in books:
		I18n.use(language); menu.refresh()
		check(menu.rows.map(func(row): return row.kind) == ["video", "video", "image", "image", "book", "scene", "scene", "scene"], "Catalog order for " + language)
		check(menu.rows[4].uri.ends_with(books[language]) and menu._header_title().contains(menu.experience.title(language)), "Localized book and breadcrumb for " + language)
		var model_row: Dictionary = menu.rows[5]
		var splat_row: Dictionary = menu.rows.back()
		var mannequin: Dictionary = menu.rows[6]
		check(mannequin.title == mannequin_titles[language] and mannequin.uri.ends_with("/studio-mannequin.glb"), "Localized articulated figure for " + language)
		if splat_uri.is_empty(): splat_uri = str(splat_row.uri)
		check(splat_row.title == splat_titles[language] and splat_row.uri == splat_uri and splat_row.uri.ends_with("white-bear-store.spz"), "Localized splat title and shared SPZ for " + language)
		if model_uri.is_empty(): model_uri = str(model_row.uri)
		check(model_row.title == model_titles[language] and model_row.uri == model_uri and model_row.uri.ends_with("star-lantern-owl.glb"), "Localized 3D model title and shared GLB for " + language)
		check(menu.rows.front().uri == video_uri and menu.experience.entries(language, false).size() == 7, "Common media identity and retail reader switch for " + language)
		for row in menu.rows:
			var path: String = row.uri.trim_prefix("file://").uri_decode()
			if OS.get_name() == "Windows": path = path.trim_prefix("/")
			check(FileAccess.file_exists(path) and menu._picture(row) != null and row.enabled, "Readable file and cover for " + str(row.title))
	check(menu.video_queue().size() == 2 and menu.image_queue().size() == 2, "Normal video and photo queues include both samples")
	check(menu.image_queue().all(func(entry): return menu.Experience.owns(entry.uri)) and not menu.Experience.owns("file:///Pictures/builtin_experience/demo.jpg"),
		"Only the private experience files receive the temporary depth preference")
	var model_opens: Array = []
	menu.model_file_chosen.connect(func(uri, title, bytes): model_opens.append([uri, title, bytes]))
	I18n.use("zh"); menu.refresh()
	menu._activate(Menu.FILTER_BASE + Menu.MODEL_FILTER)
	check(menu.media_filter == Menu.MODEL_FILTER and menu.rows.size() == 3 and menu.rows.all(func(row): return row.kind == "scene"), "Model filter isolates the bundled 3D models inside experience")
	menu._choose(menu.rows.front())
	check(model_opens.size() == 1 and model_opens[0][0] == model_uri and model_opens[0][1] == "星灯小鸮" and int(model_opens[0][2]) > 0, "Selecting bundled model emits model_file_chosen with localized title")
	var PropsLibrary := preload("res://scripts/scene_import/scene_props_library.gd")
	var SceneLibrary := preload("res://scripts/scene_import/scene_import_library.gd")
	var SceneryMenu := preload("res://scripts/scenery_menu.gd")
	var DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
	check(PropsLibrary.kind_of("星灯小鸮", model_uri) == "model" and SceneLibrary.supported("星灯小鸮", model_uri), "Localized model title resolves extension from URI for viewer, decor and scene import")
	menu._choose(menu.rows.back())
	check(model_opens.size() == 2 and model_opens[1][0] == splat_uri and model_opens[1][1] == "白熊百货" and int(model_opens[1][2]) > 0, "Selecting bundled splat emits model_file_chosen with localized title")
	check(PropsLibrary.kind_of("白熊百货", splat_uri) == "gaussian" and PropsLibrary.viewable("白熊百货", splat_uri), "Localized splat title resolves to the Gaussian viewer from its URI")
	menu._choose(menu.rows[1])
	check(model_opens.size() == 3 and model_opens.back()[1] == "画室木偶" and model_opens.back()[0].ends_with("/studio-mannequin.glb"), "Choosing the mannequin opens its shared GLB")
	if model_opens.size() == 3: await check_mannequin(model_opens.back())
	var smenu := SceneryMenu.new()
	var bg_lib := preload("res://scripts/background_library.gd").new()
	smenu.library = bg_lib
	smenu.scene_import = Node.new()
	smenu.state_provider = func(_mode: String) -> Dictionary:
		return {"selected": "wireframe", "choice": "wireframe", "catalog": {}, "scene_import": {"rows": [], "busy": false, "pending": ""},
			"scene_decor": {"available": true, "busy": false, "viewer": true, "rows": []}}
	root.add_child(bg_lib)
	root.add_child(smenu)
	smenu.visible = true
	smenu.ask_model({"uri": model_uri, "title": "星灯小鸮", "bytes": int(model_opens[0][2])})
	var enabled_targets := {}
	for btn in smenu._buttons: enabled_targets[int(btn.target)] = bool(btn.enabled)
	check(enabled_targets.get(DecorView.AS_VIEW, false) and enabled_targets.get(DecorView.AS_SCENE, false) and enabled_targets.get(DecorView.AS_PROP, false), "Model action modal enables View, Scene and Prop for localized experience GLB")
	smenu.scene_import.free()
	smenu.queue_free()
	bg_lib.queue_free()
	var props_lib := PropsLibrary.new()
	props_lib.directory = "user://test-exp-props-%d" % Time.get_ticks_usec()
	root.add_child(props_lib)
	var copied_ids: Array = []
	props_lib.added.connect(func(id, _fresh): copied_ids.append(id))
	check(props_lib.add(model_uri, "星灯小鸮", int(model_opens[0][2]), false), "Props library accepts localized experience GLB")
	for _i in 120:
		if not copied_ids.is_empty() or not props_lib.busy: break
		await process_frame
	check(copied_ids.size() == 1 and props_lib.error.is_empty() and props_lib.items[copied_ids[0]].title == "星灯小鸮", "Props library copies bundled GLB and keeps localized title")
	props_lib.remove(copied_ids)
	props_lib.queue_free()
	menu._activate(Menu.FILTER_BASE)
	platform.usb_connected = false
	platform.media_list.emit(0, JSON.stringify({"source": "local_storage", "state": "changed", "volumes": platform.storage_volumes()}))
	menu._pending[775] = "local"; menu._on_media_list(775, '{"state":"denied"}')
	await settle()
	check(menu.experience_open() and menu.status.is_empty() and menu.rows.size() == 8 and platform.calls.size() == reads, "USB removal and a late permission denial leave the catalog open")
	menu._activate(Menu.BACK); await settle()
	check(menu.rows.size() == 3 and not menu.rows.front().experience_guide and opens.is_empty(), "Leaving without selecting media suppresses the reminder")
	menu._activate(Menu.ROW_BASE)
	menu._activate(Menu.FILTER_BASE + 1)
	menu._choose(menu.rows.front())
	check(opens.size() == 1 and opens[0][0] == video_uri and menu.sample_guides(video_uri).get(video_uri) == ["depth"], "The experience folder introduces a sample's untried effect")
	check(menu.sample_guides("file:///sdcard/Movies/own.mp4").is_empty(), "The viewer's own files get no invitation")
	menu.show_playback_files(true)
	check(menu.experience_open() and menu.media_filter == 1 and menu.rows.size() == 2, "Playback return keeps the experience folder and video filter")
	menu._activate(Menu.FILTER_BASE + 2)
	menu._choose(menu.rows.back()); menu.show_playback_files(true)
	check(opens.back()[0].ends_with("greenhouse-after-rain.jpg") and menu.image_queue().size() == 2 and menu.media_filter == 2, "The photo viewer receives the chosen JPEG and its visible album")
	menu.set_compact(false)
	menu._activate(Menu.FILTER_BASE + Menu.BOOK_FILTER)
	menu._choose(menu.rows.front()); menu.toggle()
	check(menu.experience_open() and menu.media_filter == Menu.BOOK_FILTER and menu.rows.size() == 1 and opens.back()[0].ends_with(".epub"), "Closing a book restores the filtered full library")
	menu._go_back(); await settle()
	menu.experience_seen_version = Menu.Experience.GUIDE_VERSION - 1
	menu._activate(Menu.ROW_BASE)
	menu._activate(Menu.FILTER_BASE) # The book filter followed into the folder.
	var portrait: Dictionary = menu.rows[1]
	menu._choose(portrait)
	var guides: Dictionary = menu.sample_guides(portrait.uri)
	check(guides.size() == 4 and guides[portrait.uri] == ["alpha"], "Both videos and both photos have an invitation")
	check(guides.values().has(["alpha", "depth"]), "The portrait photo invites to passthrough and 3D")
	var controls := PlayerMenu.new()
	root.add_child(controls)
	controls.sample_guides = guides
	controls.sample_guide_used.connect(menu.sample_tried)
	controls._state = {"source_uri": portrait.uri}
	controls._sample_control(104, "alpha", Vector2.ZERO, 0.075, false, "", "Passthrough")
	check(not controls.inviting(), "An unavailable effect gets no invitation")
	controls._sample_control(112, "depth", Vector2(0.1, 0), 0.075, true, "", "2D to 3D")
	check(not controls.inviting(), "A control the sample does not introduce stays ordinary")
	controls._sample_control(104, "alpha", Vector2.ZERO, 0.075, true, "", "Passthrough")
	var invited: Dictionary = controls._buttons.back()
	check(controls.inviting() and invited.invite_plate.get_child(0).text == "Passthrough" and invited.invite_plate.visible, "An available effect shows its name without a hover")
	controls._update_highlights()
	var surface: ShaderMaterial = invited.node.material_override
	var outline: Variant = surface.get_shader_parameter("marker_outline")
	check(surface.get_shader_parameter("surface_color") == invited.base_color and (outline == null or outline.a == 0), "The invitation leaves the button's fill and outline alone")
	controls._consume_sample_control(11)
	check(controls.inviting(), "Another control does not end the invitation")
	controls._consume_sample_control(104)
	check(not controls.inviting() and menu.experience_tried == ["studio-portrait"] and menu.sample_guides(portrait.uri).size() == 3, "Using the effect ends its invitation for good")
	menu.section = Menu.Section.RECENT
	for tab in [0, 1]:
		menu.collections.home_tab = tab
		check(menu.sample_guides(video_uri).is_empty(), "Recents and favourites open the same untried file without guidance: %d" % tab)
	controls._clear_layout()
	for on in ["depth_requested", "alpha_requested", "portrait_requested"]:
		controls._clear_layout()
		controls._state = {"source_uri": guides.find_key(["alpha", "depth"]), on: true}
		controls._sample_control(112, "depth", Vector2(0.1, 0), 0.075, true, "", "2D to 3D")
		check(not controls.inviting(), "3D is not introduced while %s" % on)
		controls._sample_control(104, "alpha", Vector2.ZERO, 0.075, true, "", "Passthrough")
		check(controls.inviting() == (on == "depth_requested"), "A photo that opened in 3D still introduces its passthrough: %s" % on)
	var reopened := Menu.new()
	reopened.bind_experience_guide(saved, progress)
	reopened.section = Menu.Section.LOCAL; reopened._rebuild_rows()
	check(not reopened.rows.front().experience_guide, "Restart and language change preserve the acknowledged revision")
	check(saved.get_value("library", "experience_tried", []) == ["studio-portrait"] or menu.experience_tried == ["studio-portrait"], "The tried sample is remembered")
	reopened.image_picker_mode = true; reopened._rebuild_rows()
	check(reopened.rows.is_empty(), "The normal image file picker retains its storage-only root")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(progress))
	reopened.free(); controls.queue_free(); menu.queue_free(); await settle(); platform.free()
	for message in failures: push_error(message)
	print("Built-in experience: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

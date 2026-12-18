extends SceneTree
const Photo := preload("res://scripts/photo_display.gd")
const Rotation := preload("res://scripts/screen_rotation_control.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var output:=ProjectSettings.globalize_path("res://../../build/output/photo-orientation/preview")
var view: SubViewport
var count:=0
var failures: Array[String]=[]

func _initialize() -> void: run.call_deferred()
func capture(name: String) -> void:
	await process_frame
	for frame in 3: await RenderingServer.frame_post_draw
	var pixels:=view.get_texture().get_image()
	if pixels.save_png(output.path_join(name+".png"))!=OK: failures.append("Could not save "+name)
	count+=1

func capture_upright_row(camera: Camera3D, menu: Node3D, button: Dictionary) -> void:
	var row: Rect2 = button.rect
	var top_left := camera.unproject_position(menu.to_global(Vector3(menu.PHOTO_LABEL_X - 0.014, row.end.y + 0.004, 0)))
	var bottom_right := camera.unproject_position(menu.to_global(Vector3(row.end.x + 0.014, row.position.y - 0.004, 0)))
	var outline := ReferenceRect.new()
	outline.editor_only = false
	outline.border_width = 3
	outline.border_color = Color("#ff6262")
	outline.position = top_left
	outline.size = bottom_right - top_left
	view.add_child(outline)
	await capture("upright-photo-zh")
	outline.free()

func check_folded_headers(menu: Node3D, language: String) -> void:
	var browsing_options := PackedStringArray([I18n.t("Image transition"), I18n.t("Autoplay interval"), I18n.t("Adjacent cache")])
	for group in Menu.PHOTO_GROUPS:
		var target: int = group[0]
		if menu._expanded_photo_group == target: continue
		var button: Dictionary = menu._buttons.filter(func(b): return b.target == target)[0]
		var title: Label3D
		var preview: Label3D
		for child in button.node.get_children():
			if child is Label3D and not child.text.is_empty():
				if child.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT: title = child
				if child.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT: preview = child
		if not title or not preview:
			failures.append("Missing folded header text: %s/%s" % [language, group[1]])
			continue
		var title_box: Rect2 = menu._caption_box(title, 1.0)
		var preview_box: Rect2 = menu._caption_box(preview, 1.0)
		if title_box.end.x >= preview_box.position.x or preview_box.end.x >= button.rect.size.x / 2:
			failures.append("Folded header text overlaps or overflows: %s/%s" % [language, group[1]])
		if target == Menu.PHOTO_BACKGROUND_GROUP and (title.text != I18n.t("Background") or not preview.text.contains(I18n.t("Set as background"))):
			failures.append("Background action missing from header: " + language)
		if target == Menu.PHOTO_BROWSE_GROUP and preview.text != " · ".join(browsing_options):
			failures.append("Browsing header should list all three options: " + language)
		var point: Vector3 = button.node.to_global(Vector3(preview_box.get_center().x, 0, 1))
		if menu.ray_hit(point, -menu.global_basis.z).get("target") != target:
			failures.append("Header preview should open its group: %s/%s" % [language, group[1]])

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view=SubViewport.new(); view.size=Vector2i(1440,1100); view.own_world_3d=true
	view.render_target_update_mode=SubViewport.UPDATE_ALWAYS; root.add_child(view)
	var camera:=Camera3D.new(); camera.position=Vector3(0,1.6,0); camera.fov=70; view.add_child(camera)
	var image:=Image.create(640,400,false,Image.FORMAT_RGBA8)
	for y in 400:
		for x in 640:
			var color:=Color(.08,.30,.38).lerp(Color(.13,.48,.54),y/400.0)
			if x%80<3 or y%80<3: color=Color(.65,.86,.90)
			if y<16: color=Color(.98,.55,.20)
			if x<16: color=Color(.23,.75,.45)
			image.set_pixel(x,y,color)
	var photo:=Photo.new(); view.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	photo.view_camera=camera; photo.local_uri="file:///rotation-preview.png"; photo._size=Vector2(640,400)
	photo._texture=ImageTexture.create_from_image(image); photo.material.set_shader_parameter("photo_texture",photo._texture)
	photo.set_flat_world_pose(Transform3D(Basis.IDENTITY,Vector3(0,1.6,-3)))
	photo._apply_geometry(); photo.set_screen_scale(.68); photo.panel.visible=true; photo.set_screen_curve(120.0)
	var rotation:=Rotation.new(); view.add_child(rotation)
	rotation.sync(photo,false); await capture("curve-0-idle")
	for angle in [0,90,180,270,45,132]:
		photo.set_screen_rotation(angle); rotation.sync(photo,true,angle in [45,132])
		await capture("curve-%d-hover"%angle)
	rotation.visible=false; photo.panel.visible=false
	var menu:=Menu.new(); view.add_child(menu); menu.set_process(false)
	var state: Dictionary={"has_image":true,"geometry":0,"count":12,"index":0,"ground_vertical":false,"screen_curve":0.0}
	menu.state_provider=func(): return state.duplicate()
	menu.position=Vector3(0,1.95,-1.9); menu.section=1; menu.visible=true
	view.size = Vector2i(1400, 1160)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.15
	camera.position.y = menu.position.y - 0.22
	for language in ["zh","zh_Hant","en","ja"]:
		for enabled in [false,true]:
			I18n.use(language); state.ground_vertical=enabled; menu.refresh()
			var button: Dictionary=menu._buttons.filter(func(b): return b.target==(Menu.PHOTO_GROUND_VERTICAL_ON if enabled else Menu.PHOTO_GROUND_VERTICAL_OFF))[0]
			var label:=button.node.get_child(0) as Label3D
			var width: float=menu.ui_font().get_string_size(label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,label.font_size).x*label.pixel_size
			if width>button.rect.size.x-.025: failures.append("Toggle label overflow "+language)
			var row: Rect2=button.rect
			var bounds: Vector2=menu._backdrop.mesh.size/2
			if row.position.y<menu._backdrop.position.y-bounds.y or row.end.y>menu._backdrop.position.y+bounds.y: failures.append("Toggle outside settings panel")
			await capture("settings-%s-%s"%[language,"on" if enabled else "off"])
			if language=="zh":
				if enabled: await capture_upright_row(camera, menu, button)
				menu.update_pointer("mouse",camera.global_position,(button.node.global_position-camera.global_position).normalized(),true)
				menu._hover["mouse"]=Menu.PHOTO_GROUND_VERTICAL_ON if enabled else Menu.PHOTO_GROUND_VERTICAL_OFF; menu._update_tooltip()
				await capture("tooltip-%s"%("on" if enabled else "off"))
				menu.cancel_pointer("mouse")
		check_folded_headers(menu, language)
		menu._activate(Menu.PHOTO_BROWSE_GROUP)
		await process_frame
		check_folded_headers(menu, language)
		if language == "zh": await capture("browsing-options-zh")
		menu._activate(Menu.PHOTO_PICTURE_GROUP)
	view.free()
	for failure in failures: push_error(failure)
	print("Photo orientation render: %d images, %d failures"%[count,failures.size()])
	quit(0 if failures.is_empty() else 1)

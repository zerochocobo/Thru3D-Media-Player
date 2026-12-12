extends SceneTree
## godot_console --path app/godot --xr-mode off --minimized --audio-driver Dummy
##   --script ../../tools/screen_styles/render_tv.gd -- --write
## Without --write, only the supersampled inspection views in build/ are generated.

const TV := preload("res://scripts/screen_style_tv.gd")
const SKY := preload("res://backgrounds/previews/belfast.jpg") # CC0, backgrounds/NOTICE.txt
const THUMBNAILS := "res://assets/screen_styles/"
const OUTPUT := "res://../../build/screen-style-tv/"
const ASPECT := 16.0 / 9.0
const BORDERS := ["round", "feather", "line", "neon"]

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var write := "--write" in OS.get_cmdline_user_args()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	if write: DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(THUMBNAILS))
	var view := SubViewport.new()
	view.size = Vector2i(1536,768)
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.add_child(camera)
	var model := TV.new()
	view.add_child(model)
	var screen := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(ASPECT,1)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = SKY
	quad.material = material
	screen.mesh = quad
	view.add_child(screen)
	for kind in ["plain"] + TV.TYPES:
		model.configure(kind, ASPECT, "feet")
		var mesh: Mesh = quad if kind == "plain" else model.get_node("Cabinet").mesh
		if kind != "plain": print("%s: %d triangles" % [kind, mesh.surface_get_array_index_len(0)/3])
		for angle in ["front","side","back"]:
			if kind == "plain" and angle != "front": continue
			var direction: Vector3 = {"front":Vector3(.11,.05,1),"side":Vector3(.79,.4,.82),"back":Vector3(-.36,.42,-1)}[angle]
			if kind == "plain": direction = Vector3.BACK
			var basis := Basis.looking_at(-direction)
			var bounds := Transform3D(basis.inverse(),Vector3.ZERO) * mesh.get_aabb()
			camera.transform = Transform3D(basis, basis * (bounds.get_center() + Vector3.BACK * 4))
			camera.size = maxf(bounds.size.y,bounds.size.x*.5) * 1.085
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var image := view.get_texture().get_image()
			if image == null or image.get_used_rect().size.x < 384:
				push_error("Empty render: " + kind)
				quit(1)
				return
			if image.save_png(OUTPUT + kind + "_" + angle + ".png") != OK:
				quit(1)
				return
			if angle == "front":
				image.resize(384,192,Image.INTERPOLATE_LANCZOS)
				var path := THUMBNAILS if write else OUTPUT
				if image.save_png(path + kind + ".png") != OK:
					quit(1)
					return
				if kind == "plain":
					for style in BORDERS:
						if _border(image,style).save_png(path + style + ".png") != OK:
							quit(1)
							return
	print("TV and border previews rendered")
	quit()

## Bake the signed-distance masks once. Neither the renderer nor the headset has
## to download and process a UI texture pixel-by-pixel when opening the menu.
func _border(plain: Image, kind: String) -> Image:
	var image := Image.create_from_data(plain.get_width(),plain.get_height(),false,plain.get_format(),plain.get_data())
	image.convert(Image.FORMAT_RGBA8)
	var bounds := image.get_used_rect()
	var half := Vector2(bounds.size)*.5
	var middle := Vector2(bounds.position) + half
	var radius := half.y*.35 if kind == "round" else 0.0
	var ink := Color("63f5ff") if kind == "neon" else Color.WHITE
	for y in image.get_height():
		for x in image.get_width():
			var p := (Vector2(x+.5,y+.5) - middle).abs() - half + Vector2.ONE*radius
			var d := p.max(Vector2.ZERO).length() + minf(maxf(p.x,p.y),0.0) - radius
			if kind in ["round","feather"]:
				var pixel := image.get_pixel(x,y)
				pixel.a *= 1.0-smoothstep(-half.y*.5 if kind == "feather" else -1.0,0.0,d)
				image.set_pixel(x,y,pixel)
			elif d >= -5:
				var alpha := 1.0-smoothstep(0,1,d)
				if kind == "neon":
					alpha = exp(-maxf(d,0.0)*.13) * (1.0-smoothstep(0,bounds.position.y,d))
				image.set_pixel(x,y,Color(ink,alpha))
	return image

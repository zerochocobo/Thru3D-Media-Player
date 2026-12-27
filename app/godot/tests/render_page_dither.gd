extends SceneTree
## Compiles the page, video, photo and menu shaders with an ordinary texture and checks that dark greys
## reach an 8-bit target as their decoded values, and pass unchanged on other headsets. Needs a graphics driver: --rendering-method gl_compatibility
## --xr-mode off (not --headless).
const LEVELS := 33
const CELL := 24
var ok := true

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	var source := Image.create(256, 1, false, Image.FORMAT_RGB8)
	for i in 256: source.set_pixel(i, 0, Color8(i, i, i))
	var viewport := SubViewport.new()
	viewport.size = Vector2i(256 * CELL, CELL)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.transparent_bg = true # RGBA8 like the headset; opaque viewports are 10-bit and read back floored.
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.0
	viewport.add_child(camera)
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	quad.mesh.size = Vector2(256, 1)
	quad.position.z = -1
	viewport.add_child(quad)
	var wide := Image.create(256 * CELL, CELL, false, Image.FORMAT_RGB8) # One texel per pixel: no blur between greys.
	for i in 256: wide.fill_rect(Rect2i(i * CELL, 0, CELL, CELL), Color8(i, i, i))
	var picture := {"source_size": Vector2(wide.get_size()), "plain_fast_path": true, "alpha_enabled": false, "surface_size": Vector2(256, 1),
		"corner_radius": 0.0, "has_picture": true, "portal_size": Vector2(256, 1)}
	for entry in [["web_browser_page", "page"], ["airplay_mirror", "video_texture"], ["video_rvm_pair", "color_texture"],
			["video_rvm_pair_oes", "color_texture"], ["photo", "photo_texture"], ["panorama_tile", "tile_texture"], ["menu_thumbnail", "picture"]]:
		var shader := Shader.new()
		shader.code = load("res://shaders/%s.gdshader" % entry[0]).code.replace("samplerExternalOES " + entry[1], "sampler2D " + entry[1] + " : filter_nearest")
		var material := ShaderMaterial.new()
		material.shader = shader
		for key in picture: material.set_shader_parameter(key, picture[key])
		var page: bool = entry[0] in ["web_browser_page", "airplay_mirror"]
		material.set_shader_parameter(entry[1], ImageTexture.create_from_image(source if page else wide))
		quad.material_override = material
		var untouched := await _levels(viewport, material, false, false, 1.0)
		for i in 256: _check(absf(untouched[i] - _engine(i / 255.0) * 255.0) <= 0.55, "%s keeps grey %d on other headsets: %.2f" % [entry[0], i, untouched[i]])
		var counts := []
		# Menus follow the decode without the shadow lift.
		for mode in [[false, 1.0], [true, 1.0], [true, 1.0 if entry[0] == "menu_thumbnail" else 0.65]]:
			var got := await _levels(viewport, material, true, mode[0], mode[1])
			var distinct := 1
			for i in 256:
				var wanted := _decoded(i, mode[1])
				# Half a step of rounding plus the fit's tenth; noise clipped at zero lifts the first few levels by up to 1/8.
				_check(absf(got[i] - wanted) <= (0.2 if mode[0] else 0.6), "%s %s grey %d: %.2f, wanted %.2f" % [entry[0], mode, i, got[i], wanted])
				if i > 0 and i < LEVELS and got[i] > got[i - 1] + 0.01: distinct += 1
			counts.append(distinct)
		print("%s: distinct levels among greys 0-32: plain %d, dithered %d, dithered and lifted %d" % ([entry[0]] + counts))
		_check(counts[1] >= counts[0] * 4 and counts[2] >= 30, "Dark greys still merge")
	# The screen extension shows strips that are already decoded: a second pass through the engine.
	for name in ["screen_extension", "screen_radial"]:
		var material := ShaderMaterial.new()
		material.shader = load("res://shaders/%s.gdshader" % name)
		material.set_shader_parameter("half_size", Vector2(2, 2))
		quad.material_override = material
		for grey in [0, 10, 20, 30, 46, 90, 160, 255]:
			var strip := Image.create(8, 8, false, Image.FORMAT_RGBAF)
			var value := _decoded(grey, 1.0)
			strip.fill(Color(value / 255.0, value / 255.0, value / 255.0))
			material.set_shader_parameter("strips", ImageTexture.create_from_image(strip))
			for on in [false, true]:
				material.set_shader_parameter("display_decode", on)
				var got := (await _levels(viewport, material, false, false, 1.0))[100] as float
				var wanted := value if on else _engine(value / 255.0) * 255.0
				_check(absf(got - wanted) <= 0.6, "%s %s grey %d: %.2f, wanted %.2f" % [name, on, grey, got, wanted])
	RenderingServer.global_shader_parameter_set("qiyu_menu_decode", 0)
	print("Page dark levels: %s" % ("passed" if ok else "FAILED"))
	quit(0 if ok else 1)

func _check(passed: bool, what: String) -> void:
	if passed: return
	ok = false
	print("FAIL " + what)

func _decoded(grey: int, gamma: float) -> float:
	return Color(pow(grey / 255.0, gamma), 0, 0).srgb_to_linear().r * 255.0

## Godot's own two curves, which other headsets' encoded pictures keep passing through unchanged.
func _engine(a: float) -> float:
	return maxf(1.055 * pow(a * (a * (a * 0.305306011 + 0.682171111) + 0.012522878), 0.416666667) - 0.055, 0.0)

## Average brightness of each grey, 0..255, clear of the cell edges (a menu plate has a bevel there).
func _levels(viewport: SubViewport, material: ShaderMaterial, decode: bool, dither: bool, gamma: float) -> Array:
	if not material.shader.resource_path.contains("screen_"):
		for key in ["decode_srgb", "display_decode"]: material.set_shader_parameter(key, decode)
		for key in ["decode_dither", "display_dither"]: material.set_shader_parameter(key, dither)
		for key in ["decode_gamma", "display_gamma"]: material.set_shader_parameter(key, gamma)
		RenderingServer.global_shader_parameter_set("qiyu_menu_decode", (2 if dither else 1) if decode else 0)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.convert(Image.FORMAT_R8)
	var bytes := image.get_data()
	var means := []
	for i in 256:
		var sum := 0
		for y in range(4, CELL - 4): for x in range(4, CELL - 4): sum += bytes[y * viewport.size.x + i * CELL + x]
		means.append(float(sum) / ((CELL - 8) * (CELL - 8)))
	return means

extends RefCounted
## Beach materials built to share generated shaders. Godot makes one shader per distinct set of
## material features and, the first time it draws one, compiles five GL programs for it: about
## 0.7 s per lit shader on PICO 4 (2026-12-05), spent behind the first-use veil. Crabs, snacks, the
## screen's frame and the shells used four lit feature sets; they now use one. A mesh without vertex
## colours reads white, and a white texture multiplies by one, so neither changes what is drawn.

static var _white: Texture2D

## Opaque lit surface: vertex colours as albedo, both faces (the shells' set).
static func lit(color: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color; material.roughness = roughness
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material

## Unshaded additive glow, both faces, always textured (white when the glow has no texture).
static func additive(color: Color, texture: Texture2D = null) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = color
	material.albedo_texture = texture if texture else white()
	return material

## Camera-facing additive halo: the jetty lamp's and the string lights' (which colour by vertex).
static func halo(color: Color, texture: Texture2D) -> StandardMaterial3D:
	var material := additive(color, texture)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.vertex_color_use_as_albedo = true
	return material

static func white() -> Texture2D:
	if _white == null:
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(image)
	return _white

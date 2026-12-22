extends SceneTree
## The page, its aperture and the Android producer must agree about what "screen" means.
const Surface := preload("res://scripts/web_browser_surface.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const Page := preload("res://scripts/web_browser_page.gd")

class Menu extends Node:
	var picture_failed := false
	var quality := false
	func page_input_blocked() -> bool: return false
	func picture_enhanced() -> bool: return quality and not picture_failed

var checks := 0
var failures := 0
func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		push_error(reason)
		failures += 1

func _initialize() -> void:
	var menu := Menu.new()
	var surface := Surface.new()
	var page := Layer.new()
	surface.layer = page
	surface.hole = MeshInstance3D.new()
	surface.add_child(surface.hole)
	var mat := ShaderMaterial.new()
	mat.shader = Surface.HOLE
	surface._hole_material = mat
	surface.hole.material_override = mat
	var size := Vector2(1.6, 1.0)
	var edge := Vector2(.03, .04)
	var params := Vector4(1.6, 1.0, .03, .04)
	check(not surface._processed_2d(menu, false), "Default page still goes straight to OpenXR")
	surface.set_screen_style(edge, false)
	surface._apply_screen_style(size)
	check(mat.get_shader_parameter("screen_edge") == params and page.screen_edge == Vector4.ZERO,
		"Scenery dissolves the projection's hole, leaving the native page opaque")
	surface.set_scene_overlay(true)
	check("depth_test_disabled" in mat.shader.code and mat.get_shader_parameter("screen_edge") == params,
		"Cinema keeps the native aperture's feathering above scenery")
	surface.set_scene_overlay(false)
	check(mat.shader == Surface.HOLE, "The ordinary aperture returns outside the cinema")
	check(not surface._processed_2d(menu, false), "Scenery alone needs no Android pass")
	surface._shape_hole(size, {"mode":"horizontal", "radius":2.0})
	check(surface.hole.mesh is ArrayMesh and surface.hole.material_override == mat,
		"Curved pages keep their aperture material")
	surface.set_screen_style(edge, true)
	surface._apply_screen_style(size)
	check(page.screen_edge == params and mat.get_shader_parameter("screen_edge") == Vector4.ZERO,
		"Passthrough masks the source rather than multiplying the hole twice")
	check(surface._processed_2d(menu, false) and not surface._processed_2d(menu, true),
		"Passthrough uses 2D processing only without a stereo producer")
	menu.picture_failed = true
	check(not surface._processed_2d(menu, false), "A failed thread falls back to the direct page")
	menu.picture_failed = false
	page.pixels = Vector2i(2400, 1500)
	var values := page._edge_values(params, Rect2i(300, 375, 1200, 750))
	check(values == PackedFloat32Array([1.6, 1, .03, .04, .125, .25, .5, .5]),
		"The mask follows the displayed region, in top-left producer UV")
	check(surface.screen_halo(.704).is_empty(), "A direct unmasked page has no light overlay")
	for stereo in [false, true]:
		page.quality = not stereo
		page.stereo = stereo
		check(surface.screen_halo(.704) == {"edge":edge, "overlay":true, "strength":1.0}, "A processed page uses the native overlay")
		var joined := page._edge_values(params, Rect2i(300, 375, 1200, 750))
		check(joined.slice(0, 8) == values and joined.size() == 9 and is_equal_approx(joined[8], .704),
			"Only the optional ninth value changes for the halo")
		surface.screen_halo(0.0)
		check(page._edge_values(params, Rect2i(300, 375, 1200, 750)) == values, "Disabling the light restores the original producer input")
		page.feather_strength = .45
		var partial := page._edge_values(params, Rect2i(300, 375, 1200, 750))
		check(partial.size()==10 and partial[8]==0 and is_equal_approx(partial[9],.45),"A partial feather is independent of halo brightness")
		page.feather_strength = 1.
	page.stereo = false
	page.pixels = Vector2i(3072, 960)
	check(page._edge_values(params, Rect2i(Vector2i.ZERO, page.pixels)).slice(4) == PackedFloat32Array([0, 0, 1, 1]),
		"Each side of a stereo pair is already cropped")
	surface.set_screen_style(Vector2.ZERO, true)
	surface._apply_screen_style(size)
	check(not surface._processed_2d(menu, false) and page.screen_edge == Vector4.ZERO,
		"Restoring the toolbar clears coverage and releases the extra pass")
	menu.quality = true
	check(surface._processed_2d(menu, false), "Picture enhancement stays independent")
	surface.layer = Page.new()
	var fallback := ShaderMaterial.new()
	fallback.shader = Page.SHADER
	surface.hole.material_override = fallback
	surface.set_screen_style(edge, true)
	surface._apply_screen_style(Vector2(1, 2))
	check(surface.screen_halo(.704) == {"edge":edge, "overlay":false, "strength":1.0}, "Draw behind a portrait eye-buffer page")
	check(fallback.get_shader_parameter("screen_edge") == Vector4(1, 2, .03, .04),
		"The eye-buffer fallback uses the same physical widths in portrait")
	surface.set_screen_style(edge, false)
	surface._apply_screen_style(size)
	check(fallback.get_shader_parameter("screen_edge") == params, "Reshaping updates the same page")
	fallback.set_shader_parameter("crop", Vector4(.1, .2, .7, .6))
	surface.set_scene_overlay(true)
	check(surface.hole.material_override == fallback and "depth_test_disabled" in fallback.shader.code
		and fallback.get_shader_parameter("screen_edge") == params and fallback.get_shader_parameter("crop") == Vector4(.1, .2, .7, .6),
		"The eye-buffer page retains its live material, crop and screen mask in the hall")
	surface.set_scene_overlay(false)
	check(fallback.shader == Page.SHADER, "Eye-buffer pages recover normal depth on leaving the hall")
	Page.over_scene = true
	surface.set_scene_overlay(false)
	check("depth_test_disabled" in fallback.shader.code, "Runtime-wide eye-buffer overlays survive leaving the hall")
	Page.over_scene = false
	surface.layer = null
	surface.free()
	menu.free()
	print("Browser screen style: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)

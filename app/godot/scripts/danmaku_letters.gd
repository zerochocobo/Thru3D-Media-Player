extends Node3D
## Draws all comments together. Each character is one instance of a square, characters on the same page of
## the font's atlas share a draw, and a small table says where every comment stands. Four hundred comments
## with a Label3D each were over a thousand draws and four hundred transforms to pass on every frame: even
## the fastest headset fell from 72 pictures a second to 55.

const COMMENTS := 1023 # one more place in the table stays empty: characters no longer used point there
const ROOM := 1024 # characters in one draw
const SHADER := """shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_back, shadows_disabled;
uniform sampler2D page : source_color, filter_linear, repeat_disable;
// A column for each comment: angle, height, distance and size, then the colours of its text and outline.
uniform sampler2D table : filter_nearest, repeat_disable;
uniform int ink_row = 1;
uniform float pixel = 0.002;
uniform float alpha = 1.0;
varying vec2 at;
varying flat vec3 ink;
void vertex() {
	int comment = int(INSTANCE_CUSTOM.z + 0.5);
	vec4 place = texelFetch(table, ivec2(comment, 0), 0);
	vec2 point = (INSTANCE_CUSTOM.xy + vec2(UV.x, -UV.y) * COLOR.zw) * pixel * place.w;
	float across = sin(place.x);
	float ahead = cos(place.x);
	VERTEX = vec3(across * place.z + ahead * point.x, place.y + point.y, across * point.x - ahead * place.z);
	at = (COLOR.xy + UV * COLOR.zw) / vec2(textureSize(page, 0));
	ink = texelFetch(table, ivec2(comment, ink_row), 0).rgb;
	if (!OUTPUT_IS_SRGB) ink = mix(pow((ink + 0.055) / 1.055, vec3(2.4)), ink / 12.92, lessThan(ink, vec3(0.04045)));
}
void fragment() {
	vec4 drawn = texture(page, at);
	ALBEDO = ink * drawn.rgb;
	ALPHA = drawn.a * alpha;
}"""

class Sheet:
	var letters := MultiMesh.new()
	var material := ShaderMaterial.new()
	var spare := PackedInt32Array()
	var used := 0

static var _shader: Shader
static var _square: ArrayMesh
var _pixel := 0.002
var _alpha := 1.0
var _pages := {} # texture of an atlas page → its sheets
var _glyphs := {} # font → character and outline → sheets of its page, its rectangle there, its offset
var _slots: Array[Array] = [] # comment → sheet, character, sheet, character…
var _free := PackedInt32Array()
var _places := PackedVector4Array()
var _image := Image.create_empty(COMMENTS + 1, 3, false, Image.FORMAT_RGBAF)
var _table := ImageTexture.create_from_image(_image)
var _changed := false

func _init() -> void:
	_slots.resize(COMMENTS)
	_places.resize(COMMENTS)
	clear()

## Returns the comment's place in the table, or -1 when it is full. It shows nothing before [show_comment].
func add(lines: PackedStringArray, pitch: float, font: Font, font_size: int, outline: int, fill: Color, edge: Color) -> int:
	if _free.is_empty(): return -1
	var id := _free[-1]
	_free.resize(_free.size() - 1)
	_image.set_pixel(id, 1, fill)
	_image.set_pixel(id, 2, edge)
	_changed = true
	var server := TextServerManager.get_primary_interface()
	var slots := []
	for row in lines.size():
		var line := TextLine.new()
		line.add_string(lines[row], font, font_size)
		var pen := Vector2(-line.get_line_width() * 0.5,
			((lines.size() - 1) * 0.5 - row) * pitch + (line.get_line_descent() - line.get_line_ascent()) * 0.5)
		for glyph: Dictionary in server.shaped_text_get_glyphs(line.get_rid()):
			if glyph.font_rid.is_valid() and glyph.index != 0:
				for size in [outline, 0]:
					var drawn := _drawn(server, glyph.font_rid, font_size, size, glyph.index)
					if drawn.is_empty(): continue
					var sheet := _sheet(drawn[0], drawn[1], size > 0)
					var slot := sheet.used
					if sheet.spare.is_empty():
						sheet.used += 1
						sheet.letters.visible_instance_count = sheet.used
						sheet.letters.set_instance_transform(slot, Transform3D.IDENTITY)
					else:
						slot = sheet.spare[-1]
						sheet.spare.resize(sheet.spare.size() - 1)
					var corner: Vector2 = pen + Vector2(glyph.offset.x + drawn[3].x, -glyph.offset.y - drawn[3].y)
					sheet.letters.set_instance_color(slot, drawn[2])
					sheet.letters.set_instance_custom_data(slot, Color(corner.x, corner.y, id, 0))
					slots.append(sheet)
					slots.append(slot)
			pen.x += glyph.advance
	_slots[id] = slots
	return id

func place(id: int, angle: float, height: float, distance: float, size: float, shown: bool) -> void:
	_places[id] = Vector4(angle, height, distance, size)
	show_comment(id, shown)

func show_comment(id: int, shown: bool) -> void:
	var at := _places[id]
	_image.set_pixel(id, 0, Color(at.x, at.y, at.z, at.w if shown else 0.0))
	_changed = true

func remove(id: int) -> void:
	show_comment(id, false)
	var slots := _slots[id]
	for index in range(0, slots.size(), 2):
		var sheet: Sheet = slots[index]
		sheet.letters.set_instance_custom_data(slots[index + 1], Color(0, 0, COMMENTS, 0))
		sheet.spare.append(slots[index + 1])
	_slots[id] = []
	_free.append(id)

func clear() -> void:
	_free = PackedInt32Array(range(COMMENTS - 1, -1, -1))
	for sheets: Array in _pages.values():
		for sheet: Sheet in sheets:
			sheet.spare.clear()
			sheet.used = 0
			sheet.letters.visible_instance_count = 0
	_image.fill(Color(0, 0, 0, 0))
	_changed = true

## Before the font or its size changes: the pages go with the old one.
func forget(pixel: float) -> void:
	clear()
	_pixel = pixel
	_pages.clear()
	_glyphs.clear()
	for child in get_children():
		remove_child(child)
		child.queue_free()

func fade(alpha: float) -> void:
	_alpha = alpha
	for sheets: Array in _pages.values():
		for sheet: Sheet in sheets: sheet.material.set_shader_parameter("alpha", alpha)

## Sends what changed since the last frame, once.
func flush() -> void:
	if _changed: _table.update(_image)
	_changed = false

func _drawn(server: TextServer, font: RID, font_size: int, outline: int, index: int) -> Array:
	var known: Dictionary = _glyphs.get_or_add(font, {})
	var key := index * 2 + int(outline > 0)
	if known.has(key): return known[key]
	var size := Vector2i(font_size, outline)
	var page := server.font_get_glyph_texture_rid(font, size, index)
	var rect := server.font_get_glyph_uv_rect(font, size, index)
	known[key] = [_pages.get_or_add(page, []), page, Color(rect.position.x, rect.position.y, rect.size.x, rect.size.y),
		server.font_get_glyph_offset(font, size, index)] if page.is_valid() and rect.has_area() else []
	return known[key]

func _sheet(sheets: Array, page: RID, outline: bool) -> Sheet:
	for sheet: Sheet in sheets:
		if sheet.used < ROOM or not sheet.spare.is_empty(): return sheet
	if not _shader:
		_shader = Shader.new()
		_shader.code = SHADER
		var corners := []
		corners.resize(Mesh.ARRAY_MAX)
		corners[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3(1, -1, 0), Vector3.DOWN])
		corners[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
		corners[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
		_square = ArrayMesh.new()
		_square.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, corners)
	var sheet := Sheet.new()
	sheet.material.shader = _shader
	sheet.material.render_priority = -3 if outline else -2
	for value: Array in [["page", page], ["table", _table], ["ink_row", 2 if outline else 1], ["pixel", _pixel], ["alpha", _alpha]]:
		sheet.material.set_shader_parameter(value[0], value[1])
	sheet.letters.transform_format = MultiMesh.TRANSFORM_3D
	sheet.letters.use_colors = true
	sheet.letters.use_custom_data = true
	sheet.letters.mesh = _square
	# The shader places every character, so the bounds of the squares mean nothing.
	var bounds := AABB(Vector3.ONE * -10000.0, Vector3.ONE * 20000.0)
	sheet.letters.custom_aabb = bounds
	sheet.letters.instance_count = ROOM
	sheet.letters.visible_instance_count = 0
	var node := MultiMeshInstance3D.new()
	node.multimesh = sheet.letters
	node.material_override = sheet.material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = bounds
	add_child(node)
	sheets.append(sheet)
	return sheet

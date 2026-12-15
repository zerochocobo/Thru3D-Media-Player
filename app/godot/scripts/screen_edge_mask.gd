extends RefCounted
## Screen coverage for opaque OpenXR surfaces above passthrough. The same signed
## distance is evaluated by screen_edge.gdshaderinc for the projection layer.
const SIZE := 512
## Keep a finite transition at maximum brightness, even on a coarse mask.
const MAX_HALO_ALPHA := 0.96

## Surface dimensions, corner radius and inward feather, in short-side units.
static func parameters(aspect: float, edge: Vector2) -> Vector4:
	if edge == Vector2.ZERO or not edge.is_finite() or not is_finite(aspect) or aspect <= 0.0:
		return Vector4.ZERO
	return Vector4(maxf(1.0, aspect), maxf(1.0, 1.0 / aspect), clampf(edge.x, 0.0, 0.5), clampf(edge.y, 0.0, 0.5))

## The compositor multiplies the video by destination alpha. RGB is unused.
## Fill the straight strips at once, calculate only one corner and reflect it.
static func create(aspect: float, edge: Vector2, halo_alpha := 0.0, strength := 1.0) -> Image:
	halo_alpha = clampf(halo_alpha, 0.0, MAX_HALO_ALPHA)
	var p := parameters(aspect, edge)
	var image := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	if p == Vector4.ZERO:
		image.fill(Color.BLACK)
		return image
	const HALF := SIZE / 2
	var tile := Image.create_empty(HALF, HALF, false, Image.FORMAT_RGBA8)
	tile.fill(Color.BLACK)
	var extent := maxf(p.z, p.w)
	var nx := mini(HALF, ceili(extent * SIZE / p.x))
	var ny := mini(HALF, ceili(extent * SIZE / p.y))
	for x in nx:
		var dx := (x + 0.5) * p.x / SIZE
		if dx < p.w and ny < HALF:
			tile.fill_rect(Rect2i(x, ny, 1, HALF - ny), Color(0, 0, 0, _feather(dx, p.w, halo_alpha, strength)))
		for y in ny:
			var dy := (y + 0.5) * p.y / SIZE
			var d := minf(dx, dy)
			var corner := Vector2(p.z - dx, p.z - dy)
			if maxf(dx, dy) < p.z: d = p.z - corner.length()
			# Approximate fwidth at the arc using the local normal in mask texels.
			var coverage := 1.0
			if p.w <= 0.0 and maxf(dx, dy) < p.z:
				var pixel := corner.normalized().dot(Vector2(p.x, p.y)) / SIZE
				coverage = clampf(d / pixel + 0.5, 0.0, 1.0)
			if p.w > 0.0: coverage = _feather(d, p.w, halo_alpha, strength)
			tile.set_pixel(x, y, Color(0, 0, 0, coverage))
	for y in ny:
		var dy := (y + 0.5) * p.y / SIZE
		if dy < p.w and nx < HALF:
			tile.fill_rect(Rect2i(nx, y, HALF - nx, 1), Color(0, 0, 0, _feather(dy, p.w, halo_alpha, strength)))
	var rect := Rect2i(0, 0, HALF, HALF)
	image.blit_rect(tile, rect, Vector2i.ZERO)
	tile.flip_x()
	image.blit_rect(tile, rect, Vector2i(HALF, 0))
	tile.flip_y()
	image.blit_rect(tile, rect, Vector2i(HALF, HALF))
	tile.flip_x()
	image.blit_rect(tile, rect, Vector2i(0, HALF))
	return image

## The projection adds the halo over the native movie with alpha (1-c) * A.
## Undo that attenuation once so the final movie weight is still c.
static func _feather(distance: float, width: float, halo_alpha: float, strength := 1.0) -> float:
	var soft := smoothstep(0.0, width, distance)
	var c := soft / maxf(soft + (1.0 - soft) * strength, 0.00001)
	return c / (1.0 - (1.0 - c) * halo_alpha)

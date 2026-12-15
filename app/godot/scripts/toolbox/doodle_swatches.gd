extends RefCounted
## Small, cached vector samples for the wrist. Each sample is one quad on the
## same capture plane as its caption, including translucent ink and glow.
const Ink := preload("res://scripts/toolbox/doodle_mesh.gd")
const STROKE := "M13 45 C40 -28 66 101 108 19"
const MARKS := {
	"straight": '<path d="M5 18L19 6"/><circle cx="4" cy="19" r="2"/><circle cx="20" cy="5" r="2"/>',
	"mirror": '<path d="M12 2V22M3 16L8 6V17ZM21 16L16 6V17Z"/>',
	"pick": '<path d="M4 17L14 7L17 10L7 20L3 21ZM12 5L19 12M15 7L19 3Q23 1 21 6L17 10"/>',
	"grip": '<path d="M7 21L2 13Q1 10 4 11L7 13V7Q7 4 10 5V10V5Q11 2 13 5V10V6Q14 4 16 6V11V8Q18 6 19 8V15L17 21Z"/>',
}
static var _cache := {}

static func texture(kind: String, ink: Color) -> Texture2D:
	var rgb := "#" + ink.to_html(false)
	var key := kind + rgb
	if _cache.has(key): return _cache[key]
	var mark := MARKS.has(kind)
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="288" height="144" viewBox="0 0 120 60">'
	if mark:
		svg = '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 24 24">'
	svg += '<g stroke-linecap="round" stroke-linejoin="round" fill="none">'
	if mark:
		svg += '<g stroke="%s" stroke-width="1.8">%s</g>' % [rgb, MARKS[kind]]
	else:
		svg += _sample(kind, rgb)
	var image := Image.new()
	if image.load_svg_from_string(svg + "</g></svg>") != OK: return null
	image.fix_alpha_edges()
	image.generate_mipmaps()
	_cache[key] = ImageTexture.create_from_image(image)
	return _cache[key]

static func _line(path: String, color: String, width: float, alpha := 1.) -> String:
	return '<path d="%s" stroke="%s" stroke-width="%s" stroke-opacity="%s"/>' % [path, color, width, alpha]

static func _sample(kind: String, rgb: String) -> String:
	var svg := ""
	match kind:
		"round":
			svg += _line(STROKE, "#080d23", 15, .5)
			svg += _line(STROKE, rgb, 13)
			svg += '<g transform="translate(0 -3)">' + _line(STROKE, "white", 3, .45) + '</g>'
		"neon":
			for width in [22, 16, 11]: svg += _line(STROKE, rgb, width, .22)
			svg += _line(STROKE, rgb, 8)
			svg += _line(STROKE, "white", 3.5)
		"ribbon":
			for i in Ink.BANDS.size():
				svg += '<g transform="translate(0 %d)">' % ((i - 2) * 5)
				svg += _line(STROKE, "#" + Ink.BANDS[i], 5.4) + "</g>"
		"stars":
			for star in [[15,37,9],[37,18,14],[62,36,19],[90,20,13],[106,40,7],[40,43,5]]:
				svg += '<g transform="translate(%d %d) scale(%s)">' % [star[0],star[1],star[2] * .1]
				svg += '<circle r="10" fill="#ffb431" fill-opacity=".16"/><path fill="#ffb431" d="M0 -10Q1 -1 10 0Q1 1 0 10Q-1 1 -10 0Q-1 -1 0 -10Z"/><circle r="2" fill="#fff5bf"/></g>'
		"lightning":
			var bolt := "M9 43L34 19L32 31L65 12L56 34L86 22L82 35L111 14"
			for width in [14, 9]: svg += _line(bolt, rgb, width, .25)
			svg += _line("M32 31L29 42L47 38L42 51M86 22L94 9L103 9M56 34L67 49L79 43", rgb, 2.4)
			svg += _line(bolt, rgb, 6)
			svg += _line(bolt, "white", 2)
		"butterflies":
			for pose in ["translate(29 32) rotate(-19) scale(.75)", "translate(81 28) rotate(19)"]:
				svg += '<g transform="%s">' % pose
				for side in [-1,1]:
					svg += '<g transform="scale(%d 1)">' % side
					svg += '<path d="M0 1C32 -44 37 -8 17 4C29 17 9 30 0 7Z" fill="%s" stroke="#221f42" stroke-width="4"/>' % rgb
					svg += '<path d="M2 5L17 4M2 4L18 -8M1 -6L6 -14" stroke="#221f42" stroke-width="2"/>'
					svg += '<circle cx="23" cy="-12" r="3" fill="#fff4ce"/><circle cx="20" cy="-5" r="2" fill="#fff4ce"/></g>'
				svg += '<ellipse cy="3" rx="3" ry="12" fill="#221f42"/></g>'
		"resize":
			svg += '<g stroke="%s" stroke-width="2" fill="none">' % rgb
			svg += '<g transform="translate(0 14) scale(1.5)">' + MARKS.grip + '</g>'
			svg += '<g transform="translate(120 14) scale(-1.5 1.5)">' + MARKS.grip + '</g>'
			svg += '<path d="M31 31H46M38 24L31 31L38 38M89 31H74M82 24L89 31L82 38M50 24L60 19L70 24V36L60 42L50 36ZM50 24L60 29L70 24M60 29V42"/></g>'
	return svg

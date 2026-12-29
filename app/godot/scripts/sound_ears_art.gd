extends RefCounted
## The pictures of the page for choosing ears: the listener from behind, sitting in front of a screen as the user
## does, so left, right, front and behind are where they really are; and an ear for each set. The shapes are made up,
## only to tell them apart; all four people have one colour, so that nobody chooses by the looks.
static var _textures := {}

## Drawn in this order the figure is read as seen from behind: the chair hides the body, the hair has one crown and
## no parting, and the ears show their backs without the folds.
const LISTENER := '<path d="M52 230C52 196 74 182 106 175C120 171 126 166 126 152H174C174 166 180 171 194 175C226 182 248 196 248 230Z" fill="#7fa0c2"/><path d="M126 134V160C126 172 136 176 150 176S174 172 174 160V134Z" fill="#dd9f78"/><path d="M104 86C92 76 78 82 78 100C78 117 88 131 98 128C104 126 107 118 107 110ZM196 86C208 76 222 82 222 100C222 117 212 131 202 128C196 126 193 118 193 110Z" fill="#f3c09b"/><path d="M99 91C96 98 96 112 100 120M201 91C204 98 204 112 200 120" fill="none" stroke="#d39a74" stroke-width="4" stroke-linecap="round"/><path d="M98 88C98 50 120 26 150 26S202 50 202 88C202 112 197 128 188 138C184 143 178 142 175 147C171 154 160 159 150 159S129 154 125 147C122 142 116 143 112 138C103 128 98 112 98 88Z" fill="#7a5645"/><path d="M154 52C140 50 127 60 121 79M154 52C147 68 143 86 142 106M154 52C166 54 176 63 180 80" fill="none" stroke="#9c7661" stroke-width="4" stroke-linecap="round"/><path d="M22 246V214Q22 202 34 202H46Q56 202 58 212V246ZM278 246V214Q278 202 266 202H254Q244 202 242 212V246Z" fill="#6d3a41"/><path d="M54 246V206Q54 184 78 184H222Q246 184 246 206V246Z" fill="#92505a"/><path d="M66 246V210Q66 196 82 196H218Q234 196 234 210V246" fill="none" stroke="#b0717a" stroke-width="3"/>'
## [width, height, slant] of the ear, how long its lobe hangs, its colour and that of its folds.
const EARS := {
	"standard": [1.0, 1.0, 0, 0, "#aeb8c4", "#7d8896"],
	"h11": [0.86, 1.06, -4, 5, "#e6b08a", "#b97c55"],
	"h12": [1.16, 0.95, 6, -3, "#e6b08a", "#b97c55"],
	"h13": [0.96, 0.88, -9, 1, "#e6b08a", "#b97c55"],
	"h14": [1.06, 1.08, 10, 8, "#e6b08a", "#b97c55"],
}

static func ear(whose: String) -> Texture2D:
	var look: Array = EARS[whose]; var lobe: int = look[3]
	return picture("ear:" + whose, Vector2i(96, 96), '<g transform="translate(48 48) rotate(%d) scale(%s %s) translate(-33 -41)"><path d="M34 5C18 5 7 17 8 34C9 46 13 52 16 60C18 %d 23 %d 32 %dC41 %d 43 66 45 59C48 50 58 44 58 28C58 13 48 5 34 5Z" fill="%s"/><path d="M17 36C15 21 23 13 34 13C45 13 50 20 49 29C48 39 40 42 38 50M26 35C25 27 30 22 36 23C42 24 43 30 39 34C35 38 29 38 29 45C29 52 25 55 21 51" fill="none" stroke="%s" stroke-width="4.5" stroke-linecap="round" stroke-linejoin="round"/></g>' % [look[2], look[0], look[1], 68 + lobe, 75 + lobe, 74 + lobe, 73 + lobe, look[4], look[5]])

static func listener() -> Texture2D: return picture("listener", Vector2i(300, 250), LISTENER, 2.0)
## White, to be tinted: the far or the near half of the ring round the listener.
static func ring(near: bool) -> Texture2D:
	return picture("ring:%s" % near, Vector2i(420, 280), '<path d="M10 140A200 130 0 0 %d 410 140" fill="none" stroke="white" stroke-width="5"/>' % (0 if near else 1))
## White, to be tinted: from the front round the left to behind.
static func astray() -> Texture2D:
	return picture("astray", Vector2i(420, 280), '<g fill="none" stroke="white" stroke-linecap="round" stroke-linejoin="round"><path d="M176 13A200 130 0 0 0 164 266" stroke-width="6" stroke-dasharray="4 14"/><path d="M146 246L170 267L138 276" stroke-width="6"/></g>')
static func dashes() -> Texture2D:
	return picture("dashes", Vector2i(64, 64), '<circle cx="32" cy="32" r="28" fill="none" stroke="white" stroke-width="5" stroke-dasharray="9 8.6" stroke-linecap="round"/>')
## White, to be tinted: the same on either side, so that it tells nothing about where a sound is.
static func waves() -> Texture2D:
	return picture("waves", Vector2i(300, 120), '<g fill="none" stroke="white" stroke-width="7" stroke-linecap="round"><path d="M52 36Q36 60 52 84M26 20Q0 60 26 100M248 36Q264 60 248 84M274 20Q300 60 274 100"/></g>')

static func picture(key: String, size: Vector2i, shapes: String, scale := 3.0) -> Texture2D:
	if not _textures.has(key):
		var image := Image.new()
		if image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">%s</svg>' % [size.x, size.y, size.x, size.y, shapes], scale) != OK: return null
		image.fix_alpha_edges(); image.generate_mipmaps()
		_textures[key] = ImageTexture.create_from_image(image)
	return _textures[key]

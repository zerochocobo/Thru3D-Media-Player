extends RefCounted
## Local illustrations for the connection guide. Rasterize once at menu resolution.
static var _textures := {}
const MONITOR := """
<rect x="24" y="20" width="194" height="132" rx="14" fill="#14233e" stroke="#9bc6fd" stroke-width="4"/>
<rect x="34" y="30" width="174" height="106" rx="6" fill="url(#sky)"/>
<circle cx="162" cy="65" r="15" fill="#ffeabd"/>
<path d="M34 119L88 62L132 106L161 87L208 120V136H34Z" fill="#6674ea"/>
<path d="M34 125L68 106L107 118L170 86L208 115V136H34Z" fill="#293f9c"/>
<path d="M34 136L77 121L122 126L208 109V136Z" fill="#153574"/>
<rect x="102" y="153" width="38" height="20" fill="#8cb2e6"/>
<rect x="80" y="171" width="82" height="7" rx="3" fill="#c4ddff"/>
<circle cx="121" cy="144" r="2" fill="#76f7d8"/>
"""
const VISOR := """
<path d="M44 90Q46 18 120 18Q196 18 196 90H177Q180 44 120 44Q60 44 63 90Z" fill="#92afd7"/>
<rect x="18" y="85" width="204" height="48" rx="12" fill="#87a4d4"/>
<path d="M30 90Q33 60 72 60H168Q207 60 210 90L208 139Q206 164 178 164H149C134 164 136 146 120 146C104 146 106 164 91 164H62Q34 164 32 139Z" fill="url(#shell)"/>
<path d="M41 98Q42 74 71 74H169Q198 74 199 98L197 130Q196 151 175 151H153C142 151 140 134 120 134C100 134 98 151 87 151H65Q44 151 43 130Z" fill="#16274e"/>
<path d="M46 107Q44 79 73 79H166Q187 79 193 93L49 128Z" fill="#213968"/>
<path d="M72 101V122M168 101V122" stroke="#71f4e4" stroke-width="8" stroke-linecap="round"/>
"""
const LINK := """
<path d="M245 99H313M405 99H473" stroke="#6da6de" stroke-width="5" stroke-dasharray="5 16" stroke-linecap="round"/>
<circle cx="359" cy="99" r="40" fill="#123e61" stroke="#49cbef" stroke-width="2"/>
<path d="M337 94Q359 73 381 94M346 104Q359 91 372 104" fill="none" stroke="#6bf5eb" stroke-width="6" stroke-linecap="round"/>
<circle cx="359" cy="114" r="4" fill="#6bf5eb"/>
"""
static func image(key: String) -> Texture2D:
	if not _textures.has(key):
		var w := 720 if key=="link" else 240
		var svg := """<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="196" viewBox="0 0 %d 196">
<defs>
<linearGradient id="sky" x1="0" y1="0" x2="0.8" y2="1"><stop stop-color="#1fc7fc"/><stop offset="1" stop-color="#ceadff"/></linearGradient>
<linearGradient id="shell" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#f3fcff"/><stop offset="1" stop-color="#accbf7"/></linearGradient>
</defs>""" % [w,w]
		svg += MONITOR if key=="pc" else VISOR if key=="vr" else MONITOR + LINK + '<g transform="translate(480 0)">' + VISOR + '</g>'
		var picture := Image.new()
		if picture.load_svg_from_string(svg + "</svg>",2.0) != OK: return null
		picture.fix_alpha_edges()
		picture.generate_mipmaps()
		_textures[key] = ImageTexture.create_from_image(picture)
	return _textures[key]

static func draw(menu: Node, key: String, xy: Vector2, w: float, parent: Node = null) -> void:
	var graphic: MeshInstance3D = menu._icon("desktop", Vector3(xy.x,xy.y,.005),w,Color.WHITE,parent if parent else menu)
	graphic.mesh.size = Vector2(w, w * 196.0 / (720 if key=="link" else 240))
	graphic.material_override.albedo_texture = image(key)

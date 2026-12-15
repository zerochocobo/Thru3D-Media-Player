extends RefCounted
## Model opening illustrations, rasterized once like menu_icons.gd. No model or
## file access is needed to show the three choices, including on network shares.

const VIEW := """<svg xmlns="http://www.w3.org/2000/svg" width="640" height="360" viewBox="0 0 320 180">
<defs>
<linearGradient id="top" x1=".2" y1=".1" x2=".8" y2=".8">
<stop stop-color="#ffffff"/><stop offset="1" stop-color="#b3fcff"/></linearGradient>
<linearGradient id="left" x1="0" y1="0" x2=".9" y2=".7">
<stop stop-color="#5cf6ee"/><stop offset="1" stop-color="#17a7cb"/></linearGradient>
<linearGradient id="right" x1=".1" y1="0" x2=".7" y2="1">
<stop stop-color="#178fbb"/><stop offset="1" stop-color="#094274"/></linearGradient>
<radialGradient id="shadow" cx=".5" cy=".5" r=".5">
<stop stop-color="#064e66" stop-opacity=".38"/><stop offset="1" stop-color="#064e66" stop-opacity="0"/></radialGradient>
</defs>
<ellipse cx="157" cy="148" rx="104" ry="23" fill="url(#shadow)"/>
<g fill="none" stroke-linejoin="round" stroke-linecap="round">
<path d="M39 106L151 158 277 100M39 123L151 175 277 117M62 100L177 153M95 94L202 143M216 95L114 143M253 97L144 150" stroke="#166776" opacity=".17"/>
<ellipse cx="156" cy="91" rx="113" ry="38" transform="rotate(-14 156 91)" stroke="#084f68" stroke-opacity=".55" stroke-width="2.6" stroke-dasharray="6 7"/>
<path d="M98 53L155 24 213 53 213 112 155 143 98 112Z" fill="#0e728e" stroke="#125e78" stroke-width="4"/>
<path d="M98 53L155 24 213 53 155 84Z" fill="url(#top)"/>
<path d="M98 53L155 84 155 143 98 112Z" fill="url(#left)"/>
<path d="M155 84L213 53 213 112 155 143Z" fill="url(#right)"/>
<path d="M98 53L155 84 213 53M155 84V141" stroke="white" stroke-width="2.7"/>
<path d="M105 62V108L148 131M162 131L206 108V63" stroke="#aefbff" opacity=".45" stroke-width="1.8"/>
<path d="M129 57L155 44 181 57 155 71Z" fill="#6cd4df" opacity=".45"/>
<path d="M132 54L155 42 178 54 155 66Z" fill="#eaffff"/>
<path d="M48 112C41 151 165 140 240 93C269 74 277 58 257 51" stroke="#0b546d" stroke-width="8" stroke-opacity=".28"/>
<path d="M48 110C41 149 165 138 240 91C269 72 277 56 257 49" stroke="white" stroke-width="5"/>
<path d="M252 38L265 60 240 50Z" fill="white" stroke="white" stroke-width="2"/>
<path d="M74 55V37H92M221 133H239V115" stroke="#104c68" stroke-opacity=".75" stroke-width="3.5"/>
<path d="M239 31V17M232 24H246M77 150V140M72 145H82" stroke="white" stroke-width="3.5"/>
</g>
<circle cx="58" cy="85" r="4" fill="#156683"/>
<circle cx="223" cy="149" r="2.8" fill="#156683"/>
</svg>"""

const PLACE := """<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 120 120">
<defs>
<linearGradient id="face" x1="0" y1="0" x2=".8" y2="1">
<stop stop-color="#a4eaff"/><stop offset="1" stop-color="#378fee"/></linearGradient>
<linearGradient id="base" x1="0" y1="0" x2="1" y2=".7">
<stop stop-color="#82d6ff"/><stop offset="1" stop-color="#465dc6"/></linearGradient>
</defs>
<g stroke-linecap="round" stroke-linejoin="round">
<path d="M9 76L60 51 111 76 111 84 60 110 9 84Z" fill="url(#base)"/>
<path d="M9 76L60 51 111 76 60 102Z" fill="#7cafff" stroke="#c2efff" stroke-width="2"/>
<path d="M22 76L60 58 98 76 60 95Z" fill="#346bc0"/>
<path d="M33 76L60 63 87 76 60 89Z" fill="#174792"/>
<path d="M30 46V23H43M77 23H90V46" fill="none" stroke="#72c2ff" stroke-width="4"/>
<path d="M37 40L60 28 83 40 60 53Z" fill="#e2f8ff"/>
<path d="M37 40L60 53V78L37 65Z" fill="url(#face)"/>
<path d="M60 53L83 40V65L60 78Z" fill="#335ddc"/>
<path d="M38 41L60 53 82 41M60 53V76" fill="none" stroke="#d6f6ff" stroke-width="2"/>
<path d="M60 6V21M53 15L60 22 67 15" fill="none" stroke="#5db8ff" stroke-width="4"/>
</g></svg>"""

const ENTER := """<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 120 120">
<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
<stop stop-color="#7468ee"/><stop offset=".55" stop-color="#f29db9"/><stop offset="1" stop-color="#ffdda0"/></linearGradient>
<linearGradient id="arch" x1="0" y1="0" x2=".8" y2="1">
<stop stop-color="#f9e1ff"/><stop offset="1" stop-color="#9175dc"/></linearGradient></defs>
<path d="M23 92V44A37 37 0 0 1 97 44V92Z" fill="url(#arch)"/>
<path d="M30 90V44A30 30 0 0 1 90 44V90Z" fill="url(#sky)"/>
<circle cx="69" cy="47" r="11" fill="#fff1ba"/>
<path d="M30 70V54L46 39 68 65 82 53 90 60V75Z" fill="#7757b8"/>
<path d="M30 84V70L47 59 59 67 78 54 90 65V85Z" fill="#503d92"/>
<path d="M30 90V72L60 78 90 70V90Z" fill="#302c72"/>
<path d="M53 90L62 78 75 72 66 78 68 90Z" fill="#ffddb0"/>
<path d="M23 90H97L103 96H17Z" fill="#ddcdff"/>
<path d="M17 99H103L112 107H8Z" fill="#907ddd"/>
<path d="M106 30V16M99 23H113M12 54V44M7 49H17" stroke="#bca6fc" stroke-linecap="round" stroke-width="3.5"/>
</svg>"""

static var _textures := {}

static func draw(menu: Node, parent: Node3D, svg: String, centre: Vector2, size: Vector2, enabled: bool) -> void:
	if not _textures.has(svg):
		var image := Image.new()
		if image.load_svg_from_string(svg) != OK: return
		image.fix_alpha_edges()
		image.generate_mipmaps()
		_textures[svg] = ImageTexture.create_from_image(image)
	var node := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.position = Vector3(centre.x, centre.y, .006)
	var material: StandardMaterial3D = menu._material(Color(Color.WHITE, 1.0 if enabled else .34), 12)
	material.albedo_texture = _textures[svg]
	node.material_override = material
	parent.add_child(node)

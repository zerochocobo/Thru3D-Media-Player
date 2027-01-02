"""Transform only the staged Windows scripts. Never give a cache ownership of the install directory."""
import re


def change(text, old, new):
    if old not in text:
        raise ValueError("Review changed shared storage code: " + old)
    return text.replace(old, new)


def scene_storage(name, text):
    """Map only library-owned names. Never map a recursive cleanup onto the EXE folder."""
    if name in ("scene_import_library", "scene_props_library"):
        props = name == "scene_props_library"
        if not props:
            text = change(text, "const MAX_ENTRIES := 1000", "const MAX_ENTRIES := 5000")
            text = change(text, "const MAX_CATALOG_BYTES := 8 * 1024 * 1024", "const MAX_CATALOG_BYTES := 32 * 1024 * 1024")
        prefix = "pcvr-prop-" if props else "pcvr-scene-"
        text = change(text, '"user://scene_props"' if props else '"user://scene_import"', '"user://"')
        text = change(text, 'return directory.path_join("sources")', '''return directory

func _pc_source(filename: String) -> String:
	return directory.path_join("''' + prefix + '''source-" + filename)''')
        text = change(text, '_sources().path_join(', '_pc_source(')
        text = change(text, 'directory.path_join("thumbs").path_join(id + ".jpg")',
                      'directory.path_join("'+prefix+'thumb-" + id + ".jpg")')
        text = change(text, 'directory.path_join("library.json', 'directory.path_join("'+prefix+'library.json')
        text = change(text, 'var output := FileAccess.open(target, FileAccess.WRITE)',
                      'if FileAccess.file_exists(target): return {"state":"error"}\n\tvar output := FileAccess.open(target, FileAccess.WRITE)')
        if props:
            # A matching file without a catalogue record belongs to someone else.
            a = text.index('\t\tif existing:\n\t\t\tvar existing_id := GaussianFile.source_id')
            b = text.index('\t\telif DirAccess.rename_absolute(saved, target)',a)
            text = text[:a]+'\t\tif existing: error = "Could not copy file"\n'+text[b:]
            text = change(text,'str(items[id].file).nocasecmp_to(saved.get_file())','source_path(str(id)).simplify_path().nocasecmp_to(saved)')
            text = change(text,'ProjectSettings.globalize_path(_sources()).simplify_path()','ProjectSettings.globalize_path(_sources()).simplify_path().trim_suffix("/")')
            for ext,kind in [('glb','drawing'),('splat','generated')]:
                marker = 'if saved.get_base_dir() != folder or saved.get_extension().to_lower() != "'+ext+'" or not FileAccess.file_exists(saved):'
                text = change(text,marker,marker[:-1]+' or not preload("res://pcvr/scene_cache.gd").consume(saved,"'+kind+'"):')
            text = change(text, 'return directory.path_join("poses").path_join(id)', 'return directory')
            for path in ('_pose_dir(id).path_join(ref)', 'dir.path_join(ref)'):
                text = change(text,path,'directory.path_join("pcvr-pose-"+id+"-"+ref)')
            # Remove only revisions for this exact ID; users' other files are never candidates.
            a = text.index('\t\tvar pose_dir := _pose_dir(str(id))')
            b = text.index('\t\tif FileAccess.file_exists(thumbnail_path',a)
            text = text[:a]+'''		var prefix := "pcvr-pose-"+str(id)+"-"
		for ref in items[str(id)].get("poses",{}).values():
			if not _pose_ref(ref): continue
			var owned := directory.path_join(prefix+str(ref))
			if FileAccess.file_exists(owned) and FileAccess.get_sha256(owned)==ref: DirAccess.remove_absolute(owned)
''' + text[b:]
        else:
            text = change(text, 'if DirAccess.rename_absolute(saved, ProjectSettings.globalize_path(_pc_source(file))) != OK:',
                          'if FileAccess.file_exists(_pc_source(file)) or DirAccess.rename_absolute(saved, ProjectSettings.globalize_path(_pc_source(file))) != OK:')
    elif name == "scene_import_cache":
        # Never treat the portable player folder as an owned cache directory.
        text = change(text, 'return ProjectSettings.globalize_path(base.path_join(entry_key))',
                      '''if base != ROOT: return ProjectSettings.globalize_path(base.path_join(entry_key))
	return OS.get_cache_dir().path_join("Thru3D/scene-light").path_join(entry_key)''')
        text = change(text, 'static func remove(entry_key: String, base: String = ROOT) -> void:',
                      '''static func remove(entry_key: String, base: String = ROOT) -> void:
	var light := light_folder(entry_key, base)
	if not light.is_empty() and has(entry_key, base):
		for leaf in ["room.t3sl", "front.t3sd", "back.t3sd", "left.t3sd", "right.t3sd"]:
			var own := light.path_join(leaf)
			if FileAccess.file_exists(own): DirAccess.remove_absolute(own)
		if DirAccess.dir_exists_absolute(light): DirAccess.remove_absolute(light)''')
        text = change(text, 'const ROOT := "user://scene_import"', 'const ROOT := "user://"')
        text = change(text, 'base.path_join(entry_key).path_join("scene.scn")', 'base.path_join("pcvr-model-"+entry_key+".scn")')
        text = change(text, 'var directory := base.path_join(entry_key)', 'var directory := base')
        for path in ['directory.path_join("summary.json")', 'base.path_join(entry_key).path_join("summary.json")']:
            text = change(text,path,'base.path_join("pcvr-model-"+entry_key+".json")')
        text = change(text,'directory.path_join("scene.partial.scn")','base.path_join("pcvr-model-"+entry_key+".partial.scn")')
        text = change(text,'for entry_key in DirAccess.get_directories_at(base):','''for filename in DirAccess.get_files_at(ProjectSettings.globalize_path(base)):
		if not filename.begins_with("pcvr-model-") or not filename.ends_with(".scn"): continue
		var entry_key := filename.trim_prefix("pcvr-model-").trim_suffix(".scn")
		if entry_key.length()!=32 or not entry_key.is_valid_hex_number(false): continue''')
        text = change(text,'''if not entry_key.is_valid_hex_number(): return
	var directory := base
	if not DirAccess.dir_exists_absolute(directory): return
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)''','''if entry_key.length()!=32 or not entry_key.is_valid_hex_number(false): return
	for suffix in [".scn",".json",".partial.scn"]:
		var owned := base.path_join("pcvr-model-"+entry_key+suffix)
		if FileAccess.file_exists(owned): DirAccess.remove_absolute(owned)''')
        text = change(text,'if entry_key.is_empty() or not FileAccess.file_exists(path): return null',
                      'if not has(entry_key,base): return null')
        text = change(text,'return not entry_key.is_empty() and FileAccess.file_exists(_scene_path(entry_key, base))',
                      'return preload("res://pcvr/scene_cache.gd").owns(base,entry_key)')
        text = change(text,'if not FileAccess.file_exists(_scene_path(entry_key, base)): continue',
                      'if not has(entry_key,base): continue')
        text = change(text,'result = ResourceSaver.save(packed, partial,',
                      '''if FileAccess.file_exists(partial) or FileAccess.file_exists(_scene_path(entry_key,base)) or FileAccess.file_exists(base.path_join("pcvr-model-"+entry_key+".json")): return ERR_ALREADY_EXISTS
	result = ResourceSaver.save(packed, partial,''')
        text = change(text,'if listing: listing.store_string(JSON.stringify(summary))',
                      '''if not listing: return ERR_FILE_CANT_WRITE
	var data := preload("res://pcvr/scene_cache.gd").marked(base,entry_key,summary)
	if data.is_empty() or not listing.store_string(data): return ERR_FILE_CANT_WRITE''')
        text = change(text,'for suffix in [".scn",".json",".partial.scn"]:', 'if not has(entry_key,base): return\n\tfor suffix in [".scn",".json"]:')
    elif name == "scene_gallery":
        text = change(text,'"user://scene_gallery"','"user://"')
        # Straight first; the second time round the way this user's other programs go.
        text = change(text,'var outcome := _transfer(job, partial, held, order[index])',
                      'job._other_way = round%2==1\n\t\t\tvar outcome := _transfer(job, partial, held, order[index])')
        text = change(text,'var proxy := OS.get_environment("HTTPS_PROXY") if OS.has_environment("HTTPS_PROXY") else OS.get_environment("https_proxy")',
                      'var proxy: String = preload("res://pcvr/system_proxy.gd").of(str(site[0])) if job.get("_other_way",false) else OS.get_environment("HTTPS_PROXY")')
        # Language packs and model installers inherit this downloader. Change only
        # the local filename of gallery downloads, never a remote path or model.
        text = change(text,'var target := folder.path_join(str(job.file))','''var target := folder.path_join(str(job.file))
	if _pc_kind=="scene_gallery.gd":
		target = folder.path_join("pcvr-gallery-"+Crypto.new().generate_random_bytes(16).hex_encode()+"."+str(job.file).get_extension())
		if FileAccess.file_exists(target) or FileAccess.file_exists(target+".partial"): return {"error":"Could not save scene"}
	elif _pc_kind=="book_fonts.gd":
		target = folder.path_join("pcvr-font-"+str(job.file))
		if FileAccess.file_exists(target) or FileAccess.file_exists(target+".partial"): return {"error":"Could not save scene"}''')
        text = change(text,'\t\t\tDirAccess.remove_absolute(target)','''			if _pc_kind in ["book_fonts.gd","scene_gallery.gd"]:
				if FileAccess.file_exists(target): return {"error":"Could not save scene"}
			else:
				DirAccess.remove_absolute(target)''')
        text = change(text,'var partial := target + ".partial"','''var partial := target + ".partial"
	if _pc_kind=="book_fonts.gd":
		partial = target+"."+Crypto.new().generate_random_bytes(16).hex_encode()+".partial"
		if FileAccess.file_exists(partial): return {"error":"Could not save scene"}''')
        text = change(text,'if FileAccess.file_exists(target) or FileAccess.file_exists(target+".partial"): return {"error":"Could not save scene"}\n\tvar partial', 'if FileAccess.file_exists(target): return {"error":"Could not save scene"}\n\tvar partial')
        # Asked once on the main thread: a worker may not ask a node of the tree for its script.
        text = change(text,'var _stop := false','var _stop := false\nvar _pc_kind: String = get_script().resource_path.get_file()\nvar _pc_since := 0')
        # An address of the site that does not answer, often its IPv6 one, is given up after
        # limits/tcp/connect_timeout_seconds (stage.py). There must be time left for the next.
        text = change(text,'const CONNECT_MS := 8000','const CONNECT_MS := 25000')
        # What stopped a download goes into the report a viewer sends. No scene or file is named.
        report = 'print("[SCENE_GALLERY] site %d round %d: %s (%s)" % [index, round, problem, outcome.get("detail", "")])'
        text = change(text,report,report+'\n\t\t\t_pc_note.call_deferred({"site":str(order[index][0]),"round":round,"problem":problem,"detail":str(outcome.get("detail","")),"seconds":(Time.get_ticks_msec()-asked)/1000.0,"held":FileAccess.get_size(partial) if FileAccess.file_exists(partial) else 0})')
        text = change(text,'\t\t\tvar outcome := _transfer(job, partial, held, order[index])','\t\t\tvar asked := Time.get_ticks_msec()\n\t\t\tvar outcome := _transfer(job, partial, held, order[index])')
        text = change(text,'\t\tstates[job.slug] = {"state": LOADING}','\t\tstates[job.slug] = {"state": LOADING}\n\t\t_pc_since = Time.get_ticks_msec()')
        text = change(text,'\t\tvar slug := _current\n','\t\tvar slug := _current\n\t\t_pc_note({"state":str(result.get("state","cancelled" if result.get("cancelled",false) else "failed")),"error":str(result.get("error","")),"bytes":_received,"seconds":(Time.get_ticks_msec()-_pc_since)/1000.0})\n')
        text += '\n\nfunc _pc_note(details: Dictionary) -> void:\n\tpreload("res://scripts/diagnostic_log.gd").record("pcvr_download",{"kind":_pc_kind.get_basename()}.merged(details))\n'
    elif name == "scene_props":
        text = change(text,'"user://scene_props/cache"','"user://"')
        # Textures stay uncompressed here and take up to eight times the headset's memory: with the headset's
        # allowance a model of a few 2K textures came out coarser than there.
        text = change(text,'"texture_bytes": 64 * 1024 * 1024','"texture_bytes": 256 * 1024 * 1024')
    elif name == "scene_import_budget":
        text = change(text,'"texture_bytes": 384 * 1024 * 1024','"texture_bytes": 768 * 1024 * 1024')
    elif name == "scene_decor":
        text = change(text,'str(scenes.library.directory).path_join("sources")','str(scenes.library.directory)')
        text = change(text,'folder.path_join("%d.%s"','folder.path_join("pcvr-scene-copy-%d.%s"')
    elif name == "scene_import_loader":
        text = change(text,'cache_dir.path_join("work")','cache_dir')
    elif name == "scene_import_unity":
        text = change(text,'work_dir.path_join("unpack-%d-%d.t3ds"','work_dir.path_join("pcvr-unpack-%d-%d.t3ds"')
        text = change(text,'var problem := _unpack(path, container,','if FileAccess.file_exists(container): return {"error":"Scene import unavailable"}\n\tvar problem := _unpack(path, container,')
    elif name == "scene_light":
        text = change(text,'var name := "light-%d-%d"','var name := "pcvr-light-%d-%d"')
    elif name == "scene_import_platform":
        text = change(text,'elif Unity.unpacker_executable.is_empty() and not OS.has_feature("template"):','elif Unity.unpacker_executable.is_empty():')
        text = change(text,'ProjectSettings.globalize_path(DESKTOP_TOOL)','preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Scene.exe")')
    return text


def hdr_shader(text, marker):
    return change(text, marker, marker + """
uniform int pc_hdr = 0;
uniform bool pc_matrix709 = false;
vec3 pc_to_sdr(vec3 v) {
    if (pc_hdr == 0) return v;
    vec3 signal = clamp(v, vec3(0.0), vec3(1.0));
    if (pc_matrix709) {
        float y709 = dot(signal,vec3(0.2126,0.7152,0.0722));
        float cb = (signal.b-y709) / 1.8556;
        float cr = (signal.r-y709) / 1.5748;
        signal = clamp(vec3(y709+1.4746*cr,y709-0.164553*cb-0.571353*cr,y709+1.8814*cb),vec3(0.0),vec3(1.0));
    }
    vec3 light;
    if (pc_hdr == 1) {
        // PQ (ST 2084), in multiples of 100 nits.
        vec3 p = pow(signal, vec3(32.0/2523.0));
        light = 100.0 * pow(max(p - 3424.0/4096.0,vec3(0.0)) /
            max(2413.0/128.0 - 2392.0/128.0*p,vec3(0.00001)), vec3(16384.0/2610.0));
    } else {
        // HLG inverse OETF and reference 1000 nit display OOTF.
        vec3 scene = mix(signal*signal/3.0,(exp((signal-0.55991073)/0.17883277)+0.28466892)/12.0,
                         step(vec3(0.5),signal));
        light = scene * (10.0 * pow(max(dot(scene,vec3(0.2627,0.6780,0.0593)),0.0),0.2));
    }
    vec3 rgb = max(vec3(dot(light,vec3(1.66049,-0.58764,-0.07285)),
                        dot(light,vec3(-0.12455,1.1329,-0.00835)),
                        dot(light,vec3(-0.01815,-0.10058,1.11873))),vec3(0.0));
    float y = dot(rgb,vec3(0.2126,0.7152,0.0722));
    return pow(clamp(rgb/(1.0+y),vec3(0.0),vec3(1.0)),vec3(1.0/2.2));
}
""")

def chroma_shader(text):
    text = hdr_shader(text, "uniform vec2 color_uv_scale = vec2(1.0);")
    return change(text, "#define CHROMA_SAMPLE_COLOR(q) texture(color_texture, (q)).rgb",
                  "#define CHROMA_SAMPLE_COLOR(q) pc_to_sdr(texture(color_texture, (q)).rgb)")


def video_pair_shader(text):
    text = hdr_shader(text, "uniform bool plain_fast_path = false;")
    for rgb in ["plain_rgb","rgb"]:
        text = change(text, "color_grade("+rgb+", FRAGCOORD.xy)", "color_grade(pc_to_sdr("+rgb+"), FRAGCOORD.xy)")
    # Matte and depth arrive from independent workers on desktop.
    text = change(text, "uniform bool depth_enabled = false;",
                  "uniform sampler2D pc_depth_map : filter_linear, repeat_disable;\nuniform bool depth_enabled = false;")
    text = change(text, "vec2 p = clamp(model_content_rect.xy + uv * model_content_rect.zw, vec2(0.5) / model_size, vec2(1.0) - vec2(0.5) / model_size);",
                  "vec2 p = clamp(uv, vec2(0.5) / vec2(512.,288.), vec2(1.) - vec2(0.5) / vec2(512.,288.));")
    text = change(text, "protected_near(texture(alpha_texture,", "protected_near(texture(pc_depth_map,")
    # The search steps over the columns of that map. model_size and model_content_rect are the mask's here.
    text = change(text, "- place) * model_content_rect.zw * model_size;", "- place) * vec2(512., 288.);")
    text = change(text, "(model_content_rect.xy + place * model_content_rect.zw) * model_size - vec2(0.5);", "place * vec2(512., 288.) - vec2(0.5);")
    # Read alpha from the unfiltered stereo pair. Post-processing viewports
    # can sharpen colour without replacing the warped mask with opaque pixels.
    text = change(text, "uniform bool depth_enabled = false;",
                  "uniform bool pc_warped_matte = false;\nuniform bool depth_enabled = false;")
    return change(text, "ALPHA = alpha_enabled && !depth_enabled ?",
                  "ALPHA = pc_warped_matte && alpha_enabled ? edge_alpha(texture(alpha_texture, color_p).a) : alpha_enabled ?")


def coordinates_shader(text):
    # The headset bends its layer copy over a grid (native/xr-layer/perspective_grid.h). Here every
    # pixel of the hemisphere asks, by the same rule, for the direction it should have shown.
    text = change(text, "vec2 eye_uv(vec2 planar_uv, vec3 direction) {", """uniform float pc_perspective_zoom = 0.0; // how far back the viewer stands, in radii

vec3 pc_straightened(vec3 d) {
	float r = length(d.xy), a = atan(r, -d.z);
	if (pc_perspective_zoom <= 0.0 || r < 1e-6 || a >= radians(85.0)) { return d; }
	float b = atan((1.0 + pc_perspective_zoom) * r, pc_perspective_zoom - d.z);
	b = mix(b, a, smoothstep(radians(60.0), radians(85.0), a));
	return vec3(d.xy * (sin(b) / r), -cos(b));
}

vec2 eye_uv(vec2 planar_uv, vec3 direction) {""")
    return change(text, "\tif (video_geometry == 1) {\n", "\tif (video_geometry == 1) {\n\t\td = pc_straightened(d);\n")


def web_page_shader(text):
    # Retain the original window crop, edge coverage and text antialiasing.
    # WebView2 supplies a top-down RGB frame instead of an Android OES surface.
    text = change(text, "uniform samplerExternalOES page;", """uniform sampler2D page : source_color, filter_linear, repeat_disable;
uniform sampler2D pc_depth : filter_linear, repeat_disable;
uniform sampler2D pc_mask : filter_linear, repeat_disable;
uniform vec2 pc_parallax = vec2(0.0, 0.35);
uniform vec2 pc_eyes = vec2(1.0); // what each eye takes of it (depth_eyes.gd)
uniform bool pc_desktop = false;""")
    text = change(text, "uniform bool stereo = false;", '#include "res://pcvr/eye_maps.gdshaderinc"\nuniform bool stereo = false;')
    # Only WebView2 synthesizes depth. Remote desktops can already contain both eyes.
    text = change(text, "bool packed_pair = stereo;", """bool packed_pair = stereo && pc_desktop;
	bool pc_moved = stereo && !pc_desktop;
	vec2 pc_flat = at;
	if (pc_moved) {
		at = eye_source(pc_depth, vec4(0.0, 0.0, 1.0, 1.0), at, vec2(1.0, 0.0), VIEW_INDEX == VIEW_RIGHT ? 1 : 0,
			pc_parallax.x * (VIEW_INDEX == VIEW_RIGHT ? pc_eyes.y : pc_eyes.x), pc_parallax.y);
		at.x = clamp(at.x, 0.0, 1.0);
	}""")
    # Across a cut contour the derivative of the moved place spans both sides.
    text = change(text, "vec2 dx = dFdx(uv), dy = dFdy(uv);", "vec2 dx = pc_moved ? dFdx(pc_flat) : dFdx(uv), dy = pc_moved ? dFdy(pc_flat) : dFdy(uv);")
    text = change(text, "(surface_transform * vec4(at.x, 1.0 - at.y, 0.0, 1.0)).xy", "at")
    return change(text, "float opacity = clamp((sum.a", "if (matte && !pc_desktop) { sum.a = texture(pc_mask, at).r; }\n\tfloat opacity = clamp((sum.a")


def photo_shader(text):
    # Stills keep their full size here: the shader looks each eye's place up in its own near map.
    # The headset draws a pair instead, and its moving pictures keep the single map.
    text = change(text, '#include "res://shaders/photo_slideshow.gdshaderinc"',
                  '#include "res://pcvr/eye_maps.gdshaderinc"\n#include "res://shaders/photo_slideshow.gdshaderinc"')
    text = change(text, "float slideshow_amount(vec2 frame_uv, vec2 photo_uv) {", """// Mip level from the flat picture: a cut contour would pick the coarsest one.
vec4 view_color(vec2 p, vec2 ray, bool moved) {
	if (!moved) { return photo_color(p); }
	vec2 flat_at = color_uv(ray);
	return textureGrad(photo_texture, color_uv(p), dFdx(flat_at), dFdy(flat_at));
}

float slideshow_amount(vec2 frame_uv, vec2 photo_uv) {""")
    text = change(text, "? texture(depth_texture, clamp(", "? either_near(depth_texture, clamp(")
    text = change(text, ": texture(slideshow_old_depth_texture, clamp(", ": either_near(slideshow_old_depth_texture, clamp(")
    text = change(text, "	if (photo_depth && !photo_stereo && !stereo_sbs && video_geometry == 0) {\n", """	vec2 ray = shown;
	bool moved = photo_depth && !photo_stereo && !stereo_sbs && video_geometry == 0 && two_maps(depth_texture);
	if (moved) {
		bool turned = abs(depth_shift_axis.y) > abs(depth_shift_axis.x);
		int view = (turned ? mirror_axes.y : mirror_axes.x) > 0.5 ? 1 - eye_index : eye_index;
		shown = eye_source(depth_texture, depth_rect, shown, depth_shift_axis, view,
			0.0175 * depth_strength * (eye_index == 0 ? depth_eyes.x : depth_eyes.y), depth_convergence);
	} else if (photo_depth && !photo_stereo && !stereo_sbs && video_geometry == 0) {
""")
    text = change(text, "	bool outside = any(lessThan(shown", "	if (!moved) { ray = shown; }\n	bool outside = any(lessThan(shown")
    text = change(text, "fwidth(shown)", "fwidth(ray)")
    for place in ["shown", "shown + vec2(0.0, step_uv.y)", "shown - vec2(0.0, step_uv.y)",
                  "shown + vec2(step_uv.x, 0.0)", "shown - vec2(step_uv.x, 0.0)"]:
        text = change(text, "photo_color(" + place + ")", "view_color(" + place + ", ray, moved)")
    return text


def slideshow_shader(text):
    """The picture that leaves keeps the depth it had."""
    text = change(text, "vec4 slideshow_old_color(vec2 uv) {", """uniform vec2 pc_old_axis = vec2(1.0, 0.0);
vec4 slideshow_old_color(vec2 flat_at, vec2 uv) {""")
    text = change(text, "	return texture(slideshow_old_texture, uv);",
                  "	return slideshow_old_depth ? textureGrad(slideshow_old_texture, uv, dFdx(flat_at), dFdy(flat_at)) : texture(slideshow_old_texture, uv);")
    text = change(text, "slideshow_old_color(p", "slideshow_old_color(flat_at, p")
    text = change(text, "	float source_x = p.x;\n	if (slideshow_old_depth) {", """	float source_x = p.x;
	vec2 flat_at = p;
	if (slideshow_old_depth && two_maps(slideshow_old_depth_texture)) {
		bool turned = abs(pc_old_axis.y) > abs(pc_old_axis.x);
		int view = (turned ? slideshow_old_mirror_axes.y : slideshow_old_mirror_axes.x) > 0.5 ? 1 - eye_index : eye_index;
		p = eye_source(slideshow_old_depth_texture, slideshow_old_depth_rect, p, pc_old_axis, view,
			0.0175 * slideshow_old_depth_strength * (eye_index == 0 ? slideshow_old_depth_eyes.x : slideshow_old_depth_eyes.y), slideshow_old_depth_convergence);
	} else if (slideshow_old_depth) {""")
    return change(text, "max(vec2(1.0) / slideshow_old_eye_size(), fwidth(p))", "max(vec2(1.0) / slideshow_old_eye_size(), fwidth(flat_at))")


# Shared shaders the stage rewrites.
SHADERS = {"shaders/video_rvm_pair.gdshader": video_pair_shader, "shaders/video_chroma.gdshader": chroma_shader,
           "shaders/web_browser_page.gdshader": web_page_shader, "shaders/video_coordinates.gdshaderinc": coordinates_shader,
           "shaders/photo.gdshader": photo_shader, "shaders/photo_slideshow.gdshaderinc": slideshow_shader}


BANK_SCRIPTS = {
    'scripts/atmosphere/atmosphere_memory.gd',
    'scripts/book_mark_memory.gd',
    'scripts/file_audio_timing.gd',
    'scripts/file_chroma_key_memory.gd',
    'scripts/file_listening_memory.gd',
    'scripts/file_mode_memory.gd',
    'scripts/file_narration_memory.gd',
    'scripts/file_photo_grade_memory.gd',
    'scripts/file_picture_memory.gd',
    'scripts/file_sound_field_memory.gd',
    'scripts/file_subtitle_encoding.gd',
    'scripts/file_subtitle_layout_memory.gd',
    'scripts/file_subtitle_timing.gd',
    'scripts/file_track_memory.gd',
    'scripts/file_whisper_memory.gd',
    'scripts/photo_display.gd',
    'scripts/recent_files.gd',
    'scripts/skip_range_memory.gd',
}

PORTABLE_PATHS = {
    'scripts/book_mark_memory.gd': {'"user://settings"': 1},
    'scripts/bookmark_store.gd': {'"user://bookmarks"': 1},
    'scripts/comic_reader_device_probe.gd': {'user://diagnostics/': 1, '"user://diagnostics"': 1},
    'scripts/diagnostic_log.gd': {'user://diagnostics/': 2},
    'scripts/favorite_store.gd': {'"user://favorites"': 1},
    'scripts/library_path_device_probe.gd': {'user://diagnostics/': 2, '"user://diagnostics"': 1},
    'scripts/local_library_pages.gd': {'user://settings/': 1},
    'scripts/main.gd': {'user://diagnostics/': 7, '"user://diagnostics"': 4},
    'scripts/media_server_browser.gd': {'user://settings/': 5, '"user://settings"': 2},
    'scripts/media_server_device_probe.gd': {'user://diagnostics/': 2, '"user://diagnostics"': 1},
    'scripts/mpv_pixel_probe.gd': {'user://diagnostics/': 1, '"user://diagnostics"': 1},
    'scripts/perf_sample_probe.gd': {'user://diagnostics/': 1, '"user://diagnostics"': 1},
    'scripts/photo_preview_cache.gd': {'"user://photo_gallery_previews"': 1},
    'scripts/playback_recovery_probe.gd': {'user://diagnostics/': 1},
    'scripts/scene_import/scene_import_debug.gd': {'user://diagnostics/': 1, '"user://diagnostics"': 1},
    'scripts/stream_projection_probe.gd': {'user://diagnostics/': 1, '"user://diagnostics"': 1},
    'scripts/system_video_volume.gd': {'user://settings/': 1},
    'scripts/thumbnail_cache.gd': {'"user://thumbnails"': 1},
    'scripts/thumbnail_references.gd': {'user://thumbnails/': 1},
    'scripts/version_history.gd': {'user://diagnostics/': 1},
}


def portable_script(name, text):
    if not name.startswith("scripts/"):
        return text
    if name == "scripts/subtitle_sources.gd":
        # Preserve the shared name and path checks. Pictures in a file of this PC are read from a drive, never from
        # a redirected location; those elsewhere are fetched first (captions.gd).
        text = change(text, 'return supported(filename(uri))',
                      'var local := scheme!="file" or (decoded.length()>4 and decoded[0]=="/" and decoded.substr(2,2)==":/" and decoded[1].to_upper() in "ABCDEFGHIJKLMNOPQRSTUVWXYZ")\n\treturn supported(filename(uri)) and (local or not picture(filename(uri)))')
    if name == "scripts/photo_magazine.gd":
        # The second page comes from the same places as the first. Its number must differ from the
        # neighbours prepared ahead, which are negative as well, or its answer goes to one of them.
        text = change(text, "photo.platform.open_photo(uri) if photo.platform else -int(job.id)",
                      "photo.platform.open_photo(uri) if photo.platform else -(1 << 30) - int(job.id)")
        text = change(text, "\telif not photo.platform:\n\t\tphoto._on_ready(photo._request,",
                      '\telif not photo.platform and photo.has_method("_pc_remote") and photo.call("_pc_remote", uri):\n'
                      '\t\tphoto.call("_pc_open_remote", photo._request, uri)\n\telif not photo.platform:\n\t\tphoto._on_ready(photo._request,')
    if name == "scripts/photo_comic_reader.gd":
        # The picture viewer opens local files by itself, without a platform of its own.
        if text.count("photo.platform") < 20:
            raise ValueError("Review the comic page reader's platform")
        text = text.replace("photo.platform", "_pc_platform()")
        text = change(text, "func active() -> bool:", """func _pc_platform() -> Object:
\treturn photo.platform if photo.platform or not photo.has_method("_page_owner") else photo.call("_page_owner")

func active() -> bool:""")
    if name == "scripts/comic_sections.gd":
        if text.count("photo.platform") != 4:
            raise ValueError("Review the platform of the comic sections")
        text = text.replace("reader.photo.platform", "reader._pc_platform()").replace("photo.platform", "reader._pc_platform()")
    if name == "scripts/subtitle_search.gd":
        # The headset's platform object is absent on PC. The film's own service answers.
        if text.count("video.platform") != 3:
            raise ValueError("Review subtitle search transport")
        text = text.replace("video.platform", "video.pc_subtitle_service()")
    if name == "scripts/bilibili_danmaku.gd":
        # The headset's platform object is absent on PC: without this a service is asked at once, before
        # the comment file beside the film was looked for.
        text = change(text, 'Methods.supports(video.platform, "mpv_danmaku_segment")', 'Methods.supports(video.sources, "mpv_danmaku_segment")')
    if name == "scripts/environments/cinema_desktop_files.gd":
        # Insta360 and DJI originals and the camera's previews of them. Every PC list takes its film names from here.
        text = change(text, '"rm", "f4v", "asf"]', '"rm", "f4v", "asf", "insv", "lrv", "osv"]')
    if name == "scripts/environments/cinema_desktop_video.gd":
        # PC inherits the production per-file implementation past the demo stub.
        text = change(text, "func _remember_mode(_user_change: bool = true) -> void:\n\tpass\n", "")
    if name == "scripts/environments/eye_film_light.gd":
        text = change(text,'static func supported(video: Node) -> bool:',
                      'static func supported(video: Node) -> bool:\n\tif is_instance_valid(video) and video.has_method("pc_eye_light"): return true')
        text = change(text,'var platform: Object = video.platform',
                      'if video.has_method("pc_eye_light"): return await video.pc_eye_light(owner,pair)\n\tvar platform: Object = video.platform')
    if name == "scripts/environments/cinema_film_light.gd":
        text = change(text, 'var async_eye := not layer and fast_eye_active(video)',
                      'var async_eye := not layer and (video.has_method("pc_eye_light") or fast_eye_active(video))')
    if name == "scripts/library_copy.gd":
        # The desktop browser retains its encoded file://C%3A... identities.
        # Keep the permission check in the same rewrite the preflight runs.
        check = 'begins_with("file:///")'
        if text.count(check) != 1:
            raise ValueError("Expected one local file check: " + check)
        text = text.replace(check, 'begins_with("file://") and row.get("can_delete", false)')
    if name == "scripts/environments/cinema_desktop_video.gd":
        # A raw DVD program stream has no container duration. Use the authored PGC time.
        text = change(text, 'int(_desktop_player.get_stream_length() * 1000.0)',
                      'int(_desktop_player.stream.get_meta("pcvr_dvd_ms",_desktop_player.get_stream_length() * 1000.0))')
    if name == "scripts/web_video_home.gd":
        # Only sites opened by address on a PC so far, not everything the headset was checked with.
        text = change(text,'var native_playback := Sites.supports_native(site)',
                      'var native_playback: bool = str(site.name) in ["YouTube","Dailymotion","TED","Internet Archive","Streamable"]')
    if name == "scripts/web_video_sites.gd":
        # Marked only after the real site gave its button, played, seeked and came back to the page on Windows.
        # Other sites keep their in-page button where it works.
        text = change(text,'''const BETA_PLAYBACK := ["Bilibili", "Weibo", "Tencent Video", "Mango TV", "Douyin",
	"iQIYI", "Migu Video", "Tencent Sports",
	"Niconico", "TikTok", "Instagram Reels", "Internet Archive", "TED", "Dailymotion"]''',
                      '''const BETA_PLAYBACK := ["Bilibili", "Weibo", "Tencent Video", "Mango TV", "Migu Video",
	"Niconico", "TikTok", "Instagram Reels", "Internet Archive", "TED", "Dailymotion",
	"Twitch", "Streamable", "Odysee", "Naver Clip", "Youku", "iQIYI", "CCTV", "Tencent Sports"]''')
    if name == "scripts/web_video_panel.gd":
        text = change(text, 'if not supported(): return [{"title": I18n.t("Headset only"), "enabled": false}]',
                      '''if not supported() and menu.web_browser.supported():
		return menu.web_browser.saved_rows() if not menu.web_browser.list_mode.is_empty() else []
	if not supported(): return [{"title": I18n.t("Headset only"), "enabled": false}]''')
    if name == "scripts/display_quality.gd":
        text = change(text, "Eye-buffer resolution for the 3D scene and shader-drawn media; normal video, photos and menus are unaffected.", "Render scale")
        text = change(text, "×1.0 on Quest 2 / PICO Neo3 class GPUs, ×1.1 otherwise", "Auto")
        text = change(text, 'if base.x > 0 and base.y > 0:', 'if choice!=AUTO and base.x > 0 and base.y > 0:')
        text = change(text, 'var number := adreno_number(adapter)', """var name := adapter.to_lower()
	if name.contains("microsoft basic render") or name.contains("radeon(tm) graphics") or (name.contains("intel") and (name.contains("iris") or name.contains("hd graphics"))):
		return GpuTier.ADRENO_BELOW_700
	var number := adreno_number(adapter)""")
    if name == "scripts/bookmark_menu.gd":
        text = change(text,'\t_draw_seek_options()\n','')
    if name == "scripts/player_menu.gd":
        # Windows blends no masks between frames, so the row would do nothing.
        text = change(text, '\trows.append([func(y: float) -> void: _field_row("Cut-out interpolation"',
                      '\tif _cast_allowed("alpha_mask_blend"): rows.append([func(y: float) -> void: _field_row("Cut-out interpolation"')
        for effect in ("INTERPOLATION", "ANIME4K"):
            prefix = "const PICTURE_" + effect + "_BLOCKERS := {"
            text = change(text, prefix, prefix + '\n\t"windows": "Unavailable on Windows",')
        text = change(text, '"size": "This video is larger than 4K: the headset cannot draw the pictures in between in time."',
                      '"size": "This video is larger than 8K. The pictures in between cannot be drawn in time."')
    if name == "scripts/film_sound.gd":
        # The decoder takes the wish from the film's texture (surround.gd), not through a platform object.
        text = change(text, "return PlatformMethods.supports(platform, METHOD)", 'return ClassDB.class_exists("PcvrRoom")')
        text = change(text, "var serial := int(platform.set_mpv_surround(session, SoundField.order(_wanted())))", "var serial := 1")
    if name in ("scripts/sound_stage.gd", "scripts/sound_ears.gd"):
        # The decoder is told directly (surround.gd): neither the film nor the songs have a platform object for it.
        text = change(text, "return PlatformMethods.supports(platform, METHOD)", 'return ClassDB.class_exists("PcvrRoom")')
    if name == "scripts/sound_stage.gd":
        text = change(text, "platform.set_sound_turn(music, now.x, now.y, now.z, now.w)", 'preload("res://pcvr/surround.gd").turn(music, now)')
    if name == "scripts/sound_ears.gd":
        text = change(text, "platform.set_sound_ears(EARS.find(ears))", 'preload("res://pcvr/surround.gd").ears(EARS.find(ears))')
        text = change(text, "platform.prepare_sound_ears(whose)", 'preload("res://pcvr/surround.gd").prepare_ears(whose)')
        text = change(text, "platform.take_sound_ears(whose)", 'preload("res://pcvr/surround.gd").take_ears(whose)')
    if name == "scripts/matte_model.gd":
        # Fixed video choices are PC-only. Use the worker's allowlist for both
        # settings and playback so an unknown saved value still falls back.
        text = change(text, 'return STANDARD if value is String',
                      'if value is String and value in preload("res://pcvr/inference.gd").VIDEO_SIZES: return value\n\treturn STANDARD if value is String')
        text = change(text, 'return {"key": KEY, "value": normalize(value), "choices": [',
                      'var row := {"key": KEY, "value": normalize(value), "choices": [')
        text = change(text, '"hint": LITE_HINT}]}',
                      '"hint": LITE_HINT}]}\n'
                      '\tvar sizes := preload("res://pcvr/inference.gd").VIDEO_SIZES\n'
                      '\tfor key in sizes:\n'
                      '\t\trow.choices.append({"value": key, "label": str(key).to_upper(), "hint": "%d × %d" % [sizes[key],sizes[key]]})\n'
                      '\treturn row')
    if name in ("scripts/depth_backend.gd","scripts/matte_backend.gd"):
        # CPU and DirectML consume the same model on Windows.
        for key, label in {"GPU_LABEL":"GPU","CPU_LABEL":"CPU","GPU_HINT":"DirectML",
                           "CPU_HINT":"CPU","INFO":"DirectML / CPU"}.items():
            if key.endswith("_LABEL") and name.endswith("/matte_backend.gd"):
                continue
            text, count = re.subn(r'^const ' + key + r' := ".*"$', 'const ' + key + ' := "' + label + '"', text, flags=re.M)
            if count != 1:
                raise ValueError("Expected one backend label: " + key)
    if name == "scripts/reverse_playback.gd":
        # The film's own stream plays backwards here (pcvr/reverse.gd); there is no plugin to ask.
        if text.count("video.platform") != 8:
            raise ValueError("Review who plays backwards in " + name)
        text = text.replace("video.platform", "video.reverse_source")
    if name == "scripts/vr_passthrough_view.gd":
        # A paused film's texture stays as it is here: there is no decoder slot to hold on to.
        text = change(text, 'and not video._binding.ticket.is_empty()', 'and (video.has_method("pc_eye_light") or not video._binding.ticket.is_empty())')
        text = change(text, 'if not Methods.supports(video.platform, method): return false', 'if not video.has_method("pc_eye_light") and not Methods.supports(video.platform, method): return false')
        text = change(text, '\telse:\n\t\tvideo._freeze_sequence += 1', '\telif video.has_method("pc_eye_light"): _show()\n\telse:\n\t\tvideo._freeze_sequence += 1')
    if name == "scripts/chinese_input.gd":
        # The Windows desktop IME is not visible inside the headset.
        text = change(text, "return QiyuController.runtime or QiyuController.vr700", "return true")
    if name == "scripts/web_browser_panel.gd":
        text = change(text, 'if OS.get_name() == "Android":', 'if OS.get_name() == "Windows":')
        text = change(text, 'if _cinema_bar == null or OS.get_name() != "Android": return', 'if _cinema_bar == null: return')
        # WebView2 supplies a playable HTML5 source, not a Gecko site adapter.
        for signature in ('beta_media_ready(current: Dictionary, selection: String = "")',
                          'beta_site_available(current: Dictionary)'):
            key = 'func ' + signature + ' -> bool:'
            text = change(text, key, key + '\n\tif current.has("pc_media"): return bool(current.pc_media)')
        key = 'func beta_available(current: Dictionary) -> bool:'
        text = change(text, key, key + '\n\tif current.has("pc_media") and not current.get("start_page",false): return bool(current.pc_media) or not current.get("native_supported",false) or Sites.beta_replaces_legacy_url(str(current.get("url","")))')
        text = change(text, 'var replaces_legacy: bool = not sports_target(current).is_empty()',
                      'var replaces_legacy: bool = (current.has("pc_media") and not current.get("native_supported",false)) or not sports_target(current).is_empty()')
        text = change(text, 'preload("res://scripts/web_browser_extensions_panel.gd").new(self)', 'preload("res://pcvr/extensions_panel.gd").new(self)')
    if name == "scripts/web_browser_library_panel.gd":
        text = change(text, 'if not FileAccess.file_exists(path): return null\n\tvar image := Image.load_from_file(path)',
                      'var image: Image = menu().platform.pc_web.bookmark_image(path)')
    if name == "scripts/web_browser_window.gd":
        text = change(text, 'for field in fields:\n\t\tvar row: Dictionary = field[1]',
                      'for field in fields:\n\t\tvar row: Dictionary = field[1]\n\t\tif row.key == "web_login_offer": continue')
        text = change(text, 'if load_saved and OS.get_name() == "Android":', 'if load_saved:')
        text = change(text, 'if not placed or OS.get_name() != "Android": return', 'if not placed: return')
        text = change(text,'preload("res://scripts/web_browser_surface.gd")','preload("res://pcvr/web_surface.gd")')
    if name == "scripts/media_privacy.gd":
        for fn in ("record_allowed","settings_allowed"):
            signature = f'static func {fn}(uri: String) -> bool:'
            text = change(text, signature, signature+'\n\tif uri.begins_with("pcvr-room://"): return false')
    if name.startswith("scripts/co_watch/"):
        import rooms
        text = rooms.adapt(name,text,change)
    if name.startswith("scripts/scene_import/"):
        text = scene_storage(name.split("/")[-1][:-3], text)
    if name == "scripts/model_viewer/gaussian_raster.gd":
        # Windows keeps full detail on open and reset. Share the headset's slider range.
        text = change(text,'return viewer_minimum if viewer_limit >= 0 else 0','return _resident if viewer_limit >= 0 else 0')
    if name == "scripts/model_viewer/model_viewer.gd":
        text = change(text,'str(target.directory).path_join("sources")','str(target.directory)')
        text = change(text,'folder.path_join("generated-%d.splat" % Time.get_ticks_usec())',
                      'preload("res://pcvr/scene_cache.gd").allocate(folder,"generated")')
        text = change(text,'if FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(folder)',
                      'if path.is_empty() or FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(folder)')
    # Keep the existing checksums, recovery banks and sparse pages. Each page
    # now has its own filename instead of an extra directory per hash prefix.
    if name == "scripts/media_facts.gd":
        text = change(text, "user://media_facts.bin", "user://pcvr-media_facts.bin")
    if name in ("scripts/wrist_watch.gd","scripts/device_status.gd"):
        text = change(text,'if not status_provider.is_valid() and Engine.has_singleton("QuestPlayer"):',
                      'if not status_provider.is_valid(): status_provider = preload("res://pcvr/device.gd").battery\n\tif not status_provider.is_valid() and Engine.has_singleton("QuestPlayer"):')
    if name == "scripts/system_video_volume.gd":
        text = change(text,'return Methods.supports(video.platform, "system_media_volume") and Methods.supports(video.platform, "set_system_media_volume")',
                      'return video.get("pc_device")!=null and video.pc_device.device_ok and not video.get("cast_token")')
        text = change(text,'video.platform.system_media_volume()', 'video.pc_device.system_media_volume()')
        text = change(text,'video.platform.set_system_media_volume(', 'video.pc_device.set_system_media_volume(')
        text = change(text,'if not _recovered: _recover(percent)', '_recovered = true')
    if name == "scripts/narration_settings.gd":
        # Keep video.platform null for desktop decoding. Route just the TTS
        # payload, and the voices of the user's own to their Windows desk.
        for method in ("mpv_voice_clone_request","mpv_voice_clone_status","narration_voice_manager_request","narration_voice_manager_status"):
            if text.count('Methods.supports(video.platform, "'+method+'")')<1 or text.count("video.platform."+method+"(")<1: raise ValueError("Review PC voice requests")
            text = text.replace('Methods.supports(video.platform, "'+method+'")','Methods.supports(_voices(), "'+method+'")').replace("video.platform."+method+"(","_voices()."+method+"(")
        text += '\nfunc _voices() -> Object: return video.get("voice_lab") if video.get("voice_lab")!=null else video.platform\n'
        text = change(text, 'Methods.supports(video.platform, "set_mpv_narration")',
                      '(video.read_aloud.supported() if video.get("read_aloud")!=null else Methods.supports(video.platform,"set_mpv_narration"))')
        text = change(text, "video.platform.set_mpv_narration(", '(video.get("read_aloud") if video.get("read_aloud")!=null else video.platform).set_mpv_narration(')
        text = change(text, 'return clone_command({"operation": "preview", "id": selected_voice(), "language": resolved_language()})',
                      'return clone_command({"operation": "preview", "id": custom_voice, "language": resolved_language()}) if voice_kind == "custom" else video.read_aloud.audition(video,selected_voice(),resolved_language())')
        text = change(text, 'func _normal_preview_busy() -> bool:',
                      'func _normal_preview_busy() -> bool:\n\tif video.get("read_aloud")!=null: return video.read_aloud.preview')
        text = change(text, 'result.append({"title": "Voice type",',
                      'if state.get("narration_clone_supported",false): result.append({"title": "Voice type",')
    if name == "scripts/book_fonts.gd":
        text = change(text,'"user://book_fonts"','"user://"')
        text = change(text,'.path_join(str(tier.file))','.path_join("pcvr-font-"+str(tier.file))')
        text = change(text,'if not path.is_empty():\n\t\tDirAccess.remove_absolute(path)\n\t\tDirAccess.remove_absolute(path + ".partial")',
                      'if not path.is_empty() and FileAccess.file_exists(path) and FileAccess.get_sha256(path)==file_of(id).sha256:\n\t\tDirAccess.remove_absolute(path)')
    if name == "scripts/book_paper_picture.gd":
        text = change(text,'"user://book/paper_picture.png"','"user://pcvr-paper.png"')
        text = change(text,'return texture.save_png(PATH) == OK',
                      'return preload("res://pcvr/scene_cache.gd").write_paper(PATH,path,texture)')
    if name == "scripts/toolbox/doodle_store.gd":
        text = change(text,'"user://doodles"','"user://"')
        text = change(text,'"current.draw"','"pcvr-current.draw"')
        text = change(text,'var temp := path + ".part"','''var temp := path + ".part"
	if FileAccess.file_exists(temp): return false
	for candidate in [path,path+".bak"]:
		if FileAccess.file_exists(candidate) and _read_file(candidate).is_empty(): return false''')
        text = change(text,'path.path_join("drawing-" + Crypto.new().generate_random_bytes(16).hex_encode() + ".glb")',
                      'preload("res://pcvr/scene_cache.gd").allocate(path,"drawing")')
        text = change(text,'var folder := base.path_join("Thru3D/Drawings")','var folder := ProjectSettings.globalize_path("user://")')
        text = change(text,'var base := desktop_downloads if not desktop_downloads.is_empty() else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)','var base := ProjectSettings.globalize_path("user://")')
        text = change(text,'folder.path_join(path.get_file())','folder.path_join(path.get_file().trim_prefix("pcvr-"))')
        text = change(text,'if DirAccess.copy_absolute(path, partial)','if FileAccess.file_exists(partial): return false\n\tif DirAccess.copy_absolute(path, partial)')
    if name == "scripts/toolbox/doodle_output.gd":
        text = change(text,'_finish("Saved to Download/Thru3D/Drawings")','_finish("Drawing saved to user_data")')
    if name == "scripts/library_thumbnail_prefetch.gd":
        text = change(text, 'func _eligibility(item: Dictionary) -> String:',
                      'func _eligibility(item: Dictionary) -> String:\n\tif not preload("res://pcvr/local_thumbnail.gd").eligible(item) and not preload("res://pcvr/fetched_thumbnail.gd").eligible(item): return "unsupported"')
        # The Windows index makes no covers itself. Visible rows of the flat
        # library use the same prefetcher as any folder.
        text = change(text, 'if path.is_empty() or path.begins_with("content://"): return ""',
                      'if path.is_empty() or path.begins_with("content://"): return ""\n\tif menu.local_library.listing(): return path')
        # A folder mounted as a drive answers later than a disk. See local_thumbnail.gd.
        text = change(text, "if now - job.started > job.patience and not job.cancelled:",
                      'if now - job.started > int(parsed.get("patience", job.patience)) and not job.cancelled:')
        # film.cpp has always looked past the opening: no picture here needs taking again.
        text = change(text, 'return (item.kind == "video" and str(item.uri).begins_with("smb://")', 'return (false and str(item.uri).begins_with("smb://")')
    if name == "scripts/book_reader.gd":
        text = change(text, "WorkerThreadPool.add_task(_decode.bind(id, _generation, index, path))",
                      'if path.begins_with("pcvr-book://"):\n\t\t_decoded(id, _generation, index, path, platform.take_book_page(path))\n\t\treturn\n\tWorkerThreadPool.add_task(_decode.bind(id, _generation, index, path))')
    if name == "scripts/main.gd":
        marker = 'var raw := controller.get_vector2("primary") if controller else Vector2.ZERO'
        text = change(text, marker, marker + """
	if raw != Vector2.ZERO and not controller.is_button_pressed("primary_click"):
		var pad_tracker := _hand_action_tracker(hand)
		if pad_tracker and str(pad_tracker.get_tracker_profile()).ends_with("/htc/vive_controller"): raw = Vector2.ZERO""")
        text = change(text,'Log.record("android_plugin_unavailable", {"desktop_preview": desktop})','Log.record("pcvr_backend", {"desktop_preview": desktop})')
        text = change(text,'if not video.PlatformMethods.supports(video.platform, "external_playback_poll"): return',
                      'var external: Object = video.get("sources") if video.get("sources") else video.platform\n\tif not video.PlatformMethods.supports(external, "external_playback_poll"): return')
        text = change(text,'video.platform.external_playback_poll()', 'external.external_playback_poll()')
        # Neighbouring episodes and further pages come from the PC sources; the player's own platform stays null.
        text = change(text,'\tvideo_queue_pages.platform = video.platform', '\tvideo_queue_pages.platform = video.get("sources") if video.get("sources") else video.platform')
        text = change(text,'\tvideo_directory.platform = video.platform', '\tvideo_directory.platform = video.get("sources") if video.get("sources") else video.platform')
        text = change(text,'pc_desktop.begin(platform_plugin, recording, recent_menu, kind == "ps5")',
                      'pc_desktop.begin(video.sources.remote if is_instance_valid(video.sources) else null, recording, recent_menu, kind == "ps5")')
        text = change(text, "book.platform = platform_plugin", "book.platform = video.sources")
        # A dialog of Windows opens on the desk, where nobody wearing the headset sees it.
        for dialog in ("_pip_image_dialog", "_audio_file_dialog"):
            text = change(text, 'if not Engine.has_singleton("QuestPlayer"):\n\t\tif not ' + dialog + ':', 'if false:\n\t\tif not ' + dialog + ':')
        text = change(text, "func _open_book(uri: String, title: String, from: Dictionary = {}) -> void:",
                      'func _open_book(uri: String, title: String, from: Dictionary = {}) -> void:\n\tcast_session.local_selection()')
        text = change(text, "background_audio.set_context(has_video, focused)",
                      'background_audio.set_context(has_video, focused and (not has_method("_pc_present") or bool(call("_pc_present"))))')
        text = change(text, "photo = PhotoDisplay.new()", 'photo = preload("res://pcvr/photo.gd").new()')
        text = change(text, 'subtitle_tasks = preload("res://scripts/subtitle_tasks.gd")',
                      'subtitle_tasks = preload("res://pcvr/film_tasks.gd")')
    if name == "scripts/toolbox/tool_cards.gd":
        # Keep card indices consistent in both layouts. Only the desktop tools with an implementation.
        entries = re.findall(r'^\s*\{"kind": "(?:translation|doodle|pc)".*$', text, re.M)
        if len(entries) != 3 or text.count("const ITEMS := [") != 1:
            raise ValueError("Review PCVR toolbox")
        a = text.index("const ITEMS := [") + len("const ITEMS := [")
        text = text[:a] + "".join("\n\t"+e.strip() for e in entries) + text[text.index("\n]", a):]
    if name == "scripts/translation_service.gd":
        # A single untagged key cannot be associated with a service after a switch
        # to a previously saved keyless endpoint. Windows has no legacy store.
        text = change(text, '\tif keys.size() == 1 and keys.has(current): text = str(keys[current])\n'
                      '\telif not keys.is_empty(): text = JSON.stringify({"keys": keys})',
                      '\tif not keys.is_empty(): text = JSON.stringify({"keys": keys})')
        text = change(text, 'if not single.is_empty(): result[current] = single',
                      'if not single.is_empty(): return {}')
    if name == "scripts/i18n.gd":
        text = change(text, 'return {} if id == "en" else _read("ui/%s.json" % id)',
                      'return preload("res://pcvr/locale.gd").merge(id, {} if id == "en" else _read("ui/%s.json" % id))')
    if name == "scripts/player_menu.gd":
        # The eye shader straightens the picture here, after whatever else drew it: nothing to lock.
        text = change(text,'Turn it off in Plugins first.") if _perspective_on() else ""',
                      'Turn it off in Plugins first.") if false else ""')
        text = change(text,'and not _perspective_on() and _state.get("picture_interpolation", false)',
                      'and _state.get("picture_interpolation", false)')
    if name == "scripts/translation_settings.gd":
        text = change(text, """step.call("3. Copy the file into the headset's Download folder, then import")""",
                      """step.call("3. Copy the file to Downloads, then import it")""")
    if name == "scripts/subtitle_tool_page.gd":
        text = change(text, 'Methods.supports(menu.platform, "subtitle_tasks_request")',
                      'bool(defaults().get("subtitle_task_supported", false))')
        text = change(text, 'if chosen.operation == "play": menu.chosen.emit(str(chosen.uri), str(chosen.title))',
                      'if chosen.operation == "play":\n\t\t\t\tmenu.chosen.emit(str(chosen.uri), str(chosen.title))\n'
                      '\t\t\t\tmenu.setting_changed.emit("subtitle_task_command", {"operation":"attach", "id":chosen.id})')
    if name == "scripts/library_menu.gd":
        # Show the active fixed size without turning it into a variable-size
        # RVM or web option. A light size selection switches back to Lite.
        text = change(text, 'for value in ["256x256", "320x320", "384x384", "512x512"]:',
                      'var sizes := ["256x256", "320x320", "384x384", "512x512"]\n'
                      '\tvar fixed := str(settings.get("alpha_profile", ""))\n'
                      '\tif fixed in ["640x640", "768x768"]: sizes.append(fixed)\n'
                      '\tfor value: String in sizes:')
        text = change(text, 'if _mobi_comic(row):', 'if _mobi_comic(row) and PlatformMethods.supports(platform, "mobi_open"):')
        text = change(text, '"delete_effect", "move_scope",', '"delete_effect", "move_scope", "move_key",')
    if name == "scripts/background_audio_catalog.gd":
        text = change(text,"const MAX_BYTES := 64 * 1024 * 1024","const MAX_BYTES := 512 * 1024 * 1024")
        # Keep the original desktop loaders for existing media and the same
        # queue, timer, fade, seek, ownership and volume controls for new formats.
        text = change(text, 'var stream: AudioStream\n\tmatch extension(path):',
                      'var stream: AudioStream\n\tif extension(path) in EXTENSIONS and extension(path) not in DESKTOP_EXTENSIONS:\n\t\treturn preload("res://pcvr/music_decode.gd").load_track(path,MAX_BYTES)\n\tmatch extension(path):')
    if name == "scripts/background_audio_import.gd":
        text = change(text, ' or (not native_import and Catalog.extension(filename) not in Catalog.DESKTOP_EXTENSIONS)', '')
        text = change(text, 'match extension:\n\t\t"mp3":',
                      'if extension in Catalog.EXTENSIONS and extension not in Catalog.DESKTOP_EXTENSIONS:\n\t\treturn preload("res://pcvr/music_decode.gd").load_track(path,Catalog.MAX_BYTES)\n\tmatch extension:\n\t\t"mp3":')
    if name == "scripts/main.gd":
        text = change(text,'if key in ["picture_denoise", "picture_upscale", "picture_interpolation"] and bool(value) \\\n',
                      'if false and bool(value) \\\n')
        text = change(text, 'BackgroundAudio.Catalog.DESKTOP_EXTENSIONS.map', 'BackgroundAudio.Catalog.EXTENSIONS.map')
        # A sample's address and a voice's name stay out of the log.
        text = change(text, 'Log.record("setting_changed", {"key": key, "value": value})',
                      'Log.record("setting_changed", {"key": key, "value": str(value.get("operation", "")) if key == "narration_voice_manager" else value})')
    if name in ("scripts/background_audio.gd", "scripts/background_audio_import.gd", "scripts/audio_library.gd"):
        if name == "scripts/background_audio_import.gd":
            text = change(text, '"user://background_audio/imports"', '"user://"')
        if name in ("scripts/audio_library.gd","scripts/background_audio.gd"):
            text = change(text, '"user://background_audio"', '"user://"')
        if name == "scripts/background_audio.gd":
            # Every song goes through the bus that places it, not only those a native player reads.
            text = change(text, "return _native_token > 0 and not paused and", "return (_native_token > 0 or player.playing) and not paused and")
            # A song's two channels are not placed around the head, only in a scene (surround.gd).
            text = change(text, "not paused and not _surround_sent.is_empty()", 'not paused and _surround_sent not in ["", SoundField.SURROUND]')
            # A song of a folder elsewhere is fetched first; the player here opens files only.
            text = change(text, '\t_job = current; _job_generation = _generation; _thread = Thread.new()\n\tif _thread.start(Catalog.load_audio.bind(str(row.path))) != OK:',
                          """\tvar place := str(row.path)
	if preload("res://pcvr/songs.gd").remote(place):
		var there: Object = importer.platform
		place = there.songs.file("song", str(row.uri)) if is_instance_valid(there) and there.has_method("directory_song") else ""
		if place.is_empty():
			var asked := _generation
			_native_loading = is_instance_valid(there) and there.has_method("directory_song") and there.directory_song(str(row.uri), str(row.get("label", "")), _pc_song.bind(asked))
			if not _native_loading: error = "Audio file unavailable"; paused = true; _notify()
			return
	_job = current; _job_generation = _generation; _thread = Thread.new()
	if _thread.start(Catalog.load_audio.bind(place)) != OK:""")
            text += """
func _pc_song(path: String, asked: int) -> void:
	if asked != _generation: return
	_native_loading = false
	if path.is_empty(): error = "Audio file unavailable"; paused = true; _notify()
	elif not paused: _request()
	else: _notify()
"""
        if name == "scripts/audio_library.gd":
            text = change(text, 'directory.path_join("library.cfg")', 'directory.path_join("pcvr-audio-library.cfg")')
            text = change(text, 'directory.path_join("imports.cfg")', 'directory.path_join("pcvr-audio-imports.cfg")')
            text = change(text, 'if not id.begins_with("import_") or seen.has(id)',
                          'if local.get_file().get_basename() != "pcvr-audio-" + id or not preload("res://scripts/background_audio_import.gd").owned(local) or seen.has(id)')
        if name == "scripts/background_audio_import.gd":
            text = change(text, 'directory.path_join(id + "."', 'directory.path_join("pcvr-audio-" + id + "."')
            text = change(text, 'if not path.simplify_path().begins_with(directory.simplify_path() + "/"): return false',
                          'if not owned(path, true): return false')
            text = change(text, 'var partial := target + ".part"',
                          'var partial := target + "." + Crypto.new().generate_random_bytes(16).hex_encode() + ".part"')
            text = change(text, 'if FileAccess.file_exists(target):\n\t\tDirAccess.remove_absolute(partial)',
                          'if FileAccess.file_exists(target):\n\t\tDirAccess.remove_absolute(partial)\n\t\tif not owned(target, true): return {"error":"Audio file conflict"}')
            text += """
static func owned(path: String, verify := false) -> bool:
    var filename := path.get_file()
    if path!="user://"+filename or not RegEx.create_from_string("^pcvr-audio-import_[0-9a-f]{64}[.](mp3|wav|ogg|flac|m4a|opus|mka|ac3|eac3|dts|dtshd)$").search(filename): return false
    var parent := DirAccess.open("user://")
    if not parent or parent.is_link(filename): return false
    return not verify or not FileAccess.file_exists(path) or FileAccess.get_sha256(path)==filename.get_basename().trim_prefix("pcvr-audio-import_")
""".replace("    ", "\t")
    if name == "scripts/mpv_video_display.gd":
        # Keep the original validation, choices, track keys, persistence and restore
        # flow. PC re-decodes the selected raw bytes in place, retaining both delays.
        a = text.index("func subtitle_encoding_row(")
        b = text.index("func _raw_tracks(", a)
        part = text[a:b]
        check = 'PlatformMethods.supports(platform, "set_mpv_subtitle_encoding")'
        if part.count(check) != 2 or part.count("_remember_file") != 4:
            raise ValueError("Review subtitle encoding lifecycle")
        part = change(change(part, check,'has_method("_pc_encoding")'),"_remember_file", '_can_save_timing(local_uri) and not local_uri.begins_with("cloud://hidden115-")')
        part = change(part, 'platform.set_mpv_subtitle_encoding(', 'call("_pc_encoding", ')
        part = change(part, 'if subtitles.requested_track == int(pending.track_id):',
                      'if id != int(pending.track_id) and subtitles.requested_track == int(pending.track_id):')
        part = change(part, 'if dual_subtitles.state.requested_track == int(pending.track_id):',
                      'if id != int(pending.track_id) and dual_subtitles.state.requested_track == int(pending.track_id):')
        text = text[:a]+part+text[b:]
        a = text.index("func _sync_audio_timing()")
        b = text.index("func set_audio_delay(", a)
        part = change(text[a:b],"audio_track_id","timing_id")
        part = change(part, "var key := str(timing_id)", 'var timing_id := int(media.playback.get("details", {}).get("audio_track_id", audio_track_id))\n\tvar key := str(timing_id)')
        part = change(part, "if _remember_file else 0.0", "if _can_save_timing(local_uri) else 0.0")
        text = text[:a] + 'func _can_save_timing(_uri: String) -> bool:\n\treturn _remember_file\n\n' + part + text[b:]
        # The headset copies its compositor layer. Here the picture itself is measured, whatever shows it.
        text = change(text, '_layer_session and layer_rotation == 0 \\\n\t\tand not media.last_pair.is_empty() and PlatformMethods.supports(platform, "request_mpv_stereo_focus"):',
                      'call("pc_focus_frame")!=Vector2i.ZERO:')
        text = change(text, "frame = Vector2i(int(media.last_pair.width), int(media.last_pair.height))", 'frame = call("pc_focus_frame")')
        text = change(text, "autofocus.tick(platform, ", 'autofocus.tick(get("pc_focus"), ')
        text = change(text, "if not _remember_file: return true\n\treturn audio_timing.remember_track",
                      "if not _can_save_timing(uri): return true\n\treturn audio_timing.remember_track")
    if name == "scripts/frame_step.gd":
        # FFmpeg returns the frame containing the target. The displayed PTS
        # has already been rounded to milliseconds. Land inside the interval.
        text = change(text, 'int(_target_us() / 1000.0)',
                      '(ceili(_target_us() / 1000.0 + 0.5) if _target_us() > 0 else 0)')
    if name == "scripts/toolbox/pc_screen.gd":
        text = change(text,'var desktop: RefCounted','var pc_source: Node\nvar desktop: RefCounted')
        text = change(text,'func open(profile: int, head: Variant) -> bool:', '''func open(profile: int, head: Variant) -> bool:
	if is_instance_valid(pc_source):
		pixels = RESOLUTIONS[profile]
		desktop = pc_source.pc_page(self)
		_direct_failed = true
		reset_pose(head)
		return set_mode(0)''')
        # One decoder feeds the plain screen and the effects alike, without surfaces to hand over.
        text = change(text,'func _target(stereo: bool) -> bool:\n','func _target(stereo: bool) -> bool:\n\tif is_instance_valid(pc_source): return true\n')
        text = change(text,'func _create_page(with_matte: bool) -> RefCounted:\n',
                      'func _create_page(with_matte: bool) -> RefCounted:\n\tif is_instance_valid(pc_source): return pc_source.pc_effect(self)\n')
    if name == "scripts/toolbox/pc_desktop.gd":
        # Picture quality mode is drawn by remote.gd here.
        text = change(text,'if OS.has_feature("android") or not screen.desktop:','if true:')
        text = change(text,'platform = plugin\n\tscreen.preferences.load_preferences()',
                      'platform = plugin\n\tscreen.pc_source = plugin if is_instance_valid(plugin) and plugin.has_method("pc_page") else null\n\tscreen.preferences.load_preferences()')
    if name == "scripts/airplay_window.gd":
        text = change(text, 'if _remembered() and not _watching():', 'if _remembered() and not _watching() and not (host.get("book") and host.book.active):')
        text = change(text, 'if host.cast_session.busy_editor(): return',
                      'if host.cast_session.busy_editor() or (host.get("book") and host.book.active): return')
        # The original early return on lost XR focus precedes the PIN refresh.
        text = change(text,'status = data\n\tfor released', '''status = data
	if pairing_code!="" and (not data.get("foreground",true) or str(data.get("pin","")).is_empty()):
		pairing_code = ""; _last_pin = ""
		host.cast_session.refresh()
	for released''')
        # Borrow the Windows decoder's ImageTexture. Preserve the original host test path.
        text = change(text,"var texture: ExternalTexture","var texture")
        text = change(text,"if not _attach_layer(data):",'''if platform.has_method("attach_window"):
		texture = platform.attach_window(epoch)
		if not texture: return false
	elif not _attach_layer(data):''')
        text = change(text,'load("res://shaders/airplay_mirror.gdshader")',
                      'platform.mirror_shader() if platform.has_method("attach_window") else load("res://shaders/airplay_mirror.gdshader")')
    if name == "scripts/cast_session.gd":
        text = change(text, 'if is_instance_valid(airplay): airplay.return_to_pip()', '''if is_instance_valid(airplay):
		var returning: bool = airplay.player_mode and host.video.local_uri==airplay.player_uri()
		airplay.return_to_pip()
		if returning:
			host.video.close_video()
			host.video.cast_token = 0
			host.video.cast_navigation = {}''')
        text = change(text, 'if pending.is_empty() or _presented == int(pending.token): return',
                      'if pending.is_empty() or _presented == int(pending.token): return\n\tif host.get("book") and host.book.active: _hold("reading"); return')
        text = change(text, 'func _save_previous() -> void:',
                      'func _save_previous() -> void:\n\tif host.has_method("_pc_private_cast") and host.call("_pc_private_cast"): return')
        text = change(text, 'host.video.open_local(str(saved.uri), str(saved.title), int(saved.position), true, false, "", saved.metadata)\n\t\thost.video.restore_cast_view(saved.mode)',
                      'host.video.call("_pc_restore_cast", saved)')
    if name == "scripts/player_menu.gd":
        text = change(text, 'recording or (value.get("ready", false) and not value.get("clip_busy", false))',
                      'recording or (value.get("can_record", true) and value.get("ready", false) and not value.get("clip_busy", false))')
    if name == "scripts/danmaku_api.gd":
        # Clips are kept beside the player's own data, not in Android's folder for them.
        text = change(text, 'uri.get_base_dir().ends_with("/Movies/Thru3D")',
                      'uri.get_base_dir().ends_with("/Movies/Thru3D") or preload("res://pcvr/capture.gd").saved_here(uri)')
    if name == "scripts/video_capture.gd":
        text = change(text,'var value: Dictionary = video.bookmark_snapshot()',
                      'var value: Dictionary = _bridge().current_frame() if video.get("pc_exports") else video.bookmark_snapshot()')
        text = change(text,'value["loop_available"] = loop_available()',
                      'value["can_record"] = not video.get("pc_exports") or _bridge().can_record()\n\tvalue["loop_available"] = value.can_record and loop_available()')
        text = change(text, "video.platform", "_bridge()")
        text = change(text, 'if result.state == "saved": saved.emit(result)',
                      'if int(result.get("lead_us",0)) > 0:\n\t\t\t\tnotice += "\\n%.3f s → %.3f s (−%.3f s)" % [result.start_us/1000000.0,result.end_us/1000000.0,result.lead_us/1000000.0]\n\t\t\tif result.state == "saved": saved.emit(result)')
        text += '\nfunc _bridge() -> Object:\n\treturn video.get("pc_exports") if video.get("pc_exports") else video.platform\n'
    if name == "scripts/panorama_tiles.gd":
        text = change(text,'_thread.start(_decode.bind(str(report.path),stereo),Thread.PRIORITY_LOW)',
                      '_thread.start(platform.decode_job(report) if platform.has_method("decode_job") else _decode.bind(str(report.path),stereo),Thread.PRIORITY_LOW)')
    if name == "scripts/archive_panel.gd":
        # Projected PC windows and the VR mirror must not reveal the password book.
        text = change(text, 'func(): return menu.visible and opened and pending == 0)',
                      'func(): return menu.visible and opened and pending == 0, false, true)')
        text = change(text, 'menu._fit_title(password if not password.is_empty()',
                      'menu._fit_title("•".repeat(mini(16,password.length())) if not password.is_empty()')
        text = change(text, 'menu._tips[INPUT] = password', 'menu._tips.erase(INPUT)')
        text = change(text, 'menu._fit_title(value, "", 0.83, 20)',
                      'str(page*5+i+1)+"    "+"•".repeat(mini(16,value.length()))')
        text = change(text, 'menu._tips[SELECT+i] = value', 'menu._tips.erase(SELECT+i)')
    if name == "scripts/photo_portrait_splat.gd":
        text = change(text,'host.platform','host.get("splat")')
        text = change(text,'str(host._display_depth_data.get("portrait_data", {}).get("source_mask",""))','"mask" if host.get("_portrait_texture") else ""')
        text = change(text,'mask = Raw.read(mask_path, 4096, 8388608)','mask = depth.get_meta("mask",null)')
        # The depth on screen may be the fast model's, or already limited for a flat pair.
        text = change(text,'if data.has("image") and (data.get("model","quality") == "quality" or not Methods.supports(host.get("splat"),"prepare_photo_scene_depth")):','if false:')
    if name == "scripts/model_viewer/model_viewer.gd":
        text = change(text,'supports(app.photo.platform, "save_photo_splat")','supports(app.photo.get("splat"), "save_photo_splat")')
        text = change(text,'int(item().get("splats", 0)), app.photo.platform)','int(item().get("splats", 0)), app.photo.splat)')
        text = change(text,'"Download/Thru3D/Portraits"','"Downloads/Thru3D/Portraits"')
    if name == "scripts/photo_animation.gd":
        # The Windows decoder process answers for the plugin (motion.gd).
        text = change(text, "host.platform", 'host.get("motion")')
    if name == "scripts/photo_display.gd":
        text = change(text, 'not Methods.supports(platform, "pdf_retain") or not platform.pdf_retain(pdf_key)',
                      'not has_method("_page_owner") or not call("_page_owner") or not call("_page_owner").pdf_retain(pdf_key)')
        text = change(text, 'and Methods.supports(platform, "pdf_close"): platform.pdf_close(_pdf_session)',
                      'and has_method("_page_owner") and call("_page_owner"): call("_page_owner").pdf_close(_pdf_session)')
        # An archive page may be password protected. Never persist decoded pages
        # via the separate container-cover or page-thumbnail paths.
        text = change(text, 'if archive_mode and foreground and decode_index == 0',
                      'if archive_mode and foreground and decode_index == 0 and not preload("res://scripts/pdf_pages.gd").container_page(str(queue[0].uri))')
        text = change(text, 'and preload("res://scripts/pdf_pages.gd").page(str(queue[decode_index].uri))',
                      'and preload("res://scripts/pdf_pages.gd").container_page(str(queue[decode_index].uri))')
        text = change(text, 'if result.has("thumbnail") and local_uri != ephemeral_uri',
                      'if result.has("thumbnail") and not preload("res://scripts/pdf_pages.gd").container_page(local_uri) and local_uri != ephemeral_uri')
        text = change(text,'panorama_tiles.configure(_metadata,platform)',
                      'panorama_tiles.configure(_metadata,get("regions") if get("regions")!=null else platform)')
        text = change(text, 'if int(header.width) > 8192 or int(header.height) > 8192 or int(header.width) * int(header.height) > 32 * 1024 * 1024:\n\t\treturn {"error": "Image too large"}',
                      '''var detail := pc_bytes.is_empty() and not raw and preload("res://pcvr/panorama.gd").eligible(path,header)
	var pc_large: Image = null
	if not detail and not raw and not extended_image and preload("res://pcvr/photo_codec.gd").oversize(header):
		if job.get("prefetch", false): return {"uncached":true,"info":info}
		pc_large = preload("res://pcvr/photo_codec.gd").fit(path,pc_bytes,1024 if job.get("pc_thumbnail_only",false) else 16384)
		if not pc_large: return {"error": "Image too large"}''')
        # The shared player waits for the final look only where the plugin converts. PC decides in photo.gd.
        text = change(text,'(_portrait_switching or _requires_depth(index, _metadata) or ',
                      '(_portrait_switching or _requires_depth(index, _metadata) or (has_method("_pc_waits") and call("_pc_waits")) or ')
        # A spatial photo's relief: the answer comes from photo_splat.gd.
        for before in ('platform,"prepare_photo_scene_depth"','platform,"cancel_photo_scene_depth"','platform.prepare_photo_scene_depth(','platform.cancel_photo_scene_depth('):
            text = change(text,before,before.replace("platform",'get("splat")',1))
        text = change(text,'''			thumbnail = image.duplicate() as Image
			var ratio := 384.0 / maxf(image.get_width(), image.get_height())
			thumbnail.resize(maxi(1, int(image.get_width() * ratio)), maxi(1, int(image.get_height() * ratio)), Image.INTERPOLATE_BILINEAR)''',
                      '''			var eye := Vector2i(image.get_width() / (2 if info.get("native_stereo", false) else 1), image.get_height())
			thumbnail = image.duplicate() as Image if eye == image.get_size() else image.get_region(Rect2i(Vector2i.ZERO, eye))
			var ratio := 384.0 / maxf(eye.x, eye.y)
			thumbnail.resize(maxi(1, int(eye.x * ratio)), maxi(1, int(eye.y * ratio)), Image.INTERPOLATE_BILINEAR)''')
        text = change(text,'if raw or header.codec == "rgba":','''if detail:
		image = preload("res://pcvr/panorama.gd").overview(path,Vector2i(width,height))
		if not image: return {"error":"Image unavailable"}
		info.region_source = path
	elif raw or header.codec == "rgba":''')
        text = change(text, 'if header.is_empty() or int(header.width) <= 0 or int(header.height) <= 0:', """var extended_image: Image
	var pc_still := {} if raw else preload("res://pcvr/photo_codec.gd").still(path,pc_bytes,job.get("pc_thumbnail_only",false),job.get("prefetch",false))
	if pc_still.has("later"): return {"uncached":true}
	if not pc_still.is_empty():
		extended_image = pc_still.image
		header = pc_still.header
	elif not raw and header.is_empty() and (Info.is_image(path) or not pc_bytes.is_empty()):
		extended_image = preload("res://pcvr/panorama.gd").extended(path,pc_bytes)
		if extended_image:
			header = {"width":extended_image.get_width(),"height":extended_image.get_height(),"codec":"rgba","orientation":1}
	if header.is_empty() or int(header.width) <= 0 or int(header.height) <= 0:""")
        text = change(text,'elif raw or header.codec == "rgba":','elif extended_image:\n\t\timage = extended_image\n\telif raw or header.codec == "rgba":')
        text = change(text,'if not raw and header.codec != "rgba":','if pc_large:\n\t\timage = pc_large\n\telif not detail and not raw and header.codec != "rgba":')
        text = change(text,'var spread := job.has("magazine_first")',
                      'if job.get("pc_thumbnail_only",false) and thumbnail:\n\t\treturn {"jpeg":Thumbnails.encode(thumbnail),"facts":{"kind":"image","width":int(info.get("pc_width",width)),"height":int(info.get("pc_height",height))}}\n\tvar spread := job.has("magazine_first")')
        text = change(text, 'var width := int(info.get("width", 0)); var height := int(info.get("height", 0))\n\tif uri.is_empty()',
                      'var width := int(info.get("pc_width", info.get("width", 0))); var height := int(info.get("pc_height", info.get("height", 0)))\n\tif uri.is_empty()')
        text = change(text, 'info.merge(job.info, true)',
                      'info.merge(job.info, true)\n\tvar captured: Dictionary = preload("res://pcvr/capture.gd").read_layout(path)\n\tif not captured.is_empty(): info.capture_mode = captured')
        text = change(text, 'if not platform:\n\t\tvar path := MediaUri.decode_path(str(item.uri).trim_prefix("file://"))',
                      'if not platform and has_method("_pc_remote") and call("_pc_remote",str(item.uri)):\n\t\tcall("_pc_open_remote",_request,item.uri)\n\telif not platform and str(item.uri).begins_with("pcvr-cast://"):\n\t\t_on_ready(_request, JSON.stringify({"state":"ready","path":item.uri}))\n\telif not platform:\n\t\tvar path := MediaUri.decode_path(str(item.uri).trim_prefix("file://"))')
        # A neighbour on a server is really fetched. Its address looks like an absolute path to Godot.
        text = change(text, """	if not platform:
		var path := MediaUri.decode_path(uri.trim_prefix("file://"))
		_on_ready(id, JSON.stringify({"state": "ready", "path": path}) if path.is_absolute_path()""",
                      """	if not platform and has_method("_pc_remote") and call("_pc_remote",uri): call("_pc_open_ahead",id,uri)
	elif not platform:
		var path := MediaUri.decode_path(uri.trim_prefix("file://"))
		_on_ready(id, JSON.stringify({"state": "ready", "path": path}) if path.is_absolute_path() and not path.contains("://")""")
        text = change(text, """	if cached.is_empty(): cached = _recent_files.get(target, {})
	_promoted""", """	if cached.is_empty(): cached = _recent_files.get(target, {})
	if not cached.is_empty() and has_method("_pc_usable") and not call("_pc_usable",cached):
		_drop_prefetch(target); _recent_files.erase(target); cached = {}
	_promoted""")
        text = change(text, """_decoding = _next_decode if foreground else _prefetch_decode
""", """_decoding = _next_decode if foreground else _prefetch_decode
		if has_method("_pc_attach"): call("_pc_attach",_decoding)
""")
        text = change(text, 'var raw: bool = job.info.get("raw_rgba", false)',
                      'var pc_bytes := PackedByteArray()\n\tif job.has("pc_loader"):\n\t\tpc_bytes = job.pc_loader.call()\n\t\tif pc_bytes.is_empty(): return {"error":"Image unavailable"}\n\tvar raw: bool = job.info.get("raw_rgba", false)')
        text = change(text, 'if raw else Info.read_header(path)',
                      'if raw else (Info.inspect_header(pc_bytes.slice(0,1048576)) if not pc_bytes.is_empty() else Info.read_header(path))')
        text = change(text, 'var bytes := FileAccess.get_file_as_bytes(path)',
                      'var bytes := pc_bytes if not pc_bytes.is_empty() else FileAccess.get_file_as_bytes(path)')
        text = change(text, 'if orientation >= 5 and orientation <= 8 and int(header.width)',
                      'if pc_bytes.is_empty() and orientation >= 5 and orientation <= 8 and int(header.width)')
    if name == "scripts/media_uri.gd":
        # What a deleted folder held is told by how its address begins.
        text = change(text, 'else folder.trim_suffix("/") + "/"', 'else preload("res://pcvr/files.gd").below(folder)')
    if name == "scripts/quick_media_move.gd":
        text = change(text, 'uri.get_base_dir().get_file().to_lower()', '_pc_folder(uri).get_file().to_lower()')
        text = change(text, 'entry.row.uri.get_base_dir() == uri.get_base_dir()', '_pc_folder(entry.row.uri) == _pc_folder(uri)')
        text = change(text, 'str(e.get("uri", "")).get_base_dir() == row.uri.get_base_dir()',
                      '_pc_folder(str(e.get("uri", ""))) == _pc_folder(row.uri)')
        text += """
static func _pc_folder(uri: String) -> String:
    if uri.begins_with("file://"):
        return preload("res://scripts/media_uri.gd").decode_path(uri.trim_prefix("file://")).get_base_dir()
    return uri.get_base_dir()
""".replace("    ", "\t")
    if name == "scripts/library_move.gd":
        text = change(text, 'folder().begins_with("/")', 'folder().substr(1, 2) == ":/"')
        text = change(text, 'uri.begins_with("file:///")', 'uri.begins_with("file://")')
    if name == "scripts/library_file_actions.gd":
        text = change(text, 'menu.PlatformMethods.supports(menu.platform, "subtitle_tasks_request")',
                      'menu.settings_provider.is_valid() and menu.settings_provider.call().get("subtitle_defaults", {}).get("subtitle_task_supported", false)')
        # Files of this PC go to its own Recycle Bin, so putting them aside is only offered on a share.
        text = change(text, 'return Move.supported(row) and not', 'return Move.supported(row) and not str(row.get("uri", "")).begins_with("file://") and not')
        text = change(text, '\tmenu._label(menu.I18n.t(effect), Vector3(0.13, -0.01, 0.004), 18)',
                      '\tif items.all(func(item): return str(item.get("uri", "")).begins_with("file://")): effect = "Moves to the Recycle Bin"\n'
                      '\tmenu._label(menu.I18n.t(effect), Vector3(0.13, -0.01, 0.004), 18)')
    if name == "scripts/subtitle_tasks.gd":
        # The desktop queue owns the cues. Keep the common batch, prompt, cooldown and cache logic.
        text = change(text, "JSON.parse_string(video.platform.subtitle_translation_work())",
                      'self.call("_pc_work")')
        text = change(text, "store(video.platform, _work, rows, translator, _sent)",
                      "store(self, _work, rows, translator, _sent)")
        # A film is opened when its turn comes, so its own card says why it could not be.
        text = change(text, "}.get(reason, label)\n\tvar result := I18n.t(label)",
                      "}.get(reason, label)\n"
                      '\tif state == "error" and (reason in MOVED or ADD_ERRORS.has(reason)): return add_error_text(reason)\n'
                      "\tvar result := I18n.t(label)")
    if name == "scripts/file_mode_memory.gd":
        text = change(text, 'var directory := "user://settings"', '''var directory := "user://"
var _pc_scope := "pcvr-settings-"
var _pc_page := ""''')
        text = change(text, '\tdirectory = path\n', '''\tif path in ["user://settings", "user://photo_settings", "user://atmosphere"]:
\t\t_pc_scope = "pcvr-" + path.get_file() + "-"
\t\tdirectory = "user://"
\telse: directory = path
''')
        text = change(text, 'return directory.path_join("pages").path_join(_bank_path(0).get_file().trim_suffix("_0.json"))',
                      '''return directory

func _pc_path(prefix: String, bank: int) -> String:
\treturn directory.path_join(prefix + "-" + _bank_path(bank).get_file())''')
        text = change(text, 'get_script().new(_page_root().path_join(prefix))',
                      'get_script().new(directory)\n\tpage._pc_scope = _pc_scope\n\tpage._pc_page = prefix + "-"')
        text = change(text, 'not DirAccess.dir_exists_absolute(root.path_join(prefix))',
                      'not FileAccess.file_exists(_pc_path(prefix,0)) and not FileAccess.file_exists(_pc_path(prefix,1))')
        text = change(text, 'for prefix in folder.get_directories():', '''for filename in folder.get_files():
\t\t\tvar prefix := filename.get_slice("-",0)
\t\t\tif filename not in [_pc_path(prefix,0).get_file(),_pc_path(prefix,1).get_file()] or prefix in prefixes: continue''')
    if ("func _bank_path(bank: int)" in text) != (name in BANK_SCRIPTS):
        raise ValueError("Review Windows bank storage: " + name)
    if name in BANK_SCRIPTS:
        text, matches = re.subn(r'directory\.path_join\("(\w+_%d\.json)" % bank\)',
                      r'directory.path_join(_pc_page + _pc_scope + "\1" % bank)', text)
        if matches != 1:
            raise ValueError("Review Windows storage pattern: " + name)
    if name == "scripts/recent_files.gd":
        text = change(text, '"recent_progress.json"', '"pcvr-recent_progress.json"')
    if name == "scripts/builtin_experience.gd":
        # The bundled books, models, video and cards have duplicate basenames.
        # Keep the member's category and never claim ownership of all neighbours.
        text = change(text, 'const CACHE_DIR := "user://builtin_experience"', 'const CACHE_DIR := "user://"')
        text = change(text, 'const STAMP := ".ready.json"', 'const STAMP := "pcvr-demo.ready.json"')
        text = change(text, 'file_uri(ProjectSettings.globalize_path(CACHE_DIR)) + "/"',
                      'file_uri(OS.get_user_data_dir().simplify_path().path_join("pcvr-demo-"))')
        text = change(text, 'var root := ProjectSettings.globalize_path(cache_dir)',
                      'var root := ProjectSettings.globalize_path(cache_dir).simplify_path()')
        text = change(text, 'root.path_join(file)', 'root.path_join("pcvr-demo-" + str(file).replace("/", "-"))')
        text = change(text, '".pack.tmp"', '"pcvr-demo.pack.tmp"')
    if name == "scripts/scenery_controller.gd":
        # Scenes, panoramas and things to place are picked in the headset, as on the standalone player.
        text = change(text, 'var use_native_dialogs := not Engine.has_singleton("QuestPlayer")', 'var use_native_dialogs := false')
        text = change(text, 'app.settings_path.get_base_dir().path_join("background_library")',
                      'app.settings_path.get_base_dir()')
    if name in ("scripts/app_background.gd", "scripts/background_library.gd"):
        text = change(text, '"user://background_library"', '"user://"')
        if name == "scripts/app_background.gd":
            text = change(text, '"user://backgrounds"', '"user://"')
            text = change(text, '"custom_', '"pcvr-custom_')
            text = change(text, 'var filename := clean.get_file().trim_suffix(".image")',
                          'if not clean.get_file().begins_with("pcvr-bg-"): return false\n\tvar filename := clean.get_file().trim_prefix("pcvr-bg-").trim_suffix(".image")')
        else:
            text = change(text, 'directory.path_join(id + ', 'directory.path_join("pcvr-bg-" + id + ')
            text = change(text, '"catalog.', '"pcvr-bg-catalog.')
            text = change(text, '"source_%d.pending"', '"pcvr-bg-source_%d.pending"')
    if name == "scripts/bookmark_store.gd":
        text = change(text, '"%s_%d.json"', '"pcvr-mark-%s_%d.json"')
        text = change(text, 'if filename.length() != 71', 'if not filename.begins_with("pcvr-mark-"): continue\n\t\tvar leaf := filename.trim_prefix("pcvr-mark-")\n\t\tif leaf.length() != 71')
        text = change(text, 'filename.substr(64, 2)', 'leaf.substr(64, 2)')
        text = change(text, 'filename.left(64)', 'leaf.left(64)')
    if name == "scripts/favorite_store.gd":
        text = change(text, '"favorites.json"', '"pcvr-favorites.json"')
        text = change(text, '"favorites.vault"', '"pcvr-favorites.vault"')
    if name == "scripts/chosen_preview.gd":
        text = change(text, '"user://chosen_previews"', '"user://"')
        text = change(text, 'const PREFIX := "chosen-"', 'const PREFIX := "pcvr-chosen-"')
    if name == "scripts/thumbnail_cache.gd":
        text = change(text, 'DIRECTORY + "/index.bin"', '"user://pcvr-index.bin"')
        text = change(text, 'DIRECTORY.path_join(digest + ".jpg")', 'DIRECTORY.path_join("pcvr-thumb-" + digest + ".jpg")')
        # A scene or the whole app may close while its light is being read from the film.
        text = change(text, '\tvar image := viewport.get_texture().get_image()', '\tif not is_instance_valid(viewport): return null\n\tvar image := viewport.get_texture().get_image()')
        text = change(text, 'return name.length() == 44', 'if not name.begins_with("pcvr-thumb-"): return false\n\tname = name.trim_prefix("pcvr-thumb-")\n\treturn name.length() == 44')
        text = change(text, 'var digest := name.get_basename()', 'var digest := name.get_basename().trim_prefix("pcvr-thumb-")')
        text = change(text, '"index.bin', '"pcvr-index.bin')
        text = change(text, '"references.bin"', '"pcvr-references.bin"')
        text = change(text, 'var path := DIRECTORY.path_join(name)\n\tif DirAccess.remove_absolute',
                      'if not _generated_image(name): return false\n\tvar path := DIRECTORY.path_join(name)\n\tif DirAccess.remove_absolute')
        text = change(text, 'for name: String in records:\n\t\tif scope ==',
                      'for name: String in records:\n\t\tif not _generated_image(name): continue\n\t\tif scope ==')
    # The pages of a folder and the pictures of the wall and the windows come from the PC sources.
    if name == "scripts/photo_display.gd":
        text = change(text, 'directory.platform = platform; directory.start(context)',
                      'directory.platform = get("directory_source") if get("directory_source") else platform; directory.start(context)')
    if name == "scripts/photo_gallery.gd":
        text = change(text, 'previews.platform = photo.platform', 'previews.platform = photo.get("directory_source") if photo.get("directory_source") else photo.platform')
    if name == "scripts/video_pip.gd":
        text = change(text, 'images.platform = owner.platform', 'images.platform = owner.get("sources") if owner.get("sources") else owner.platform')
    if name == "scripts/photo_preview_cache.gd":
        text = change(text, 'var stem := name.trim_suffix(".json")', 'if not name.begins_with("pcvr-photo-"): return false\n\tvar stem := name.trim_prefix("pcvr-photo-").trim_suffix(".json")')
        text, matches = re.subn(r'DIRECTORY\.path_join\(([^;\n]+?) \+ "\.t3di"\)',r'DIRECTORY.path_join("pcvr-photo-" + \1 + ".t3di")',text)
        if matches != 3:
            raise ValueError("Review photo preview cache paths")
    # This includes generic directory redirects. Report removed, moved or
    # newly introduced paths until the corresponding scope is reviewed.
    observed = {}
    for key in ("diagnostics", "settings", "thumbnails", "bookmarks", "favorites", "photo_gallery_previews"):
        for old, new in (("user://"+key+"/", "user://pcvr-"), ('"user://'+key+'"', '"user://"')):
            if old == '"user://settings"' and name == "scripts/file_mode_memory.gd":
                continue
            if old in text:
                observed[old] = text.count(old)
                text = text.replace(old, new)
    if observed != PORTABLE_PATHS.get(name, {}):
        raise ValueError(f"Review Windows directory redirects in {name}: {observed}")
    # On Windows the root-only custom directory ends in a slash. Godot's
    # user:// DirAccess then refuses that exact directory, although file
    # operations succeed. Normalize the path before opening the directory.
    for leaf, key in (("file_mode_memory", "root"), ("bookmark_store", "directory"),
                      ("photo_preview_cache", "DIRECTORY"), ("thumbnail_cache", "DIRECTORY"), ("chosen_preview", "DIRECTORY"),
                      ("library_menu", '"user://"')):
        if name == f"scripts/{leaf}.gd":
            text = change(text, f"DirAccess.open({key})",
                          f"DirAccess.open(ProjectSettings.globalize_path({key}).simplify_path())")
    return text

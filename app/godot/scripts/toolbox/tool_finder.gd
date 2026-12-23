extends MeshInstance3D
## Small binocular composition aid. The marks surround the subject, not the
## sensor bounds. The actual crop depends on both cameras' calibration.
const UiTheme := preload("res://scripts/ui_theme.gd")
const MARKS := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform float countdown = -1.0;
uniform float level = 0.0;
uniform bool photo = false;
uniform bool scanning = false;
uniform bool retry_depth = false;
uniform float accepted = 0.0;
uniform vec2 sensor = vec2(0.0);
uniform bool thirds = false;
uniform vec4 recording = vec4(0.0); // corner colour and whether it applies

float dash(vec2 p, vec2 half_size) {
	return length(max(abs(p)-half_size, vec2(0.0)));
}
void fragment() {
	bool camera = sensor.x > 0.;
	vec2 p = (UV-vec2(0.5))*(camera ? sensor+vec2(24.) : vec2(500.,340.));
	vec2 a = abs(p);
	float aa = clamp(fwidth(p.x),0.7,4.0);
	vec3 mint = vec3(.18,1.,.72);
	vec3 ink = retry_depth ? vec3(1.,.65,.16) : (scanning ? mint : vec3(1.));
	float radius = countdown < 0. ? 9. : 24.;
	float d = abs(length(p)-radius);
	float bright = 0.;
	if (countdown >= 0.) {
		float angle = atan(p.x,-p.y)/6.2831853;
		bright = step(fract(angle+1.),countdown);
		ink = mix(vec3(.72),mint,bright);
		d -= 1.5*bright;
	}
	if (photo && countdown < 0.) {
		// Horizon rolls relative to the camera. A break leaves the subject visible.
		float y = level*p.x;
		float crossbar = dash(vec2(a.x-64.,p.y), vec2(7.,.3));
		float bubble = dash(vec2(a.x-41.,p.y-y),vec2(12.,.3));
		if (bubble < d && bubble < crossbar) {
			ink = abs(level) < .035 ? mint : vec3(1.,.68,.22);
		}
		d = min(d,min(crossbar,bubble));
	}
	vec2 corner = a - (camera ? sensor*.5 : (photo ? vec2(205.,124.) : vec2(122.)));
	float mark = min(dash(corner+vec2(13.,0.),vec2(13.,.7)),dash(corner+vec2(0.,13.),vec2(.7,13.)));
	if (mark < d) {
		d = mark - accepted;
		ink = mix(retry_depth ? vec3(1.,.65,.16) : vec3(.95),mint,accepted);
		ink = mix(ink,recording.rgb,recording.a);
	}
	float line = 1.-smoothstep(1.,1.+aa,d);
	float outline = 1.-smoothstep(2.6,2.6+aa,d);
	ALBEDO = mix(vec3(.012,.026,.033),ink,line);
	ALPHA = mix(.52,.97,line)*outline;
	if (camera && thirds && max(corner.x,corner.y)<0.) {
		vec2 grid = abs(a-sensor/6.);
		float stroke = .34*(1.-smoothstep(.5,.5+aa,min(grid.x,grid.y)));
		if (stroke>ALPHA) { ALBEDO = vec3(1.); ALPHA = stroke; }
	}
}
"""
var _material := ShaderMaterial.new()
var _accepted := -1000
var _views := 0

func _ready() -> void:
	set_meta("menu_overlay_own",true)
	top_level = true
	visible = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var plane := QuadMesh.new()
	plane.size = Vector2(.50,.34)
	mesh = plane
	var program := Shader.new()
	program.code = MARKS
	_material.shader = program
	_material.render_priority = 5
	material_override = _material

func aim(head: Transform3D, unit: float, kind: String, deadline: int, views: int, retry: bool,
		frame := Vector2.ZERO, grid := false, duration := 2000, recording := false) -> void:
	var now := Time.get_ticks_msec()
	if views > _views: _accepted = now
	_views = views
	global_transform = head*Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*unit),Vector3.FORWARD*unit)
	var size := frame+Vector2(.024,.024) if frame.x>0 else Vector2(.5,.34)
	if mesh.size != size: mesh.size = size
	_material.set_shader_parameter("sensor",frame*1000.)
	_material.set_shader_parameter("thirds",grid)
	var red := UiTheme.color("record")
	_material.set_shader_parameter("recording",Vector4(red.r,red.g,red.b,1.0) if recording else Vector4.ZERO)
	_material.set_shader_parameter("photo",kind == "stereo")
	_material.set_shader_parameter("scanning",views > 0 and frame.x==0)
	_material.set_shader_parameter("retry_depth",retry)
	_material.set_shader_parameter("accepted",clampf(1.0-(now-_accepted)/360.0,0.,1.))
	_material.set_shader_parameter("countdown",clampf(1.-(deadline-now)/float(duration),0.,1.) if deadline > 0 else -1.)
	var up := head.basis.inverse()*Vector3.UP
	_material.set_shader_parameter("level",clampf(up.x/maxf(.001,up.y),-.42,.42) if up.y > .15 else 0.)
	visible = true

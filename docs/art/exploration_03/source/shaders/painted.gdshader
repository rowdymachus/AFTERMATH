shader_type spatial;
render_mode specular_disabled, diffuse_lambert_wrap;
// ONE material for every solid thing: timber, daub, stone, straw, bark, iron.
// paint_tex holds four grey brush-stroke pictures, one per channel; UV2.y picks one:
// 0 wood, 1 broad dabs (stone, daub, iron), 2 straw, 3 bark.
// COLOR.rgb = the painted colour, 1 - COLOR.a = how much moss may grow here.
uniform sampler2D paint_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec3 moss_color : source_color = vec3(0.37, 0.40, 0.19);
varying vec3 wpos;
varying vec3 wn;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	// broad strokes, plus the same picture much smaller for close-up detail
	vec4 t = texture(paint_tex, UV) * 0.74 + texture(paint_tex, UV * 3.3 + 0.37) * 0.26;
	t = clamp((t - 0.5) * 1.05 + 0.5, 0.0, 1.0);
	float k = UV2.y;
	float p = k < 0.5 ? t.r : (k < 1.5 ? t.g : (k < 2.5 ? t.b : clamp((t.a - 0.5) * 1.25 + 0.5, 0.0, 1.0)));
	vec3 c = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	// painter's rule: darks lean cool, lights lean warm
	c *= mix(vec3(0.60, 0.63, 0.69), vec3(1.36, 1.33, 1.27), p);
	float n = mix(texture(noise_tex, vec2(wpos.x + wpos.z, wpos.y) * 0.45).r, texture(noise_tex, wpos.xz * 0.45).r, smoothstep(0.45, 0.75, abs(wn.y)));
	float m = (1.0 - COLOR.a) * smoothstep(0.50, 0.68, n * 0.6 + wn.y * 0.40 + max(-wn.z, 0.0) * 0.14 + (p - 0.5) * 0.25);
	ALBEDO = mix(c, pow(moss_color, vec3(1.0)) * mix(0.6, 1.3, p), m * 0.85);
	ROUGHNESS = 1.0;
}

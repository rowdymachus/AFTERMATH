shader_type spatial;
render_mode cull_disabled, specular_disabled, diffuse_lambert_wrap, alpha_to_coverage;
// Leaves for trees and bushes. COLOR.rgb = tint, UV2.x = 1 solid inner shape / 0 leaf card,
// UV2.y = how much the wind moves it.
uniform sampler2D leaf_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform float wind = 0.06;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float s = sin(TIME * 1.3 + w.x * 0.8 + w.z * 0.6) + 0.5 * sin(TIME * 2.9 + w.y * 1.7 + w.x);
	VERTEX.xz += vec2(s, s * 0.6) * wind * UV2.y;
}

void fragment() {
	vec4 t = texture(leaf_tex, UV);
	ALBEDO = t.rgb * pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	ALPHA = max(t.a, UV2.x);
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(leaf_tex, 0));
	BACKLIGHT = ALBEDO * 0.35;
	ROUGHNESS = 1.0;
	// keep the soft, ball-shaped shading on both sides of a card
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}

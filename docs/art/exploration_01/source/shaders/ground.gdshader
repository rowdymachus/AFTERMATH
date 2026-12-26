shader_type spatial;
render_mode specular_disabled, diffuse_lambert_wrap;
#include "meadow_common.gdshaderinc"
uniform sampler2D paint_tex : repeat_enable, filter_linear_mipmap_anisotropic;
varying vec2 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	// COLOR.r = trodden earth, 0..1
	float broad = texture(noise_tex, wp * 0.017).r;
	float fine = texture(noise_tex, wp * 0.19).r;
	float dab = texture(paint_tex, wp * 0.42).g;
	float dab2 = texture(paint_tex, wp.yx * 0.15).g;
	vec3 g = grass_color(broad, fine) * mix(0.72, 1.24, dab * 0.6 + dab2 * 0.4);
	vec3 e = earth * mix(vec3(0.58, 0.60, 0.66), vec3(1.32, 1.27, 1.16), dab);
	float w = smoothstep(0.38, 0.62, COLOR.r + (dab - 0.5) * 0.35 + (fine - 0.5) * 0.5);
	ALBEDO = mix(g, e, w);
	ROUGHNESS = 1.0;
}

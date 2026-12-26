shader_type spatial;
render_mode specular_disabled;
#include "meadow_common.gdshaderinc"

varying vec2 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	float broad = texture(noise_tex, wp * 0.017).r;
	float fine = texture(noise_tex, wp * 0.19).r;
	float grit = texture(noise_tex, wp * 0.83).r * 0.5 + texture(noise_tex, wp.yx * 2.9).r * 0.5;
	vec3 g = grass_color(broad, fine) * mix(0.68, 1.26, grit);
	vec3 e = earth * mix(0.6, 1.35, grit);
	ALBEDO = mix(g, e, worn_amount(wp, fine) * 0.85);
	ROUGHNESS = 1.0;
}

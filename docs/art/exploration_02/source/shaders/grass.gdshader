shader_type spatial;
render_mode cull_disabled, specular_disabled;
#include "meadow_common.gdshaderinc"

varying vec3 tint;

void vertex() {
	// UV.y: 0 at the root, 1 at the tip
	vec2 root = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xz;
	float broad = textureLod(noise_tex, root * 0.017, 0.0).r;
	float fine = textureLod(noise_tex, root * 0.19, 0.0).r;
	float keep = 1.0 - smoothstep(0.1, 0.6, worn_amount(root, fine));
	VERTEX *= keep;
	float sway = sin(TIME * 1.6 + root.x * 0.7 + root.y * 0.5) * 0.05;
	VERTEX.x += sway * UV.y * UV.y * keep;
	tint = grass_color(broad, fine) * mix(0.8, 1.3, UV.y);
}

void fragment() {
	ALBEDO = tint;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ROUGHNESS = 1.0;
}

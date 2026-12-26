shader_type spatial;
render_mode cull_disabled, specular_disabled, diffuse_lambert_wrap;
// Small plants and dead leaves: plain painted colour, soft light, a little wind (UV.y = height).
void vertex() {
	vec2 root = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xz;
	VERTEX.x += sin(TIME * 1.5 + root.x * 0.9 + root.y * 0.6) * 0.03 * UV.y * UV.y;
}

void fragment() {
	ALBEDO = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	NORMAL = normalize(mix(FRONT_FACING ? NORMAL : -NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, 0.6));
	ROUGHNESS = 1.0;
}

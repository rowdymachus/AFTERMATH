shader_type sky;
// Still, painted-looking day sky. No TIME used, so it is drawn into the light cubemap once.
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec3 top_color : source_color = vec3(0.24, 0.46, 0.74);
uniform vec3 horizon_color : source_color = vec3(0.72, 0.82, 0.87);
uniform vec3 below_color : source_color = vec3(0.40, 0.46, 0.33);
uniform vec3 cloud_color : source_color = vec3(1.0, 0.98, 0.94);
uniform float cloud_cover = 0.5;

void sky() {
	float h = EYEDIR.y;
	vec3 c = mix(horizon_color, top_color, pow(clamp(h, 0.0, 1.0), 0.55));
	if (h > 0.02) {
		vec2 p = EYEDIR.xz / (h + 0.18);
		float n = textureLod(noise_tex, p * 0.11, 0.0).r * 0.7 + textureLod(noise_tex, p * 0.37, 0.0).r * 0.3;
		float cl = smoothstep(1.0 - cloud_cover, 1.25 - cloud_cover, n) * smoothstep(0.02, 0.22, h);
		c = mix(c, cloud_color, cl * 0.8);
	}
	if (LIGHT0_ENABLED) {
		float d = max(dot(EYEDIR, LIGHT0_DIRECTION), 0.0);
		c += LIGHT0_COLOR * (pow(d, 900.0) * 4.0 + pow(d, 12.0) * 0.12);
	}
	COLOR = mix(c, below_color, smoothstep(0.0, -0.08, h));
}

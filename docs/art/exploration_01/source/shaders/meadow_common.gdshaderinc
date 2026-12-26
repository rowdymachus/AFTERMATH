// Shared by ground.gdshader and grass.gdshader so blades and ground always match.
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec3 grass_dark : source_color = vec3(0.22, 0.33, 0.12);
uniform vec3 grass_light : source_color = vec3(0.45, 0.53, 0.21);
uniform vec3 earth : source_color = vec3(0.42, 0.33, 0.22);
// Trodden earth: xy = world x/z, z = radius in metres (0 = unused).
uniform vec4 worn[4];

vec3 grass_color(float broad, float fine) {
	return mix(grass_dark, grass_light, clamp(broad * 0.75 + fine * 0.45 - 0.1, 0.0, 1.0));
}

float worn_amount(vec2 p, float fine) {
	float w = 0.0;
	for (int i = 0; i < 4; i++) {
		if (worn[i].z > 0.0) {
			float d = distance(p, worn[i].xy) / worn[i].z + (fine - 0.5) * 0.9;
			w = max(w, 1.0 - smoothstep(0.55, 1.05, d));
		}
	}
	return w;
}

shader_type canvas_item;
// Brings the still camp picture to life: flames, firelight, sparks and drifting mist.
// Only used on the waiting screen. `life` 1 = burning well, 0 = nearly out (a problem).
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec2 fire = vec2(0.7148, 0.812);
uniform float life = 1.0;

float n(vec2 p) {
	return textureLod(noise_tex, p, 0.0).r;
}

float hash(float x) {
	return fract(x * 0.6180339 + 0.37 * fract(x * 0.7548777));
}

void fragment() {
	vec3 c = texture(TEXTURE, UV).rgb;
	vec2 d = (UV - fire) * vec2(1.778, 1.0);
	float flick = 0.78 + 0.45 * n(vec2(TIME * 0.21, 0.3)) * n(vec2(0.7, TIME * 0.37)) * 2.0;
	// firelight breathes; far from the fire the picture is a little darker than it was made
	float near = exp(-dot(d, d) * 9.0);
	c *= mix(0.86, mix(0.42, flick * 1.12, life), near);
	c += vec3(1.0, 0.42, 0.12) * exp(-dot(d, d) * 38.0) * 0.32 * flick * life;
	// mist along the far meadow
	float band = smoothstep(0.44, 0.58, UV.y) * smoothstep(0.86, 0.64, UV.y);
	float m = n(vec2(UV.x * 0.5 - TIME * 0.006, UV.y * 1.3)) * n(vec2(UV.x * 0.9 + TIME * 0.009, UV.y * 2.1 + 0.4));
	c = mix(c, vec3(0.52, 0.36, 0.31), band * smoothstep(0.12, 0.55, m) * 0.5);
	// flames
	float tall = mix(0.05, 0.19, life);
	float h = (fire.y - UV.y) / tall;
	if (h > -0.15 && h < 1.2 && abs(d.x) < 0.14) {
		float sway = (n(vec2(UV.x * 1.1, UV.y * 1.2 + TIME * 0.42)) - 0.5) * max(h, 0.0) * 0.07;
		float x = abs(d.x + sway) / 0.058;
		float lick = n(vec2(UV.x * 2.6 + 0.2, UV.y * 1.7 + TIME * 0.65));
		float body = (1.0 - h) * 1.05 - x * mix(0.75, 1.5, clamp(h, 0.0, 1.0)) + (lick - 0.5) * 0.85;
		body *= smoothstep(-0.12, 0.06, h) * smoothstep(1.15, 0.7, h);
		float a = smoothstep(0.05, 0.34, body);
		vec3 hot = mix(vec3(0.85, 0.17, 0.03), vec3(1.0, 0.55, 0.12), smoothstep(0.15, 0.55, body));
		hot = mix(hot, vec3(1.0, 0.9, 0.55), smoothstep(0.55, 1.05, body));
		c = mix(c, hot, a * 0.94 * mix(0.6, 1.0, life));
	}
	// sparks rising
	for (int i = 0; i < 16; i++) {
		float k = float(i);
		float t = fract(TIME * (0.09 + 0.07 * hash(k)) + hash(k + 20.0));
		vec2 at = vec2((hash(k * 3.0 + 40.0) - 0.5) * 0.11 + sin(TIME * 1.3 + k * 2.0) * 0.018 * (0.3 + t) + t * 0.09 * (hash(k + 60.0) - 0.35), -0.08 - t * 0.62);
		float r = length(d - at);
		c += vec3(1.0, 0.55, 0.2) * smoothstep(0.0012 + 0.0018 * hash(k * 5.0), 0.0004, r) * (1.0 - t) * 1.3 * life;
	}
	// darker edges, and darker on the left where the words are
	vec2 v = UV - 0.5;
	c *= 1.0 - dot(v, v) * 0.75;
	c *= mix(0.42, 1.0, smoothstep(0.05, 0.62, UV.x));
	COLOR = vec4(c, COLOR.a);
}

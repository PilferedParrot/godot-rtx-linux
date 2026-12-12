// SPDX-License-Identifier: MIT
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D leaves : hint_alpha, filter_linear_mipmap;
uniform sampler2D relief : filter_linear_mipmap;
uniform float wind = 0.0;
uniform float wind_phase = 0.0;

void vertex() {
	float phase = dot(MODEL_MATRIX[3].xz, vec2(0.71, 1.13));
	VERTEX.x += wind * (1.0 - UV.y) * sin(wind_phase + phase);
}

float lattice(vec2 p) {
	return fract(sin(dot(p, vec2(17.127, 41.63))) * 32913.19);
}

float grain(vec2 p) {
	vec2 cell = floor(p);
	vec2 w = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(lattice(cell), lattice(cell + vec2(1.0, 0.0)), w.x),
			mix(lattice(cell + vec2(0.0, 1.0)), lattice(cell + vec2(1.0)), w.x), w.y);
}

float fbm(vec2 p) {
	float sum = 0.0;
	float weight = 0.5;
	for (int i = 0; i < 5; i++) {
		sum += weight * grain(p);
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + vec2(2.1, 7.8);
		weight *= 0.5;
	}
	return sum;
}

void fragment() {
	vec4 leaf = texture(leaves, UV);
	ALPHA = leaf.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;

	float flecks = fbm(UV * vec2(29.0, 12.0));
	float bark = fbm(UV * vec2(105.0, 9.0));
	float veins = pow(abs(sin(94.0 * UV.y + 33.0 * abs(UV.x - 0.5) + 4.0 * flecks)), 16.0);
	vec3 blade = mix(vec3(0.028, 0.086, 0.011), vec3(0.32, 0.48, 0.075), flecks);
	vec3 wood = mix(vec3(0.04, 0.018, 0.008), vec3(0.25, 0.13, 0.048), bark);
	float stem = 1.0 - smoothstep(0.004, 0.012, abs(UV.x - 0.5));
	ALBEDO = mix(blade * (1.0 + 0.42 * veins), wood, stem);

	// Central differences of a procedural height field, in texture space.
	vec2 dx = vec2(1.0 / 256.0, 0.0);
	vec2 dy = dx.yx;
	vec2 slope = vec2(texture(relief, UV + dx).r - texture(relief, UV - dx).r,
			texture(relief, UV + dy).r - texture(relief, UV - dy).r);
	NORMAL_MAP = normalize(vec3(-slope, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.65;
	ROUGHNESS = 0.38 + 0.44 * bark;
	SPECULAR = 0.23 + 0.18 * flecks;
	SSS_STRENGTH = 0.16 * (1.0 - stem);
	BACKLIGHT = blade * (0.36 + 0.17 * veins);
	AO = 0.72 + 0.28 * flecks;
}

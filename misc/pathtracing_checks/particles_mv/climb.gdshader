shader_type particles;

// Particles climbing 0.08 units (8 px at 100 px per unit) per 60 Hz step, particle i starting at x + i * index_dx.
// The position is integrated from DELTA: a trail step replays process() on delayed frame data, so integrating lays
// out the path behind the head.
uniform float y_start = -3.2;
uniform float x = 0.0;
uniform float index_dx = 0.0;

void start() {
	TRANSFORM = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(x + float(INDEX) * index_dx, y_start, 0.0, 1.0));
	VELOCITY = vec3(0.0);
}

void process() {
	TRANSFORM[3].y += 0.08 * DELTA * 60.0;
	VELOCITY = vec3(0.0);
}

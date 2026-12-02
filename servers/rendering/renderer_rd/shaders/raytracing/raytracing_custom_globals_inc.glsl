// Custom shader globals for RT hit groups (closest-hit and any-hit).
// Include under #ifdef RT_CUSTOM_HIT_GROUP, outside main().
// Requires: bindless_textures[] and rt_entry_material() already declared.

layout(buffer_reference, std140) readonly buffer CustomMaterialUniforms{
	/* RT_CUSTOM_UNIFORM_MEMBERS */
};

// Shared vertex/fragment built-ins at global scope so that the vertex function,
// texture #defines, and fragment_globals functions can all access them.
// Assigned to real hit values in main() before use.
CustomMaterialUniforms material = CustomMaterialUniforms(uint64_t(0));
MaterialData rt_mat; // Assigned in main() before rt_run_fragment_shader() is called.
vec3 vertex = vec3(0.0);
vec3 normal = vec3(0.0, 0.0, 1.0);
vec3 tangent = vec3(1.0, 0.0, 0.0);
vec3 binormal = vec3(0.0, 1.0, 0.0);
vec2 uv_interp = vec2(0.0);
vec2 uv2_interp = vec2(0.0);
vec4 color_interp = vec4(1.0);
vec3 view = vec3(0.0, 0.0, -1.0);
mat4 read_model_matrix = mat4(1.0);
mat3 model_normal_matrix = mat3(1.0);
// Writable so vertex code can override them (billboard shaders).
mat4 rt_modelview_matrix = mat4(1.0);
mat3 rt_modelview_normal_matrix = mat3(1.0);
mat4 read_view_matrix = mat4(1.0);
mat4 inv_view_matrix = mat4(1.0);
mat4 projection_matrix = mat4(1.0);
mat4 inv_projection_matrix = mat4(1.0);
float global_time = 0.0;
vec2 read_viewport_size = vec2(1.0);
bool rt_front_facing = true;
vec2 rt_screen_uv = vec2(0.0);
vec4 rt_frag_coord = vec4(0.0);
float alpha_antialiasing_edge = 0.0;
vec2 alpha_texture_coordinate = vec2(0.0);
// Vertex-stage built-ins with no RT equivalent; writes are discarded.
vec4 position = vec4(0.0);
vec4 instance_custom = vec4(0.0); // Filled by hit setup only when the material uses INSTANCE_CUSTOM.
float rt_point_size = 1.0;
int rt_instance_id = 0;
int rt_vertex_id = 0;
float roughness = 0.5;
uvec4 bone_attrib = uvec4(0);
vec4 weight_attrib = vec4(0.0);
vec4 custom0_attrib = vec4(0.0);
vec4 custom1_attrib = vec4(0.0);
vec4 custom2_attrib = vec4(0.0);
vec4 custom3_attrib = vec4(0.0);
vec3 eye_offset = vec3(0.0);
float global_prev_time = 0.0;

// Global so rt_run_fragment_shader() and helper functions can unwind on discard and keep outputs.
vec3 albedo = vec3(1.0);
float alpha = 1.0;
bool rt_discarded = false;
float metallic = 0.0;
float specular = 0.5;
vec3 emission = vec3(0.0);
float emission_indirect = 1.0;
vec3 fluorescence = vec3(0.0);
vec3 normal_map = vec3(0.5, 0.5, 1.0);
float normal_map_depth = 1.0;
float ao = 1.0;
float ao_light_affect = 0.0;
vec3 backlight = vec3(0.0);
float sss_strength = 0.0;
float rim = 0.0;
float rim_tint = 0.0;
float clearcoat = 0.0;
float clearcoat_roughness = 0.0;
float anisotropy = 0.0;
vec2 anisotropy_flow = vec2(1.0, 0.0);
float alpha_scissor_threshold = -1.0; // Negative until the shader writes ALPHA_SCISSOR_THRESHOLD; 0 keeps every texel, as in raster.
float alpha_hash_scale = 1.0;
vec3 light_vertex = vec3(0.0);
vec2 rt_point_coord = vec2(0.0);
float rt_depth = 0.0;
float premul_alpha = 1.0;
vec4 custom_radiance = vec4(0.0);
vec4 custom_irradiance = vec4(0.0);
vec4 transmittance_color = vec4(0.0);
float transmittance_depth = 0.0;
float transmittance_boost = 0.0;
// Raster-only builtin. FOG writes are discarded.
vec4 fog = vec4(0.0);

#ifndef ViewIndex
#define ViewIndex 0
#endif
#ifndef SHADER_SPACE_FAR
#define SHADER_SPACE_FAR 0.0
#endif

// Screen/depth textures are unavailable in RT -- alias to bindless slot 0
// so shaders that reference them still compile (reads return dummy values).
// Use SCENE_DEPTH instead of hint_depth_texture for correct RT behavior.
#define depth_buffer bindless_textures[0]
#define color_buffer bindless_textures[0]
#define normal_roughness_buffer bindless_textures[0]

// SCENE_DEPTH; far (0.0) except for primary transparent hits.
float rt_scene_depth = 0.0;

// Screen-space derivatives. On a primary hit of a material whose fragment code takes them, the closest-hit
// shader runs the vertex and fragment code three times (raytracing_custom_fragment_inc.glsl): at the point
// where the next pixel to the right's ray meets this triangle's plane (pass 0), the same below (pass 1), and
// at the hit itself (pass 2). Each dFdx/dFdy/fwidth call records its argument in passes 0 and 1, in call
// order, and returns the difference in pass 2: exact for anything linear across the pixel, as the raster's
// 2x2 quad differences are. Elsewhere (bounces, any-hit, no footprint) they are zero, and fwidth a small
// epsilon so 1.0 / fwidth() stays finite.
const float RT_FWIDTH_EPSILON = 1e-6;
#define RT_DERIV_SLOTS 24
int rt_deriv_pass = 2;
int rt_deriv_slot = 0;
int rt_deriv_count_x = 0;
int rt_deriv_count_y = 0;
vec4 rt_deriv_x[RT_DERIV_SLOTS];
vec4 rt_deriv_y[RT_DERIV_SLOTS];

// Records or differences one call's argument; true with r_dx, r_dy when the derivative is known.
bool rt_derivative(vec4 p_value, out vec4 r_dx, out vec4 r_dy) {
	if (rt_discarded) {
		r_dx = vec4(0.0);
		r_dy = vec4(0.0);
		return false;
	}
	int k = rt_deriv_slot;
	rt_deriv_slot++;
	r_dx = vec4(0.0);
	r_dy = vec4(0.0);
	if (k >= RT_DERIV_SLOTS) {
		return false;
	}
	if (rt_deriv_pass == 0) {
		rt_deriv_x[k] = p_value;
		rt_deriv_count_x = k + 1;
		return false;
	}
	if (rt_deriv_pass == 1) {
		rt_deriv_y[k] = p_value;
		rt_deriv_count_y = k + 1;
		return false;
	}
	if (k >= rt_deriv_count_x || k >= rt_deriv_count_y) {
		return false; // A neighbour pass returned early or took a different branch before reaching this call.
	}
	r_dx = rt_deriv_x[k] - p_value;
	r_dy = rt_deriv_y[k] - p_value;
	return true;
}

float rt_dFdx(float value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0, 0.0, 0.0), dx, dy);
	return dx.x;
}

vec2 rt_dFdx(vec2 value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0, 0.0), dx, dy);
	return dx.xy;
}

vec3 rt_dFdx(vec3 value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0), dx, dy);
	return dx.xyz;
}

vec4 rt_dFdx(vec4 value) {
	vec4 dx, dy;
	rt_derivative(value, dx, dy);
	return dx;
}

float rt_dFdy(float value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0, 0.0, 0.0), dx, dy);
	return dy.x;
}

vec2 rt_dFdy(vec2 value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0, 0.0), dx, dy);
	return dy.xy;
}

vec3 rt_dFdy(vec3 value) {
	vec4 dx, dy;
	rt_derivative(vec4(value, 0.0), dx, dy);
	return dy.xyz;
}

vec4 rt_dFdy(vec4 value) {
	vec4 dx, dy;
	rt_derivative(value, dx, dy);
	return dy;
}

float rt_fwidth(float value) {
	vec4 dx, dy;
	return rt_derivative(vec4(value, 0.0, 0.0, 0.0), dx, dy) ? abs(dx.x) + abs(dy.x) : RT_FWIDTH_EPSILON;
}

vec2 rt_fwidth(vec2 value) {
	vec4 dx, dy;
	return rt_derivative(vec4(value, 0.0, 0.0), dx, dy) ? abs(dx.xy) + abs(dy.xy) : vec2(RT_FWIDTH_EPSILON);
}

vec3 rt_fwidth(vec3 value) {
	vec4 dx, dy;
	return rt_derivative(vec4(value, 0.0), dx, dy) ? abs(dx.xyz) + abs(dy.xyz) : vec3(RT_FWIDTH_EPSILON);
}

vec4 rt_fwidth(vec4 value) {
	vec4 dx, dy;
	return rt_derivative(value, dx, dy) ? abs(dx) + abs(dy) : vec4(RT_FWIDTH_EPSILON);
}

#include "raytracing_custom_texture_inc.glsl"

// The fragment outputs back at their declared values, between derivative passes.
void rt_reset_fragment_outputs() {
	roughness = 0.5;
	position = vec4(0.0);
	rt_point_size = 1.0;
	albedo = vec3(1.0);
	alpha = 1.0;
	rt_discarded = false;
	metallic = 0.0;
	specular = 0.5;
	emission = vec3(0.0);
	emission_indirect = 1.0;
	fluorescence = vec3(0.0);
	normal_map = vec3(0.5, 0.5, 1.0);
	normal_map_depth = 1.0;
	ao = 1.0;
	ao_light_affect = 0.0;
	backlight = vec3(0.0);
	sss_strength = 0.0;
	rim = 0.0;
	rim_tint = 0.0;
	clearcoat = 0.0;
	clearcoat_roughness = 0.0;
	anisotropy = 0.0;
	anisotropy_flow = vec2(1.0, 0.0);
	alpha_scissor_threshold = -1.0;
	alpha_hash_scale = 1.0;
	light_vertex = vec3(0.0);
	rt_point_coord = vec2(0.0);
	rt_depth = 0.0;
	premul_alpha = 1.0;
	custom_radiance = vec4(0.0);
	custom_irradiance = vec4(0.0);
	transmittance_color = vec4(0.0);
	transmittance_depth = 0.0;
	transmittance_boost = 0.0;
	fog = vec4(0.0);
}

/* RT_CUSTOM_TEXTURE_DEFINES */
/* RT_CUSTOM_FRAGMENT_GLOBALS */

/* RT_CUSTOM_VERTEX_FUNCTION */
/* RT_CUSTOM_FRAGMENT_FUNCTION */

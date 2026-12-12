// Custom shader fragment setup for RT hit groups (closest-hit and any-hit).
// Include inside main() under #ifdef RT_CUSTOM_HIT_GROUP.
//
// Required variables before inclusion:
//   uint  rt_geometry_idx   -- geometry/material index
//   vec3  rt_hit_pos        -- world-space hit position
//   vec2  rt_uv             -- interpolated UV
//   vec2  rt_uv2            -- interpolated UV2
//   The following three vectors are omitted for RT_ANY_HIT_SKIP_TBN.
//   vec3  rt_normal         -- world-space geometry normal (flipped like raster DO_SIDE_CHECK)
//   vec3  rt_tangent        -- world-space tangent
//   vec3  rt_bitangent      -- world-space bitangent
//   bool  rt_front_face     -- FRONT_FACING equivalent
//
// Optional (closest-hit and any-hit, primary rays; see rt_dFdx in raytracing_custom_globals_inc.glsl): with
// RT_HIT_DIFFERENTIALS defined, int rt_first_pass (0 to take derivatives, 2 not to) and the neighbour offsets
// vec3 rt_dpdx, rt_dpdy (world), vec2 rt_duvdx, rt_duvdy, rt_duv2dx, rt_duv2dy, and the barycentric steps
// vec2 rt_dattribsdx, rt_dattribsdy (the hit attributes' steps to the neighbour points).
//
// Required bindings/types:
//   rt_entry_material(), CustomMaterialUniforms, scene_data_block

rt_mat = rt_entry_material(rt_geometry_idx);
material = CustomMaterialUniforms(rt_mat.uniform_address);

#ifndef RT_HIT_DIFFERENTIALS
const int rt_first_pass = 2;
const vec3 rt_dpdx = vec3(0.0);
const vec3 rt_dpdy = vec3(0.0);
const vec2 rt_duvdx = vec2(0.0);
const vec2 rt_duvdy = vec2(0.0);
const vec2 rt_duv2dx = vec2(0.0);
const vec2 rt_duv2dy = vec2(0.0);
const vec2 rt_dattribsdx = vec2(0.0);
const vec2 rt_dattribsdy = vec2(0.0);
#endif

// Captured geometry: the corners vertex() read before it moved them, for the varyings of its re-run below.
vec3 rt_rest_p0, rt_rest_p1, rt_rest_p2;
bool rt_has_rest = ((geometries[rt_geometry_idx].flags & FLAG_CAPTURED) != 0u) &&
		rt_rest_triangle_corners(geometries[rt_geometry_idx], uint(gl_PrimitiveID), rt_rest_p0, rt_rest_p1, rt_rest_p2);

// Passes 0 and 1 run the material at the neighbour pixels' points for dFdx/dFdy; pass 2 is the hit.
for (int rt_pass = rt_first_pass; rt_pass <= 2; rt_pass++) {
rt_deriv_pass = rt_pass;
rt_deriv_slot = 0;
if (rt_pass != rt_first_pass) {
	rt_reset_fragment_outputs();
}
vec3 rt_pass_hit_pos = rt_hit_pos + (rt_pass == 0 ? rt_dpdx : (rt_pass == 1 ? rt_dpdy : vec3(0.0)));
vec2 rt_pass_uv = rt_uv + (rt_pass == 0 ? rt_duvdx : (rt_pass == 1 ? rt_duvdy : vec2(0.0)));
vec2 rt_pass_uv2 = rt_uv2 + (rt_pass == 0 ? rt_duv2dx : (rt_pass == 1 ? rt_duv2dy : vec2(0.0)));
vec2 rt_pass_pixel = vec2(gl_LaunchIDEXT.xy) + (rt_pass == 0 ? vec2(1.0, 0.0) : (rt_pass == 1 ? vec2(0.0, 1.0) : vec2(0.0)));

// Matrices.
mat4 rt_view_matrix = transpose(mat4(scene_data_block.data.view_matrix[0],
		scene_data_block.data.view_matrix[1],
		scene_data_block.data.view_matrix[2],
		vec4(0.0, 0.0, 0.0, 1.0)));

GeometryData rt_geom = geometries[rt_geometry_idx];
#ifdef RT_USES_INSTANCE_CUSTOM
instance_custom = fetch_instance_custom(rt_geom, uint(gl_PrimitiveID));
#endif
read_model_matrix = mat4(gl_ObjectToWorldEXT);
// Matches the rasterizer's uniform-scale case; instance scale flags that would
// select the inverse-transpose form are not available to hit shaders.
model_normal_matrix = mat3(read_model_matrix);
read_view_matrix = rt_view_matrix;
inv_view_matrix = transpose(mat4(scene_data_block.data.inv_view_matrix[0],
		scene_data_block.data.inv_view_matrix[1],
		scene_data_block.data.inv_view_matrix[2],
		vec4(0.0, 0.0, 0.0, 1.0)));
projection_matrix = scene_data_block.data.projection_matrix;
inv_projection_matrix = scene_data_block.data.inv_projection_matrix;
read_viewport_size = scene_data_block.data.viewport_size;
global_time = scene_data_block.data.time;

mat4 rt_world_to_object = mat4(gl_WorldToObjectEXT);

vertex = (rt_world_to_object * vec4(rt_pass_hit_pos, 1.0)).xyz;
#ifndef RT_ANY_HIT_SKIP_TBN
normal = mat3(rt_world_to_object) * rt_normal;
tangent = mat3(rt_world_to_object) * rt_tangent;
binormal = mat3(rt_world_to_object) * rt_bitangent;
#endif
uv_interp = rt_pass_uv;
uv2_interp = rt_pass_uv2;
color_interp = rt_color * fetch_instance_color(rt_geom, uint(gl_PrimitiveID));
// VIEW is view-space in the rasterizer; rotate the incoming ray to match.
view = -normalize(mat3(rt_view_matrix) * gl_WorldRayDirectionEXT);
rt_front_facing = rt_front_face;
rt_screen_uv = rt_pass_pixel / vec2(gl_LaunchSizeEXT.xy);
rt_frag_coord = vec4(rt_pass_pixel, 0.0, 1.0);

// A merged MultiMesh BLAS holds every instance in the MultiMesh's own space, so gl_ObjectToWorldEXT
// is the node transform alone. The rasterizer's MODEL_MATRIX is node * instance and its VERTEX is in
// the instance's space: restore both from the instance's 3x4 transform, at float 0 of its record. An instance
// flattened to zero scale on an axis has no inverse; it keeps the MultiMesh's space (and no rest position).
bool rt_mm_space = false;
if (rt_geom.instance_data_primitive_divisor != 0u && rt_geom.instance_data_address != 0ul) {
	uint rt_mm_instance = uint(gl_PrimitiveID) / rt_geom.instance_data_primitive_divisor;
	uint rt_mm_stride = rt_geom.instance_data_layout & 0xffu;
	if (rt_mm_stride >= 12u) {
		FloatBuffer rt_mm = FloatBuffer(rt_geom.instance_data_address + uint64_t(rt_mm_instance * rt_mm_stride) * 4ul);
		mat4 rt_mm_xform = transpose(mat4(
				vec4(rt_mm.v[0], rt_mm.v[1], rt_mm.v[2], rt_mm.v[3]),
				vec4(rt_mm.v[4], rt_mm.v[5], rt_mm.v[6], rt_mm.v[7]),
				vec4(rt_mm.v[8], rt_mm.v[9], rt_mm.v[10], rt_mm.v[11]),
				vec4(0.0, 0.0, 0.0, 1.0)));
		if (abs(determinant(mat3(rt_mm_xform))) > 1e-30) {
			rt_mm_space = true;
			mat4 rt_mm_inv = inverse(rt_mm_xform);
			read_model_matrix = read_model_matrix * rt_mm_xform;
			model_normal_matrix = mat3(read_model_matrix);
			vertex = (rt_mm_inv * vec4(vertex, 1.0)).xyz;
#ifndef RT_ANY_HIT_SKIP_TBN
			normal = transpose(mat3(rt_mm_xform)) * normal;
			tangent = mat3(rt_mm_inv) * tangent;
			binormal = mat3(rt_mm_inv) * binormal;
#endif
		}
	}
}

mat4 rt_default_modelview_matrix = rt_view_matrix * read_model_matrix;
rt_modelview_matrix = rt_default_modelview_matrix;
rt_modelview_normal_matrix = mat3(rt_modelview_matrix);

// Captured geometry already went through vertex(); re-running it must only produce the varyings. It runs from the
// position vertex() read in the capture, so a varying taken from VERTEX matches the rasterizer's (for a varying
// affine in VERTEX: raster interpolates per-corner results, this evaluates once at the interpolated point).
// NORMAL, TANGENT and BINORMAL going in stay the captured ones.
bool rt_captured = (rt_geom.flags & FLAG_CAPTURED) != 0u;
vec3 rt_captured_vertex = vertex;
#ifndef RT_ANY_HIT_SKIP_TBN
vec3 rt_captured_normal = normal;
vec3 rt_captured_tangent = tangent;
vec3 rt_captured_binormal = binormal;
#endif
// A merged MultiMesh's rest corners are in an instance's space: only once that space is restored above.
if (rt_has_rest && (rt_geom.instance_data_primitive_divisor == 0u || rt_mm_space)) {
	vec2 rt_rest_attribs = attribs + (rt_pass == 0 ? rt_dattribsdx : (rt_pass == 1 ? rt_dattribsdy : vec2(0.0)));
	vec3 rt_rest_bary = vec3(1.0 - rt_rest_attribs.x - rt_rest_attribs.y, rt_rest_attribs.x, rt_rest_attribs.y);
	vertex = rt_rest_bary.x * rt_rest_p0 + rt_rest_bary.y * rt_rest_p1 + rt_rest_bary.z * rt_rest_p2;
#ifdef VERTEX_WORLD_COORDS_USED
	// world_vertex_coords: the rasterizer hands vertex() the point already in world space.
	vertex = (read_model_matrix * vec4(vertex, 1.0)).xyz;
#endif
}

// Run vertex shader (computes varyings, may modify built-ins).
/* RT_CUSTOM_VERTEX_CALL */

if (rt_captured) {
	vertex = rt_captured_vertex;
#ifndef RT_ANY_HIT_SKIP_TBN
	normal = rt_captured_normal;
	tangent = rt_captured_tangent;
	binormal = rt_captured_binormal;
#endif
	rt_modelview_matrix = rt_default_modelview_matrix;
	rt_modelview_normal_matrix = mat3(rt_modelview_matrix);
}

// Post-vertex transform: object-space -> view-space (mirrors rasterizer post-vertex,
// honoring MODELVIEW_MATRIX overrides from the vertex code).
vertex = (rt_modelview_matrix * vec4(vertex, 1.0)).xyz;
#ifndef RT_ANY_HIT_SKIP_TBN
normal = normalize(rt_modelview_normal_matrix * normal);
tangent = normalize(rt_modelview_normal_matrix * tangent);
binormal = normalize(rt_modelview_normal_matrix * binormal);
#endif

#ifdef RT_USES_SCENE_DEPTH
rt_scene_depth = payload_peel_scene_depth(payload);
#endif

// Fragment outputs are globals, reset per invocation.
light_vertex = vertex;

// A call so that `discard` (guarded by rt_deriv_pass == 2 so neighbour passes 0/1 act as helper invocations) exits helper functions and fragment code.
rt_discarded = false;
rt_run_fragment_shader();
if (rt_discarded) {
	alpha = 0.0;
}
} // derivative passes

// Requires raytracing_inc.glsl, raytracing_hit_inc.glsl and raytracing_entry_material_inc.glsl. The includer
// declares tlas, geometries[], materials[], bindless_textures[] and SAMPLER_LINEAR_WITH_MIPMAPS_REPEAT.

vec4 ray_query_surface(uint geometry_idx, uint primitive_id, vec2 candidate_bary, float lod) {
	vec3 bary = vec3(1.0 - candidate_bary.x - candidate_bary.y, candidate_bary.x, candidate_bary.y);

	GeometryData geom = geometries[geometry_idx];
	uint i0, i1, i2;
	get_triangle_indices_ex(geom, primitive_id, i0, i1, i2);
	vec2 uv = fetch_uv(geom, i0, i1, i2, bary);

	MaterialData mat = rt_entry_material(geometry_idx);
	uv = uv * mat.uv1_scale.xy + mat.uv1_offset.xy;
	vec4 albedo = textureLod(sampler2D(bindless_textures[nonuniformEXT(rt_texture_index(mat.albedo_texture))], SAMPLER_LINEAR_WITH_MIPMAPS_REPEAT), uv, lod);
	albedo *= mat.albedo_color;
	albedo.a = rt_entry_alpha(mat, albedo.a, 0.5);
	if ((mat.flags & RT_MAT_BLEND_CLASS_MASK) == RT_BLEND_CLASS_PREMULT && albedo.a > 1e-6) {
		albedo.rgb /= albedo.a;
	}

	return clamp(albedo, vec4(0.0), vec4(1.0));
}

float ray_query_alpha(uint geometry_idx, uint primitive_id, vec2 candidate_bary) {
	return ray_query_surface(geometry_idx, primitive_id, candidate_bary, 0.0).a;
}

bool ray_query_alpha_test(uint geometry_idx, uint primitive_id, vec2 candidate_bary) {
	return ray_query_alpha(geometry_idx, primitive_id, candidate_bary) >= 0.5;
}

// The volumetric fog includes this file without raytracing_common_inc.glsl: its shadow rays stay as they were.
#ifndef RT_SHADOW_OPACITY_FLAG
#define RT_SHADOW_OPACITY_FLAG gl_RayFlagsNoOpaqueEXT
#endif

// Colored transmittance along the ray, 0 when an opaque caster is hit. Transparent casters tint the light
// stochastically by coverage, so all candidates must be visited (no opaque traversal flags).
// Dielectrics don't block: the ray passes straight through, dimmed by each medium it runs through,
// starting in one with an extinction of p_origin_extinction per metre. The optical depth is summed and exponentiated once
// (raytracing_lights_inc.glsl, lights_trace_shadow_ray), counted to at most RT_SHADOW_MEDIA_MAX_T along the ray.
#ifndef RT_SHADOW_MEDIA_MAX_T
#define RT_SHADOW_MEDIA_MAX_T 10000.0
#endif
vec3 ray_query_shadow_transmittance(vec3 origin, vec3 direction, float t_min, float t_max, uint mask, float lod, vec3 p_origin_extinction, inout uint rng_state) {
	vec3 transmittance = vec3(1.0);
	float media_end_t = min(t_max, RT_SHADOW_MEDIA_MAX_T);
	vec3 optical_depth = p_origin_extinction * media_end_t;
	rayQueryEXT shadow_rq;
	// Bit 8 of mask (RT_SHADOW_CULL_BACK_BIT, raytracing_data_inc.glsl): cull back faces.
	uint cull_flags = (mask & 0x100u) != 0u ? gl_RayFlagsCullBackFacingTrianglesEXT : 0u;
	rayQueryInitializeEXT(shadow_rq, tlas, gl_RayFlagsTerminateOnFirstHitEXT | RT_SHADOW_OPACITY_FLAG | cull_flags, mask & 0xFFu, origin, t_min, direction, t_max);

	while (rayQueryProceedEXT(shadow_rq)) {
		if (rayQueryGetIntersectionTypeEXT(shadow_rq, false) != gl_RayQueryCandidateIntersectionTriangleEXT) {
			continue;
		}
		uint geometry_idx = RT_RQ_GEOMETRY_IDX(shadow_rq, false);
		uint mat_flags = rt_entry_material_flags(geometry_idx);
		bool is_dielectric = (mat_flags & RT_MAT_FLAG_DIELECTRIC) != 0u;
		bool transparent_shadow = (mat_flags & RT_MAT_FLAG_TRANSPARENT) != 0u;
		bool alpha_scissor = (mat_flags & RT_MAT_FLAG_ALPHA_SCISSOR) != 0u;
		if (is_dielectric && !transparent_shadow && !alpha_scissor) {
#ifdef RT_MEDIA_COUNT
			bool is_front_face = rayQueryGetIntersectionFrontFaceEXT(shadow_rq, false) != ((geometries[geometry_idx].flags & FLAG_FACING_INVERTED) != 0u);
			optical_depth += rt_shadow_dielectric_crossing_optical_depth(rt_entry_material(geometry_idx), is_front_face,
					rayQueryGetIntersectionTEXT(shadow_rq, false), media_end_t);
#endif // Without the media table (volumetric fog), dielectrics pass light unabsorbed.
			continue;
		}
		if (!transparent_shadow && !alpha_scissor) {
			rayQueryConfirmIntersectionEXT(shadow_rq);
			continue;
		}

		// The albedo sample below would be meaningless, so like raster, cast no shadow. Faded opaque
		// materials only need the instance fade.
		if (transparent_shadow && (mat_flags & (RT_MAT_FLAG_NO_RAY_QUERY_ALPHA | RT_MAT_FLAG_INSTANCE_FADE)) == RT_MAT_FLAG_NO_RAY_QUERY_ALPHA) {
			if (is_dielectric) {
#ifdef RT_MEDIA_COUNT
				bool is_front_face = rayQueryGetIntersectionFrontFaceEXT(shadow_rq, false) != ((geometries[geometry_idx].flags & FLAG_FACING_INVERTED) != 0u);
				optical_depth += rt_shadow_dielectric_crossing_optical_depth(rt_entry_material(geometry_idx), is_front_face,
						rayQueryGetIntersectionTEXT(shadow_rq, false), media_end_t);
#endif
			}
			continue;
		}

		vec4 surface = ray_query_surface(geometry_idx, rayQueryGetIntersectionPrimitiveIndexEXT(shadow_rq, false), rayQueryGetIntersectionBarycentricsEXT(shadow_rq, false), lod);
		if (is_dielectric) {
			if ((mat_flags & RT_MAT_FLAG_INSTANCE_FADE) != 0u) {
				if (surface.a <= 0.0) {
					continue;
				}
			} else if (alpha_scissor && surface.a < 0.5) {
				continue;
			}
#ifdef RT_MEDIA_COUNT
			bool is_front_face = rayQueryGetIntersectionFrontFaceEXT(shadow_rq, false) != ((geometries[geometry_idx].flags & FLAG_FACING_INVERTED) != 0u);
			optical_depth += rt_shadow_dielectric_crossing_optical_depth(rt_entry_material(geometry_idx), is_front_face,
					rayQueryGetIntersectionTEXT(shadow_rq, false), media_end_t);
#endif
			continue;
		}
		if (transparent_shadow && rand(rng_state) >= surface.a) {
			transmittance *= mix(vec3(1.0), surface.rgb, surface.a);
		} else if (transparent_shadow || surface.a >= 0.5) {
			rayQueryConfirmIntersectionEXT(shadow_rq);
		}
	}

	return rayQueryGetIntersectionTypeEXT(shadow_rq, true) == gl_RayQueryCommittedIntersectionNoneEXT ? transmittance * exp(-max(optical_depth, vec3(0.0))) : vec3(0.0);
}

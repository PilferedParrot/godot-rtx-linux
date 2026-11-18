/**************************************************************************/
/*  dlss_ngx.cpp                                                          */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

// DLSS through NVIDIA NGX directly, for platforms without Streamline (Linux).
// Written from the NGX SDK headers' declarations (nvsdk_ngx_vk.h, nvsdk_ngx_defs*.h,
// nvsdk_ngx_params_dlssd.h, nvsdk_ngx_helpers*_vk.h) and from this fork's Streamline
// path in dlss.cpp; it contains no NVIDIA SDK code. Built only with
// `scons dlss_ngx_sdk=<folder of the NGX SDK the builder fetched>`.
// Today it drives DLSS Ray Reconstruction for the path tracer; plain DLSS super
// resolution falls through to "not ready".

#include "dlss.h"

#ifdef NGX_ENABLED

#include "core/config/project_settings.h"
#include "core/io/dir_access.h"
#include "core/version.h"
#include "core/os/os.h"
#include "drivers/vulkan/godot_vulkan.h"
#include "servers/rendering/renderer_rd/storage_rd/material_storage.h"
#include "servers/rendering/renderer_rd/uniform_set_cache_rd.h"

#include <nvsdk_ngx_vk.h>
#include <nvsdk_ngx_helpers_vk.h>
#include <nvsdk_ngx_helpers_dlssd_vk.h>

using namespace RendererRD;

namespace {

struct NGXState {
	bool tried = false;
	bool ok = false;
	bool rr_available = false;
	VkDevice device = VK_NULL_HANDLE;
	NVSDK_NGX_Parameter *caps = nullptr;
};
NGXState ngx;

// NGX takes paths as wchar_t, which is 32-bit on Linux like Godot's char32_t.
LocalVector<wchar_t> to_wide(const String &p_string) {
	LocalVector<wchar_t> out;
	out.resize(p_string.length() + 1);
	for (int i = 0; i < p_string.length(); i++) {
		out[i] = (wchar_t)p_string[i];
	}
	out[p_string.length()] = 0;
	return out;
}

// A stable project id in GUID form, from the project's name, as NGX asks of custom engines.
String project_guid() {
	String name = GLOBAL_GET("application/config/name");
	if (name.is_empty()) {
		name = "Godot";
	}
	String h = name.md5_text();
	return h.substr(0, 8) + "-" + h.substr(8, 4) + "-" + h.substr(12, 4) + "-" + h.substr(16, 4) + "-" + h.substr(20, 12);
}

bool ngx_init() {
	if (ngx.tried) {
		return ngx.ok;
	}
	ngx.tried = true;

	RenderingDevice *rd = RD::get_singleton();
	if (rd->get_device_api_name().to_lower() != "vulkan") {
		WARN_PRINT("DLSS (NGX): only the Vulkan driver is supported.");
		return false;
	}
	VkInstance instance = (VkInstance)rd->get_driver_resource(RD::DRIVER_RESOURCE_TOPMOST_OBJECT);
	VkPhysicalDevice physical_device = (VkPhysicalDevice)rd->get_driver_resource(RD::DRIVER_RESOURCE_PHYSICAL_DEVICE);
	ngx.device = (VkDevice)rd->get_driver_resource(RD::DRIVER_RESOURCE_LOGICAL_DEVICE);

	// Where NGX looks for libnvidia-ngx-dlssd.so: GODOT_NGX_PATH if set, then the executable's folder.
	Vector<String> search;
	String env_path = OS::get_singleton()->get_environment("GODOT_NGX_PATH");
	if (!env_path.is_empty()) {
		search.push_back(env_path);
	}
	search.push_back(OS::get_singleton()->get_executable_path().get_base_dir());
	LocalVector<LocalVector<wchar_t>> wide_paths;
	LocalVector<const wchar_t *> path_ptrs;
	for (const String &p : search) {
		wide_paths.push_back(to_wide(p));
	}
	for (LocalVector<wchar_t> &w : wide_paths) {
		path_ptrs.push_back(w.ptr());
	}
	NVSDK_NGX_FeatureCommonInfo common = {};
	common.PathListInfo.Path = path_ptrs.ptr();
	common.PathListInfo.Length = path_ptrs.size();
	common.LoggingInfo.MinimumLoggingLevel = OS::get_singleton()->is_stdout_verbose() ? NVSDK_NGX_LOGGING_LEVEL_ON : NVSDK_NGX_LOGGING_LEVEL_OFF;

	String data_dir = OS::get_singleton()->get_cache_path().path_join("godot-ngx");
	DirAccess::make_dir_recursive_absolute(data_dir);
	LocalVector<wchar_t> wide_data = to_wide(data_dir);
	CharString guid = project_guid().utf8();
	CharString version = String(GODOT_VERSION_NUMBER).utf8();

	NVSDK_NGX_Result r = NVSDK_NGX_VULKAN_Init_with_ProjectID(guid.get_data(), NVSDK_NGX_ENGINE_TYPE_CUSTOM, version.get_data(), wide_data.ptr(),
			instance, physical_device, ngx.device, vkGetInstanceProcAddr, vkGetDeviceProcAddr, &common, NVSDK_NGX_Version_API);
	if (NVSDK_NGX_FAILED(r)) {
		WARN_PRINT(vformat("DLSS (NGX): initialisation failed (0x%08x). Is libnvidia-ngx-dlssd.so in GODOT_NGX_PATH or beside the executable?", (uint32_t)r));
		return false;
	}
	r = NVSDK_NGX_VULKAN_GetCapabilityParameters(&ngx.caps);
	if (NVSDK_NGX_FAILED(r)) {
		WARN_PRINT(vformat("DLSS (NGX): capability query failed (0x%08x).", (uint32_t)r));
		NVSDK_NGX_VULKAN_Shutdown1(ngx.device);
		return false;
	}
	int available = 0;
	NVSDK_NGX_Parameter_GetI(ngx.caps, NVSDK_NGX_Parameter_SuperSamplingDenoising_Available, &available);
	ngx.rr_available = available != 0;
	ngx.ok = true;
	print_line(vformat("DLSS (NGX): initialised; ray reconstruction %s.", ngx.rr_available ? "available" : "not available"));
	return true;
}

NVSDK_NGX_PerfQuality_Value quality_for(Size2i p_internal, Size2i p_target) {
	const float ratio = p_target.width > 0 ? float(p_internal.width) / float(p_target.width) : 1.0f;
	if (ratio > 0.95f) {
		return NVSDK_NGX_PerfQuality_Value_DLAA;
	} else if (ratio > 0.62f) {
		return NVSDK_NGX_PerfQuality_Value_MaxQuality;
	} else if (ratio > 0.54f) {
		return NVSDK_NGX_PerfQuality_Value_Balanced;
	} else if (ratio > 0.41f) {
		return NVSDK_NGX_PerfQuality_Value_MaxPerf;
	}
	return NVSDK_NGX_PerfQuality_Value_UltraPerformance;
}

bool is_depth_format(RD::DataFormat p_format) {
	return p_format == RD::DATA_FORMAT_D16_UNORM || p_format == RD::DATA_FORMAT_X8_D24_UNORM_PACK32 || p_format == RD::DATA_FORMAT_D32_SFLOAT ||
			p_format == RD::DATA_FORMAT_D16_UNORM_S8_UINT || p_format == RD::DATA_FORMAT_D24_UNORM_S8_UINT || p_format == RD::DATA_FORMAT_D32_SFLOAT_S8_UINT;
}

NVSDK_NGX_Resource_VK make_resource(RID p_texture, bool p_read_write) {
	RenderingDevice *rd = RD::get_singleton();
	RD::TextureFormat tf = rd->texture_get_format(p_texture);
	VkImage image = (VkImage)rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE, p_texture);
	VkImageView view = (VkImageView)rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_VIEW, p_texture);
	VkFormat format = (VkFormat)rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_DATA_FORMAT, p_texture);
	VkImageSubresourceRange range = {};
	range.aspectMask = is_depth_format(tf.format) ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT;
	range.levelCount = 1;
	range.layerCount = 1;
	return NVSDK_NGX_Create_ImageView_Resource_VK(view, image, range, format, tf.width, tf.height, p_read_write);
}

// Projection and transforms as row-major 4x4, rows being the math matrix's rows (as dlss.cpp gives Streamline).
void to_row_major(const Projection &p_m, float *r_out) {
	for (int row = 0; row < 4; row++) {
		for (int col = 0; col < 4; col++) {
			r_out[row * 4 + col] = p_m.columns[col][row];
		}
	}
}

} // namespace

namespace RendererRD {
class DLSSContextNGX : public DLSSContext {
public:
	NVSDK_NGX_Handle *handle = nullptr;
	NVSDK_NGX_Parameter *params = nullptr;
	Size2i internal_size;
	Size2i target_size;
	bool created_rr = false;
	bool failed = false;

	~DLSSContextNGX() override {
		if (handle) {
			NVSDK_NGX_VULKAN_ReleaseFeature(handle);
		}
		if (params) {
			NVSDK_NGX_VULKAN_DestroyParameters(params);
		}
	}
};
} // namespace RendererRD

DLSSEffect::DLSSEffect() {
	Vector<String> modes;
	modes.push_back("\n");
	shaders.mvec_decode_shader.initialize(modes, "");
	shaders.mvec_decode_version = shaders.mvec_decode_shader.version_create();
	shaders.mvec_decode_pipeline = RD::get_singleton()->compute_pipeline_create(shaders.mvec_decode_shader.version_get_shader(shaders.mvec_decode_version, 0));
	RD::get_singleton()->set_resource_name(shaders.mvec_decode_pipeline, "DLSS Motion Vector Decode Pipeline");
}

DLSSEffect::~DLSSEffect() {
	shaders.mvec_decode_shader.version_free(shaders.mvec_decode_version);
	if (ngx.ok) {
		if (ngx.caps) {
			NVSDK_NGX_VULKAN_DestroyParameters(ngx.caps);
			ngx.caps = nullptr;
		}
		NVSDK_NGX_VULKAN_Shutdown1(ngx.device);
		ngx.ok = false;
	}
}

DLSSContext *DLSSEffect::create_context(Size2i p_internal_size, Size2i p_target_size) {
	DLSSContextNGX *context = memnew(RendererRD::DLSSContextNGX);
	context->internal_size = p_internal_size;
	context->target_size = p_target_size;
	if (!ngx_init()) {
		context->failed = true;
	}
	return context;
}

void DLSSEffect::upscale(const DLSSContext::Parameters &p_params) {
	DLSSContextNGX *context = (DLSSContextNGX *)p_params.context;
	if (context == nullptr || context->failed) {
		return;
	}
	if (context->delay > 0) {
		--context->delay;
		return;
	}
	if (!p_params.dlss_rr || !ngx.rr_available) {
		return; // Super resolution alone is not wired through NGX yet.
	}

	context->last_parameters = p_params;
	context->last_effect = this;

	// The same motion vector decode as the Streamline path: fill invalid motion vectors from depth.
	{
		RD::get_singleton()->draw_command_begin_label("Decode Invalid Motion Vectors");
		UniformSetCacheRD *uniform_set_cache = UniformSetCacheRD::get_singleton();
		ERR_FAIL_NULL(uniform_set_cache);
		RD::Uniform u_velocity_image(RD::UNIFORM_TYPE_IMAGE, 0, p_params.velocity);
		RD::Uniform u_depth_texture(RD::UNIFORM_TYPE_TEXTURE, 0, p_params.depth);
		RD::ComputeListID compute_list = RD::get_singleton()->compute_list_begin();
		RID shader = shaders.mvec_decode_shader.version_get_shader(shaders.mvec_decode_version, 0);
		ERR_FAIL_COND(shader.is_null());
		RD::get_singleton()->compute_list_bind_compute_pipeline(compute_list, shaders.mvec_decode_pipeline);
		RD::get_singleton()->compute_list_bind_uniform_set(compute_list, uniform_set_cache->get_cache(shader, 0, u_velocity_image), 0);
		RD::get_singleton()->compute_list_bind_uniform_set(compute_list, uniform_set_cache->get_cache(shader, 1, u_depth_texture), 1);
		RD::TextureFormat texture_format = RD::get_singleton()->texture_get_format(p_params.velocity);
		float push_constants[20];
		push_constants[0] = texture_format.width;
		push_constants[1] = texture_format.height;
		push_constants[2] = 0.0f;
		push_constants[3] = 0.0f;
		memcpy(push_constants + 4, &p_params.reprojection.columns[0].x, sizeof(float) * 16);
		RD::get_singleton()->compute_list_set_push_constant(compute_list, push_constants, sizeof(push_constants));
		RD::get_singleton()->compute_list_dispatch_threads(compute_list, texture_format.width, texture_format.height, 1);
		RD::get_singleton()->compute_list_add_barrier(compute_list);
		RD::get_singleton()->compute_list_end();
		RD::get_singleton()->draw_command_end_label();
	}

	// NGX reads the inputs as sampled images and writes the output as a storage image.
	RD::CallbackResource res[8];
	int n = 0;
	res[n].rid = p_params.output;
	res[n++].usage = RD::CALLBACK_RESOURCE_USAGE_STORAGE_IMAGE_READ_WRITE;
	RID inputs[] = { p_params.color, p_params.depth, p_params.velocity, p_params.dlss_rr_diffuse_albedo,
		p_params.dlss_rr_specular_albedo, p_params.dlss_rr_normal_roughness, p_params.dlss_rr_specular_hit_dist };
	for (const RID &rid : inputs) {
		ERR_FAIL_COND_MSG(!rid.is_valid(), "DLSS (NGX): a ray reconstruction input is missing.");
		res[n].rid = rid;
		res[n++].usage = RD::CALLBACK_RESOURCE_USAGE_TEXTURE_SAMPLE;
	}
	RD::get_singleton()->driver_callback_add((RDD::DriverCallback)DLSSEffect::_upscale_internal_graph_callback, p_params.context, VectorView<RD::CallbackResource>(res, n));
}

void DLSSEffect::_upscale_internal(RDD::CommandBufferID cmdid, const DLSSContext::Parameters &p_params) {
	DLSSContextNGX *context = (DLSSContextNGX *)p_params.context;
	VkCommandBuffer cmd = (VkCommandBuffer)RD::get_singleton()->get_device_driver()->command_buffer_get_native_handle(cmdid);

	if (context->handle == nullptr) {
		if (context->params == nullptr) {
			NVSDK_NGX_Result r = NVSDK_NGX_VULKAN_AllocateParameters(&context->params);
			if (NVSDK_NGX_FAILED(r)) {
				context->failed = true;
				ERR_FAIL_MSG(vformat("DLSS (NGX): could not allocate parameters (0x%08x).", (uint32_t)r));
			}
		}
		NVSDK_NGX_DLSSD_Create_Params create = {};
		create.InDenoiseMode = NVSDK_NGX_DLSS_Denoise_Mode_DLUnified;
		create.InRoughnessMode = NVSDK_NGX_DLSS_Roughness_Mode_Packed; // Normal XYZ + roughness W, as the path tracer writes it.
		create.InUseHWDepth = NVSDK_NGX_DLSS_Depth_Type_HW;
		create.InWidth = context->internal_size.width;
		create.InHeight = context->internal_size.height;
		create.InTargetWidth = context->target_size.width;
		create.InTargetHeight = context->target_size.height;
		create.InPerfQualityValue = quality_for(context->internal_size, context->target_size);
		create.InFeatureCreateFlags = NVSDK_NGX_DLSS_Feature_Flags_IsHDR | NVSDK_NGX_DLSS_Feature_Flags_MVLowRes |
				(p_params.reverse_depth ? NVSDK_NGX_DLSS_Feature_Flags_DepthInverted : 0);
		NVSDK_NGX_Result r = NGX_VULKAN_CREATE_DLSSD_EXT1(ngx.device, cmd, 1, 1, &context->handle, context->params, &create);
		if (NVSDK_NGX_FAILED(r) || context->handle == nullptr) {
			context->failed = true;
			ERR_FAIL_MSG(vformat("DLSS (NGX): could not create ray reconstruction at %dx%d -> %dx%d (0x%08x).",
					context->internal_size.width, context->internal_size.height, context->target_size.width, context->target_size.height, (uint32_t)r));
		}
		context->created_rr = true;
		print_verbose(vformat("DLSS (NGX): ray reconstruction created at %dx%d -> %dx%d.", context->internal_size.width, context->internal_size.height,
				context->target_size.width, context->target_size.height));
	}

	NVSDK_NGX_Resource_VK color = make_resource(p_params.color, false);
	NVSDK_NGX_Resource_VK output = make_resource(p_params.output, true);
	NVSDK_NGX_Resource_VK depth = make_resource(p_params.depth, false);
	NVSDK_NGX_Resource_VK motion = make_resource(p_params.velocity, false);
	NVSDK_NGX_Resource_VK diffuse = make_resource(p_params.dlss_rr_diffuse_albedo, false);
	NVSDK_NGX_Resource_VK specular = make_resource(p_params.dlss_rr_specular_albedo, false);
	NVSDK_NGX_Resource_VK normal_roughness = make_resource(p_params.dlss_rr_normal_roughness, false);
	NVSDK_NGX_Resource_VK hit_distance = make_resource(p_params.dlss_rr_specular_hit_dist, false);

	float world_to_view[16];
	float view_to_clip[16];
	to_row_major(Projection(p_params.cam_transform.affine_inverse()), world_to_view);
	to_row_major(p_params.cam_projection, view_to_clip);

	NVSDK_NGX_VK_DLSSD_Eval_Params eval = {};
	eval.pInColor = &color;
	eval.pInOutput = &output;
	eval.pInDepth = &depth;
	eval.pInMotionVectors = &motion;
	eval.pInDiffuseAlbedo = &diffuse;
	eval.pInSpecularAlbedo = &specular;
	eval.pInNormals = &normal_roughness;
	eval.pInRoughness = &normal_roughness;
	eval.pInSpecularHitDistance = &hit_distance;
	eval.InJitterOffsetX = p_params.jitter.x;
	eval.InJitterOffsetY = p_params.jitter.y;
	eval.InRenderSubrectDimensions.Width = context->internal_size.width;
	eval.InRenderSubrectDimensions.Height = context->internal_size.height;
	eval.InReset = p_params.reset_accumulation ? 1 : 0;
	// The decoded motion vectors are in UV units; NGX wants render pixels.
	eval.InMVScaleX = float(context->internal_size.width);
	eval.InMVScaleY = float(context->internal_size.height);
	eval.InPreExposure = 1.0f;
	eval.InExposureScale = 1.0f;
	eval.InFrameTimeDeltaInMsec = p_params.delta_time * 1000.0f;
	eval.pInWorldToViewMatrix = world_to_view;
	eval.pInViewToClipMatrix = view_to_clip;

	NVSDK_NGX_Result r = NGX_VULKAN_EVALUATE_DLSSD_EXT(cmd, context->handle, context->params, &eval);
	if (NVSDK_NGX_FAILED(r)) {
		ERR_PRINT_ONCE(vformat("DLSS (NGX): ray reconstruction evaluation failed (0x%08x).", (uint32_t)r));
	}
}

void DLSSEffect::_upscale_internal_graph_callback(RenderingDeviceDriver *p_driver, RDD::CommandBufferID p_command_buffer, void *p_userdata) {
	DLSSContextNGX *self = (DLSSContextNGX *)p_userdata;
	self->last_effect->_upscale_internal(p_command_buffer, self->last_parameters);
}

bool DLSSEffect::is_ready(DLSSContext *p_context) {
	DLSSContextNGX *context = (DLSSContextNGX *)p_context;
	return context != nullptr && !context->failed && context->delay <= 0 && ngx.rr_available && context->last_parameters.dlss_rr;
}

#endif // NGX_ENABLED

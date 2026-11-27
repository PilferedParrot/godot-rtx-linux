/**************************************************************************/
/*  streamline_ngx.h                                                      */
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

#pragma once

// StreamlineNGX implements the slice of the Streamline API that Godot calls on
// top of NVIDIA NGX, since Streamline only ships for Windows. It covers DLSS
// Super Resolution and Ray Reconstruction; frame generation, Reflex, PCL and
// NIS report as unsupported.

#ifdef STREAMLINE_NGX

#include "core/string/ustring.h"
#include "core/templates/local_vector.h"

#include "drivers/streamline/streamline_headers.h"

class StreamlineContext;

namespace StreamlineNGX {

void install_streamline_functions(StreamlineContext &r_context);

// Extensions NGX needs on the Vulkan instance and device. Godot requests them as
// optional, so a GPU without them still starts, just without DLSS.
LocalVector<CharString> get_required_vulkan_instance_extensions();
LocalVector<CharString> get_required_vulkan_device_extensions();

void remember_vulkan_instance(void *p_vk_instance);
void remember_vulkan_physical_device(void *p_vk_physical_device);
void *get_remembered_vulkan_physical_device();

// Initializes NGX once the device exists. NGX can't report what it supports
// before this, so capabilities have to be enumerated again afterwards.
bool initialize_for_vulkan_device(void *p_vk_device);

// Ray reconstruction's start-up check (driven from servers/rendering/renderer_rd/effects/dlss.cpp): NGX can report
// ray reconstruction available, create it, evaluate it with success and still write black or NaN (RTX 50 GPUs with
// DLSS SDK 310.9.16 under Linux; see LINUX_PATHTRACING.md). The check evaluates it once on constant inputs and the
// caller reads the output back; a failed check takes ray reconstruction away for the rest of the run.
struct RayReconstructionCheckInputs {
	sl::Resource color; // RGBA16F, the lit colour.
	sl::Resource output; // RGBA16F, as large as color, written by NGX (VK_IMAGE_LAYOUT_GENERAL).
	sl::Resource depth; // R32F hardware depth.
	sl::Resource motion_vectors; // RG16F, zero.
	sl::Resource diffuse_albedo; // RGBA16F.
	sl::Resource specular_albedo; // RGBA16F.
	sl::Resource normal_roughness; // RGBA16F: normal in xyz, roughness in w.
};
// True while NGX offers ray reconstruction and the check has not run.
bool is_ray_reconstruction_check_due();
// Records the check into p_command_buffer (a VkCommandBuffer): creates a DLAA ray reconstruction and evaluates it once.
void record_ray_reconstruction_check(void *p_command_buffer, const RayReconstructionCheckInputs &p_inputs);
// After the GPU has run it and the caller judged the output: releases the check's feature and, unless p_passed and
// every NGX call succeeded, turns ray reconstruction off. Returns NGX's create and evaluate results.
void finish_ray_reconstruction_check(bool p_passed, int &r_create_result, int &r_evaluate_result);

// The NVIDIA GPUs this process can open other than the one named p_device_name, as their device nodes ("/dev/nvidia0"),
// from /proc/driver/nvidia/gpus. NGX's DLSS libraries (SDK 310.9.16) take the GPU architecture from the first NVIDIA GPU
// the process can see, not from the one they run on, so with a second GPU of another architecture visible ray
// reconstruction (and super resolution presets L and M) run the wrong kernels and write black.
Vector<String> other_visible_nvidia_gpus(const String &p_device_name);

} // namespace StreamlineNGX

#endif // STREAMLINE_NGX

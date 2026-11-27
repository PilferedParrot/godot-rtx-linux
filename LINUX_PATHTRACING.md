# Path tracing and DLSS on Linux with this fork

This branch is NVIDIA's path-tracing Godot fork (`NVIDIA-RTX/godot`, branch `nvidia-pt-dlss-dev`, commit `1dd330f7a`,
Godot 4.8 beta: upstream `master` of 2026-10-30 plus NVIDIA's path tracer and DLSS), with the commits listed below. They
make DLSS run on Linux and carry fixes and features for the path tracer.

Status, November 2026 (work in progress; this page is rewritten as the branch grows):

- Path tracing works on Linux (RTX 5070 Ti, driver 595.99.02).
- DLSS on Linux: super resolution and DLAA work on the RTX 5070 Ti. Ray reconstruction works on the RTX 3060 Ti
  (checked through this fork's start-up check; the path-traced picture on that card is not yet re-checked on this
  base) and **gives a black picture on the RTX 5070 Ti**, inside NVIDIA's library ("Not solved"). The engine checks
  ray reconstruction once and, where it fails, path-traces without a denoiser and upscales with super resolution: no
  black frame. Frame generation, Reflex, PCL and NIS report unsupported.

## How DLSS reaches Linux

Upstream, `servers/rendering/renderer_rd/effects/dlss.cpp` drives DLSS through NVIDIA Streamline, which ships only for
Windows. Here `drivers/streamline/streamline_ngx.cpp` implements the Streamline calls Godot makes (`slInit`,
`slSetTag`, `slSetConstants`, `slEvaluateFeature`, `slDLSSSetOptions`, ...) on NVIDIA's NGX library, which does ship
for Linux. So `dlss.cpp` and the renderer are the same code on both platforms: a fix to either reaches Linux too, and
the project settings under `rendering/streamline/` (presets, logging) work on both. That design and its first code are
Kees Tucker's (`github.com/KeesTucker/godot-nvidia-rtx`, credited below); this branch adds the local SDK option,
`GODOT_NGX_PATH`, preset K, and the ray reconstruction check with its fallback.

## Build

Tested on Linux Mint 22 (Ubuntu 24.04 base) with GCC 13. Godot's usual Linux build dependencies:

    sudo apt install build-essential pkg-config python3-venv libx11-dev libxcursor-dev libxinerama-dev libgl1-mesa-dev libglu1-mesa-dev libasound2-dev libpulse-dev libudev-dev libxi-dev libxrandr-dev libwayland-dev

SCons in its own environment, then the editor:

    python3 -m venv .scons-venv && .scons-venv/bin/pip install scons
    .scons-venv/bin/scons platform=linuxbsd target=editor -j$(nproc)

On x86_64 with Vulkan the build fetches the pieces of NVIDIA's DLSS SDK it needs from `github.com/NVIDIA/DLSS` at the
tag pinned in `misc/utility/ngx_sdk.py` (v310.9.16), checks each file's SHA-256, and puts them in `thirdparty/ngx/`
(ignored by git: the SDK's licence bars redistributing it on its own). Using it means accepting NVIDIA's RTX SDK
licence (`thirdparty/ngx/LICENSE.txt`). The build copies the two runtime libraries into `bin/`. With a copy of that
SDK tag already on the machine, `ngx_sdk_dir=/path/to/DLSS` takes the files from it, by the same hashes, instead of
downloading. If the SDK cannot be had the build goes on without DLSS. `use_streamline=no` builds without it.

Runtime: an NVIDIA driver with Vulkan ray tracing (RTX 20 series or newer; RTX 50 needs the open kernel modules).
NGX looks for `libnvidia-ngx-dlss.so.*` and `libnvidia-ngx-dlssd.so.*` in `GODOT_NGX_PATH`, if set, then beside the
executable. A game ships those two files beside its executable, under NVIDIA's terms.

Note for anyone editing the tracer's shaders: SCons does not see that `shaders/environment/volumetric_fog_process.glsl`
includes `shaders/raytracing/raytracing_hit_inc.glsl` (through `volumetric_fog_ray_query_inc.glsl`). After changing
`raytracing_hit_inc.glsl`, delete `volumetric_fog_process.glsl.gen.h` before building, or the fog keeps the old copy.

## A path-traced test scene

`project.godot`:

    config_version=5
    [application]
    config/name="pt-test"
    run/main_scene="res://main.tscn"
    [rendering]
    pathtracing/async_shader_compilation=false

`main.tscn`:

    [gd_scene load_steps=2 format=3]
    [ext_resource type="Script" path="res://main.gd" id="1"]
    [node name="Main" type="Node3D"]
    script = ExtResource("1")

`main.gd`:

    extends Node3D

    func _ready():
        var env := Environment.new()
        env.background_mode = Environment.BG_SKY
        env.sky = Sky.new()
        env.sky.sky_material = ProceduralSkyMaterial.new()
        env.set("pathtracing_enabled", true)
        # 1 = DLSS Ray Reconstruction; 0 = no denoiser.
        env.set("pathtracing_denoiser", 1 if OS.get_cmdline_user_args().has("--rr") else 0)
        var we := WorldEnvironment.new()
        we.environment = env
        add_child(we)
        if OS.get_cmdline_user_args().has("--rr"):
            get_viewport().set("scaling_3d_mode", 6)   # DLSS
            get_viewport().set("scaling_3d_scale", 1.0)
        var sun := DirectionalLight3D.new()
        sun.rotation_degrees = Vector3(-50, 30, 0)
        add_child(sun)
        var plane := PlaneMesh.new()
        plane.size = Vector2(40, 40)
        var ground := MeshInstance3D.new()
        ground.mesh = plane
        add_child(ground)
        for i in 5:
            var b := MeshInstance3D.new()
            b.mesh = SphereMesh.new() if i % 2 == 0 else BoxMesh.new()
            b.position = Vector3(i * 1.5 - 3.0, 0.5, 0)
            var m := StandardMaterial3D.new()
            m.albedo_color = Color.from_hsv(i / 5.0, 0.7, 0.9)
            b.material_override = m
            add_child(b)
        var cam := Camera3D.new()
        cam.position = Vector3(0, 2.5, 6)
        add_child(cam)
        cam.look_at(Vector3(0, 0.5, 0))

Run it (`--gpu-index` picks the GPU in `vulkaninfo --summary` order; `--verbose` prints what DLSS found):

    bin/godot.linuxbsd.editor.x86_64 --path /path/to/pt-test --verbose -- --rr

## Which GPUs ray reconstruction works on

DLSS SDK 310.9.16, Linux, drivers 580.178.04 and 595.99.02, through both NGX's Vulkan and CUDA APIs:

| GPU | architecture | ray reconstruction | super resolution |
|---|---|---|---|
| RTX 3060 Ti | Ampere, sm_86 | works (presets D, E, F) | works |
| RTX 5070 Ti | Blackwell, sm_120 | **black** (all presets; see "Not solved") | works, with preset K (below) |

The engine does not rely on this table. With the first DLSS viewport (or when the path tracer first asks for ray
reconstruction) it evaluates ray reconstruction once on 256x256 constant inputs and reads the result back (about 27 ms,
once). If the result is not about the input colour, one warning names the GPU, ray reconstruction is off for the run,
the path tracer runs without a denoiser and DLSS super resolution upscales. `GODOT_NGX_RR_SELF_TEST=0` skips the check;
`=fail` forces the fallback, to try it on a card where ray reconstruction works.

Super resolution presets M and L (the SDK's defaults for Performance and Ultra Performance) give a black picture on the
RTX 5070 Ti under Linux; a mode left at the default therefore asks for preset K. A preset named in
`rendering/streamline/dlss_preset` is used as it is.

## The commits

NVIDIA's own pull requests and other people's work are kept as their commits, with their authors. Ours carry the
patch number of the series they came from (`docs/engine-patches/` of the Hill Country game repository holds the series
for `backport/nvidia-pt-dlss-4.6.3`).

| # | What it does |
|---|---|
| 0002 | Custom spatial shaders as hit shaders: `dFdx`/`dFdy` stand-ins and `IN_SHADOW_PASS` (false), so materials that use them compile instead of vanishing. |
| 0003 | A merged MultiMesh hit sees each instance's own `MODEL_MATRIX` and `VERTEX` space, not the MultiMesh node's. |
| 0006, 0032 | Real screen-space derivatives on primary hits of custom materials that take `dFdx`/`dFdy`/`fwidth`, at every sample of a pixel. (The base's ray cones give `texture()` calls and StandardMaterial3D their mip level; these cover the derivative calls.) |
| 0007, 0009, 0017 | Diagnostics: `GODOT_RT_TLAS_STATS=1`, `GODOT_RT_NO_COMPRESSED_MERGE=1`, `GODOT_RT_DEBUG_OPAQUE`. |
| 0008, 0010 | MultiMeshes with compressed vertex attributes can be merged into one BLAS; `rendering/pathtracing/multimesh_merge_settle_frames` merges only settled ones. |
| 0011, 0012 | This page. |
| 0014 | Array uniforms of custom hit shaders are filled as the raster material buffer does. |
| 0015 | The primary ray differentials stay out of the volumetric fog compute shader. |
| 0016 | `render_mode rt_closed_shadow`: shadow rays from such a surface cull back faces. |
| 0018, 0019 | Ray lanes by render layer and shadow hulls (`render_mode rt_shadow_hull`); shadow rays keep each instance's own opacity. |
| 0030 | `source_color` uniform defaults are decoded from sRGB as the raster does (NVIDIA issue 19). |
| 0033 | `rendering/pathtracing/leaf_transmission`: `BACKLIGHT` as a thin sheet's diffuse transmittance (off by default). |
| 0034, 0035 | Renderer memory by kind (`RenderingDevice.get_memory_usage_by_kind()`), `GODOT_RT_MEM_STATS=1`; expired merged MultiMesh entries are swept 1,024 a frame. |
| 0036 | Hit groups compile in parallel and go live in batches; raygen and miss are one cached library. |
| 0037 | Texture uploads made on worker threads go up in pieces of at most 16 MiB, one piece a drawn frame. |
| 0038 | A warning's number formats. |
| 0039 | Motion vectors from the transform each instance was last traced with. |
| (Kees Tucker) | DLSS on Linux: the Streamline calls implemented on NGX; the SDK fetched at build time by hash. |
| 0004 | `scons ngx_sdk_dir=`; NGX's library search path (`GODOT_NGX_PATH`, then beside the executable). |
| (Stephane Pareilleux, NVIDIA PR 14) | DLSS's output is declared written in the render graph, so the frame shown is this frame's. |
| 0031 | Super resolution asks for preset K where the game leaves the default. |
| 0013 | The ray reconstruction check and fallback; the path tracer drops a denoiser that cannot run. |
| (cb8010d6, NVIDIA PRs 17, 18) | The vertical field of view and the camera's world-space basis passed to DLSS. |
| (Kees Tucker) | DLSS runs under `--fixed-fps` and `--write-movie`. |

Not carried: 0001 (the fog fix; the base has its own, NVIDIA e403f89a33), 0005 (a volk fix our first NGX design needed;
the shim does not), the shelved light cache 0020 to 0029, and 0040 (alpha tests by ray cone; measured and not kept on
4.6.3, and the base's ray cones now cover texture levels).

## Not solved

- **Ray reconstruction on RTX 50 under Linux.** With DLSS SDK 310.9.16 (drivers 580.178.04 and 595.99.02) the
  output is black on an RTX 5070 Ti; every NGX call succeeds, super resolution works, the RTX 3060 Ti is right. It
  reproduces in standalone programs through both NGX's Vulkan and its CUDA API. With the default model (preset F),
  `rr2_enc1_kernel` is launched with 64 threads a block, but its sm_120 binary allows 32, so the driver refuses the
  launch every frame (`CUDA_ERROR_INVALID_VALUE`), silently under Vulkan. With presets D and E, whose kernels have no
  sm_120 binary and are compiled from compute_89 PTX at run time, the first network stage produces NaNs. Reported to
  NVIDIA 2026-11-19.
- Path-traced backgrounds of `Environment.BG_COLOR` come out black (a sky works); not yet looked at.

## Credits

- NVIDIA's path tracer and DLSS integration: `github.com/NVIDIA-RTX/godot` (MIT, as Godot).
- DLSS on Linux through a Streamline-on-NGX shim, the hash-pinned SDK fetch, and DLSS under `--fixed-fps`:
  Kees Tucker, `github.com/KeesTucker/godot-nvidia-rtx` (MIT, as Godot).
- DLSS output ordering in the render graph: Stephane Pareilleux, NVIDIA-RTX/godot pull request 14 (MIT).
- DLSS vertical field of view and camera basis: the author of NVIDIA-RTX/godot pull requests 17 and 18 (GitHub
  `cb8010d6`, MIT).
- NVIDIA's DLSS SDK is not part of this repository; it is fetched at build time from `github.com/NVIDIA/DLSS` under
  NVIDIA's RTX SDK licence.

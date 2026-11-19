# Path tracing and DLSS on Linux with this fork

This branch is NVIDIA's path-tracing Godot fork (`NVIDIA-RTX/godot`, branch `backport/nvidia-pt-dlss-4.6.3`,
commit `5348674`), plus the commits below that make it build, path-trace and run DLSS on Linux.
Upstream, DLSS goes through Streamline, which is Windows-only; here it goes through NGX directly.

Status, November 2026:

- Path tracing works on Linux (tested on an RTX 3060 Ti and an RTX 5070 Ti, drivers 580.178.04 and 595.99.02).
- DLSS Ray Reconstruction works on the RTX 3060 Ti. **On the RTX 5070 Ti its output is black**, also in a small
  standalone program outside the engine, while DLSS Super Resolution works there. The cause is inside NVIDIA's
  ray reconstruction library (see "Not solved").

## Build from a fresh Linux machine

Tested on Ubuntu 24.04 / Linux Mint 22 with GCC 13. Godot's usual Linux build dependencies:

    sudo apt install build-essential pkg-config python3-venv libx11-dev libxcursor-dev libxinerama-dev libgl1-mesa-dev libglu1-mesa-dev libasound2-dev libpulse-dev libudev-dev libxi-dev libxrandr-dev libwayland-dev

An NVIDIA driver with Vulkan ray tracing (RTX 20 series or newer; RTX 50 needs the open kernel modules).

Get the source (this branch, or upstream plus the patches):

    git clone --branch backport/nvidia-pt-dlss-4.6.3 https://github.com/NVIDIA-RTX/godot.git godot-pt
    cd godot-pt
    git checkout 5348674
    git am /path/to/patches/*.patch

SCons in its own environment:

    python3 -m venv .scons-venv
    .scons-venv/bin/pip install scons

Build the editor without DLSS (no NVIDIA SDK needed):

    .scons-venv/bin/scons platform=linuxbsd target=editor -j$(nproc)

With DLSS: fetch NVIDIA's DLSS SDK yourself (github.com/NVIDIA/DLSS, release v310.9.16 or later; using it means
accepting NVIDIA's RTX SDK licence, which allows its libraries only inside an application and never under an open
source licence, so none of it is in this tree). You need its `include/` and `lib/Linux_x86_64/`. Then:

    .scons-venv/bin/scons platform=linuxbsd target=editor -j$(nproc) dlss_ngx_sdk=/path/to/DLSS

This links the SDK's `libnvsdk_ngx.a`. At run time NGX loads `libnvidia-ngx-dlssd.so.*` from the folder in
`GODOT_NGX_PATH` (or beside the executable), and the driver's own `libnvidia-ngx.so.1`. A game shipped with it bundles
those `.so` files under NVIDIA's terms.

## A path-traced test scene

Two files in an empty folder. `project.godot`:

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
        # 1 = DLSS Ray Reconstruction (needs the dlss_ngx_sdk build); 0 = no denoiser.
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

Run it (`--gpu-index` picks the GPU in `vulkaninfo --summary` order):

    bin/godot.linuxbsd.editor.x86_64 --path /path/to/pt-test
    GODOT_NGX_PATH=/path/to/DLSS/lib/Linux_x86_64/rel bin/godot.linuxbsd.editor.x86_64 --path /path/to/pt-test -- --rr

Without the denoiser the image is 1 sample per pixel and grainy; with ray reconstruction it is clean (RTX 30 series;
see below for RTX 50). With `--verbose`, NGX writes its own logs to `~/.cache/godot-ngx/`.

## Which GPUs ray reconstruction works on

DLSS SDK 310.9.16, Linux, drivers 580.178.04 and 595.99.02, through both NGX's Vulkan and CUDA APIs:

| GPU | architecture | ray reconstruction | super resolution |
|---|---|---|---|
| RTX 3060 Ti | Ampere, sm_86 | works (presets D, E, F) | works |
| RTX 5070 Ti | Blackwell, sm_120 | **black** (all presets; see "Not solved") | works |

Other cards are untested. Every RTX 50 card is sm_120 and runs the same NVIDIA kernels, so expect the same fault
there with this SDK; RTX 40 (sm_89) is the architecture the older presets' code is compiled for, and RTX 20 and 30
were never seen to fail. The engine does not rely on this table: when NGX starts, the DLSS effect evaluates ray
reconstruction once on 256x256 constant inputs and reads the result back (about 0.5, 0.4, 0.3 when it works). If
it fails, the log says so in one warning naming the GPU, the path tracer runs without a denoiser, and DLSS super
resolution does the upscaling, so a broken ray reconstruction never shows a black frame. With `--verbose` the
check's numbers and time are printed. `GODOT_NGX_RR_SELF_TEST=0` skips the check; `=fail` forces the fallback, to
try it on a card where ray reconstruction works.

## The commits

| # | What it fixes | Offer upstream? |
|---|---|---|
| 0001 | Forward+: `volumetric_fog` was read outside the block that declares it, so every colour-pass variant failed to compile (backport branch only; the newer branches have the fix). | Yes, to the backport branch |
| 0002 | Custom spatial shaders used as hit shaders: `dFdx`/`dFdy` had no stand-in and `IN_SHADOW_PASS` no mapping, so materials using them failed to compile and vanished from the path-traced image. Superseded in effect by 0006, which builds on it. | Yes, with 0006 |
| 0003 | A merged MultiMesh hit saw the MultiMesh node, not the instance, as `MODEL_MATRIX`/`VERTEX` space, so per-instance shader logic (distance fades, wind) used the wrong origin. | Yes |
| 0004 | DLSS through NGX on Linux: `scons dlss_ngx_sdk=<SDK>`, `effects/dlss_ngx.cpp` (a `DLSSEffect` implemented with NGX, Ray Reconstruction only so far), the Vulkan device extensions NGX asks for. Committed as work in progress: it crashes at NGX initialisation until 0005. | Yes, squashed with 0005 |
| 0005 | The 0004 crash: the effects were compiled without volk's declarations, so NGX was handed the address of the name `vkGetInstanceProcAddr` (volk's function-pointer variable) instead of the function. | Yes, squashed into 0004 |
| 0006 | Real screen-space derivatives in custom hit shaders on primary rays: the material runs at the neighbouring pixels' points on the hit triangle and `dFdx`/`dFdy`/`fwidth` return the differences. Fixes `textureGrad`-based materials sampling only the finest mip (speckle that ray reconstruction exposes) and `fwidth` antialiasing. | Yes |
| 0007 | Diagnostic: `GODOT_RT_TLAS_STATS=1` prints what the TLAS holds each second and why MultiMeshes were not merged. | Maybe, as a debug option |
| 0008 | MultiMeshes whose meshes use compressed vertex attributes (Godot's import default) can be merged into one BLAS; they were always expanded to one TLAS instance per instance, rebuilt on the CPU every frame. | Yes |
| 0009 | Diagnostic: `GODOT_RT_NO_COMPRESSED_MERGE=1` restores the behaviour before 0008, for before/after measurements. | No |
| 0010 | `rendering/pathtracing/multimesh_merge_settle_frames`: a MultiMesh is merged only once its contents have stayed unchanged that many frames, so MultiMeshes replaced every few frames do not cost a new BLAS build at each change. | Yes |
| 0011, 0012 | This page. | No |
| 0013 | DLSS through NGX: a start-up check of ray reconstruction with a fallback (above), and DLSS super resolution through NGX (raster, or the path tracer without ray reconstruction). | Yes, with 0004 |

## Not solved

- **Ray Reconstruction on RTX 50 under Linux.** With DLSS SDK 310.9.16 (drivers 580.178.04 and 595.99.02) the
  output is black on an RTX 5070 Ti; every NGX call succeeds, Super Resolution works, the RTX 3060 Ti is right. It
  reproduces in standalone programs through both NGX's Vulkan and its CUDA API, so it is not this engine code.
  Tracing the library's CUDA kernel launches shows two faults on sm_120. With the default model (preset F),
  `rr2_enc1_kernel` is launched with 64 threads a block, but its sm_120 binary allows 32, so the driver refuses the
  launch every frame (`CUDA_ERROR_INVALID_VALUE`), silently under Vulkan. With presets D and E, whose kernels have
  no sm_120 binary and are compiled from compute_89 PTX at run time, the first network stage produces NaNs.
  Waiting on a fixed library from NVIDIA.
- **Per-frame GPU cost with many instances.** A scene with about 20,000 TLAS instances of foliage costs about 10 ms of
  GPU time a frame on an RTX 5070 Ti that does not shrink with fewer traced pixels; without the foliage the same scene
  traces in under 5 ms at 1080p. Merging (0008, 0010) cuts the TLAS tenfold and the CPU work, but the merged geometry
  costs the GPU about as much as it saves. Not yet attributed per pass.
- **Animated foliage (wind sway) under the path tracer.** Shaders whose `vertex()` moves geometry are traced from a
  per-frame vertex capture (`rendering/pathtracing/vertex_capture_mode`). For large amounts of foliage the per-frame
  capture fills video memory and costs seconds a frame; with capture off (`vertex_capture_mode=2`) such geometry is
  traced in its rest pose, or not at all if `vertex()` places it. Opt-in capture (`vertex_capture_mode=1` with
  `render_mode rt_vertex_dynamic` on the few shaders that need it) works for small things such as a grass field.
- 0006 covers custom materials only; `texture()` calls without explicit gradients, and the built-in material path,
  still sample the finest mip in hit shaders.

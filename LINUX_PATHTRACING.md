# Path tracing and DLSS on Linux with this fork

This branch is NVIDIA's path-tracing Godot fork (`NVIDIA-RTX/godot`, branch `backport/nvidia-pt-dlss-4.6.3`,
commit `5348674`), plus the commits below that make it build, path-trace and run DLSS on Linux.
Upstream, DLSS goes through Streamline, which is Windows-only; here it goes through NGX directly.

This is the older line, kept for projects on Godot 4.6.3. The current line, on Godot 4.8 beta, has everything here
and much more (DLSS on Linux through a Streamline-on-NGX shim, glass and media, the raster overlay, ...), and its
`LINUX_PATHTRACING.md` is the full guide: branch `linux-pt-dlss` of this repository.

Status, November 2026:

- Path tracing works on Linux (tested on an RTX 3060 Ti and an RTX 5070 Ti, drivers 580.178.04 and 595.99.02).
- DLSS Ray Reconstruction works on both. On a machine with both cards, ray reconstruction on the RTX 5070 Ti is black
  unless the 3060 Ti is hidden from the game's process ("Two NVIDIA GPUs" below).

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
| RTX 5070 Ti | Blackwell, sm_120 | works (presets D, E, F) when it is the only NVIDIA GPU the process sees; black beside the 3060 Ti | works |

### Two NVIDIA GPUs

NGX's DLSS libraries set their GPU architecture from the first NVIDIA GPU the process can see, not from the one they
run on. With an RTX 3060 Ti at `/dev/nvidia0` and the game on an RTX 5070 Ti, the ray reconstruction library logs
`m_gpuArch = 0x170` (Ampere), runs Ampere's launch shapes against the sm_120 kernels, and writes black while every
call succeeds. (The kernel launch faults described in earlier versions of this page were that, not a fault of the
sm_120 kernels.) Hide the other GPU from the game's process:

    bwrap --dev-bind / / --bind /dev/null /dev/nvidia0 bin/godot.linuxbsd.editor.x86_64 ...

`bwrap` (bubblewrap) binds `/dev/null` over the other card's device node, so NVML, CUDA and Vulkan in that process
see one GPU; `/proc/driver/nvidia/gpus/*/information` gives each card's device minor. `CUDA_VISIBLE_DEVICES` is not
enough. The engine does not rely on this: when NGX starts, the DLSS effect evaluates ray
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

Commits 0014 to 0039 are listed by `git log`, each subject with its number; the current line's page describes them. Subsequent updates add:

- Custom shader `discard;` unwinding through nested and non-void helper functions (`ShaderCompiler` `discard_flag`), with direct `ignoreIntersectionEXT` in any-hit.
- Cherry-picks from `MarcelineVPQ/godot` (MIT): empty hit-group unreferenced stage, Vulkan 1.2 feature-chain dedup, cached RT library cleanup (plus general library teardown cleanup), driver callback barrier, storage image format match, and coherent `rt_depth_image`.
- Cherry-picks from `Wagnard/godot` (MIT): `SCsub` RT include tracking (`shaders/environment`), BRDF sampling NaN clamp, `material_free()` mutex unlink, atomic pipeline cache save, instance uniform clear, and MultiMesh readback bounds check.
- Fixes taken from the current line (`linux-pt-dlss`), December 2026. The traced sky keeps its gradient when the
  environment's ambient and reflection sources are both off (from `Puddlefunk/godot`, MIT); this also gives the raster
  aerial-perspective fog the sky's direction in that case. A plain-colour background (`BG_COLOR`, `BG_CLEAR_COLOR`) is
  seen by camera rays instead of black, and by bounce rays too unless their own source still takes the sky: a diffuse
  bounce sees the sky under `AMBIENT_SOURCE_SKY`, a specular one under `REFLECTION_SOURCE_SKY`, as the rasterizer
  lights them. A traced surface's albedo is clamped to 1 past the first rough bounce (a custom shader's ALBEDO over 1
  made light there). The traced plain background follows the 4.8 rasterizer where this line's differs: the
  background energy multiplies the linear colour (4.6.3's rasterizer multiplies the sRGB value), a mirror reflects
  the plain colour (4.6.3's reflects none without a sky), and aerial-perspective fog blends toward it converted to
  linear once (4.6.3's fog-only pass converts it twice). `misc/pathtracing_checks/correctness` comes with them: `--case=skynocube` and `--case=bgcolor`
  match the rasterizer within 0.01 on an RTX 3060 Ti. Five fixes to the Streamline path are carried for Windows builds
  and not run here (the camera's basis vectors, the vertical field of view, the frame token under `--fixed-fps` and
  `--write-movie`, the order of reads of the DLSS output, and that output's resource state when NIS tags it twice).
  On Linux this line takes DLSS through NGX directly, which did not have those faults: super resolution and ray
  reconstruction draw under `--fixed-fps` and `--write-movie` before and after.
- Captured geometry (a `vertex()` that moves it) re-runs `vertex()` in its hit shaders from the rest position, as the
  rasterizer does, not from the posed hit point, so a varying taken from `VERTEX` follows the pose once instead of
  twice (from `KeesTucker/godot-nvidia-rtx`, MIT, by way of the current line, with review fixes: derivatives at the
  neighbour pixels, index and size checks, `world_vertex_coords`). Extended here to captured MultiMeshes and particles.
  A capture now owns everything its hit shaders re-run `vertex()` from, copied in the frame of its draw: the rest
  positions (the mesh's own, or its skeleton or blend shape output), an ordinary mesh's attributes (UV, UV2, COLOR,
  CUSTOM), and a MultiMesh's or particle system's instance records. So a held capture, a skeleton pose or blend weight
  changed while it is held, or a compositor effect that rewrites a mesh (`mesh_surface_update_vertex_region()`,
  `..._attribute_region()`) or the records (`multimesh_get_buffer_rd_rid()`) after the capture and before the trace,
  no longer pairs other positions, UVs, `MODEL_MATRIX`, `INSTANCE_COLOR` or `INSTANCE_CUSTOM` with the held
  triangles. Particle trails keep the posed point and get no instance records. `misc/pathtracing_checks/correctness
  --case=vertex|vertex_mesh|vertex_mm|vertex_mm_write|vertex_mm_hold|vertex_mesh_edit|vertex_mesh_preopaque|
  vertex_particles` assert (exit code 1 on failure) and pass on an RTX 3060 Ti, traced and (but for
  `vertex_mesh_preopaque`, whose edit falls between raster's depth prepass and opaque pass) raster.
- Wayland: an exit could hang forever, the events thread polling a socket that the shutdown roundtrip had already
  drained (3 of about 73 runs of the correctness harness under a headless compositor; none in 160 after). It now checks for shutdown
  once it is a reader, before it polls.
- Particles under motion vectors, as on the current line: Mobile redoes a particle instance's draw data when its
  instance buffer is made again; the motion vector flag follows each allocation; a buffer doubled for motion vectors
  keeps its records and is doubled only in the particle update, never inside a draw; a depth-sorted trail copy reads
  each particle's own records; raster trail draws, and the traced vertex captures that re-run them, read the current
  motion vector half.
  `misc/pathtracing_checks/particles_mv/run_checks.sh <godot binary>` runs its cases (what each shows is at the top of
  `cases/<case>.gd`).
- Raytracing direct lighting (`raytracing_lights_inc.glsl`, `raytracing_closest_hit_common_inc.glsl`): path tracing
  now calls `lights_evaluate_direct_lighting_per_group` on every bounce (keeping directional and positional selection
  separate, so shaded hits can trace up to two shadow rays when both groups contain shadowed lights); groups up to
  `RT_LIGHT_RESERVOIR_SIZE` (16) lights are visited exhaustively rather than sampled with replacement; candidate
  filtering rejects zero emission (preserving `Light3D.light_negative`), `indirect_energy <= 0` lights after a diffuse
  bounce (`diffuse_bounces > 0u`), and spot cones outside a conservative sphere-widened half-angle; and when the entire
  positional group has at most two lights and all have `shadow_opacity <= 0.001`, they are summed directly instead of
  sampling one at random. `misc/pathtracing_checks/correctness --case=lights_select` asserts zero directional-light
  dropouts, simultaneous `R` and `B` gain under two-spot summation, zero dropouts under four-spot out-of-cone culling
  with a finite-radius (`light_size = 0.25`) spot, and darkening from `light_negative` (passes on RTX 3060 Ti).
- Raytracing any-hit specialization for opaque alpha-cutout custom shaders (`scene_shader_raytracing.*`,
  `render_raytracing.cpp`, `render_forward_clustered_pt.cpp`, `scene_raytracing_raygen.glsl`,
  `raytracing_custom_fragment_inc.glsl`): triangle materials compiled with `BLEND_MODE_MIX` that clip by
  `ALPHA_SCISSOR_THRESHOLD`, `ALPHA_HASH_SCALE`, or `discard` without an `ALPHA` write (and use no alpha
  antialiasing, `alpha_to_coverage*`, `depth_prepass_alpha`, depth-draw or depth-test overrides,
  `rt_force_transparent`, or procedural intersection) register a sibling `alpha_clip_only_slot` compiled with
  `RT_ANY_HIT_ALPHA_CLIP_ONLY` and (when `NORMAL`, `TANGENT`, and `BINORMAL` are unused) `RT_ANY_HIT_SKIP_TBN`. Its
  any-hit skips the albedo tint, unused TBN fetch/transforms, and transparent-only peel and tinted-shadow paths. A
  TLAS entry uses it only once ready in the bundle and when its final flags lack `RT_MAT_FLAG_TRANSPARENT`, so faded
  instances and transparent surfaces keep the full any-hit. `GODOT_RT_ALPHA_ONLY_ANYHIT=0` restores the full any-hit
  path for comparison. The self-contained MIT check `misc/pathtracing_checks/foliage_bench` passes all seven
  `--mode=correctness` assertions with `matches_reference=true` and identical `image_sha256` across `--compare-png` on
  both `correctness` (`701e1c82f97b3d62`) and `custom_heavy --static-wind` (`11.692 ms -> 9.168 ms` GPU median on RTX
  3060 Ti at 1280x720, 1 spp, 2 bounces; `--wind`: `11.885 ms -> 9.181 ms`; also verified with
  `async_shader_compilation=true`: all seven `correctness` assertions pass and `custom_heavy` reaches `9.285 ms` GPU
  median), and `correctness --case=lights_select` and `--case=vertex_mm` pass.

## Not solved

- **Mobile logs "Command can't have itself as a dependency."** 8 times in each run of `particles_mv`, with or
  without these commits (upstream's fix, godotengine/godot#120555, is for a newer render graph). The check's runner
  reports the count and does not fail on it.
- **Traced trails with more than one particle.** The path tracer draws only the first particle's ribbon
  (`particles_mv`, `--case=viewdepth --expect=forward_plus --traced`).
- **A held capture replays `vertex()` in the current frame.** It re-runs `vertex()` with the current frame's `TIME`, camera, `MODEL_MATRIX` of an ordinary mesh, and
  material, instance and global uniforms, not those of its capture: a time- or camera-driven `vertex()` held by the
  scheduler shows this frame's varyings on the held triangles.
- **A held structural rebuild shows no capture.** A held structural rebuild (the first capture, or a mesh surface edited in place, which counts as structural) leaves
  an ordinary mesh on its static, un-bent BLAS and drops a merged MultiMesh until the scheduler grants it.
- **Ray Reconstruction on an RTX 50 GPU beside an older NVIDIA GPU**, without hiding the older one ("Two NVIDIA
  GPUs"): NVIDIA's library reads the wrong architecture.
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

# Path tracing and DLSS on Linux with this fork

This branch is NVIDIA's path-tracing Godot fork (`NVIDIA-RTX/godot`, branch `nvidia-pt-dlss-dev`, commit `1dd330f7a`,
Godot 4.8 beta: upstream `master` of 2026-10-30 plus NVIDIA's path tracer and DLSS), with the commits listed below. They
make DLSS run on Linux and carry fixes and features for the path tracer.

Status, November 2026 (work in progress; this page is rewritten as the branch grows):

- Path tracing works on Linux (RTX 5070 Ti, driver 595.99.02).
- DLSS on Linux: super resolution, DLAA and ray reconstruction work on the RTX 5070 Ti and the RTX 3060 Ti. In a
  machine with two NVIDIA GPUs of different generations, NVIDIA's DLSS library takes the GPU architecture from the
  first GPU the process can see, and ray reconstruction on the newer card is then black ("Two NVIDIA GPUs" below): run
  the game with only its GPU visible. The engine checks ray reconstruction once and, where it fails, says why,
  path-traces without a denoiser and upscales with super resolution: no black frame. Frame generation, Reflex, PCL and
  NIS report unsupported.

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

DLSS SDK 310.9.16, Linux, driver 595.99.02, through both NGX's Vulkan and CUDA APIs:

| GPU | architecture | ray reconstruction | super resolution |
|---|---|---|---|
| RTX 3060 Ti | Ampere, sm_86 | works (presets D, E, F) | works |
| RTX 5070 Ti | Blackwell, sm_120 | works (presets D, E, F) when it is the only NVIDIA GPU the process sees; black beside the 3060 Ti | works; presets L and M black beside the 3060 Ti |

### Two NVIDIA GPUs

NGX's DLSS libraries set their GPU architecture from the first NVIDIA GPU the process can see, not from the one they
run on. On a machine with an RTX 3060 Ti (`/dev/nvidia0`) and an RTX 5070 Ti, run on the 5070 Ti, the ray
reconstruction library logs `m_gpuArch = 0x170` (Ampere), runs Ampere's launch shapes against the sm_120 kernels, and
writes black while every call succeeds; super resolution presets L and M do the same. Hide the other GPU from the
game's process and it is right:

    bwrap --dev-bind / / --bind /dev/null /dev/nvidia0 bin/godot.linuxbsd.editor.x86_64 ...

(`bwrap`, bubblewrap, binds `/dev/null` over the other card's device node in an unprivileged user namespace, so NVML,
CUDA and Vulkan in that process see one GPU; `nvidia-smi -L` under it lists one. `/proc/driver/nvidia/gpus/*/information`
gives each card's device minor.) `CUDA_VISIBLE_DEVICES` is not enough: NVML still lists both.

The engine does not rely on this. With the first DLSS viewport (or when the path tracer first asks for ray
reconstruction) it evaluates ray reconstruction once on 256x256 constant inputs and reads the result back (about 30 ms,
once). If the result is not about the input colour, one warning names the GPU and, where the process can see another
NVIDIA GPU, that GPU's device node and the `bwrap` line above; ray reconstruction is off for the run, the path tracer
runs without a denoiser and DLSS super resolution upscales. `GODOT_NGX_RR_SELF_TEST=0` skips the check; `=fail` forces
the fallback, to try it on a card where ray reconstruction works.

A mode of super resolution left at the SDK's default asks for preset K (the SDK's defaults for Performance and Ultra
Performance are M and L), so super resolution is right even with the other GPU visible. A preset named in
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
| (Kees Tucker) | Hit shaders re-run `vertex()` from the rest position on captured geometry, so varyings taken from `VERTEX` match raster. |
| (Puddlefunk) | The traced sky keeps its orientation with ambient and reflection sources disabled. |
| ours | A plain-colour background (`BG_COLOR`, `BG_CLEAR_COLOR`) is what traced rays that leave the scene see, not black. |
| (Puddlefunk) | `slSetConstants` once per frame token and viewport. |
| ours | The ray reconstruction check names another visible NVIDIA GPU and how to hide it. |
| (Kees Tucker) | Dielectric refraction (`uniform int rt_medium`, then `rt_outside_medium`), medium tracking and Beer-Lambert absorption, two-sided dielectrics. |
| ours, after Kees Tucker | Shadow rays pass through dielectrics unbent, absorbed by optical depth summed in fp32 (a product of exp() factors overflowed to NaN under a sun); dielectrics stay out of the opaque geometry so their any-hit runs; the tracer's `rt_*` uniforms fall back to the shader's default value. |
| (Kees Tucker) | Media shared by id from global shader parameters `rt_medium_<n>_index_of_refraction`, `_absorption_per_m`, `_scattering_per_m`, `_scattering_anisotropy` (n 1 to 7). |
| (Kees Tucker) | Single-scattering haze in media from omni and spot lights (not directional). |
| (Kees Tucker) | Ray reconstruction's guides see through glass and water (a guide ray walks to the first surface behind). |
| (Kees Tucker) | `rendering/pathtracing/debug_motion_vectors_per_pixel`: the motion-vector debug view colours every pixel. |
| (Kees Tucker) | The path's own hit behind glass writes the ray reconstruction guides, so the guide walk runs less; haze past a diffuse bounce by Russian roulette. |
| ours, after Kees Tucker | Motion vectors of what is seen through flat glass or water reprojected through the crossings (both ends solved), on our own walk. |
| (Kees Tucker) | A project's caustics volume (`rt_caustics_volume` and its globals) scales shadow rays under water; opaque surfaces under water reflect against water; 3D textures stay out of the bindless array. |
| ours, after Kees Tucker | The caustics volume reaches directional lights (the sun). |
| (Kees Tucker) | `CLEARCOAT`, `SSS_STRENGTH` (a random walk under the surface) in custom shaders; `rt_camera_medium` puts the camera in a medium. |
| ours, after Kees Tucker | StandardMaterial3D's clear coat traced; the coat's roughness read as the rasterizer reads it; the coat in the ray reconstruction guides. |
| (Kees Tucker) | `FLUORESCENCE` in custom shaders and `light_violet_energy` on lights: violet light a surface takes in comes back out at its fluorescent colour. |
| ours | Traced textures are sampled at the render pixel's ray cone: the raster samplers' render-scale and DLSS/TAA mipmap bias (-2 at half size under DLSS) is left out, which turned a detailed road at a grazing angle into single-pixel glints; `rendering/pathtracing/texture_mipmap_bias` adds a bias of the project's own. |
| ours | `rendering/pathtracing/secondary_roughness_min` (off by default): path regularization past a rough bounce, so a smooth surface's highlight seen through it reaches DLSS super resolution as many small samples rather than rare great ones it discards. |
| ours | A surface reached by a rough bounce reflects at most what reaches it (its albedo clamped to 1): a shader's ALBEDO over 1, harmless in the rasterizer, made light here (a road's contrast curve read at a bounce's finest mip returned 70 and lit a car's paint ten times over). `--case=furnace` (no material brighter than its surroundings) and `--case=tailgate --floor-albedo=3`. |
| (bailaiOWO) | The standard normal-roughness buffer (`hint_normal_roughness_texture`, compositor effects, its debug view) filled by the primary hits when something reads it; DLSS told when the camera is orthogonal. `--case=normalbuf`, `--case=ortho`. |

Not carried: 0001 (the fog fix; the base has its own, NVIDIA e403f89a33), 0005 (a volk fix our first NGX design needed;
the shim does not), the shelved light cache 0020 to 0029, and 0040 (alpha tests by ray cone; measured and not kept on
4.6.3, and the base's ray cones now cover texture levels).

## Not solved

- Ray reconstruction on an RTX 50 GPU beside an older NVIDIA GPU, without hiding the older one ("Two NVIDIA GPUs"):
  NVIDIA's library reads the wrong architecture. Reported to NVIDIA 2026-11-19 (before the cause was known).
- Caustics are not traced: a project that wants them under water supplies them as a volume (`rt_caustics_volume`,
  matched to each light by `rt_caustics_light_<n>_position`, the sun included). Clear glass casts no shadow at all
  (shadow rays are not bent). The raster overlay and the CUDA export (Kees Tucker's fork has them) are not in this
  branch yet.
- Ray reconstruction's guides behind glass carry the surface behind at its own albedo, without the interfaces'
  transmittance or the glass's own reflection (`--guide=diffuse`). The picture still agrees with the converged one
  (`--case=panemove --still --rr`, behind the slab within 0.01 at 0 and 55 degrees, 2026-11-27).
- DLSS super resolution darkens light that reaches the camera as rare samples of great weight (a chrome bumper's sun
  glare on the paint above it: `--case=tailgate --bumper --sr`, 0.047 against the converged 0.070; ray reconstruction
  0.070). `secondary_roughness_min` 0.4 recovers half of it in the case and nothing in a game's dark car paint (11 to
  18 per cent low there, ray reconstruction within 5).
- A custom hit shader runs `vertex()` again for its varyings; where that run and the vertex capture differ (a shader
  that branches on the camera), the hit is shaded by the other branch. The Hill Country grass met it (black blades);
  the game now gives its collapsed branch a colour.

## Credits

- NVIDIA's path tracer and DLSS integration: `github.com/NVIDIA-RTX/godot` (MIT, as Godot).
- DLSS on Linux through a Streamline-on-NGX shim, the hash-pinned SDK fetch, and DLSS under `--fixed-fps`:
  Kees Tucker, `github.com/KeesTucker/godot-nvidia-rtx` (MIT, as Godot).
- DLSS output ordering in the render graph: Stephane Pareilleux, NVIDIA-RTX/godot pull request 14 (MIT).
- DLSS vertical field of view and camera basis: the author of NVIDIA-RTX/godot pull requests 17 and 18 (GitHub
  `cb8010d6`, MIT).
- Hit shaders re-running `vertex()` from the rest position: Kees Tucker, `github.com/KeesTucker/godot-nvidia-rtx`
  commit 45ae65f84e (MIT, as Godot).
- The traced sky's orientation with cubemap sources disabled, and `slSetConstants` once per frame token: Puddlefunk,
  `github.com/Puddlefunk/godot` branch `pt-transmission`, commits 57efee8450 and 8daa44e5d6 (MIT, as Godot).
- Dielectric refraction, media and absorption, shared media, single-scattering haze, ray reconstruction's guides
  through glass and the per-pixel motion-vector view: Kees Tucker, `github.com/KeesTucker/godot-nvidia-rtx` commits
  e501664eb0, 495215605e, ab953e0c59, ed4ecf36de, dc316092ae, 0b376b4c0e, 1080ba79f9 (MIT, as Godot); shadow rays
  through dielectrics after his 089bd74942. The path's own guides behind glass and haze roulette (8165ce8875), the
  caustics volume and reflection under water (b07c8cedee, 47a75ce26e, de3e37aea8), clear coat, subsurface scattering
  and the underwater camera (51a8b06848), fluorescence and violet light (5c0a65b936, 92b9e12a6c), taken; the motion vectors through flat glass after his d661c31a3b,
  ca89a2cf9d, 1e78bc384b and f683221b3c.
- The normal-roughness buffer from primary hits and the orthogonal-camera DLSS constant: bailaiOWO,
  `github.com/bailaiOWO/rtx-godot` commits f1df9c1d88 and e4a6c46ac6 (MIT, as Godot).
- NVIDIA's DLSS SDK is not part of this repository; it is fetched at build time from `github.com/NVIDIA/DLSS` under
  NVIDIA's RTX SDK licence.

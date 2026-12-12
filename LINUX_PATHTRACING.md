# Godot with path tracing and DLSS on Linux

This is NVIDIA's path-tracing Godot (`github.com/NVIDIA-RTX/godot`, branch `nvidia-pt-dlss-dev` at `1dd330f7a`: Godot
4.8 beta, upstream `master` of 2026-10-30 plus NVIDIA's path tracer and DLSS integration) with the commits on this
branch, which bring DLSS to Linux and add to the path tracer. It is everything we know of, from our own work and from
other people's forks, that a Linux game needs to ship path tracing with DLSS super resolution and ray reconstruction.
The table under "What is in it, and who solved it" credits each piece.

Everything here was built and run on Linux Mint 22 (Ubuntu 24.04 base), GCC 13, NVIDIA driver 595.99.02, with an
RTX 5070 Ti and an RTX 3060 Ti. Windows is NVIDIA's code as it was (Streamline) and has not been tried with these
commits.

## 1. What to install

    sudo apt install build-essential pkg-config python3-venv git libx11-dev libxcursor-dev libxinerama-dev \
        libgl1-mesa-dev libglu1-mesa-dev libasound2-dev libpulse-dev libudev-dev libxi-dev libxrandr-dev \
        libwayland-dev bubblewrap

- An NVIDIA driver with Vulkan ray tracing: an RTX 20 series card or newer. RTX 50 cards need the open kernel modules.
- 595.99.02 is the driver all of this was tested on. 615.71.09 (open modules) did not start on a 7.3 kernel here: the
  module crashed while loading, so the machine never reached a desktop. Linux 7.3 changed the first argument of
  `dmem_cgroup_register_region()` from the region's size to a pointer to a `struct dmem_cgroup_init`, and 615.71.09
  still passes the size. GCC 14 refuses to build that; GCC 13 (Ubuntu 24.04, Mint 22) only warns, so the module
  builds and then faults in that call at boot. 615.78.08 is reported to build for both forms (not tried here). On a
  7.3 kernel stay on 595 until your distribution offers 615.78.08 or later, and keep the older driver's packages at
  hand when trying a newer one.
- `bubblewrap` is only needed on a machine with two NVIDIA GPUs (section 5).

## 2. NVIDIA's DLSS SDK

DLSS on Linux runs on NVIDIA's NGX library from the DLSS SDK. None of the SDK is in this repository, and none may be:
its licence (NVIDIA's RTX SDK licence, `LICENSE.txt` in the SDK) does not allow it to be redistributed on its own or
under an open-source licence. You fetch it from NVIDIA yourself and, by using it, accept that licence. The build
needs these files of release `v310.9.16`, each checked against the SHA-256 pinned in `misc/utility/ngx_sdk.py`:
`LICENSE.txt`, eleven headers under `include/`, `lib/Linux_x86_64/libnvsdk_ngx.a` and the two runtime libraries
`lib/Linux_x86_64/rel/libnvidia-ngx-dlss.so.310.9.16` (super resolution) and `libnvidia-ngx-dlssd.so.310.9.16`
(ray reconstruction).

Either let the build fetch them (it downloads each pinned file from `github.com/NVIDIA/DLSS` into `thirdparty/ngx/`,
which git ignores), or clone the SDK yourself and point the build at it:

    git clone --depth 1 --branch v310.9.16 https://github.com/NVIDIA/DLSS.git ~/nvidia-dlss-sdk

(or, for the Linux files only, about 850 MB:

    git clone --depth 1 --branch v310.9.16 --filter=blob:none --sparse https://github.com/NVIDIA/DLSS.git ~/nvidia-dlss-sdk
    git -C ~/nvidia-dlss-sdk sparse-checkout set --no-cone /LICENSE.txt /include/ /lib/Linux_x86_64/

) and add `ngx_sdk_dir=$HOME/nvidia-dlss-sdk` to the build line. The files are checked by the same hashes either way.
(Our own builds use the local copy.) If the SDK cannot be had, the build carries on without DLSS on Linux.

## 3. Build

Get this branch:

    git clone --branch linux-pt-dlss --single-branch https://github.com/PilferedParrot/godot-rtx-linux.git godot-pt
    cd godot-pt

Then, in that folder, one line:

    python3 -m venv .scons-venv && .scons-venv/bin/pip install scons && .scons-venv/bin/scons platform=linuxbsd target=editor -j$(nproc)

This builds the editor, `bin/godot.linuxbsd.editor.x86_64`, and copies the two DLSS runtime libraries beside it.
`tests=yes` adds Godot's own tests (`bin/godot.linuxbsd.editor.x86_64 --headless --test`); `use_streamline=no`
builds without DLSS. Export templates are built the usual Godot way (`target=template_release`).

At run time NGX looks for `libnvidia-ngx-dlss.so.*` and `libnvidia-ngx-dlssd.so.*` in the folder named by
`GODOT_NGX_PATH`, if set, then beside the executable. A shipped game keeps those two files beside its executable,
under NVIDIA's terms.

Ship the two libraries byte for byte as NVIDIA publishes them. Each is signed (its `.nvsig` section) and NGX checks the
file: with that section removed, or with one bit changed elsewhere in the file, `--verbose` prints `NGX: DLSS Super
Resolution unavailable` (or `Ray Reconstruction unavailable`, and one warning that the path tracer runs without a
denoiser) and that feature is off; nothing says why. So keep a packaging tool from rewriting them. Kees Tucker reports
makepkg's strip step breaking the signatures in his Arch package, and turned it off (`options=(!strip)` in the
`PKGBUILD`); under debhelper, `dh_strip -Xlibnvidia-ngx` leaves them alone. GNU strip 2.42 happens to write release
310.9.16 back unchanged, which is no promise for another strip or another release: compare the SHA-256 of the files in
your package with the two pinned in `misc/utility/ngx_sdk.py`.

`shaders/raytracing/` include dependencies in `shaders/environment/SCsub` are tracked by SCons.

## 4. Run: a traced, DLSS-upscaled, ray-reconstructed window

In a project, three things turn it on:

- the `Environment`: `pathtracing_enabled = true` and `pathtracing_denoiser = 1` (DLSS ray reconstruction; `0` is no
  denoiser);
- the viewport: `scaling_3d_mode = Viewport.SCALING_3D_MODE_DLSS` and `scaling_3d_scale` below `1.0` (`0.5` traces a
  quarter of the pixels and DLSS brings them up to size), or the project settings
  `rendering/scaling_3d/mode` and `rendering/scaling_3d/scale`;
- `rendering/pathtracing/async_shader_compilation=false` while trying things, so custom materials are there from the
  first frame.

Then:

    bin/godot.linuxbsd.editor.x86_64 --path /path/to/project --verbose

`--verbose` prints what DLSS found and the ray reconstruction check (section 5). Streamline's features are listed
twice: the first list, all `eErrorFeatureNotSupported`, comes before NGX is loaded; what counts is the line
`NGX: DLSS Super Resolution available, Ray Reconstruction available.` and the list after it (`DLSS supported`,
`DLSS-RR supported`; frame generation, Reflex, PCL and NIS stay unsupported on Linux). With two NVIDIA GPUs, start it
under the `bwrap` line of section 5.

## A small scene to try

In an empty folder:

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
            get_viewport().set("scaling_3d_scale", 0.5)   # trace a quarter of the pixels
        var sun := DirectionalLight3D.new()
        sun.rotation_degrees = Vector3(-50, 30, 0)
        sun.shadow_enabled = true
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

## 5. Which GPUs, and the two-GPU fault

DLSS SDK 310.9.16, Linux, driver 595.99.02:

| GPU | architecture | ray reconstruction | super resolution |
|---|---|---|---|
| RTX 3060 Ti | Ampere, sm_86 | works (presets D, E, F) | works |
| RTX 5070 Ti | Blackwell, sm_120 | works (presets D, E, F) when it is the only NVIDIA GPU the process sees; black beside an older one | works; presets L and M black beside an older one |

NGX's DLSS libraries take their GPU architecture from the first NVIDIA GPU the process can see, not from the one they
run on. With an RTX 3060 Ti at `/dev/nvidia0` and the game on an RTX 5070 Ti, the ray reconstruction library logs
`m_gpuArch = 0x170` (Ampere), runs Ampere's launch shapes against the sm_120 kernels and writes black while every
call succeeds. Hide the other GPU's device node from the game's process and it is right:

    bwrap --dev-bind / / --bind /dev/null /dev/nvidia0 bin/godot.linuxbsd.editor.x86_64 --path /path/to/project

`bwrap` (bubblewrap) binds `/dev/null` over the other card's device node in an unprivileged user namespace, so NVML,
CUDA and Vulkan in that process see one GPU (`nvidia-smi -L` under it lists one). `/proc/driver/nvidia/gpus/*/information`
gives each card's device minor, so you know which `/dev/nvidiaN` to cover. `CUDA_VISIBLE_DEVICES` is not enough:
NVML still lists both.

The engine does not rely on that. With the first DLSS viewport (or when the path tracer first asks for ray
reconstruction) it evaluates ray reconstruction once on 256x256 constant inputs and reads the result back (about
30 ms, once). If the result is not about the input colour, one warning names the GPU and, where the process can see
another NVIDIA GPU, that GPU's device node and the `bwrap` line; ray reconstruction is then off for the run, the path
tracer runs without a denoiser and DLSS super resolution upscales. No black frame. `GODOT_NGX_RR_SELF_TEST=0` skips
the check; `=fail` forces the fallback.

A super resolution mode left at the SDK's default asks for preset K (the SDK's defaults for Performance and Ultra
Performance are M and L), so super resolution is right even with the other GPU visible. A preset named in
`rendering/streamline/dlss_preset` is used as it is. Frame generation, Reflex, PCL and NIS report unsupported on Linux.

## 6. Every setting this branch adds

Project settings (each documented in the editor's help):

| Setting | Default | What it does |
|---|---|---|
| `rendering/pathtracing/raster_overlay_layers` | 0 | Render layers left out of the trace and rasterized over the upscaled frame before tone mapping, depth tested against the traced depth (the apparent depth through glass and water under ray reconstruction). Small fast things a denoiser smears, such as particles. Under ray reconstruction drawn at output size with 4x MSAA, the depth traced at each covered sample. Overlay surfaces take the rasterizer's lighting and are not seen by traced rays. |
| `rendering/pathtracing/texture_mipmap_bias` | 0 | A mip bias of the project's own for traced texture reads. Traced textures are read at the render pixel's ray cone, without the rasterizer's render-scale and upscaler bias (which turned a detailed surface at a grazing angle into single-pixel glints). |
| `rendering/pathtracing/secondary_roughness_min` | 0 | Path regularization: past a rough bounce, surfaces are read at least this rough, so a sharp highlight seen through a rough bounce reaches super resolution as many small samples instead of rare great ones it discards. Off by default. |
| `rendering/pathtracing/leaf_transmission` | false | `BACKLIGHT` read as a thin sheet's diffuse transmittance (leaves, paper). |
| `rendering/pathtracing/lanes/camera_only_layer`, `lanes/secondary_only_layer` | 0 | A render layer seen only by camera and mirror rays, and one seen only by bounce and shadow rays: detailed geometry for the eye, a cheap stand-in for light. |
| `rendering/pathtracing/multimesh_merge_settle_frames` | 60 | A MultiMesh is merged into one acceleration structure only once its contents have held still this many frames. |
| `rendering/pathtracing/debug_motion_vectors_per_pixel` | false | The motion-vector debug view colours every pixel (hue the direction, brightness the length). |

On lights: `light_violet_energy` (violet light that excites `FLUORESCENCE`).

On every bounce, including at subsurface exits, next event estimation (NEE) samples directional and positional
lights separately. Each hit or exit can trace up to two shadow rays when both groups contain shadowed lights.
Selection visits every light in groups of up to 16 and samples larger groups with replacement. The tracer sums
the whole positional group directly if it has at most two lights and all have `shadow_opacity <= 0.001`.

Selection checks layer masks and range. It skips lights with zero RGB and zero `violet_emission`, preserving
`light_negative` and violet-only fluorescence. After a diffuse bounce it also skips lights with
`indirect_energy <= 0`. Surface tests widen spot cones by the emitting sphere's angular radius. Volumetric
in-scattering uses `cull_spot_cone = false` at the segment midpoint because the cone may cross the segment elsewhere.

In a custom spatial shader (declare the uniform; the tracer reads it):

| Uniform or keyword | What it does |
|---|---|
| `uniform int rt_medium`, `rt_outside_medium` | The surface is a dielectric between two media by id (0 is air): refraction, Fresnel, medium tracking, Beer-Lambert absorption; shadow rays pass through it, absorbed. |
| global shader parameters `rt_medium_<n>_index_of_refraction`, `_absorption_per_m`, `_scattering_per_m`, `_scattering_anisotropy` (n 1 to 7) | The media themselves, shared by id. Scattering gives single-scattering haze from omni and spot lights. |
| `uniform int rt_slab_medium`, `uniform float rt_slab_thickness_m`, `uniform bool rt_slab_shifts_ray` | One quad stands for a whole flat pane of that medium and thickness (a tank's wall, a window): one hit, both faces' reflections, the pane's tint, the ray moved sideways as it would leave the far face. |
| global `rt_camera_medium` | The medium the camera is in (under water). |
| globals `rt_caustics_volume` (a 3D texture), `rt_caustics_volume_min_m`, `_max_m`, `rt_caustics_slices_per_light`, `rt_caustics_light_<n>_position` | Caustics supplied by the project as a volume that scales shadow rays under water, the sun included. |
| `uniform float rt_clearcoat_index_of_refraction` | The clear coat's index (1.5 otherwise). `CLEARCOAT`, `CLEARCOAT_ROUGHNESS` and StandardMaterial3D's clear coat are traced. |
| `SSS_STRENGTH` | Subsurface scattering, as a random walk under the surface. |
| `FLUORESCENCE` | Violet light taken in comes back out at this colour. |
| `render_mode rt_closed_shadow` | Shadow rays from this surface cull back faces (a closed mesh does not shadow itself from inside). |
| `render_mode rt_shadow_hull` | The surface casts its shadow in the shadow-hull lane, for a simple hull standing in for a detailed caster (see the lanes settings). |
| `dFdx`, `dFdy`, `fwidth`, `IN_SHADOW_PASS` | Work in traced custom shaders: real screen-space derivatives on primary hits at every sample of a pixel, stand-ins elsewhere; `IN_SHADOW_PASS` is false. |
| `discard;` in custom shaders and helper functions | Unwinds through nested/non-void helpers and sets `alpha = 0.0`; `any_hit` ignores the intersection directly. |

Also in the tracer with no setting: array uniforms, `source_color` defaults decoded from sRGB as the rasterizer does,
each merged MultiMesh instance's own `MODEL_MATRIX`, `vertex()` re-run from the rest position on captured geometry,
the plain-colour background seen by rays that leave the scene, `RenderingDevice.get_memory_usage_by_kind()`, and
storage buffers shared with CUDA (`BUFFER_CREATION_EXTERNAL_MEMORY_BIT`, `buffer_get_external_memory_fd()`).

Environment variables, for measuring and diagnosis:

| Variable | What it does |
|---|---|
| `GODOT_NGX_PATH` | Folder holding the DLSS runtime libraries. |
| `GODOT_NGX_RR_SELF_TEST` | `0` skips the ray reconstruction check, `fail` forces its fallback. |
| `GODOT_RT_TLAS_STATS=1` | What the top-level acceleration structure holds and why MultiMeshes were not merged. |
| `GODOT_RT_MEM_STATS=1` | The tracer's caches, by kind, distance and size. |
| `GODOT_RT_DEBUG_OPAQUE` | Traces camera (1), shadow (2) or bounce (4) rays as opaque, to measure what alpha testing costs. |
| `GODOT_RT_DEBUG_HULL`, `GODOT_RT_SHADOW_NO_OPAQUE` | Shadow hulls without back-face culling (1) or skipped (2); every shadow ray without the opaque flag. |
| `GODOT_RT_NO_COMPRESSED_MERGE=1` | MultiMeshes with compressed vertices traced per instance, as before they could be merged. |
| `GODOT_RT_HG_THREADS`, `GODOT_RT_HG_BATCH_MS`, `GODOT_RT_GENERAL_LIBRARY=0`, `GODOT_RT_ALPHA_ONLY_ANYHIT=0` | Hit-group compile threads, the least time between published batches, the raygen and miss library rebuilt each time as before, and full any-hit forced on alpha-cutout custom shaders (comparison only). |
| `GODOT_RT_MOTION=status`, `GODOT_RT_MOTION_LOG=1` | Motion vectors from the transform status alone as before, and a line where the two ways disagree. |
| `GODOT_RD_UPLOAD_CHUNK_MB`, `GODOT_RD_UPLOAD_LOG=1` | Texture uploads made on worker threads go up in pieces of this many MiB, one a frame (16; 0 is one piece), and a line for each large upload. |

## 7. Checks

`misc/pathtracing_checks/` holds small projects that exercise all of the above on a real GPU, each with its own
pass condition: `correctness` (one case per feature, `--case=<name>`; what each must show is at the top of its
`main.gd`), `shader_features`, `uniform_array`, `dlss_scene`, `cuda_export`, `particles_mv` and `foliage_bench`. Its `README.md` says
how to run them.

In `correctness`, `--case=lights_select` checks for steady sunlight at one sample per pixel and two bounces.
It checks both colours where two shadowless spots overlap, then adds a finite green spot and a negative white
spot and checks for brightening and darkening on their respective patches. Passes on an RTX 3060 Ti.

`foliage_bench` tests both correctness (`--mode=correctness`: normal, vertex alpha, shifted `UV2`, camera peel,
tinted shadow, standard cutout, and faded instance) and throughput (`--mode=custom_heavy` with `--static-wind` or
`--wind`, and `--mode=standard`). With `GODOT_RT_ALPHA_ONLY_ANYHIT=1` (default) vs `0`, `--mode=correctness` and
`--mode=custom_heavy --static-wind` match bit-for-bit on an RTX 3060 Ti while cutting `custom_heavy` GPU median time
from 36.653 ms to 27.678 ms (`--wind`: 36.417 ms to 27.339 ms; `async_shader_compilation=true`: 27.140 ms). The
unaffected `StandardMaterial3D` (HG0) control `--mode=standard` stays at `7.797 ms` vs `7.705 ms`. Note that each
specializable cutout shader also compiles its sibling variant (roughly doubling cutout hit-group compile work).

## 8. What is in it, and who solved it

Every commit taken from someone else keeps its author. Where ours finishes or adapts someone's work, the commit says
"after" them. Our commits' subjects carry a number in brackets, (0002) to (0039), from the patch series they were
first written as.

| What | Solved by | Commits here |
|---|---|---|
| Path tracer, DLSS integration through Streamline (Windows) | NVIDIA, `NVIDIA-RTX/godot` | the base |
| DLSS on Linux: Godot's Streamline calls implemented on NGX; the SDK fetched at build time by hash | Kees Tucker | 65839608ad |
| `scons ngx_sdk_dir=`, `GODOT_NGX_PATH`, preset K, the ray reconstruction check and fallback, the second GPU named | ours | 4acff7031f, 7fe0a3da54, bf5fec2e52, 92bca6d04a, 74bf5b5294 |
| The two-GPU cause and the `bwrap` way round | ours | e53b6420e2 |
| DLSS output ordered in the render graph | Stephane Pareilleux, NVIDIA pull request 14 | 044901ad3b |
| DLSS vertical field of view and camera basis | GitHub `cb8010d6`, NVIDIA pull requests 17 and 18 | be8ec5d49d, 4a8287d866 |
| DLSS under `--fixed-fps` and `--write-movie` | Kees Tucker | 6182f9beed |
| `slSetConstants` once per frame token; the traced sky with cubemap sources disabled | Puddlefunk | c2df6ac419, 9537a55fec |
| `vertex()` re-run from the rest position on captured geometry | Kees Tucker | dc8177c6d3 |
| Glass and water: refraction, media, absorption, two-sided dielectrics, shared media, haze | Kees Tucker | 19cf536998, a0d73ab2c5, 246a68b04f, c7afed84f4, d04ceebbda |
| Shadow rays through dielectrics, summed optical depth | ours, after Kees Tucker | a485542bd5 |
| Ray reconstruction's guides through glass and water; the path's own guides behind glass | Kees Tucker | 5291136e78, 67646a1d9c |
| Motion vectors through flat glass and water, reprojected through the crossings | ours, after Kees Tucker | 485e080523 |
| Per-pixel motion-vector view | Kees Tucker | 1c377c1428 |
| Caustics volume, reflection under water; the sun in the volume | Kees Tucker; ours after him | c5a7347894; e6e2a0d67b |
| Clear coat, subsurface scattering, the underwater camera; StandardMaterial3D's coat | Kees Tucker; ours after him | 2d9761df03; 9aae470c85 |
| Fluorescence and violet light | Kees Tucker | 4c2daaa0a9 |
| Per-group light selection on all bounces and at subsurface exits | ours | Port of b1ecc7baaf and c8a0766fd4 from 4.6.3 |
| Alpha-cutout-only any-hit specialization (`RT_ANY_HIT_ALPHA_CLIP_ONLY` / `RT_ANY_HIT_SKIP_TBN`) and `foliage_bench` | ours | Port of b498ab876e from 4.6.3 |
| Embree built without AVX, so `-march=x86-64-v3` links; the DLSS libraries must not be stripped (section 2) | Kees Tucker | 2c94bfa620; his `godot-nvidia-rtx` 89fb212dc7 |
| Raster overlay layers, its 4x MSAA under ray reconstruction, thin slabs, apparent depth through media | Kees Tucker | c8fb122067, 99bc7d8f9b |
| The overlay's instances in the raster list the base leaves empty | ours | a9bd2a99d8 |
| Storage buffers shared with CUDA | Kees Tucker | 48da6ebd79 |
| The normal-roughness buffer from primary hits; the orthogonal-camera DLSS constant | ours, after bailaiOWO (`bailaiOWO/rtx-godot` f1df9c1d88, e4a6c46ac6) | 1b0665e999, 7f8395cd76 |
| Custom hit shaders: derivatives, `IN_SHADOW_PASS`, array uniforms, `source_color`, `rt_closed_shadow`, lanes and shadow hulls, per-instance opacity in shadow rays, `discard;` unwinding through helper functions | ours | (0002), (0006), (0014), (0016), (0018), (0019), (0030), (0032), `ShaderCompiler` `discard_flag` |
| MultiMeshes: per-instance `MODEL_MATRIX`, compressed meshes merged, merged when settled, expired entries swept | ours | (0003), (0008), (0010), (0035) |
| Hit groups compiled in parallel; worker texture uploads in pieces; motion from the transform last traced | ours | (0036), (0037), (0039) |
| Memory by kind and the diagnostics in section 6 | ours | (0007), (0009), (0017), (0034) |
| A plain-colour background seen by traced rays | ours | fe05850f45 |
| Textures at the render pixel's ray cone; path regularization; a rough bounce reflects at most what reaches it | ours | ca0caf1c6a, 7c9552a104, dcb3e97c66 |
| Empty hit-group library unreferenced stage, Vulkan 1.2 feature-chain dedup, cached RT library cleanup, driver callback barrier, storage image format match, coherent `rt_depth_image`, sky detail through DLSS-RR | `MarcelineVPQ` (`MarcelineVPQ/godot`); ours (general library cleanup, ortho sky MV guard) | cherry-picks from `MarcelineVPQ/godot` |
| `SCsub` RT include tracking, BRDF sampling NaN clamp, `material_free()` mutex unlink, atomic pipeline cache save, instance uniform clear, MultiMesh readback bounds check | `Wagnard` (`Wagnard/godot`) | cherry-picks from `Wagnard/godot` |

`git log --format='%h %an %s' 1dd330f7a..` lists them all.

## 9. What is not solved

- Ray reconstruction on an RTX 50 GPU beside an older NVIDIA GPU, without hiding the older one (section 5): NVIDIA's
  library reads the wrong architecture. Reported to NVIDIA on 2026-11-19, before the cause was known.
- Caustics are not traced. A project that wants them under water supplies them as a volume. Clear glass casts no
  shadow at all, since shadow rays are not bent.
- Ray reconstruction's guides behind glass carry the surface behind at its own albedo, without the interfaces'
  transmittance or the glass's own reflection. The picture still agrees with the converged one in our case
  (`--case=panemove --still --rr`, within 0.01 at 0 and 55 degrees).
- DLSS super resolution darkens light that reaches the camera as rare samples of great weight, such as a chrome
  bumper's sun glare on the paint above it (`--case=tailgate --bumper --sr`: 0.047 against the converged 0.070; ray
  reconstruction 0.070). `secondary_roughness_min` 0.4 recovers half of it there and nothing on dark car paint, which
  super resolution leaves 11 to 18 per cent low (ray reconstruction within 5).
- A custom hit shader runs `vertex()` again for its varyings. Where that run and the captured geometry differ (a
  shader that branches on the camera), the hit is shaded by the other branch.
- Custom shaders read the finest mip at rough bounces. That is right for a linear shader but not for one that curves
  its texture reads, such as a contrast curve; the albedo clamp of section 8 keeps that from making light.
- Raster overlay surfaces are not seen by traced rays, cast no traced shadows and, without ray reconstruction, are
  tested against the internal-size depth, stretched, which hides them behind glass. An overlay seen through glass or
  water is drawn where it is, not where refraction would show it.
- In a particle system with trails and more than one particle, the path tracer draws only the first particle's
  ribbon (`particles_mv`, `--case=viewdepth --expect=forward_plus --traced`).
- Windows has not been built or run with these commits.

## Licence and credits

This branch is MIT, as Godot. It holds no part of NVIDIA's DLSS SDK (section 2).

- NVIDIA's path tracer and DLSS integration: `github.com/NVIDIA-RTX/godot` (MIT).
- Kees Tucker, `github.com/KeesTucker/godot-nvidia-rtx` (MIT): DLSS on Linux through NGX and the hash-pinned SDK fetch,
  DLSS under `--fixed-fps`, `vertex()` from the rest position, glass, media, haze, guides through glass, the
  motion-vector view, caustics volume, clear coat, subsurface scattering, the underwater camera, fluorescence, the
  raster overlay with its MSAA and thin slabs, storage buffers shared with CUDA. His commits are here under his name;
  ours that build on his say so.
- Puddlefunk, `github.com/Puddlefunk/godot` branch `pt-transmission` (MIT): the traced sky with cubemap sources
  disabled, `slSetConstants` once per frame token.
- Stephane Pareilleux, NVIDIA-RTX/godot pull request 14 (MIT): DLSS output ordering.
- GitHub `cb8010d6`, NVIDIA-RTX/godot pull requests 17 and 18 (MIT): DLSS field of view and camera basis.
- bailaiOWO, `github.com/bailaiOWO/rtx-godot` (MIT): the normal-roughness buffer from primary hits and the
  orthogonal-camera constant, which ours adapts.
- MarcelineVPQ, `github.com/MarcelineVPQ/godot` (MIT): Vulkan RT library/sync/image-format fixes and sky detail through DLSS-RR.
- Wagnard, `github.com/Wagnard/godot` (MIT): shader `SCsub` dependency tracking, BRDF NaN guards, pipeline cache atomic save, and storage fixes.
- NVIDIA's DLSS SDK is fetched by each builder from `github.com/NVIDIA/DLSS` under NVIDIA's RTX SDK licence.

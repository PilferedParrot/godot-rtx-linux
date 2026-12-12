# Path tracing checks

Small Godot projects that exercise this fork's path tracer and DLSS on a real GPU. Each runs in a few seconds and prints
one line. Run from the repository root (`--gpu-index` picks the GPU in `vulkaninfo --summary` order):

    bin/godot.linuxbsd.editor.x86_64 --path misc/pathtracing_checks/uniform_array -- /tmp/ua.png
    bin/godot.linuxbsd.editor.x86_64 --path misc/pathtracing_checks/shader_features -- --pt /tmp/shaders.png
    bin/godot.linuxbsd.editor.x86_64 --path misc/pathtracing_checks/dlss_scene --verbose -- --rr --shot=/tmp/rr.png --frames=120

- `uniform_array`: prints `UNIFORM ARRAY CHECK PASS` when a custom hit shader reads element 3 of array uniforms (0014);
  exits 1 on FAIL.
- `shader_features`: one custom material per feature of the hit-shader compile (fwidth on a long checker floor, a
  `source_color` default, `dFdx`/`dFdy`/`IN_SHADOW_PASS`, `rt_closed_shadow`, `rt_shadow_hull`, `BACKLIGHT`). Every box
  must be there and coloured; the far floor must fade to grey, not alias. `--raster` draws the same with the rasterizer.
- `dlss_scene`: spheres and boxes. `--rr` path-traces with DLSS Ray Reconstruction, `--sr` with DLSS super resolution
  and no denoiser, `--raster` rasterizes, `--half` renders at half size; `--shot=<png> --frames=<n>` saves frame n.
  With `--verbose` the log shows the ray reconstruction check's numbers.
- `correctness`: small cases, each against the rasterizer with `--raster` (`--case=emissive`, `skynocube`, `bgcolor`,
  `castshadow`, `triplanar`, `vertex`; `--shot=<png>` prints a few probe pixels). What each should show is at the top
  of its `main.gd`. `--case=fluorderiv` prints `FLUORDERIV CHECK PASS` when a shader that takes a derivative
  leaves no `FLUORESCENCE` behind from its neighbour-pixel runs; exits 1 on FAIL. `--case=helperdiscard` prints
  `HELPERDISCARD CHECK PASS` when `discard;` inside helper functions (void, nested, non-void, premultiplied-alpha,
  short-circuit `&&`, struct return, `for` update, multi-declarator/ternary/fwidth, argument order/`inout` index
  capture, and primary `fwidth` discard + alpha scissor) discards cleanly; exits 1 on FAIL.
- `cuda_export`: `python3 -I misc/pathtracing_checks/cuda_export/cuda_check.py bin/godot.linuxbsd.editor.x86_64` runs
  Godot as its child, imports a storage buffer made with `BUFFER_CREATION_EXTERNAL_MEMORY_BIT` into CUDA through the
  driver's own `libcuda.so.1` (no CUDA toolkit), checks what Godot uploaded, writes through CUDA and has Godot read it
  back: `CUDA-EXPORT CHECK PASS`. CUDA takes device 0, so give the process one GPU (the `bwrap` line in
  `LINUX_PATHTRACING.md`).
- `particles_mv`: `misc/pathtracing_checks/particles_mv/run_checks.sh bin/godot.linuxbsd.editor.x86_64` runs 3D
  particles climbing 8 px a frame (and one 2D case in a SubViewport) while motion vectors (which double buffer particle
  records) come and go, on Forward+, Mobile and path-traced, one case per `--case=`; what each must show is at the top of `cases/<case>.gd`. `realloc`: the
  particle amount changes with motion vectors off, or they start late; `trail`: a ribbon's leading edge against a
  particle drawn without a trail; `viewdepth`: depth-sorted ribbons, and paused ribbons switched to view-depth order;
  `presim`: a system processed before it is attached; `canvas`: a 2D system drawn once into a SubViewport. Exits 1 if any run fails, 2 when the binary is not an
  executable file or the log folder cannot be made or written.
- `foliage_bench`: self-contained MIT correctness check and foliage any-hit benchmark (`--mode=correctness|custom_heavy|standard|all`, `--static-wind` or `--wind`, `--warmup=<n> --frames=<n> --out=<json> --dump-png=<png> --compare-png=<ref>`). Compare `GODOT_RT_ALPHA_ONLY_ANYHIT=0` vs default `1`; see its `README.md`.

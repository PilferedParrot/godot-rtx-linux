# Foliage any-hit benchmark

This self-contained MIT project generates all meshes and textures in memory.
It requires this fork's Forward+ path tracer. Run the built editor in game mode
with a Vulkan display and V-Sync off. Use the same GPU, build, frame counts and
process launch options for both runs.

From the repository root, with `GODOT` set to the built executable and
`GPU_INDEX` resolved from the desired device UUID on the host's locked headless
display, run the following in Bash.

```bash
out=$(mktemp -d)
echo "$out"
run=("$GODOT" --gpu-index "$GPU_INDEX" --rendering-driver vulkan --audio-driver Dummy
     --path misc/pathtracing_checks/foliage_bench -- --mode=all --static-wind --warmup=20 --frames=60)
GODOT_RT_ALPHA_ONLY_ANYHIT=0 "${run[@]}" --out="$out/base.json" --dump-png="$out/base.png"
GODOT_RT_ALPHA_ONLY_ANYHIT=1 "${run[@]}" --out="$out/clip.json" --dump-png="$out/clip.png" --compare-png="$out/base.png"
```

- `custom_heavy` (default) renders 270 crossed pairs in six layers. Use
  `--wind` to animate the vertex shader. The default keeps geometry static.
- `standard` uses the same transforms and mask with a StandardMaterial3D cutout.
- `correctness` checks the normal, vertex alpha and shifted UV2 across the top.
  The lower row checks camera peeling and red shadow tint, a standard cutout,
  and a faded instance sharing the top center material.
- `all` writes one JSON report with a results array and adds the mode before
  each PNG extension, for example `base-correctness.png`. Single modes use
  the exact supplied paths. Each run prints JSON even without `--out`.

The viewport renders at 1280×720, one sample per pixel, two bounces, full
shadow rays and no denoiser. A ready draw precedes warmup. A readiness
interruption restarts warmup and timing. Wall times span consecutive completed
draws. Viewport CPU and GPU times are milliseconds as reported by the renderer.
GPU timestamps can lag and unavailable samples are excluded. Zero GPU samples
means GPU timing was unavailable. Readback and file I/O follow measurement.

The SHA-256 covers the final RGBA8 pixels. Optional `--compare-png` compares
decoded RGBA8 bytes exactly and fails the run on any difference. Use
`--static-wind` with `--compare-png` because `--wind` advances wave phase by
frame `delta`. Check `unready_frames` when diagnosing mismatches because the
path tracer seeds noise by frame index. Keep opaque-ray debug overrides off
for correctness. A failed probe, timeout, comparison or file operation returns
exit code 1.

# SPDX-License-Identifier: MIT
extends Node3D

const MODES := ["custom_heavy", "standard", "correctness"]
const FOLIAGE := preload("res://foliage.gdshader")
const TEXTURE_SIZE := 256
const MAX_UNREADY_FRAMES := 1800

var mode := "custom_heavy"
var warmup := 20
var frames := 60
var output := ""
var dump_png := ""
var compare_png := ""
var wind := false
var stage: Node3D
var camera: Camera3D
var animated_material: ShaderMaterial
var wind_phase := 0.0

# A TIME reference would invalidate captured vertices every frame even at zero amplitude.
func _process(delta: float) -> void:
	if animated_material:
		wind_phase += delta * 1.8
		animated_material.set_shader_parameter("wind_phase", wind_phase)

func _parse_args() -> bool:
	for arg: String in OS.get_cmdline_user_args():
		var value := arg.substr(arg.find("=") + 1)
		if arg.begins_with("--mode="):
			mode = value
		elif arg.begins_with("--warmup=") and value.is_valid_int():
			warmup = value.to_int()
		elif arg.begins_with("--frames=") and value.is_valid_int():
			frames = value.to_int()
		elif arg.begins_with("--out=") and not value.is_empty():
			output = value
		elif arg.begins_with("--dump-png=") and not value.is_empty():
			dump_png = value
		elif arg.begins_with("--compare-png=") and not value.is_empty():
			compare_png = value
		elif arg == "--static-wind" or arg == "--wind":
			wind = arg == "--wind"
		else:
			return false
	return (mode in MODES or mode == "all") and warmup >= 0 and frames > 0

func _ready() -> void:
	if not _parse_args():
		push_error("Invalid foliage benchmark arguments")
		get_tree().quit(1)
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null or not rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) or RenderingServer.get_current_rendering_method() != "forward_plus":
		push_error("Forward+ and ray tracing pipeline support are required")
		get_tree().quit(1)
		return
	get_viewport().use_pathtracing = true
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var results: Array[Dictionary] = []
	var passed := true
	for which: String in MODES:
		if mode != "all" and which != mode:
			continue
		_setup(which)
		var result := await _measure(which)
		results.append(result)
		passed = passed and result["passed"]
		await get_tree().process_frame
		animated_material = null
		stage.free()
	var report: Dictionary = {"mode": mode, "results": results, "passed": passed} if mode == "all" else results[0]
	var json := JSON.stringify(report, "  ")
	print(json)
	if not output.is_empty():
		var file := FileAccess.open(output, FileAccess.WRITE)
		if file == null or not file.store_string(json + "\n"):
			push_error("Cannot write " + output)
			passed = false
	get_tree().quit(0 if passed else 1)

func _setup(which: String) -> void:
	stage = Node3D.new()
	add_child(stage)
	var env := Environment.new()
	env.pathtracing_enabled = true
	env.pathtracing_denoiser = RenderingServer.PT_DENOISER_NONE
	env.pathtracing_samples_per_pixel = 1
	env.pathtracing_max_bounces = 2
	var world := WorldEnvironment.new()
	world.environment = env
	stage.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.light_energy = 2.5
	stage.add_child(sun)
	camera = Camera3D.new()
	stage.add_child(camera)
	camera.make_current()
	if which == "correctness":
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color.BLACK
		sun.rotation.y = atan(1.55 / 3.5)
		camera.set_orthogonal(6.3, 0.05, 40.0)
		camera.position = Vector3(0, 0, 7)
		_correctness_scene()
	else:
		env.background_mode = Environment.BG_SKY
		env.sky = Sky.new()
		env.sky.sky_material = ProceduralSkyMaterial.new()
		sun.rotation_degrees = Vector3(-24, 19, 0)
		camera.fov = 54.0
		camera.position = Vector3(0, 5.5, 8)
		_canopy(which == "standard")

func _box(at: Vector3, size: Vector3, tint: Color) -> void:
	var box := BoxMesh.new()
	box.size = size
	var matte := StandardMaterial3D.new()
	matte.albedo_color = tint
	matte.roughness = 1.0
	matte.metallic_specular = 0.0
	box.material = matte
	var node := MeshInstance3D.new()
	node.mesh = box
	node.position = at
	stage.add_child(node)

# Three opposing pairs of pointed blades on a twig. Each occupies part of one UV band.
func _leaf_maps() -> Array[ImageTexture]:
	var leaf := Image.create_empty(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGBA8)
	var normal := Image.create_empty(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGB8)
	var relief := Image.create_empty(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_R8)
	for y in TEXTURE_SIZE:
		for x in TEXTURE_SIZE:
			var u := (x + 0.5) / TEXTURE_SIZE - 0.5
			var v := (y + 0.5) / TEXTURE_SIZE
			var t := absf(u) / 0.42
			var band := fposmod(3.0 * v + 0.52 * t + 0.19 * signf(u), 1.0) - 0.5
			var width := 0.084 * sin(PI * t) * (1.0 + 0.06 * sin(77.0 * t))
			var stem := absf(u) < 0.006
			var covered := stem or (t < 1.0 and absf(band) < width)
			var rib := exp(-absf(band) * 130.0)
			var vein := sin(97.0 * t - 54.0 * absf(band))
			var color := Color(0.25, 0.49, 0.11).lightened(0.11 * rib + 0.04 * vein)
			if stem:
				color = Color(0.34, 0.22, 0.1)
			color.a = 1.0 if covered else 0.0
			leaf.set_pixel(x, y, color)
			relief.set_pixel(x, y, Color(0.57 + 0.24 * rib + 0.11 * vein, 0, 0))
			normal.set_pixel(x, y, Color(0.5 + 0.09 * vein, 0.5 + 0.13 * sin(19.0 * band), 0.97))
	var maps: Array[ImageTexture] = []
	for img: Image in [leaf, normal, relief]:
		img.generate_mipmaps()
		maps.append(ImageTexture.create_from_image(img))
	return maps

func _standard(leaf: Texture2D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.5
	mat.albedo_texture = leaf
	return mat

func _canopy(standard: bool) -> void:
	var maps := _leaf_maps()
	var card := QuadMesh.new()
	card.size = Vector2.ONE
	if standard:
		var mat := _standard(maps[0])
		mat.normal_enabled = true
		mat.normal_texture = maps[1]
		mat.roughness_texture = maps[2]
		mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		card.material = mat
	else:
		var mat := ShaderMaterial.new()
		mat.shader = FOLIAGE
		mat.set_shader_parameter("leaves", maps[0])
		mat.set_shader_parameter("relief", maps[2])
		if wind:
			mat.set_shader_parameter("wind", 0.022)
			animated_material = mat
		card.material = mat

	# Six layers of 9 x 5 crossed pairs, scaled to the frustum at each depth.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5017
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = card
	mm.instance_count = 6 * 9 * 5 * 2
	var index := 0
	for layer in 6:
		var distance := 5.0 + layer * 1.15
		var step := 2.0 * distance * tan(deg_to_rad(camera.fov * 0.5)) / 5.0
		for row in range(-2, 3):
			for col in range(-4, 5):
				var x := col + rng.randf_range(-0.36, 0.36)
				var y := row + rng.randf_range(-0.36, 0.36)
				var center := camera.position + Vector3(x * step, y * step, -distance)
				var roll := rng.randf_range(-0.85, 0.85)
				for side: float in [-1.0, 1.0]:
					var orientation := Basis(Vector3.BACK, roll) * Basis(Vector3.UP, side * 0.61)
					mm.set_instance_transform(index, Transform3D(orientation.scaled(Vector3.ONE * step * 1.12), center))
					index += 1
	var grove := MultiMeshInstance3D.new()
	grove.multimesh = mm
	stage.add_child(grove)
	_box(Vector3(0, -0.1, 0), Vector3(36, 0.2, 24), Color(0.45, 0.33, 0.21))
	_box(Vector3(0, 5, -5.2), Vector3(30, 13, 0.4), Color(0.66, 0.59, 0.45))

# The upper row tests a geometric normal, vertex alpha, then an offset UV2.
# Below them are a red blend, the HG0 reference and a faded copy of the vertex-alpha material.
func _correctness_scene() -> void:
	_box(Vector3(0, 0, -3.6), Vector3(14, 8, 0.2), Color(0.55, 0.55, 0.55))
	var image := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	image.fill_rect(Rect2i(8, 0, 16, 32), Color.WHITE)
	var mask := ImageTexture.create_from_image(image)
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0), Vector3(-1, -1, 0)])
	var top := Vector3(0, 0.8, 0.6)
	var bottom := Vector3(0, -0.8, 0.6)
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([top, top, bottom, bottom])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
	arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([
		Vector2(0.5, 0), Vector2(1.5, 0), Vector2(1.5, 1), Vector2(0.5, 1)])
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray([Color.TRANSPARENT, Color.WHITE, Color.WHITE, Color.TRANSPARENT])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var a := _test_shader("if (NORMAL.y < 0.25) { discard; }")
	var b := _test_shader("ALPHA = COLOR.a * texture(mask_tex, UV).a; ALPHA_SCISSOR_THRESHOLD = 0.5;", mask)
	var c := _test_shader("ALPHA = texture(mask_tex, UV2).a; ALPHA_SCISSOR_THRESHOLD = 0.5;", mask)
	var d := _test_shader("ALBEDO = vec3(1.0, 0.005, 0.005); ALPHA = 0.4 + 0.5 * sin(6.283185 * UV.x);")
	var reference := _standard(mask)
	reference.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	reference.albedo_color = Color.GREEN
	var materials := [a, b, c, d, reference, b]
	for i in materials.size():
		var card := MeshInstance3D.new()
		card.mesh = mesh
		card.material_override = materials[i]
		card.position = Vector3((i % 3 - 1) * 3.6, 1.35 if i < 3 else -1.35, 0)
		if i == 5:
			card.transparency = 0.45
		stage.add_child(card)

func _test_shader(body: String, mask: Texture2D = null) -> ShaderMaterial:
	var shader := Shader.new()
	var sampler := "uniform sampler2D mask_tex : hint_alpha, filter_nearest, repeat_enable;" if mask else ""
	shader.code = """
shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded;
%s
void fragment() {
	ALBEDO = vec3(0.0, 1.0, 0.0);
	%s
}
""" % [sampler, body]
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if mask:
		mat.set_shader_parameter("mask_tex", mask)
	return mat

# Average small patches away from edges, including the stochastic shadow on the receiver.
func _probe(image: Image, x: float, y: float) -> Color:
	var center := Vector2i(camera.unproject_position(Vector3(x, y, 0)))
	var total := Color(0, 0, 0, 0)
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			total += image.get_pixelv(center + Vector2i(dx, dy))
	return total / 225.0

func _green(image: Image, x: float, y: float) -> float:
	var p := _probe(image, x, y)
	return p.g - maxf(p.r, p.b)

func _check(image: Image) -> Dictionary:
	var blend := _probe(image, -4.1, -1.35)
	var clear := _probe(image, -3.1, -1.35)
	# The light moves the center of D's shadow 1.55 units to the left on the wall.
	var shadow := _probe(image, -5.15, -1.35)
	var faded := _green(image, 3.9, -1.35)
	return {
		"normal": _green(image, -3.6, 1.95) > 0.55 and _green(image, -3.6, 0.75) < 0.2,
		"color": _green(image, 0.3, 1.35) > 0.55 and _green(image, -0.3, 1.35) < 0.2,
		"uv2": _green(image, 4.35, 1.35) > 0.55 and _green(image, 3.6, 1.35) < 0.2,
		"peel": blend.r - blend.g > 0.4 and clear.r - clear.g < 0.2,
		"tinted_shadow": shadow.r - shadow.b > 0.015,
		"standard": _green(image, 0, -1.35) > 0.55 and _green(image, 0.75, -1.35) < 0.2,
		"instance_fade": faded > 0.15 and faded < 0.9 and _green(image, 3.3, -1.35) < 0.2,
	}

func _mean(samples: Array[float]) -> float:
	if samples.is_empty():
		return 0.0
	var total := 0.0
	for sample in samples:
		total += sample
	return total / samples.size()

# Samples are sorted before computing percentiles.
func _median(samples: Array[float]) -> float:
	if samples.is_empty():
		return 0.0
	var mid := samples.size() >> 1
	return samples[mid] if samples.size() % 2 else 0.5 * (samples[mid - 1] + samples[mid])

func _png_path(path: String, which: String) -> String:
	return path.get_basename() + "-" + which + ".png" if mode == "all" else path

func _measure(which: String) -> Dictionary:
	var viewport := get_viewport().get_viewport_rid()
	var wall: Array[float] = []
	var gpu: Array[float] = []
	var cpu: Array[float] = []
	var ready_frames := 0
	var unready := 0
	var last := 0
	# Start with a completed ready draw. Restart the warmup if compilation or
	# geometry updates interrupt the run. Keep readbacks outside the timed loop.
	while wall.size() < frames:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var reasons := RenderingServer.get_rendering_not_ready_reasons()
		if reasons != 0:
			unready += 1
			if unready >= MAX_UNREADY_FRAMES:
				return {"mode": which, "passed": false, "not_ready_reasons": reasons}
			ready_frames = 0
			wall.clear()
			gpu.clear()
			cpu.clear()
			continue
		if ready_frames > warmup:
			wall.append((now - last) / 1000.0)
			var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(viewport)
			if gpu_ms > 0.0:
				gpu.append(gpu_ms)
			cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport))
		ready_frames += 1
		last = now

	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		return {"mode": which, "passed": false, "error": "Viewport readback failed"}
	image.convert(Image.FORMAT_RGBA8)
	var hash_context := HashingContext.new()
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(image.get_data())
	wall.sort()
	gpu.sort()
	var result := {
		"mode": which, "resolution": [image.get_width(), image.get_height()],
		"frame_count": wall.size(), "warmup": warmup, "unready_frames": unready,
		"mean_ms": _mean(wall), "median_ms": _median(wall),
		"p90_ms": wall[ceili(0.9 * frames) - 1], "min_ms": wall[0],
		"gpu_mean_ms": _mean(gpu), "gpu_median_ms": _median(gpu),
		"gpu_samples": gpu.size(), "cpu_mean_ms": _mean(cpu),
		"alpha_only_env": OS.get_environment("GODOT_RT_ALPHA_ONLY_ANYHIT"),
		"debug_opaque_env": OS.get_environment("GODOT_RT_DEBUG_OPAQUE"),
		"image_sha256": hash_context.finish().hex_encode(),
		"wind": wind and which == "custom_heavy", "passed": true,
	}
	if which == "correctness":
		var checks := _check(image)
		result["checks"] = checks
		result["passed"] = not checks.values().has(false)
	if not compare_png.is_empty():
		var reference := Image.new()
		var matches := reference.load(_png_path(compare_png, which)) == OK
		if matches:
			reference.convert(Image.FORMAT_RGBA8)
			matches = reference.get_size() == image.get_size() and reference.get_data() == image.get_data()
		result["matches_reference"] = matches
		if not matches:
			result["passed"] = false
	if not dump_png.is_empty():
		var path := _png_path(dump_png, which)
		if image.save_png(path) != OK:
			push_error("Cannot write " + path)
			result["passed"] = false
	return result

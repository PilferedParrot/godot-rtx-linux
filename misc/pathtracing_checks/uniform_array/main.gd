extends Node3D
# Self-check for patch 0014: a path-traced material reads element 3 of a vec3[8] (left) and a vec4[64] (right)
# array uniform set from GDScript. Element 0 is red, element 3 green: before the patch the tracer read zeros (black).
# Prints one line, "UNIFORM ARRAY CHECK PASS" or "... FAIL", and exits 0 or 1. Run: run.sh (needs the fork binary).
const HEAD := "shader_type spatial;\nrender_mode cull_disabled, rt_force_opaque;\n"
var frames := 0
func _ready():
	var raster := OS.get_cmdline_user_args().has("--raster")
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.5, 0.5, 0.5)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color(1, 1, 1); env.ambient_light_energy = 0.3
	env.set("pathtracing_enabled", not raster)
	env.set("pathtracing_samples_per_pixel", 4)
	var we := WorldEnvironment.new(); we.environment = env; add_child(we)
	var sun := DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-60, 0, 0); add_child(sun)
	var codes := [
		"uniform vec3 arr[8];\nvoid fragment() { ALBEDO = arr[3]; ROUGHNESS = 1.0; }\n",
		"uniform vec4 arr[64];\nvoid fragment() { ALBEDO = arr[3].rgb; ROUGHNESS = 1.0; }\n",
	]
	for k in 2:
		var sh := Shader.new(); sh.code = HEAD + codes[k]
		var mat := ShaderMaterial.new(); mat.shader = sh
		if k == 0:
			var a := PackedVector3Array(); a.resize(8); a[0] = Vector3(1, 0, 0); a[3] = Vector3(0, 0.8, 0)
			mat.set_shader_parameter("arr", a)
		else:
			var b := PackedVector4Array(); b.resize(64); b[0] = Vector4(1, 0, 0, 1); b[3] = Vector4(0, 0.8, 0, 1)
			mat.set_shader_parameter("arr", b)
		var q := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(4, 4); pm.material = mat; q.mesh = pm
		q.position = Vector3(-2.2 + 4.4 * k, 0, 0); add_child(q)
	var cam := Camera3D.new(); cam.position = Vector3(0, 6, 0.01); add_child(cam); cam.look_at(Vector3.ZERO)
func _process(_d):
	frames += 1
	if frames < 120: return
	var img := get_viewport().get_texture().get_image()
	var ok := true
	var report := ""
	for k in 2:
		var c := img.get_pixel(int(img.get_width() * (0.25 + 0.5 * k)), img.get_height() / 2)
		var good := c.g > 0.1 and c.g > 3.0 * c.r and c.g > 3.0 * c.b
		ok = ok and good
		report += " %s=(%.2f,%.2f,%.2f)" % [["vec3[8]", "vec4[64]"][k], c.r, c.g, c.b]
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0].ends_with(".png"): img.save_png(args[0])
	print("UNIFORM ARRAY CHECK ", "PASS" if ok else "FAIL", report)
	get_tree().quit(0 if ok else 1)

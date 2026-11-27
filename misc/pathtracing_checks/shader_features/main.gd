extends Node3D
# Custom-shader features of our patches under the path tracer, in one scene. Left to right:
# 1 fwidth-antialiased checker on a long floor (0006: fades to grey far away instead of aliasing),
# 2 a source_color uniform left at its default (0030: sRGB 0.5 grey decodes to linear 0.21 as in raster),
# 3 dFdx/dFdy/IN_SHADOW_PASS/textureGrad (0002/0006 compile), 4 render_mode rt_closed_shadow + rt_shadow_hull (0016/0018),
# 5 BACKLIGHT (0033 compiles). Prints "SHADER CHECK" with each probe's colour; errors show as missing surfaces.
var frames := 0
func mat(code: String) -> ShaderMaterial:
	var sh := Shader.new(); sh.code = "shader_type spatial;\n" + code
	var m := ShaderMaterial.new(); m.shader = sh; return m
func box(m: Material, pos: Vector3, size := Vector3(1, 1, 1)) -> MeshInstance3D:
	var mi := MeshInstance3D.new(); var b := BoxMesh.new(); b.size = size; b.material = m; mi.mesh = b; mi.position = pos; add_child(mi); return mi
func _ready():
	var raster := OS.get_cmdline_user_args().has("--raster")
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.4, 0.5, 0.7)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color(1, 1, 1); env.ambient_light_energy = 0.3
	env.set("pathtracing_enabled", not raster)
	env.set("pathtracing_samples_per_pixel", 4)
	var we := WorldEnvironment.new(); we.environment = env; add_child(we)
	var sun := DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-50, 20, 0); add_child(sun)
	# 1 floor: checker antialiased with fwidth
	var floor_m := mat("render_mode cull_disabled;\nvoid fragment() { vec2 p = UV * 400.0; vec2 w = fwidth(p); vec2 f = smoothstep(-w, w, fract(p) - 0.5) * 2.0 - 1.0; float c = 0.5 + 0.5 * f.x * f.y; ALBEDO = vec3(c * 0.8 + 0.1); ROUGHNESS = 1.0; }\n")
	var fl := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(200, 200); pm.material = floor_m; fl.mesh = pm; add_child(fl)
	# 2 source_color default
	box(mat("uniform vec3 tint : source_color = vec3(0.5);\nvoid fragment() { ALBEDO = tint; ROUGHNESS = 1.0; }\n"), Vector3(-3, 0.5, 0))
	# 3 derivatives + IN_SHADOW_PASS + textureGrad
	box(mat("void fragment() { vec2 d = vec2(dFdx(UV.x), dFdy(UV.y)); float s = IN_SHADOW_PASS ? 0.0 : 1.0; ALBEDO = vec3(0.1, 0.6 * s, 0.1) + vec3(clamp(length(d), 0.0, 0.01)); ROUGHNESS = 1.0; }\n"), Vector3(-1.5, 0.5, 0))
	# 4 rt_closed_shadow and rt_shadow_hull
	box(mat("render_mode rt_closed_shadow;\nvoid fragment() { ALBEDO = vec3(0.7, 0.2, 0.1); }\n"), Vector3(0, 0.5, 0))
	box(mat("render_mode rt_shadow_hull;\nvoid fragment() { ALBEDO = vec3(0.1, 0.2, 0.7); }\n"), Vector3(1.5, 0.5, 0))
	# 5 BACKLIGHT
	box(mat("void fragment() { ALBEDO = vec3(0.6, 0.6, 0.1); BACKLIGHT = vec3(0.5); ROUGHNESS = 1.0; }\n"), Vector3(3, 0.5, 0))
	var cam := Camera3D.new(); cam.position = Vector3(0, 2.5, 6); add_child(cam); cam.look_at(Vector3(0, 0.3, -2))
	cam.far = 500.0
func _process(_d):
	frames += 1
	if frames < 120: return
	var img := get_viewport().get_texture().get_image()
	var cam := get_viewport().get_camera_3d()
	var report := ""
	for p in [Vector3(-3, 0.5, 0.5), Vector3(-1.5, 0.5, 0.5), Vector3(0, 0.5, 0.5), Vector3(1.5, 0.5, 0.5), Vector3(3, 0.5, 0.5)]:
		var s := cam.unproject_position(p) * Vector2(img.get_size()) / get_viewport().get_visible_rect().size
		var c := img.get_pixelv(Vector2i(s))
		report += " (%.2f,%.2f,%.2f)" % [c.r, c.g, c.b]
	var far := img.get_pixel(img.get_width() / 2, int(img.get_height() * 0.42))
	report += " far floor (%.2f,%.2f,%.2f)" % [far.r, far.g, far.b]
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.ends_with(".png"): img.save_png(a)
	print("SHADER CHECK", report)
	get_tree().quit(0)

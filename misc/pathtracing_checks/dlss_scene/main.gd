extends Node3D
# Test scene: --rr ray reconstruction, --sr DLSS super resolution (no PT denoiser), --shot=<png> --frames=<n>.
var frames := 0
var want := 60
var shot := ""
func _ready():
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--shot="): shot = a.substr(7)
		if a.begins_with("--frames="): want = int(a.substr(9))
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.set("pathtracing_enabled", not args.has("--raster"))
	env.set("pathtracing_denoiser", 1 if args.has("--rr") else 0)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	if args.has("--rr") or args.has("--sr"):
		get_viewport().set("scaling_3d_mode", 6)
		get_viewport().set("scaling_3d_scale", 0.5 if args.has("--half") else 1.0)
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
func _process(_d):
	frames += 1
	if frames == want:
		if shot != "":
			get_viewport().get_texture().get_image().save_png(shot)
			var img := get_viewport().get_texture().get_image()
			var c := img.get_pixel(img.get_width() / 2, img.get_height() * 3 / 5)
			print("PT-TEST centre pixel ", c)
		get_tree().quit()
